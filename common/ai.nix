{
  hakuto,
  nix-skills,
  niteo-agents,
  llm-agents,
  pkgs,
  lib,
  ...
}:
{ config, options, ... }:
let
  agents = llm-agents.packages.${pkgs.stdenv.hostPlatform.system};

  personalContext = builtins.readFile ./personal-context.md;

  sharedContext =
    personalContext + niteo-agents.lib.rules.conventions + niteo-agents.lib.rules.tooling;

  plugins = {
    hakuto = hakuto.outPath;
    nix = "${nix-skills}/plugins/nix";
  };

  # Nixcademy ships only Claude metadata. Keep the skills and MCP config intact.
  nixManifest = lib.importJSON "${plugins.nix}/.claude-plugin/plugin.json";
  codexPlugins = plugins // {
    nix = pkgs.runCommand "nix-skills-${nixManifest.version}" { } ''
      mkdir -p "$out/.agents/plugins" "$out/.codex-plugin"
      cp -R ${plugins.nix}/{skills,.mcp.json} "$out/"
      cat > "$out/.codex-plugin/plugin.json" <<'EOF'
      ${builtins.toJSON (
        nixManifest
        // {
          skills = "./skills/";
          mcpServers = "./.mcp.json";
        }
      )}
      EOF
      cat > "$out/.agents/plugins/marketplace.json" <<'EOF'
      {
        "name": "nix",
        "interface": { "displayName": "Nixcademy" },
        "plugins": [{
          "name": "nix",
          "source": { "source": "local", "path": "." },
          "category": "Developer Tools"
        }]
      }
      EOF
    '';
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
  imports = [ (import ./niteo-skills.nix { inherit niteo-agents lib; }) ];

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
    ) (removeAttrs plugins [ "nix" ])
    // {
      ".codex/config.toml".enable = false;
    };

  # Codex skips symlinked version directories and skill files during discovery.
  home.activation.codexNixSkills = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    cache="${config.home.homeDirectory}/.codex/plugins/cache/nix/nix/${nixManifest.version}"
    run mkdir -p "$cache"
    run ${pkgs.rsync}/bin/rsync -rc --chmod=u+w ${codexPlugins.nix}/ "$cache/"
  '';

  programs.claude-code = {
    enable = true;
    package = agents.claude-code;
    plugins =
      if options.programs.claude-code.plugins.type.check plugins then
        plugins
      else
        builtins.attrValues plugins;

    # Get team MCPs from teamniteo/agents, plus personal ones
    inherit mcpServers;

    settings = {
      attribution = {
        commit = "";
        pr = "";
      };

      # Prevent auto-starting Remote Control
      remoteControlAtStartup = false;

      model = "claude-opus-5-5";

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
      }) codexPlugins;
      plugins = lib.mapAttrs' (
        name: _: lib.nameValuePair "${name}@${name}" { enabled = true; }
      ) codexPlugins;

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

    # Pi offers every provider it finds a key for. Hide ours, so it can only
    # ever run the local model.
    package = pkgs.writeShellScriptBin "pi" ''
      unset OPENAI_API_KEY
      exec ${lib.getExe agents.pi} "$@"
    '';

    models.providers.thinkstation = {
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

    settings = {
      defaultProvider = "thinkstation";
      defaultModel = "qwen4";
      enabledModels = [ "thinkstation/qwen4" ];

      # Pi has no setting that limits it to one provider, and offers every one
      # it finds credentials for. This quits before a request leaves for any
      # other.
      extensions = [ "${./pi-thinkstation-only.ts}" ];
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
