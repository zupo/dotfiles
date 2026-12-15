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
        niteoSkills = import ./common/niteo-skills.nix;
        ai = args: import ./common/ai.nix (args // { inherit hakuto nix-skills; });
        gitconfig = import ./common/gitconfig.nix;
        tools = import ./common/tools.nix;
        direnv = import ./common/direnv.nix;
        vim = import ./common/vim.nix;
        zsh = import ./common/zsh.nix;
        files = import ./common/files.nix;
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
        specialArgs.pkgsUnstable = mkPkgsUnstable "aarch64-darwin";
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
                niteo-agents
                llm-agents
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
