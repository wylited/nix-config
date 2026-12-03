# modules/ingress.nix — caddy ingress, one path:
#
# HTTPS : https://<name>.ts.wyli.tech — real LE wildcard via DNS-01 on deSEC.
#         ts.wyli.tech is NS-delegated (CF dashboard, manual) to desec.io, so
#         the API token only ever controls that throwaway subzone.
#
# Secret: /etc/nix/acme-desec-env (0600) containing
#   DESEC_TOKEN=<deSEC token, ts.wyli.tech zone only>
{ config, lib, ... }:
{
  options.wyli.ingress = {
    enable = lib.mkEnableOption "Caddy HTTPS ingress with deSEC wildcard ACME" // {
      default = true;
    };
    routes = lib.mkOption {
      type = lib.types.attrsOf lib.types.port;
      default = { };
      description = "service vhosts terminated by this host's caddy: <name>.ts.wyli.tech -> loopback port";
    };
  };

  config = lib.mkIf config.wyli.ingress.enable {
    security.acme = {
      acceptTerms = true;
      defaults.email = "wyli@wyli.tech";
      certs."ts.wyli.tech" = {
        domain = "ts.wyli.tech";
        extraDomainNames = [ "*.ts.wyli.tech" ];
        dnsProvider = "desec";
        environmentFile = "/etc/nix/acme-desec-env";
        # lego's LOCAL propagation check walks NS via the host resolver, which
        # returns subzone-NS in AUTHORITY (not ANSWER) → "could not determine
        # authoritative nameservers" forever. LE validates from its own
        # recursors, which resolve the delegation fine.
        dnsAuthoritativePropagationCheck = false;
        dnsRecursivePropagationCheck = false;
        group = "caddy";
        reloadServices = [ "caddy" ];
      };
    };

    services.caddy = {
      enable = true;
      # auto_https off: caddy must never self-issue or bind :443 uninvited —
      # TLS sites are explicit https:// addresses below, with our own cert.
      globalConfig = "auto_https off";
      virtualHosts = lib.mapAttrs
        (_: p: {
          useACMEHost = "ts.wyli.tech";
          extraConfig = "reverse_proxy 127.0.0.1:${toString p}";
        })
        config.wyli.ingress.routes;
    };

    # DNS-01 needs no inbound 80; caddy only serves :443.
    # Opened globally because the USB LAN NIC name (enp4s0f3u1) does not match `end0`.
    networking.firewall.allowedTCPPorts = [ 443 ];
  };
}
