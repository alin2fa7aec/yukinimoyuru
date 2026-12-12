# Vaultwarden: a self-hosted server for the Bitwarden clients, reached only over Tailscale.
# The server listens on loopback, and `tailscale serve` puts it on the tailnet behind HTTPS with a *.ts.net certificate,
# which the Bitwarden apps require. Nothing is opened to the LAN or the internet.
#
# One-time steps outside Nix: log the machine in with `sudo tailscale up`, and turn on MagicDNS and HTTPS certificates
# in the tailnet's admin console. Until then tailscale-serve-vaultwarden.service keeps retrying.
{ config, lib, ... }:
let
  cfg = config.yuki.vaultwarden;
in
{
  options.yuki.vaultwarden = with lib; {
    enable = mkEnableOption "Vaultwarden served on the tailnet";
    domain = mkOption {
      type = types.str;
      example = "host.tailnet-name.ts.net";
      description = "MagicDNS name of this machine, which the clients use as the server URL (with https://).";
    };
    port = mkOption {
      type = types.port;
      default = 8222;
      description = "Loopback port Vaultwarden listens on. The tailnet reaches it on 443.";
    };
    # Anyone on the tailnet could register while this is on. Turn it on to create the accounts, then off again
    allowSignups = mkOption {
      type = types.bool;
      default = false;
      description = "Whether the server accepts new accounts.";
    };
    backupDir = mkOption {
      type = types.str;
      default = "/var/backup/vaultwarden";
      description = ''
        Directory the nightly backup-vaultwarden.service copies the database and attachments into.
        It sits on the same disk, so copy it somewhere else as well.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    services.tailscale.enable = true;

    services.vaultwarden = {
      enable = true;
      inherit (cfg) domain backupDir;
      config = {
        ROCKET_ADDRESS = "127.0.0.1";
        ROCKET_PORT = cfg.port;
        SIGNUPS_ALLOWED = cfg.allowSignups;
      };
    };

    # services.tailscale.serve configures Tailscale Services, which need a tagged node and approval in the admin console.
    # Plain `tailscale serve` on the node's own name needs neither. tailscaled keeps the setting, and this unit reapplies it
    # so a changed port takes effect
    systemd.services.tailscale-serve-vaultwarden = {
      description = "Serve Vaultwarden on the tailnet over HTTPS";
      after = [
        "tailscaled.service"
        "vaultwarden.service"
      ];
      wants = [ "tailscaled.service" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${lib.getExe config.services.tailscale.package} serve --bg --https=443 http://127.0.0.1:${toString cfg.port}";
        # Fails until the machine is logged in to the tailnet
        Restart = "on-failure";
        RestartSec = "30s";
      };
    };

    networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [ 443 ];
  };
}
