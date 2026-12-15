{
  description = "zupo's multi-system configuration";

  inputs = {
    hakuto = {
      url = "github:teamniteo/hakuto";
      flake = false;
    };

    nix-skills = {
      url = "github:nixcademy/nix-skills";
      flake = false;
    };

    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    # The nixpkgs llm-agents locks, so its codex and claude-code come from
    # cache.numtide.com rather than a second nixpkgs or a local compile.
    nixpkgs-unstable.follows = "llm-agents/nixpkgs";

    # Darwin support
    nix-darwin.url = "github:LnL7/nix-darwin/nix-darwin-26.11";
    nix-darwin.inputs.nixpkgs.follows = "nixpkgs";

    # Home Manager
    home-manager.url = "github:nix-community/home-manager/release-26.11";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";

    passlet.url = "github:ParetoSecurity/passlet/v0.15.1";
    passlet.inputs.nixpkgs.follows = "nixpkgs";

    # Shared Claude Code configuration for Niteo
    niteo-agents.url = "github:teamniteo/agents";

    # LLM agents (claude-code, codex, etc.) - daily updated builds
    llm-agents.url = "github:numtide/llm-agents.nix";
  };

  outputs =
    {
      self,
      hakuto,
      nix-skills,
      nixpkgs,
      nixpkgs-unstable,
      nix-darwin,
      home-manager,
      passlet,
      niteo-agents,
      llm-agents,
    }:
    let
      # Common modules that can be imported by any system
      commonModules = {
        niteoSkills = ./common/niteo-skills.nix;
        ai = ./common/ai.nix;
        gitconfig = ./common/gitconfig.nix;
        tools = ./common/tools.nix;
        direnv = ./common/direnv.nix;
        vim = ./common/vim.nix;
        zsh = ./common/zsh.nix;
        files = ./common/files.nix;
      };

      # Helper function to create pkgsUnstable for any system
      mkPkgsUnstable =
        system:
        import nixpkgs-unstable {
          inherit system;
          config.allowUnfree = true;
        };

    in
    {
      # macOS configuration
      darwinConfigurations."zbook" = nix-darwin.lib.darwinSystem {
        modules = [
          ./darwin/zbook.nix
          home-manager.darwinModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "backup";
            home-manager.users.zupo = import ./darwin/home.nix;
            home-manager.extraSpecialArgs = {
              pkgsUnstable = mkPkgsUnstable "aarch64-darwin";
              inherit
                commonModules
                hakuto
                llm-agents
                niteo-agents
                nix-skills
                passlet
                ;
            };
          }
        ];
      };

      # Export common modules for use by other flakes (like your remote server)
      lib = commonModules // {
        personalContext = builtins.readFile ./common/personal-context.md;
        rexSessionNames = ./common/rex-session-names.lua;
      };
    };
}
