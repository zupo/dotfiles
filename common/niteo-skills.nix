{ niteo-agents, lib, ... }:
{
  home.file =
    builtins.listToAttrs (
      lib.concatMap
        (
          root:
          map (name: {
            name = "${root}/skills/${name}";
            value.source = "${niteo-agents}/skills/${name}";
          }) (builtins.attrNames niteo-agents.lib.skills)
        )
        [
          ".agents"
          ".claude"
        ]
    )
    //
      lib.mapAttrs'
        (
          name: _:
          lib.nameValuePair ".claude/rules/${name}.md" {
            source = "${niteo-agents}/rules/${name}.md";
          }
        )
        (
          builtins.removeAttrs niteo-agents.lib.rules [
            "conventions"
            "tooling"
          ]
        )
    // {
      ".agents/niteo".source = "${niteo-agents}";
      ".agents/rules".source = "${niteo-agents}/rules";
    };
}
