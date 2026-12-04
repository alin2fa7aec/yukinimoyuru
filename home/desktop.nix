# The niri session: its programs, the config files they read, the user services that run them, and the input method
{
  config,
  lib,
  pkgs,
  inputs,
  dotFile,
  liveDot,
  ...
}:
let
  # User services that live with the niri session: they start with niri.service, stop with it,
  # and come back 2 seconds after a crash. after and wants add units to wait for
  niriService =
    {
      description,
      exec,
      after ? [ ],
      wants ? [ ],
    }:
    {
      Unit = {
        Description = description;
        PartOf = [ "niri.service" ];
        After = [ "niri.service" ] ++ after;
      }
      // lib.optionalAttrs (wants != [ ]) { Wants = wants; };
      Service = {
        ExecStart = exec;
        Restart = "on-failure";
        RestartSec = 2;
      };
      Install.WantedBy = [ "niri.service" ];
    };
  inherit (config.yuki.desktop) outputs;
  wallpaper = output: "%h/.local/share/wallpaper/${output.name}";
  niriOutput =
    o:
    lib.concatStrings [
      "output \"${o.name}\" {\n"
      (lib.optionalString (o.scale != null) "    scale ${toString o.scale}\n")
      "    position x=${toString o.x} y=0\n"
      "}\n"
    ];
