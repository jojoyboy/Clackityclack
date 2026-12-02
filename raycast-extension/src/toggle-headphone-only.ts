import { showHUD } from "@raycast/api";
import { runClack } from "./clack";

export default async function Command() {
  const out = await runClack(["headphone-only"]);
  await showHUD(out.includes("on") ? "🎧 Headphone-Only Mode Enabled" : "🔊 Headphone-Only Mode Disabled");
}
