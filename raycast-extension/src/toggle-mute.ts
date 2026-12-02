import { showHUD } from "@raycast/api";
import { runClack } from "./clack";

export default async function Command() {
  const out = await runClack(["toggle"]);
  await showHUD(out.includes("enabled") ? "🔊 Clackity Unmuted" : "🔇 Clackity Muted");
}