in
{
  home.packages =
    (with pkgs; [
      # For the niri session. niri uses xwayland-satellite for X11 apps if it is on PATH
      fuzzel
      waybar
      swaynotificationcenter
      xwayland-satellite
      swaybg
      # Screen lock (swaylock is used from niri's Super+Alt+L and swayidle), media keys
      swaylock
      swayidle
      playerctl
      # Clipboard history (niri's Mod+V)
      cliphist
      wl-clipboard
      # Volume settings (right-click the volume box in waybar), network settings (nm-applet and nm-connection-editor)
      pavucontrol
      networkmanagerapplet
      # PDF and image viewers. File operations are done in yazi
      zathura
      imv
      # Cropping and annotating images (satty --filename <image>)
      satty
    ])
    ++ [
      # Power menu (niri's Ctrl+Alt+Delete and the power box in waybar)
      (pkgs.writeShellApplication {
        name = "power-menu";
        runtimeInputs = [ pkgs.fuzzel ];
        text = builtins.readFile (dotFile "fuzzel/power-menu.sh");
      })
      # Web browser
      inputs.zen-browser.packages.${pkgs.stdenv.hostPlatform.system}.default
      # Video player. The package ships only the base, good and bad GStreamer plugins, which cannot decode
      # H.264 or AAC, so add libav and ugly to its plugin path. Wrapping it avoids rebuilding glide
      (pkgs.symlinkJoin {
        name = "glide-media-player-with-codecs";
        paths = [ pkgs.glide-media-player ];
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postBuild = ''
          wrapProgram $out/bin/glide \
            --prefix GST_PLUGIN_SYSTEM_PATH_1_0 : ${
              lib.makeSearchPath "lib/gstreamer-1.0" (
                with pkgs.gst_all_1;
                [
                  gst-libav
                  gst-plugins-ugly
                ]
              )
            }
        '';
      })
    ];

  xdg.configFile."niri/config.kdl".source = liveDot "niri/config.kdl";
  xdg.configFile."waybar/config.jsonc".source = liveDot "waybar/config.jsonc";
  xdg.configFile."waybar/modules.jsonc".source = liveDot "waybar/modules.jsonc";
  xdg.configFile."waybar/style.css".source = liveDot "waybar/style.css";
  # @import in style.css resolves relative to ~/.config/waybar, so put it in the same directory
  xdg.configFile."waybar/nordfox.css".source = liveDot "theme/nordfox.css";
  xdg.configFile."fuzzel/fuzzel.ini".source = liveDot "fuzzel/fuzzel.ini";
  xdg.configFile."swaync/config.json".source = liveDot "swaync/config.json";
  xdg.configFile."swaync/style.css".source = liveDot "swaync/style.css";
  xdg.configFile."swaync/nordfox.css".source = liveDot "theme/nordfox.css";

  # ---- monitors ----
  # The dotfiles refer to the left and right monitors without naming them; these files give the names (modules/home/desktop-outputs.nix).
  # niri/config.kdl includes outputs.kdl
  xdg.configFile."niri/outputs.kdl".text = lib.concatMapStrings niriOutput [
    outputs.left
    outputs.right
  ];
  # Each bar in waybar/config.jsonc includes the file for its monitor, which sets "output"
  xdg.configFile."waybar/output-left.jsonc".text = builtins.toJSON { output = outputs.left.name; };
  xdg.configFile."waybar/output-right.jsonc".text = builtins.toJSON { output = outputs.right.name; };
  # swaylock has no include, so append each monitor's wallpaper to its config. The config is copied from the pinned dotfiles,
  # so edits to it need a home-manager switch
  xdg.configFile."swaylock/config".text =
    builtins.readFile (dotFile "swaylock/config")
    + lib.concatMapStrings (o: "image=${o.name}:~/.local/share/wallpaper/${o.name}\n") [
      outputs.left
      outputs.right
    ];

  # Long-running desktop programs are user services bound to niri.service (see niriService) rather than
  # niri's spawn-at-startup. waybar started that way sometimes crashed right after login and never came back
  systemd.user.services = {
    waybar = niriService {
      description = "waybar for niri";
      exec = "${pkgs.waybar}/bin/waybar";
    };

    # Wall clock at the top right of the left monitor (toyomu, inputs.toyomu). It shows the playing audio's spectrum around a circle,
    # so it is drawn by its own program instead of waybar.
    # The vertical bar reserves no space, so leave a right margin of its width (52px) to sit just left of the bar
    toyomu = niriService {
      description = "toyomu wall clock with an audio spectrum ring";
      exec = lib.concatStringsSep " " [
        "${lib.getExe inputs.toyomu.packages.${pkgs.stdenv.hostPlatform.system}.default}"
        "--output ${outputs.left.name} --margin-right 52"
        "--theme ${dotFile "theme/nordfox.css"}"
        "--wires ${dotFile "waybar/circuit/wires.json"}"
      ];
      after = [ "pipewire.service" ];
    };

    # Leave notifications to swaync
    swaync = niriService {
      description = "swaync notification center for niri";
      exec = "${pkgs.swaynotificationcenter}/bin/swaync";
    };

    # Turn off the monitors after 36 minutes of inactivity and lock at 49 minutes. Also lock on loginctl lock-session.
    # Suspend does not lock, so resuming needs no password; only the login at boot asks for it.
    # While waybar's idle_inhibitor is on, niri does not report idleness, so neither happens.
    # Start swaylock only if it is not already running, so it is not started again while locked
    swayidle =
      let
        lock = "${pkgs.procps}/bin/pgrep -x swaylock || ${pkgs.swaylock}/bin/swaylock -f";
      in
      niriService {
        description = "swayidle for niri";
        exec = lib.escapeShellArgs [
          "${pkgs.swayidle}/bin/swayidle"
          "-w"
          "timeout"
          "2160"
          "${pkgs.niri}/bin/niri msg action power-off-monitors"
          "timeout"
          "2940"
          lock
          "lock"
          lock
        ];
      };

    # Authentication dialog for operations that need admin privileges
    polkit-gnome-agent = niriService {
      description = "GNOME polkit authentication agent for niri";
      exec = "${pkgs.polkit_gnome}/libexec/polkit-gnome-authentication-agent-1";
    };

    # Record copied content in the cliphist history. Pick it again from fuzzel with niri's Mod+V
    cliphist = niriService {
      description = "cliphist clipboard history for niri";
      exec = "${pkgs.wl-clipboard}/bin/wl-paste --watch ${pkgs.cliphist}/bin/cliphist store";
    };

    # Show the network and Bluetooth applets in the waybar tray.
    # waybar provides the tray (StatusNotifierWatcher), so start after waybar
    nm-applet = niriService {
      description = "NetworkManager applet for niri";
      exec = "${pkgs.networkmanagerapplet}/bin/nm-applet --indicator";
      after = [ "waybar.service" ];
      wants = [ "waybar.service" ];
    };
    blueman-applet = niriService {
      description = "blueman applet for niri";
      exec = "${pkgs.blueman}/bin/blueman-applet";
      after = [ "waybar.service" ];
      wants = [ "waybar.service" ];
    };

    # Each monitor shows ~/.local/share/wallpaper/<output name> as its wallpaper.
    # Images are not kept in the repository, so put the image you want at this path or symlink it,
    # then apply with systemctl --user restart swaybg
    swaybg = niriService {
      description = "swaybg wallpaper for niri";
      exec = lib.concatStringsSep " " (
        [ "${pkgs.swaybg}/bin/swaybg" ]
        ++ map (o: "-o ${o.name} -i ${wallpaper o} -m fill") [
          outputs.left
          outputs.right
        ]
      );
    };
  };
  # niri.service also pulls in xdg-desktop-autostart.target, which starts the applets' own autostart entries.
  # Whichever copy came up first won, and nm-applet from the entry runs without --indicator.
  # Hide the entries so only the services above start them
  xdg.configFile."autostart/nm-applet.desktop".text = ''
    [Desktop Entry]
    Hidden=true
  '';
  xdg.configFile."autostart/blueman.desktop".text = ''
    [Desktop Entry]
    Hidden=true
  '';

  # ---- input method ----
  # karukan's system dictionary. It is not bundled with the IME, so put the prebuilt release dictionary at the default path
  home.file.".local/share/karukan-im/dict.bin".source = "${
    pkgs.fetchzip {
      url = "https://github.com/togatoga/karukan/releases/download/v0.1.0/dict.tgz";
      hash = "sha256-gWUZH3FQfuksslb/AqUvBU0OVFe9DMg0+8SpGHlASqA=";
      stripRoot = false;
    }
  }/dict.bin";
  # karukan only reads its config file and never writes it, so a link is fine
  xdg.configFile."karukan-im/config.toml".source = liveDot "karukan/config.toml";
}
