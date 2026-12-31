# Command-line tools, development toolchains, version control, vim, yazi and Zed
{
  pkgs,
  pkgs-unstable,
  liveDot,
  ...
}:
{
  home.packages =
    (with pkgs; [
      # CLI tools
      ripgrep
      fd
      fzf
      eza
      bat
      unar
      zip
      delta
      jp
      jq
      # clipboard=unnamed,unnamedplus in vimrc needs a +clipboard build (the system vim is -clipboard)
      vim-full
      # yazi openers (Show media info / Show EXIF)
      mediainfo
      exiftool
      # develop
      gcc
      pkg-config
      gnumake
      cargo-binstall
      nodejs
      bun
      # Not for my own use: other people's repositories call python3 in scripts and build steps
      python3
    ])
    # Rust comes from nixpkgs rather than rustup: Claude's sandbox cannot write ~/.rustup, so every toolchain install
    # or update through rustup needed a manual step. Taken from unstable to track the latest stable compiler, and all
    # from the same set so the versions match. rust-toolchain.toml is ignored; a project that needs another version gets a devShell
    ++ (with pkgs-unstable; [
      rustc
      cargo
      clippy
      rustfmt
      rust-analyzer
    ])
    ++ [
      pkgs-unstable.zed-editor
      # zed-editor from nixpkgs installs as zeditor, so make it launchable as zed too
      (pkgs.writeShellScriptBin "zed" ''exec ${pkgs-unstable.zed-editor}/bin/zeditor "$@"'')
    ];

  programs.git = {
    enable = true;
    # user.name and user.email are set by the private input
    settings = {
      init.defaultBranch = "main";
      core.editor = "vim";
      core.pager = "delta";
      interactive.diffFilter = "delta --color-only";
    };
  };

  programs.jujutsu = {
    enable = true;
    settings = {
      ui.default-command = "log";
      ui.editor = "vim";
      # jj commit leaves an empty working-copy commit on top, so advance bookmarks to the one below it
      revsets.bookmark-advance-to = "@-";
    };
  };

  # ~/.config/git/config is read-only, so gh auth login cannot write a credential helper.
  # programs.gh registers gh auth git-credential on the programs.git side.
  programs.gh = {
    enable = true;
    settings.git_protocol = "https";
  };

  home.file.".vimrc".source = liveDot "vim/vimrc";

  # yz for bash / nushell is defined in each shell's config, so do not use Home Manager's wrapper
  programs.yazi = {
    enable = true;
    enableBashIntegration = false;
    enableNushellIntegration = false;
    plugins.git = {
      package = pkgs.yaziPlugins.git;
      setup = true;
    };
    plugins.jump-to-char = pkgs.yaziPlugins.jump-to-char;
    # session shares yank and cut state with other instances via DDS
    # linemode = "size_and_mtime" in yazi.toml is not built in, so define it here
    initLua = ''
      require("session"):setup({ sync_yanked = true })

      function Linemode:size_and_mtime()
        local time = math.floor(self._file.cha.mtime or 0)
        if time == 0 then
          time = ""
        elseif os.date("%Y", time) == os.date("%Y") then
          time = os.date("%m-%d %H:%M", time)
        else
          time = os.date("%Y-%m-%d", time)
        end

        local size = self._file:size()
        return string.format("%s %s", size and ya.readable_size(size) or "-", time)
      end
    '';
  };
  xdg.configFile."yazi/yazi.toml".source = liveDot "yazi/yazi.toml";
  xdg.configFile."yazi/keymap.toml".source = liveDot "yazi/keymap.toml";
}
