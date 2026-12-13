#!/usr/bin/env bash
# fleet-deploy.sh — measured NixOS / nix-darwin deploy from the Mac.
#
# Supports: warden, pi (artificer / artificer-nixos), scout-darwin (mac), all.
#
# For NixOS targets, the Mac worktree is the source of truth for evaluation,
# while the target host builds from its own checkout of origin/main:
#   1. Mac preflight: on main, clean, FF-able to origin/main, eval floor passes
#   2. target: fetch + `git merge --ff-only origin/main` (never rebase/reset)
#   3. target: `nixos-rebuild switch --flake path:<repo>#<attr>`
#   4. post-check: /run/current-system == the toplevel the host evaluated
#
# Usage: fleet-deploy.sh <host> [--check|--dry-run]
#   --check     report drift only; exit 1 on drift. Never merges or rebuilds.
#   --dry-run   do everything except the switch.
set -euo pipefail

HOST=""
MODE="deploy"

usage() {
  cat <<'USAGE'
Usage: fleet-deploy.sh <host> [--check|--dry-run]

  host        warden | pi (artificer, artificer-nixos) | scout-darwin (mac) | all
  --check     report drift only; exit 1 when the host is not at origin/main or
              its running system differs from a fresh eval
  --dry-run   run every step except the rebuild switch

No activation happens unless neither --check nor --dry-run is given.
USAGE
}

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

for arg in "$@"; do
  case "$arg" in
    --check)   [ "$MODE" = deploy ] || die "only one of --check/--dry-run may be given"; MODE="check" ;;
    --dry-run) [ "$MODE" = deploy ] || die "only one of --check/--dry-run may be given"; MODE="dry-run" ;;
    -h|--help) usage; exit 0 ;;
    -*)        printf 'error: unknown option %s\n\n' "$arg" >&2; usage >&2; exit 2 ;;
    *)
      [ -z "$HOST" ] || { printf 'error: unexpected argument %s\n\n' "$arg" >&2; usage >&2; exit 2; }
      HOST="$arg"
      ;;
  esac
done

[ -n "$HOST" ] || { usage >&2; exit 2; }

if [ "$HOST" = all ]; then
  FLAG=""
  [ "$MODE" = check ] && FLAG="--check"
  [ "$MODE" = dry-run ] && FLAG="--dry-run"
  RC=0
  for target in warden pi scout-darwin; do
    printf '\n==================== %s ====================\n' "$target"
    if [ -n "$FLAG" ]; then
      "$0" "$target" "$FLAG" || RC=1
    else
      "$0" "$target" || RC=1
    fi
  done
  exit "$RC"
fi

HOST_KIND=""
FLAKE_ATTR=""
DEFAULT_SSH=""

case "$HOST" in
  warden|warden-nixos)
    HOST_KIND="nixos"
    HOST_LABEL="warden"
    FLAKE_ATTR="warden"
    DEFAULT_SSH="warden"
    TARGET_HOSTNAME="warden-nixos"
    # Real path, not Repos/nix-config: `path:` refuses a symlink as its root
    # ("error: file '...-source' is a symlink"), and warden's Repos/nix-config
    # is a symlink to this canonical checkout.
    HOST_REMOTE_REPO="/home/wyli/research/homelab/config"
    ;;
  pi|artificer|artificer-nixos)
    HOST_KIND="nixos"
    HOST_LABEL="pi"
    FLAKE_ATTR="artificer-nixos"
    DEFAULT_SSH="pi"
    TARGET_HOSTNAME="artificer-nixos"
    HOST_REMOTE_REPO="/home/wyli/Repos/nix-config"
    ;;
  scout-darwin|mac)
    HOST_KIND="darwin"
    HOST_LABEL="scout-darwin"
    FLAKE_ATTR="scout-darwin"
    ;;
  *)
    die "unsupported host '$HOST' (expected warden, pi, scout-darwin, or all)"
    ;;
esac

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMPDIR_DEPLOY=$(mktemp -d)
trap 'rm -rf "$TMPDIR_DEPLOY"' EXIT

step()  { printf '\n==> %s\n' "$*"; }
ok()    { printf '  ok    %s\n' "$*"; }
warn()  { printf '  WARN  %s\n' "$*" >&2; }
drift() { printf '  DRIFT %s\n' "$*"; }

