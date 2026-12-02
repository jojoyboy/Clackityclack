import { showHUD } from "@raycast/api";
import { runClack } from "./clack";

export default async function Command() {
  const out = await runClack(["music-aware"]);
  await showHUD(out.includes("on") ? "🎵 Music Aware Auto-Mute On" : "🎵 Music Aware Auto-Mute Off");
}
