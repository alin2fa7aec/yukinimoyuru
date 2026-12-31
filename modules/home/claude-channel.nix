# Claude Code sessions kept running, each in one directory and driven from a chat app through channels.
# They run inside tmux because the sessions are interactive: `claude-channel-attach <name>` opens one to pair users,
# accept the trust dialog on the first start, or watch; detach with C-b d.
# Permission prompts are relayed to the chat's allowed users, so nobody needs to be at the terminal.
# The bot tokens and the access lists live under ~/.claude/channels/, so they stay out of the store;
# until that directory exists the units are skipped.
# With `linkRules`, the rules the session follows are linked into the directory from the dotfiles checkout (claude/channel/),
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
  cfg = config.yuki.claudeChannels;
  home = config.home.homeDirectory;
  linked = lib.filterAttrs (_: s: s.linkRules) cfg;
  # A socket of its own per session, so it neither shows up in nor dies with an everyday tmux server or another session
  tmux = name: "${lib.getExe pkgs.tmux} -L claude-channel-${name}";
  # A script rather than a command line, so the path and the arguments need no quoting inside ExecStart.
  # A channel plugin that cannot reach its service at startup exits and is not retried while claude keeps running,
  # so systemd would not notice. User units cannot order themselves after network-online.target, hence the wait
  launch =
    name: s:
    pkgs.writeShellScript "claude-channel-${name}" ''
      cd ${lib.escapeShellArg s.directory} || exit
      ${lib.concatStrings (
        lib.mapAttrsToList (k: v: ''
          export ${k}=${lib.escapeShellArg v}
        '') s.environment
      )}
      until ${lib.getExe pkgs.curl} -fsS -o /dev/null --max-time 10 ${lib.escapeShellArg s.waitForUrl}; do
        sleep 5
      done
      exec ${
        lib.escapeShellArgs (
          [ (lib.getExe pkgs-unstable.claude-code) ]
          ++ lib.concatMap (c: [
            "--channels"
            c
          ]) s.channels
        )
      }
    '';
in
{
  options.yuki.claudeChannels =
    with lib;
    mkOption {
      default = { };
      description = "Sessions to keep running, by name.";
      type = types.attrsOf (
        types.submodule {
          options = {
            directory = mkOption {
              type = types.str;
              example = "/home/user/shared";
              description = "Absolute path that the session works in.";
            };
            channels = mkOption {
              type = types.listOf types.str;
              default = [ "plugin:discord@claude-plugins-official" ];
              description = "Channels passed to `claude --channels`.";
            };
            environment = mkOption {
              type = types.attrsOf types.str;
              default = { };
              example = {
                DISCORD_STATE_DIR = "/home/user/.claude/channels/discord-other";
              };
              description = "Environment variables for the session. Two sessions on the same service need separate bots, so separate state directories.";
            };
            waitForUrl = mkOption {
              type = types.str;
              default = "https://discord.com/api/v10/gateway";
              description = "The session starts once this URL answers.";
            };
            linkRules = mkOption {
              type = types.bool;
              default = false;
              description = "Whether to link CLAUDE.md and .claude/settings.json from the dotfiles checkout into the directory, which must then be under the home directory.";
            };
          };
        }
      );
    };

  config = lib.mkIf (cfg != { }) {
    assertions = lib.mapAttrsToList (name: s: {
      assertion = lib.hasPrefix "${home}/" s.directory;
      message = "yuki.claudeChannels.${name}.directory must be under ${home}, as its rules are placed with home.file.";
    }) linked;

    home.file = lib.concatMapAttrs (
      _: s:
      let
        rel = lib.removePrefix "${home}/" s.directory;
      in
      {
        "${rel}/CLAUDE.md".source = liveDot "claude/channel/CLAUDE.md";
        "${rel}/.claude/settings.json".source = liveDot "claude/channel/settings.json";
      }
    ) linked;

    home.packages = [
      (pkgs.writeShellScriptBin "claude-channel-attach" ''
        case "''${1-}" in
        ${lib.concatStrings (
          lib.mapAttrsToList (name: _: ''
            ${lib.escapeShellArg name}) exec ${tmux name} attach -t claude ;;
          '') cfg
        )}
        esac
        echo "usage: claude-channel-attach <${lib.concatStringsSep "|" (lib.attrNames cfg)}>" >&2
        exit 2
      '')
    ];

    systemd.user.services = lib.mapAttrs' (
      name: s:
      lib.nameValuePair "claude-channel-${name}" {
        Unit = {
          Description = "Claude Code in ${s.directory}, driven through channels";
          ConditionPathExists = "%h/.claude/channels";
        };
        Service = {
          # tmux forks its server and returns, and the server exits once the session ends,
          # so Restart brings the session back whenever claude exits, however it exits
          Type = "forking";
          ExecStart = "${tmux name} new-session -d -s claude ${launch name s}";
          ExecStop = "${tmux name} kill-server";
          Restart = "always";
          RestartSec = 30;
          # What claude calls: bun for the channel plugins, nu for the hooks, bwrap and socat for the Bash sandbox
          Environment = "PATH=${config.home.profileDirectory}/bin:/run/current-system/sw/bin:/run/wrappers/bin";
        };
        Install.WantedBy = [ "default.target" ];
      }
    ) cfg;
  };
}