cd "$REPO_ROOT"

DRIFT=0
DRIFT_NOTES=""

note_drift() { DRIFT=1; DRIFT_NOTES="$DRIFT_NOTES  - $1"$'\n'; drift "$1"; }

# ---------------------------------------------------------------------------
# Local preflight
# ---------------------------------------------------------------------------
step "local preflight ($REPO_ROOT)"

BRANCH=$(git branch --show-current)
if [ "$BRANCH" != main ]; then
  die "not on 'main' (currently '${BRANCH:-detached HEAD}'); deploys must come from main"
fi

git fetch --quiet origin || die "git fetch origin failed"

LOCAL_MAIN=$(git rev-parse main)
ORIGIN_MAIN=$(git rev-parse origin/main)
echo "  local main   $LOCAL_MAIN"
echo "  origin/main  $ORIGIN_MAIN"

if [ "$LOCAL_MAIN" != "$ORIGIN_MAIN" ]; then
  # The checkout running this script may simply be behind origin/main (e.g. a
  # commit pushed from the Mac, deployed from warden). A strict ancestor is a
  # clean fast-forward — the same thing every host does — so take it. Anything
  # else (unpushed local commits, divergence) is still a human decision.
  if git merge-base --is-ancestor "$LOCAL_MAIN" "$ORIGIN_MAIN" 2>/dev/null; then
    if [ "$MODE" = check ]; then
      note_drift "local main ($LOCAL_MAIN) is behind origin/main ($ORIGIN_MAIN)"
    else
      step "local preflight: fast-forward this checkout"
      git merge --ff-only origin/main >/dev/null 2>&1 \
        || die "could not fast-forward this checkout to origin/main"
      LOCAL_MAIN=$(git rev-parse main)
      ok "local main == origin/main ($LOCAL_MAIN)"
    fi
  elif [ "$MODE" = check ]; then
    note_drift "local main ($LOCAL_MAIN) diverges from origin/main ($ORIGIN_MAIN)"
  else
    die "local main has commits that are not origin/main (unpublished or diverged). Push first.
       local  $LOCAL_MAIN
       origin $ORIGIN_MAIN"
  fi
else
  ok "local main == origin/main"
fi

DIRTY=$(git status --porcelain --untracked-files=no)
if [ -n "$DIRTY" ]; then
  if [ "$MODE" = deploy ] || [ "$MODE" = dry-run ]; then
    die "worktree has uncommitted tracked changes; a deploy must be measured from a committed tree:
$DIRTY
     Commit or stash them first (the dry-run is a rehearsal of the real deploy, so it refuses too)."
  fi
  warn "worktree has uncommitted tracked changes (not counted as fleet drift):"
  printf '%s\n' "$DIRTY" | sed 's/^/        /' >&2
else
  ok "worktree clean (tracked files)"
fi

if [ "$HOST_KIND" = darwin ]; then
  # darwin-rebuild only exists on macOS, and /run/current-system means nothing
  # anywhere else — so scout-darwin is deployable from the Mac alone.
  if [ "$(uname -s)" != Darwin ]; then
    if [ "$MODE" = check ]; then
      step "$HOST_LABEL: skipped"
      echo "  scout-darwin can only be checked/deployed from the Mac (this is $(uname -s))"
      exit 0
    fi
    die "scout-darwin can only be deployed from the Mac (this is $(uname -s)); run it there or use ssh into the Mac"
  fi
  EVAL_CONFIG_ATTR="darwinConfigurations.$FLAKE_ATTR"
else
  EVAL_CONFIG_ATTR="nixosConfigurations.$FLAKE_ATTR"
fi

step "eval floor: $EVAL_CONFIG_ATTR toplevel.drvPath"
DRV_FILE="$TMPDIR_DEPLOY/drv"
EVAL_ERR="$TMPDIR_DEPLOY/eval.err"
set +e
nix eval --raw ".#$EVAL_CONFIG_ATTR.config.system.build.toplevel.drvPath" --no-write-lock-file \
  >"$DRV_FILE" 2>"$EVAL_ERR"
