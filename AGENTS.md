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

- **warden**: run `config/scripts/fleet-deploy.sh warden` from the Mac after
  committing and pushing to `origin/main`. Never push from warden or pi, rebase
  there, or run `git reset --hard` in `/home/wyli/Repos/nix-config`.
- **artificer (pi)**: run `config/scripts/fleet-deploy.sh pi` from the Mac after
  committing and pushing to `origin/main`.
- **scout-darwin (Mac)**: run `config/scripts/fleet-deploy.sh scout-darwin` (or
  `darwin-update` / `config/scripts/fleet-deploy.sh all` for the whole fleet).
- **Remote builder gotcha (`warden`)**: for new `fetchurl` derivations that fail on
  `ssh.ecemaker.space`, pass `--option builders '' --option max-jobs 4`.
- **Pure eval check before push**: check the exit code (`echo $?`), never pipe
  through `tail`:
  ```sh
  nix eval --raw .#nixosConfigurations.<host>.config.system.build.toplevel.drvPath >/tmp/e 2>&1; echo $?
  ```
  CI (`.github/workflows/ci.yml`) evaluates `artificer-nixos`, `scout-darwin`,
  `warden` (plus caddy vhost assertions), `scout-asahi`, and `nix flake check --no-build`.
- **Docs**: fleet docs live outside this repo in `~/research/homelab/`
  (`README.md`, `OPERATIONS.md`, `ARCHITECTURE.md`, `PLAN.md`).
- **Host-side secrets (never in git or nix store)**:
- `warden` `/etc/nix/`: `warden-passwd`, `acme-desec-env`, `attic-token.txt`,
  `ai-env`, `ecemaker_build_ed25519`, `netrc`, `borg-eez157_ed25519`, `borg-passphrase`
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
