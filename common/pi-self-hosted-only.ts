import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

// `strands` serves only a classifier model, not chat, and stays on the tailnet.
const allowed = ["dgx-deepseek", "local", "thinkstation", "strands"];

export default function (pi: ExtensionAPI) {
  pi.on("before_provider_request", (_event, ctx) => {
    if (!allowed.includes(ctx.model?.provider ?? "")) {
      console.error(`Refusing ${ctx.model?.provider}: Pi may only use self-hosted models.`);
      process.exit(1);
    }
  });
}
