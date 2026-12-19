# SSH to this machine from the owner's other devices, reached only over Tailscale.
# tailscaled itself answers port 22 on the tailnet address (Tailscale SSH) and checks callers by their tailnet login, so
# there are no keys to manage, no sshd runs, and nothing is opened to the LAN or the internet.
#
# Who may log in as whom is set by the `ssh` rules of the tailnet's policy file, in the admin console and not here.
# The default rule lets a member reach their own devices, as root too, after signing in again in a browser every 12 hours.
# A client that insists on a password connects as `<user>+password` with any password.
{ config, lib, ... }:
let
  cfg = config.yuki.tailnetSsh;
in
{
  options.yuki.tailnetSsh.enable = lib.mkEnableOption "SSH to this machine over the tailnet";

  config = lib.mkIf cfg.enable {
    services.tailscale = {
      enable = true;
      # tailscaled keeps this setting. After turning the option off, run `sudo tailscale set --ssh=false` once
      extraSetFlags = [ "--ssh" ];
    };
  };
}