EVAL_RC=$?
set -e
if [ "$EVAL_RC" -ne 0 ]; then
  echo "  eval failed (exit $EVAL_RC):" >&2
  sed -n '1,25p' "$EVAL_ERR" >&2
  if [ "$MODE" = check ]; then
    note_drift "eval floor failed (exit $EVAL_RC) on the Mac"
  else
    die "eval floor failed (exit $EVAL_RC); nothing was changed on $HOST_LABEL"
  fi
else
  DRV=$(cat "$DRV_FILE")
  case "$DRV" in
    /nix/store/*.drv) ok "drvPath $DRV" ;;
    *) die "eval floor produced unexpected output: '$DRV'" ;;
  esac
fi

# ---------------------------------------------------------------------------
# Local macOS (scout-darwin) flow
# ---------------------------------------------------------------------------
if [ "$HOST_KIND" = darwin ]; then
  FLAKE_BASE="path:$REPO_ROOT"
  FLAKE_REF="$FLAKE_BASE#$FLAKE_ATTR"

  step "$HOST_LABEL: current generation"
  CURRENT=$(readlink /run/current-system) || die "could not read /run/current-system"
  echo "  current  $CURRENT"

  step "$HOST_LABEL: evaluating expected toplevel"
  EXPECTED_FILE="$TMPDIR_DEPLOY/expected"
  EXP_ERR="$TMPDIR_DEPLOY/expected.err"
  set +e
  nix eval --raw "$FLAKE_BASE#$EVAL_CONFIG_ATTR.config.system.build.toplevel.outPath" --no-write-lock-file \
    >"$EXPECTED_FILE" 2>"$EXP_ERR"
  EXP_RC=$?
  set -e
  if [ "$EXP_RC" -ne 0 ]; then
    echo "  expected-toplevel eval failed (exit $EXP_RC):" >&2
    sed -n '1,25p' "$EXP_ERR" >&2
    if [ "$MODE" = check ]; then
      note_drift "could not evaluate the expected toplevel for $HOST_LABEL (exit $EXP_RC)"
    else
      die "could not evaluate the expected toplevel for $HOST_LABEL (exit $EXP_RC)"
    fi
    EXPECTED=""
  else
    EXPECTED=$(cat "$EXPECTED_FILE")
    case "$EXPECTED" in
      /nix/store/*-darwin-system-*) ok "expected $EXPECTED" ;;
      *) die "unexpected toplevel path for $HOST_LABEL: '$EXPECTED'" ;;
    esac
  fi

  if [ -n "$EXPECTED" ]; then
    if [ "$CURRENT" = "$EXPECTED" ]; then
      ok "running system already matches origin/main"
    elif [ "$MODE" = check ]; then
      note_drift "$HOST_LABEL /run/current-system ($CURRENT) != expected ($EXPECTED)"
    else
      echo "  drift    running system differs from origin/main (expected $EXPECTED)"
    fi
  fi

  if [ "$MODE" = check ]; then
    if [ "$DRIFT" -ne 0 ]; then
      step "check: drift detected"
      printf '%s' "$DRIFT_NOTES"
      exit 1
    fi
    step "check: no drift"
    exit 0
  fi

  if [ "$MODE" = dry-run ]; then
    step "dry-run: skipping activation"
    echo "  would run: sudo darwin-rebuild switch --flake $FLAKE_REF"
    exit 0
  fi

  step "$HOST_LABEL: darwin-rebuild switch"
  sudo darwin-rebuild switch --flake "$FLAKE_REF"

  step "post-check"
  AFTER=$(readlink /run/current-system) || die "could not read /run/current-system after switch"
  echo "  before   $CURRENT"
  echo "  after    $AFTER"
  if [ "$AFTER" = "$EXPECTED" ]; then
    ok "running system matches the evaluated toplevel"
  else
    echo "  MISMATCH: expected $EXPECTED" >&2
    exit 1
  fi
  step "done"
  exit 0
fi

# ---------------------------------------------------------------------------
# Remote NixOS host flow (warden, pi)
#
# Two origins are supported: the Mac (ssh into the target) and the target
# host itself (warden is the canonical control box). When the target is this
# machine, the same steps run locally instead of ssh'ing back into ourselves —
# the checkout that runs the script is then the source of truth, so the repo
# is never fast-forwarded underneath a running script.
# ---------------------------------------------------------------------------
LOCAL_HOST_NAME=$(uname -n | cut -d. -f1)
if [ "$LOCAL_HOST_NAME" = "$TARGET_HOSTNAME" ]; then
  RUN_MODE=local
  REMOTE_REPO="$REPO_ROOT"
  SSH_TARGET=""
else
  RUN_MODE=ssh
  REMOTE_REPO="$HOST_REMOTE_REPO"
  SSH_TARGET=${FLEET_SSH_TARGET:-$DEFAULT_SSH}
fi
FLAKE_BASE="path:$REMOTE_REPO"
FLAKE_REF="$FLAKE_BASE#$FLAKE_ATTR"
EVAL_ATTR="$EVAL_CONFIG_ATTR.config.system.build.toplevel.outPath"

if [ "$RUN_MODE" = local ]; then
  HOW="this host"
  remote() { bash -s; }
else
  HOW="ssh $SSH_TARGET"
  SSH=(ssh -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new "$SSH_TARGET")
  remote() { "${SSH[@]}" bash -s; }
fi

echo "  origin   $HOW ($REMOTE_REPO)"

remote_out() {
  local err="$TMPDIR_DEPLOY/remote.err"
  remote 2>"$err"
}

step "$HOST_LABEL: fetch origin"
if ! OUT=$(remote_out <<EOF
set -e
cd $REMOTE_REPO
git fetch --quiet origin
EOF
); then
  die "$HOST_LABEL: git fetch origin failed:
$(cat "$TMPDIR_DEPLOY/remote.err")"
fi
ok "fetched"

REMOTE_HEAD=$(remote <<EOF
set -e
cd $REMOTE_REPO
git rev-parse HEAD
EOF
) || die "$HOST_LABEL: ssh failed while reading HEAD: $(cat "$TMPDIR_DEPLOY/remote.err")"
REMOTE_ORIGIN=$(remote <<EOF
set -e
cd $REMOTE_REPO
git rev-parse origin/main
EOF
) || die "$HOST_LABEL: ssh failed while reading origin/main: $(cat "$TMPDIR_DEPLOY/remote.err")"
echo "  $HOST_LABEL HEAD  $REMOTE_HEAD"
echo "  origin/main  $REMOTE_ORIGIN"

if [ "$REMOTE_HEAD" != "$REMOTE_ORIGIN" ]; then
  if [ "$MODE" = check ]; then
    note_drift "$HOST_LABEL HEAD ($REMOTE_HEAD) != origin/main ($REMOTE_ORIGIN)"
  fi
fi

REMOTE_DIRTY=$(remote <<EOF
set -e
cd $REMOTE_REPO
git status --porcelain --untracked-files=no
EOF
)
if [ -n "$REMOTE_DIRTY" ]; then
  if [ "$MODE" = check ]; then
    note_drift "$HOST_LABEL checkout has uncommitted tracked changes:
$REMOTE_DIRTY"
  else
    die "$HOST_LABEL checkout has uncommitted tracked changes; refusing to merge over them:
$REMOTE_DIRTY"
  fi
fi

if [ "$MODE" != check ]; then
  step "$HOST_LABEL: fast-forward to origin/main"
  if ! OUT=$(remote_out <<EOF
set -e
cd $REMOTE_REPO
git merge --ff-only origin/main
EOF
  ); then
    die "$HOST_LABEL: 'git merge --ff-only origin/main' failed — the host diverged from origin/main.
     Nothing was reset or rebased. Investigate manually; do NOT 'git reset --hard'. Output:
$(cat "$TMPDIR_DEPLOY/remote.err")"
  fi
  printf '%s\n' "$OUT" | sed 's/^/  /'
  REMOTE_HEAD=$(remote <<EOF
set -e
cd $REMOTE_REPO
git rev-parse HEAD
EOF
  )
  [ "$REMOTE_HEAD" = "$ORIGIN_MAIN" ] || die "$HOST_LABEL HEAD ($REMOTE_HEAD) is not origin/main ($ORIGIN_MAIN) after fast-forward"
  ok "$HOST_LABEL at $REMOTE_HEAD"
fi

step "$HOST_LABEL: current generation"
CURRENT=$(remote_out <<'EOF'
set -e
readlink /run/current-system
EOF
) || die "ssh failed while reading /run/current-system on $HOST_LABEL: $(cat "$TMPDIR_DEPLOY/remote.err")"
[ -n "$CURRENT" ] || die "could not read /run/current-system on $HOST_LABEL"
echo "  current  $CURRENT"

step "$HOST_LABEL: evaluating expected toplevel (root)"
EXPECTED_FILE="$TMPDIR_DEPLOY/expected"
EXP_ERR="$TMPDIR_DEPLOY/expected.err"
set +e
remote >"$EXPECTED_FILE" 2>"$EXP_ERR" <<EOF
set -e
sudo -n nix eval --raw "$FLAKE_BASE#$EVAL_ATTR" --no-write-lock-file
EOF
EXP_RC=$?
set -e
if [ "$EXP_RC" -ne 0 ]; then
  echo "  expected-toplevel eval failed (exit $EXP_RC):" >&2
  sed -n '1,25p' "$EXP_ERR" >&2
  if [ "$MODE" = check ]; then
    note_drift "could not evaluate the expected toplevel on $HOST_LABEL (exit $EXP_RC)"
  else
    die "could not evaluate the expected toplevel on $HOST_LABEL (exit $EXP_RC)"
  fi
  EXPECTED=""
else
  EXPECTED=$(cat "$EXPECTED_FILE")
  case "$EXPECTED" in
    /nix/store/*-nixos-system-*) ok "expected $EXPECTED" ;;
    *) die "unexpected toplevel path from $HOST_LABEL: '$EXPECTED'" ;;
  esac
fi

if [ -n "$EXPECTED" ]; then
  if [ "$CURRENT" = "$EXPECTED" ]; then
    ok "running system already matches origin/main"
  elif [ "$MODE" = check ]; then
    note_drift "$HOST_LABEL /run/current-system ($CURRENT) != expected ($EXPECTED)"
  else
    echo "  drift    running system is behind origin/main (expected $EXPECTED)"
  fi
fi

if [ "$MODE" = check ]; then
  if [ "$DRIFT" -ne 0 ]; then
    step "check: drift detected"
    printf '%s' "$DRIFT_NOTES"
    exit 1
  fi
  step "check: no drift"
  exit 0
fi

if [ "$MODE" = dry-run ]; then
  step "dry-run: skipping activation"
  echo "  would run: $HOW 'sudo -n nixos-rebuild switch --flake $FLAKE_REF'"
  exit 0
fi

step "$HOST_LABEL: nixos-rebuild switch"
set +e
remote <<EOF
set -e
sudo -n nixos-rebuild switch --flake "$FLAKE_REF" --no-write-lock-file
EOF
SWITCH_RC=$?
set -e
if [ "$SWITCH_RC" -ne 0 ]; then
  if [ "$SWITCH_RC" -ne 255 ]; then
    printf '\n' >&2
    echo "  switch failed (exit $SWITCH_RC); the previous generation is still booted." >&2
    echo "  rollback: $HOW 'sudo nixos-rebuild switch --rollback'" >&2
    exit 1
  fi
  echo "  ssh closed during activation; waiting for the new generation..."
  SWITCH_OK=0
  for _ in $(seq 1 90); do
    sleep 2
    if NOW=$(remote_out <<'EOF'
set -e
readlink /run/current-system
EOF
    ); then
      if [ "$NOW" = "$EXPECTED" ]; then
        SWITCH_OK=1
        break
      fi
    fi
  done
  if [ "$SWITCH_OK" -ne 1 ]; then
    echo "  activation did not reach $EXPECTED within 180s" >&2
    echo "  rollback: $HOW 'sudo nixos-rebuild switch --rollback'" >&2
    exit 1
  fi
  ok "activation completed after reconnect"
fi

step "post-check"
AFTER=$(remote_out <<'EOF'
set -e
readlink /run/current-system
EOF
) || die "post-check ssh failed: $(cat "$TMPDIR_DEPLOY/remote.err")"
echo "  before   $CURRENT"
echo "  after    $AFTER"
if [ "$AFTER" = "$EXPECTED" ]; then
  ok "running system matches the evaluated toplevel"
else
  echo "  MISMATCH: expected $EXPECTED" >&2
  echo "  rollback: $HOW 'sudo nixos-rebuild switch --rollback'" >&2
  exit 1
fi

step "done"
echo "  rollback (if ever needed): $HOW 'sudo nixos-rebuild switch --rollback'"
