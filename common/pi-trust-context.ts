import { resolve, sep } from "node:path";
import { getAgentDir, type ExtensionAPI } from "@earendil-works/pi-coding-agent";

export default function (pi: ExtensionAPI) {
  pi.on("before_agent_start", (event, ctx) => {
    if (ctx.isProjectTrusted()) return;

    const options = event.systemPromptOptions;
    const agentDir = resolve(getAgentDir()) + sep;
    options.contextFiles = options.contextFiles?.filter((file) => resolve(file.path).startsWith(agentDir));
  });
}
