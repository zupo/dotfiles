import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

export default function (pi: ExtensionAPI) {
  pi.on("before_provider_request", (_event, ctx) => {
    if (ctx.model?.provider !== "thinkstation") {
      console.error(`Refusing ${ctx.model?.provider}: Pi may only use the ThinkStation.`);
      process.exit(1);
    }
  });
}
