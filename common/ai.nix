{
  config,
  hakuto,
  lib,
  llm-agents,
  niteo-agents,
  pkgs,
  ...
}:
let
  agents = llm-agents.packages.${pkgs.stdenv.hostPlatform.system};

  # Pi invokes its shell tool as `<shellPath> -c <command>`, non-interactively,
  # so ~/.zshrc (nixre, aliases, PATH) never loads. Route through an
  # interactive zsh instead: `!` commands and the bash tool then behave like
  # a terminal.
  piZsh = pkgs.writeShellScript "pi-zsh" ''
    if [ "$1" = "-c" ]; then shift; fi
    exec ${pkgs.zsh}/bin/zsh -i -c "$1"
  '';

  personalContext = builtins.readFile ./personal-context.md;

  sharedContext =
    personalContext + niteo-agents.lib.rules.conventions + niteo-agents.lib.rules.tooling;

  plugins = {
    hakuto = hakuto.outPath;
  };

  # Personal MCPs can be added here
  personalMcpServers = {
    clinical-trials = {
      type = "http";
      url = "https://mcp.deepsense.ai/clinical_trials/mcp";
    };

    # Rex docs, changelog and Beta Discord history. Behind Discord OAuth (log in
    # with `/mcp`; needs Rex Beta Discord membership). Named `superlogical` as
    # the docs ask, to avoid clashing with Rex skills and the `rex` CLI.
    # https://www.superlogical.com/rex/docs/beta/community-mcp
    superlogical = {
      type = "http";
      url = "https://www.superlogical.com/rex/community-mcp";
    };

    # Slack's official server. It has no dynamic client registration, so the
    # OAuth client is the one Slack publishes for Claude Code in
    # github.com/slackapi/slack-mcp-plugin (.mcp.json). Log in with `/mcp`;
    # a workspace admin must allow the Claude app first.
    slack = {
      type = "http";
      url = "https://mcp.slack.com/mcp";
      oauth = {
        clientId = "1601185624273.8899143856786";
        callbackPort = 3118;
      };
    };

  }
  // lib.optionalAttrs (lib.versionAtLeast pkgs.python3Packages.mcp.version "2") {
    # ImageSorcery uses FastMCP 2, which requires the MCP 1.x SDK.
    imagesorcery-mcp.command = lib.getExe (
      (niteo-agents.lib.mcpPackages pkgs).imagesorcery-mcp.override {
        fastmcp = (niteo-agents.lib.mcpPackages pkgs).fastmcp.override {
          mcp = pkgs.python3Packages.mcp_1;
        };
      }
    );
  };

  mcpServers = niteo-agents.lib.mcpServers pkgs // personalMcpServers;

  # Codex reads MCP servers with different keys and no `${VAR}` expansion;
  # teamniteo/agents translates its own servers and exports the translation.
  codexMcpServers =
    niteo-agents.lib.codexMcpServers pkgs {
      secretsFile = "${config.home.homeDirectory}/work/dotfiles/.secrets.env";
    }
    # Slack's OAuth client is registered for Claude Code's callback, and
    # Slack ships no codex client (its codex plugin declares no MCP servers).
    // niteo-agents.lib.toCodexMcp pkgs (builtins.removeAttrs personalMcpServers [ "slack" ]);
