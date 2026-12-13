# Fleet SSH identity & host-key pinning for NixOS hosts.
#
# Propagates the canonical wylited public key (https://meta.sr.ht/~wyli.keys)
# and pins host keys across the tailnet/LAN mesh so Borg, fleet-deploy, and
# unattended dev sessions work without TOFU prompts or Tailscale SSH hijacking
# port 22.
{ ... }:
{
  users.users.wyli.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBuAd/BlQgZGZZ+6iAr0wsolROisfVsuvp+4h3KaARLJ wylited"
  ];

  programs.ssh.knownHosts = {
    warden = {
      hostNames = [ "100.68.142.0" "192.168.0.230" "warden-nixos" ];
      publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBf6h+yfJVkkQulERJbQwxmaWcGju3WqeGEgkrTTOvSZ";
    };
    artificer = {
      hostNames = [ "100.95.249.82" "192.168.0.204" "artificer-nixos" ];
      publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAtv1cxLa41qVgdC02vB9XzQ/zc23qZLdRWlGjdN16Pe";
    };
    scout-darwin = {
      hostNames = [ "100.88.49.92" "scout-darwin" ];
      publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICbhNR1mOgoyb/f3801fD2jR45NFfE6j6kyekAnlDg1i";
    };
  };
}
