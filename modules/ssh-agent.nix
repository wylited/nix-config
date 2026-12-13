# Persistent per-user SSH agent (systemd user unit) for NixOS hosts.
#
# Why a unit instead of `eval (ssh-agent -c)`: wyli has linger enabled, so the
# user manager (and this agent) run from boot with no login session attached.
# Every shell therefore finds the SAME agent at /run/user/<uid>/ssh-agent, and
# keys survive logout/reboot of the shell. Interactive fish hooks set
# SSH_AUTH_SOCK only when sshd has not already handed us a forwarded agent
# (`ssh -A` from the Mac keeps precedence).
#
# Fleet keys are passphrase-less files in ~/.ssh, so the agent adds no exposure
# the login user does not already have; ssh's `AddKeysToAgent yes` (default
# config) loads them on first use, so nothing is preloaded at boot.
{ pkgs, ... }:
{
  systemd.user.services.ssh-agent = {
    description = "OpenSSH authentication agent";
    documentation = [ "man:ssh-agent(1)" "man:ssh-add(1)" ];
    # A dead agent is only visible as a broken socket path, so let a login
    # shell or `systemctl --user start ssh-agent` bring it back explicitly
    # rather than silently restarting (a restart would drop loaded keys).
    serviceConfig = {
      Type = "simple";
      ExecStart = "${pkgs.openssh}/bin/ssh-agent -D -a %t/ssh-agent";
    };
    wantedBy = [ "default.target" ];
  };

  programs.fish.interactiveShellInit = ''
    # sshd/pam_systemd normally export XDG_RUNTIME_DIR; service-spawned shells
    # (T3 Code agents) start with neither variable, so derive the socket path
    # from the uid. A forwarded agent (sshd's SSH_AUTH_SOCK) wins.
    if not set -q SSH_AUTH_SOCK
      set -l runtime /run/user/(id -u)
      if set -q XDG_RUNTIME_DIR
        set runtime $XDG_RUNTIME_DIR
      end
      if test -S $runtime/ssh-agent
        set -gx SSH_AUTH_SOCK $runtime/ssh-agent
      end
    end
  '';
}
