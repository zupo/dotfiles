{
  config,
  pkgs,
  lib,
  pkgsUnstable,
  commonModules,
  passlet,
  ...
}:
let
  chromeHost = pkgs.writeShellScript "pi-chrome" ''
    exec ${pkgs.python3}/bin/python3 -I ${./pi-chrome/host.py}
  '';
in
{
  home.homeDirectory = lib.mkForce "/Users/zupo";
  home.stateVersion = "23.11";
  programs.home-manager.enable = true;

  # Tools that install themselves (uv-managed pythons, …)
  home.sessionPath = [ "$HOME/.local/bin" ];
  home.file.".local/bin/tailscale" = {
    executable = true;
    text = ''
      #!/bin/sh
      exec /Applications/Tailscale.app/Contents/MacOS/Tailscale "$@"
    '';
  };

  imports = [
    passlet.homeManagerModules.default
    commonModules.ai
    commonModules.direnv
    commonModules.files
    commonModules.gitconfig
    commonModules.tools
    commonModules.vim
    commonModules.zsh
  ];

  programs.pi-coding-agent.settings.extensions = lib.mkBefore [ "${./pi-chrome/pi-chrome.ts}" ];
  home.file.".pi/chrome-extension".source = ./pi-chrome/extension;
  home.file.".pi/agent/APPEND_SYSTEM.md".source = ../common/pi-append-system.md;
  home.file."Library/Application Support/Google/Chrome/NativeMessagingHosts/dev.pi.local_chrome.json".text =
    builtins.toJSON {
      name = "dev.pi.local_chrome";
      description = "Pi Local";
      path = toString chromeHost;
      type = "stdio";
      allowed_origins = [ "chrome-extension://phefgelhdhnoicafpofpkeiffnbmjiho/" ];
    };

  home.file.".agents/skills/passlet".source = "${passlet}/plugins/passlet-dev/skills/passlet";

  programs.passlet = {
    enable = true;
    plugins.claude-code.enable = false;
    plugins.codex.enable = true;
    service.sshAgentSocket = "/Users/zupo/Library/Containers/com.maxgoedjen.Secretive.SecretAgent/Data/socket.ssh";
    service.tailscale = true;
  };

  programs.claude-code = {
    marketplaces.passlet = passlet.outPath;
    plugins.passlet-dev = "${passlet}/plugins/passlet-dev";
  };

  launchd.agents = {
    rex-session-names = {
      enable = true;
      config = {
        KeepAlive = true;
        ProgramArguments = [
          "${config.home.homeDirectory}/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
          "do"
          "${../common/rex-session-names.lua}"
          "pinSessions=true"
          "--all"
        ];
        RunAtLoad = true;
        StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/rex-session-names.log";
        ThrottleInterval = 10;
      };
    };
  };

  home.file."work/swiftbar/claude.5m.sh" = {
    executable = true;
    text = ''
      #!/bin/sh
      export NIX_SSL_CERT_FILE="${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
      exec ${pkgs.python3}/bin/python3 ${../common/swiftbar-usage.py} Claude
    '';
  };

  home.file."work/swiftbar/codex.5m.sh" = {
    executable = true;
    text = ''
      #!/bin/sh
      export NIX_SSL_CERT_FILE="${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
      exec ${pkgs.python3}/bin/python3 ${../common/swiftbar-usage.py} Codex
    '';
  };

  # The Cachix token must stay out of the world-readable Nix store, so the
  # netrc that `nix.settings.netrc-file` points at is written on activation.
  home.activation.cachixNetrc = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    (
      umask 077
      . ${config.home.homeDirectory}/work/dotfiles/.secrets.env
      mkdir -p ${config.home.homeDirectory}/.config/nix
      echo "machine niteo.cachix.org password $CACHIX_AUTH_TOKEN" \
        > ${config.home.homeDirectory}/.config/nix/netrc
    )
  '';

  # LanzaNAS drops the connection under heavy write load, so Time Machine
  # skips caches that rebuild themselves.
  #
  # The Dropbox folder is locked and excluding it by path needs Full Disk
  # Access, so add it by hand: System Settings → General → Time Machine →
  # Options → + → select Niteo Dropbox in your home folder → Save.
  home.activation.timeMachineExclusions = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    # tmutil takes seconds per folder, so only mark the ones not yet excluded.
    excluded=com.apple.metadata:com_apple_backup_excludeItem
    for path in \
      "${config.home.homeDirectory}/.bun/install/cache" \
      "${config.home.homeDirectory}/.cache" \
      "${config.home.homeDirectory}/Library/Application Support/Claude/Cache.noindex" \
      "${config.home.homeDirectory}/Library/Application Support/Slack/Cache" \
      "${config.home.homeDirectory}/Library/Application Support/Slack/Service Worker" \
      "${config.home.homeDirectory}/go/pkg/mod"
    do
      if [ -e "$path" ] && ! /usr/bin/xattr -p $excluded "$path" > /dev/null 2>&1; then
        /usr/bin/tmutil addexclusion "$path"
      fi
    done
    /usr/bin/find ${config.home.homeDirectory}/work -maxdepth 4 -name .venv -type d -prune \
      ! -xattrname $excluded -exec /usr/bin/tmutil addexclusion {} +
  '';

  # Additional Darwin-specific zsh configuration
  programs.zsh = {
    sessionVariables = {
      # Use VSCode as the default editor, but wrapped so it returns focus
      # to Rex after editing.
      EDITOR = "~/.editor";

      # Needed for synologycloudsyncdecryptiontool
      PATH = "$PATH:$HOME/bin";

      # OpenAI API key is loaded from .secrets.env
    };

    # Additional Mac-specific aliases
    shellAliases = {
      subl = "code";
      nixgc = "nix-collect-garbage --delete-older-than 30d";
      nixcfg = "code ~/work/dotfiles/flake.nix";
      yt-dlp-lowres = "yt-dlp -S res:720";
      yt-dlp-audio = "yt-dlp --extract-audio --audio-format mp3";
    };

    initContent = ''
      # Source secrets if available
      [[ -f ~/work/dotfiles/.secrets.env ]] && source ~/work/dotfiles/.secrets.env

      function nixre {
        /Applications/Privileges.app/Contents/MacOS/PrivilegesCLI --add &&
          sudo darwin-rebuild switch --flake ~/work/dotfiles#zbook "$@" &&
          cachix push niteo "$(readlink /run/current-system)"
      }

      function edithosts {
         sudo vim /etc/hosts && echo "* Successfully edited /etc/hosts"
         sudo dscacheutil -flushcache && echo "* Flushed local DNS cache"
      }
    '';
  };

  # Additional Mac-specific git configuration
  programs.git.settings = {
    credential = {
      helper = "osxkeychain";
    };
  };

  # Additional software I use on my Mac
  home.packages = with pkgs; [
    # 1Password CLI; pairs with the desktop app (Settings -> Developer ->
    # "Integrate with 1Password CLI") so `op read` unlocks via Touch ID.
    pkgsUnstable._1password-cli
    harper
    keybase
    yt-dlp
  ];

  # Use VSCode as the default editor on the Mac
  home.file.".editor" = {
    executable = true;
    text = ''
      #!/bin/bash
      # https://github.com/microsoft/vscode/issues/68579#issuecomment-463039009
      code --wait "$@"
      # Rex, by bundle id so the app name ("Rex Beta" today) does not matter.
      open -b com.superlogical.rex
    '';
  };

  # SSH client config on the Mac
  programs.ssh = {
    enable = true;
    enableDefaultConfig = false;

    settings = {
      "*" = {
        AddKeysToAgent = "yes";
        ControlPath = "~/.ssh/master-%C";
        IdentityAgent = "/Users/zupo/Library/Containers/com.maxgoedjen.Secretive.SecretAgent/Data/socket.ssh";
        IgnoreUnknown = "UseKeychain";
        UseKeychain = "yes";
      };
      # MikroTik RouterOS/SwOS devices (see ~/work/house/network) will never
      # speak a post-quantum key exchange, so silence OpenSSH 10's noisy
      # "store now, decrypt later" warning for them. Real servers still warn.
      "router wifi_*" = {
        PubkeyAcceptedAlgorithms = "+ssh-rsa";
        WarnWeakCrypto = "no";
      };
      "localhost" = {
        StrictHostKeyChecking = "no";
        UserKnownHostsFile = "/dev/null";
      };
      "sandbox-zupo" = {
        ControlMaster = "auto";
        ControlPersist = "10m";
        ExitOnForwardFailure = true;
        HostName = "sandbox-zupo.containers";
        ProxyJump = "cruncher";
        RemoteForward = "/home/zupo/.local/share/passlet/passlet.sock /Users/zupo/.local/share/passlet/passlet.sock";
      };
      "lara" = {
        HostName = "lara";
        ForwardAgent = true;
      };
      "tailes" = {
        HostName = "tailes";
        IdentityAgent = "SSH_AUTH_SOCK";
        IdentityFile = "~/.ssh/id_rsa";
        IdentitiesOnly = true;
      };
      "tailsi" = {
        HostName = "tailsi";
        IdentityAgent = "SSH_AUTH_SOCK";
        IdentityFile = "~/.ssh/id_rsa";
        IdentitiesOnly = true;
      };
    };
  };
}
