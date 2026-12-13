# AGENTS.md

## Git identity — hard rule

Commit as `wylited <44154103+wylited@users.noreply.github.com>`. That noreply
email is the only one GitHub links to the `wylited` account.

- Configured everywhere (`modules/git.nix` → `/etc/gitconfig` and `~/.gitconfig`).
  Just `git add` + `git commit`.
- Never override identity with `-c user.*`, `--author`, or `GIT_*` env vars.
- `wyli@wyli.tech` is the ACME/ingress email (`modules/ingress.nix`), not a git identity.
- Message style: `<host-or-scope>: summary`.
- `.githooks/pre-commit` and CI reject any commit with a non-canonical author/committer
  (run `git config core.hooksPath .githooks` once in fresh clones).

## Deploy runbook

**Canonical control box: `warden`.** The whole project (this repo plus the
fleet docs) lives at `/home/wyli/research/homelab/` on warden, and
`/home/wyli/Repos/nix-config` is a symlink to `research/homelab/config` so older
paths keep working. Deploys may also run from the Mac; both origins are supported.

- **warden**: `config/scripts/fleet-deploy.sh warden` — from warden itself (runs
  the steps locally) or from the Mac (ssh).
- **artificer (pi)**: `config/scripts/fleet-deploy.sh pi` from warden or the Mac;
  pi's own checkout is `/home/wyli/Repos/nix-config` and is only ever
  fast-forwarded.
- **scout-darwin (Mac)**: `config/scripts/fleet-deploy.sh scout-darwin` (or
  `darwin-update`). A tty-less shell needs a `sudo` shim (see
  `SUDO_ASKPASS`); `fleet-deploy.sh all` runs the whole fleet from one origin.
- Commits and pushes may come from **warden or the Mac** (identity comes from
  `modules/git.nix`). Never `git reset --hard`, never rebase — hosts only take
  `git merge --ff-only origin/main`.
- **Self-deploy caveat (warden)**: activating warden from a session that runs
  *inside* warden (e.g. the T3 web plane on `:8443`) restarts units that can kill
  that session mid-switch. Prefer `tmux`/`ssh` on warden, or accept that the
  post-check may not report; the generation still finishes.
- **Remote builder gotcha (`warden`)**: for new `fetchurl` derivations that fail on
  `ssh.ecemaker.space`, pass `--option builders '' --option max-jobs 4`.
- **Pure eval check before push**: check the exit code (`echo $?`), never pipe
  through `tail`:
  ```sh
  nix eval --raw .#nixosConfigurations.<host>.config.system.build.toplevel.drvPath >/tmp/e 2>&1; echo $?
  ```
  CI (`.github/workflows/ci.yml`) evaluates `artificer-nixos`, `scout-darwin`,
  `warden` (plus caddy vhost assertions), `scout-asahi`, and `nix flake check --no-build`.
- **Docs**: fleet docs live outside this repo but next to it, in
  `~/research/homelab/` (`README.md`, `OPERATIONS.md`, `ARCHITECTURE.md`,
  `PLAN.md`); on warden that is the same tree the repo lives in.
- **Host-side secrets (never in git or nix store)**:
- `warden` `/etc/nix/`: `warden-passwd`, `acme-desec-env`, `attic-token.txt`,
  `ecemaker_build_ed25519`, `netrc`, `borg-eez157_ed25519`, `borg-passphrase`
- Model-provider keys are **not** in `/etc/nix` any more: they live in
  `~/.pi/agent/auth.json` (`0600`) per host (`open-design`, `lithosai`)
- `warden` `/var/lib/sure/sure.env`
- `pi` `/etc/nix/`: `acme-desec-env`, `anki-passwd`, `borg-eez157_ed25519`,
  `borg-passphrase`, `borg-warden_ed25519`, `borg-warden-passphrase`

## Fleet hardening baseline

- `modules/hardening.nix` sets key-only `sshd` (`PasswordAuthentication = false`,
  `KbdInteractiveAuthentication = false`, `PermitRootLogin = "no"`)
  and journald size caps.
- `security.sudo.wheelNeedsPassword = false` is intentional on headless NixOS hosts.
- `tailscale0` is a trusted interface (in `modules/ingress.nix`); Tailscale SSH
  is disabled across the fleet — plain `sshd` + `modules/ssh-fleet.nix`
  (`wylited` key + pinned `knownHosts`) handles all SSH and Borg traffic.
