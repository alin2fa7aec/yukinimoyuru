# A Claude Code session kept running in one directory and driven from a chat app through channels.
# It runs inside tmux because the session is interactive: `claude-channel-attach` opens it to pair users,
# accept the trust dialog on the first start, or watch; detach with C-b d.
# Permission prompts are relayed to the chat's allowed users, so nobody needs to be at the terminal.
# The bot token and the access list live in ~/.claude/channels/, written by the plugin's own commands, so they stay out of the store;
# until that directory exists the unit is skipped.
# The rules the session follows are linked into the directory from the dotfiles checkout (claude/channel/),
# so files dropped into the directory cannot replace them and edits take effect on the next start
{
  config,
  lib,
  pkgs,
  pkgs-unstable,
  liveDot,
  ...
}:
let
  cfg = config.yuki.claudeChannel;
  home = config.home.homeDirectory;
  # A socket of its own, so the session neither shows up in nor dies with an everyday tmux server
  tmux = "${pkgs.tmux}/bin/tmux -L claude-channel";
  # A script rather than a command line, so the path and the arguments need no quoting inside ExecStart
  launch = pkgs.writeShellScript "claude-channel" ''
    cd ${lib.escapeShellArg cfg.directory}
    exec ${
      lib.escapeShellArgs (
        [ (lib.getExe pkgs-unstable.claude-code) ]
        ++ lib.concatMap (c: [
          "--channels"
          c
        ]) cfg.channels
      )
    }
  '';
in
{
  options.yuki.claudeChannel = with lib; {
    directory = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "/home/user/shared";
      description = "Absolute path under the home directory that the session works in. null disables the session.";
    };
    channels = mkOption {
      type = types.listOf types.str;
      default = [ "plugin:discord@claude-plugins-official" ];
      description = "Channels passed to `claude --channels`.";
    };
  };

  config = lib.mkIf (cfg.directory != null) {
    assertions = [
      {
        assertion = lib.hasPrefix "${home}/" cfg.directory;
        message = "yuki.claudeChannel.directory must be under ${home}, as its rules are placed with home.file.";
      }
    ];

    home.file =
      let
        rel = lib.removePrefix "${home}/" cfg.directory;
      in
      {
        "${rel}/CLAUDE.md".source = liveDot "claude/channel/CLAUDE.md";
        "${rel}/.claude/settings.json".source = liveDot "claude/channel/settings.json";
      };

    home.packages = [
      (pkgs.writeShellScriptBin "claude-channel-attach" "exec ${tmux} attach -t claude")
    ];

    systemd.user.services.claude-channel = {
      Unit = {
        Description = "Claude Code in ${cfg.directory}, driven through channels";
        ConditionPathExists = "%h/.claude/channels";
      };
      Service = {
        # tmux forks its server and returns, and the server exits once the session ends,
        # so Restart brings the session back whenever claude exits, however it exits
        Type = "forking";
        ExecStart = "${tmux} new-session -d -s claude ${launch}";
        ExecStop = "${tmux} kill-server";
        Restart = "always";
        RestartSec = 30;
        # What claude calls: bun for the channel plugins, nu for the hooks, bwrap and socat for the Bash sandbox
        Environment = "PATH=${config.home.profileDirectory}/bin:/run/current-system/sw/bin:/run/wrappers/bin";
      };
      Install.WantedBy = [ "default.target" ];
    };
  };
}
