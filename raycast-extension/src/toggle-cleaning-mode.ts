import { showHUD } from "@raycast/api";
import { runClack } from "./clack";

export default async function Command() {
  const out = await runClack(["clean"]);
  await showHUD(out.includes("on") ? "🧼 Keyboard Cleaning Mode On" : "⌨️ Keyboard Unlocked");
}