in
{
  imports = [
    ./niteo-skills.nix
    niteo-agents.homeManagerModules.nix-institute
  ];

  # Pin reasoning effort to high. The `effortLevel` setting is ignored on Opus
  # 4.7/4.8 — they ship a "launch-effort pin" that starts at `high` and only
  # clears when you touch `/effort` interactively. This env var is read first
  # and beats the pin (claude reads process.env.CLAUDE_CODE_EFFORT_LEVEL).
  home.sessionVariables.CLAUDE_CODE_EFFORT_LEVEL = "high";

  home.file =
    lib.mapAttrs' (
      name: source:
      let
        manifest = builtins.fromJSON (
          builtins.readFile (
            if builtins.pathExists "${source}/plugin.json" then
              "${source}/plugin.json"
            else
              "${source}/.codex-plugin/plugin.json"
          )
        );
      in
      lib.nameValuePair ".codex/plugins/cache/${name}/${name}/${manifest.version}" {
        inherit source;
      }
    ) plugins
    // {
      ".codex/config.toml".enable = false;

      # Pi permission rules. Project-level configs load only in trusted repos.
      # Bash asks go to the local System One judge. Path and external-directory
      # asks still reach a human, because the quick judge never allows them.
      ".pi/agent/extensions/pi-permission-system/config.json".text = builtins.toJSON {
        authorizerChain = [ "permission-judge" ];
        permission = {
          "*" = "allow";
          path = {
            "*" = "allow";
            "*.env" = "deny";
            "*.env.*" = "deny";
            "*.env.example" = "allow";
            "~/.ssh" = "deny";
            "~/.ssh/*" = "deny";
            "~/.gnupg/*" = "deny";
            "~/.aws/*" = "deny";
            "~/.pi/agent/auth.json" = "deny";
            "~/.pi/agent/models.json" = "deny";
            "~/.pi/agent/trust.json" = "deny";
            "~/.pi/agent/sessions/*" = "deny";
            "~/.pi/agent/extensions/pi-permission-system/logs/*" = "deny";
          };
          external_directory = "ask";
          bash = {
            "*" = "ask";
          };
        };
      };

      # The quick judge reads this config on every ask. /permission-model cannot
      # edit a store symlink, so change it here and rebuild.
      ".pi/agent/extensions/pi-permission-classifier/config.json".text = builtins.toJSON {
        mode = "quick";
        quickJudge = {
          provider = "strands";
          model = "strands-decider-26B-A4B-gemma4-v2-2611";
          verdicts = "allow-deny-defer";
          onError = "defer";
          guidance = true;
          timeoutMs = 5000;
        };
      };
    };

  programs.claude-code = {
    enable = true;
    package = agents.claude-code;
    inherit plugins;

    # Get team MCPs from teamniteo/agents, plus personal ones
    inherit mcpServers;

    settings = {
      attribution = {
        commit = "";
        pr = "";
      };

      # Prevent auto-starting Remote Control
      remoteControlAtStartup = false;

      model = "claude-opus-5-6";

      # passlet exec drops the Git config the sandbox injects for its proxy, but
      # keeps this variable, which Git reads for the same setting.
      env.GIT_HTTP_PROXY_AUTHMETHOD = "basic";

      permissions = {
        allow = [
          # An allow rule skips the auto-mode classifier, which refuses every
          # force push; GitHub's branch protection keeps main safe.
          "Bash(git push:*)"

          "WebFetch(domain:*)"
        ];
        defaultMode = "auto";
      };
      sandbox.enabled = false;

      # Fullscreen renderer: alternate-screen drawing with in-app scrolling,
      # mouse support, copy on select and the /diff side panel.
      tui = "fullscreen";

      # NOTE: settings.json is a read-only /nix/store symlink, so runtime
      # commands that persist settings (/tui, /model, /effort, theme) fail with
      # EACCES. Change them here, not in the TUI.

      hooks = {
        # Rex's agent hook: tells Claude it runs inside Rex and in which
        # session/terminal. `rex skill setup` cannot write it here itself as
        # settings.json is a read-only store symlink, so it is declared by hand,
        # mirroring what Rex wrote to ~/.codex/hooks.json. `rex` is on PATH only
        # inside Rex terminals (REX_BIN_DIR, see darwin/zbook.nix); elsewhere
        # the `|| true` keeps the hook silent.
        # https://www.superlogical.com/rex/docs/automate/agent-skill
        SessionStart = [
          {
            hooks = [
              {
                type = "command";
                command = "/bin/sh -c 'rex __internal session-start --agent claude 2>/dev/null || true'";
                timeout = 5;
              }
            ];
          }
        ];
      };

      extraKnownMarketplaces.anthropic-agent-skills.source = {
        source = "github";
        repo = "anthropics/skills";
      };

      enabledPlugins = {
        "cc-plugin-you-should-know@builtin" = true;
        "example-skills@anthropic-agent-skills" = true;
      };
    };

    context = sharedContext;
  };

  programs.codex = {
    enable = true;
    package = agents.codex;

    settings = {
      marketplaces = lib.mapAttrs (_: source: {
        source_type = "local";
        inherit source;
      }) plugins;
      plugins = lib.mapAttrs' (name: _: lib.nameValuePair "${name}@${name}" { enabled = true; }) plugins;

      model = "gpt-6.3-astra";
      model_reasoning_effort = "medium";

      sandbox_workspace_write.network_access = true;
      sandbox_mode = "workspace-write";
      approval_policy = "on-request";
      approvals_reviewer = "auto_review";

      mcp_servers = codexMcpServers;

      # config.toml is a read-only /nix/store symlink, so codex cannot persist
      # directory trust itself - it fails with "failed to persist config at
      # /nix/store/...". Declare the trusted roots here instead; a new checkout
      # needs a line here plus a `nixre` before codex will work in it.
      projects =
        lib.genAttrs
          (map (name: "${config.home.homeDirectory}/work/${name}") [
            "agents"
            "canario"
            "dotfiles"
            "ebn"
            "ebn-nixos"
            "electronics"
            "gha-actions"
            "grafana"
            "handbook"
            "house"
            "mayet_ops"
            "oceansprint.org"
            "ops"
            "pareto-cloud"
            "pareto-linux"
            "pareto-mac"
            "passlet"
            "pyramid_jwt2"
            "pyramid_niteo"
            "pyramid_openapi3"
            "salarycalc"
            "scrooge"
            "servers"
            "site-hakuto"
            "site-mayetrx"
            "site-niteo"
            "site-paretosecurity"
            "site-passlet"
            "site-trialtrack"
            "socials"
            "trak"
            "vend"
            "wordformai"
          ])
          (_: {
            trust_level = "trusted";
          });
    };

    context = sharedContext;

  };

  programs.pi-coding-agent = {
    enable = true;

    # npm packages declared in settings.packages need npm on the wrapped
    # binary's PATH so Pi can fetch them at start.
    extraPackages = [ pkgs.nodejs ];

    # Pi offers every provider it finds a key for. Hide ours, so it can only
    # ever run our self-hosted models.
    package = pkgs.writeShellScriptBin "pi" ''
      unset OPENAI_API_KEY
      exec ${lib.getExe agents.pi} "$@"
    '';

    models.providers = {
      # Not named deepseek, which is Pi's built-in provider for DeepSeek's cloud.
      dgx-deepseek = {
        baseUrl = "http://dgx1.taile9fc7a.ts.net:11434/v1";
        api = "openai-completions";
        # The cluster ignores the key, but Pi lists no model without one.
        apiKey = "local";
        compat = {
          supportsDeveloperRole = false;
          supportsReasoningEffort = true;
        };
        models = [
          {
            id = "deepseek-v4.1-flash";
            reasoning = true;
            input = [
              "text"
              "image"
            ];
            # Every client shares the cluster's 1.5M-token context pool, and each
            # request reserves its full context up front.
            contextWindow = 262144;
            maxTokens = 32768;
            thinkingLevelMap.xhigh = "xhigh";
          }
        ];
      };

      thinkstation = {
        baseUrl = "http://thinkstationpgx-0f71.taile9fc7a.ts.net:11434/v1";
        api = "openai-completions";
        # Ollama ignores the key, but Pi lists no model without one.
        apiKey = "ollama";
        models = [
          {
            id = "qwen4";
            reasoning = true;
            input = [
              "text"
              "image"
            ];
            contextWindow = 262144;
          }
        ];
      };

      # LM Studio on this Mac, for when the ThinkStation is out of reach.
      local = {
        baseUrl = "http://localhost:1234/v1";
        api = "openai-completions";
        # LM Studio ignores the key, but Pi lists no model without one.
        apiKey = "lmstudio";
        models = [
          {
            id = "google/gemma-4-26b-a4b-qat";
            reasoning = true;
            input = [
              "text"
              "image"
            ];
            # Larger contexts push a 24 GB Mac into swap.
            contextWindow = 32768;
          }
        ];
      };

      # Strands Decider on the ThinkStation, a local System One classifier for
      # permission asks and untrusted tool output, so classification data stays
      # on the tailnet.
      strands = {
        baseUrl = "http://thinkstationpgx-0f71.taile9fc7a.ts.net:11438/v1";
        # Strands Decider ignores the key, but Pi lists no model without one.
        apiKey = "local";
        models = [
          {
            type = "classifier";
            id = "strands-decider-26B-A4B-gemma4-v2-2611";
            api = "typesafe-system-one";
            input = [ "text" ];
            contextWindow = 32768;
          }
        ];
      };
    };

    settings = {
      defaultProvider = "dgx-deepseek";
      defaultModel = "deepseek-v4.1-flash";
      enabledModels = [
        "dgx-deepseek/deepseek-v4.1-flash"
        "local/google/gemma-4-26b-a4b-qat"
        "thinkstation/qwen4"
      ];
      shellPath = "${piZsh}";
      packages = [
        "npm:@evcraddock/pi-apple-mail"
        # The classifier registers before the permission system so its
        # authorizer link is ready at session start.
        "npm:pi-permission-classifier@0.7.2"
        "npm:@gotgenes/pi-permission-system@58.1.1"
      ];

      # Pi has no setting that limits it to one provider, and offers every one
      # it finds credentials for. This quits before a request leaves for any
      # other.
      extensions = [
        "${./pi-self-hosted-only.ts}"
        "${./pi-trust-context.ts}"
        "${./pi-risk-content.ts}"
      ];
    };
  };

  # Codex writes to config.toml at runtime - directory trust, `features enable`,
  # `/model` - which a read-only /nix/store symlink makes impossible. So Nix
  # generates the content and activation installs it as a real file, carrying
  # codex's own `[projects]` trust entries across rebuilds. Trust is an exact
  # path match: no globs, no inheritance from a parent directory, so codex has
  # to be able to record each repo itself.
  home.activation.codexConfig = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    run ${pkgs.python3}/bin/python3 ${./codex-config-merge.py} \
      ${config.home.file.".codex/config.toml".source} \
      ${config.home.homeDirectory}/.codex/config.toml
  '';

  # Pi trusts a repo that has no `.pi` resources without asking, whatever
  # `defaultProjectTrust` says, and only a saved decision overrides that. So
  # distrust everything until `/trust` or `pi --approve` says otherwise. Pi
  # writes its own decisions to trust.json, so it has to stay a real file.
  home.activation.piTrust = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    piTrust=${config.home.homeDirectory}/.pi/agent/trust.json
    if ! ${pkgs.jq}/bin/jq -e '."/" == false' "$piTrust" >/dev/null 2>&1; then
      piDecisions=$(${pkgs.jq}/bin/jq '."/" = false' "$piTrust" 2>/dev/null || echo '{ "/": false }')
      run ${pkgs.coreutils}/bin/tee "$piTrust" <<< "$piDecisions" >/dev/null
    fi
  '';

  home.activation.codexDaemon = lib.hm.dag.entryAfter [ "codexConfig" ] ''
    codexHome="''${CODEX_HOME:-$HOME/.codex}"
    managedCodex="$codexHome/packages/app-server-daemon/current/bin/codex"
    if [[ -x "$managedCodex" ]]; then
      codex=${agents.codex}/bin/codex
      if [[ "$("$managedCodex" --version)" != "$("$codex" --version)" ]]; then
        run "$codex" app-server daemon update --from-cli --yes
      elif [[ -S "$codexHome/app-server-control/app-server-control.sock" ]]; then
        versions="$("$codex" app-server daemon version)"
        if ! ${pkgs.jq}/bin/jq -e '.appServerVersion == .cliVersion' <<< "$versions" >/dev/null; then
          run "$codex" app-server daemon restart
        fi
      fi
    fi
  '';

}
