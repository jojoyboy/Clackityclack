import { Action, ActionPanel, Icon, List, showHUD } from "@raycast/api";
import { useEffect, useState } from "react";
import { runClack, runClackJSON } from "./clack";

interface PackList {
  keyboardPacks: { name: string; uuid?: string }[];
  synthesizedSwitches: string[];
}

export default function Command() {
  const [data, setData] = useState<PackList | null>(null);
  const [active, setActive] = useState<string>("");
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    Promise.all([
      runClackJSON<PackList>(["ls"]),
      runClackJSON<{ activeSoundpack: string }>(["status"]),
    ])
      .then(([list, status]) => {
        setData(list);
        setActive(status.activeSoundpack);
      })
      .finally(() => setLoading(false));
  }, []);

  async function selectPack(name: string) {
    await runClack(["set-soundpack", name]);
    await showHUD(`⌨️ Switched to ${name}`);
  }

  return (
    <List isLoading={loading} searchBarPlaceholder="Search keyboard soundpacks...">
      <List.Section title="Studio & Custom Soundpacks">
        {data?.keyboardPacks.map((p) => (
          <List.Item
            key={p.name}
            title={p.name}
            icon={active === p.name ? Icon.CheckCircle : Icon.Music}
            accessories={active === p.name ? [{ text: "Active" }] : []}
            actions={
              <ActionPanel>
                <Action title="Select Soundpack" onAction={() => selectPack(p.name)} />
              </ActionPanel>
            }
          />
        ))}
      </List.Section>
      <List.Section title="Synthesized Physical Switches">
        {data?.synthesizedSwitches.map((name) => (
          <List.Item
            key={name}
            title={name}
            icon={active === name ? Icon.CheckCircle : Icon.Waveform}
            accessories={active === name ? [{ text: "Active" }] : []}
            actions={
              <ActionPanel>
                <Action title="Select Switch" onAction={() => selectPack(name)} />
              </ActionPanel>
            }
          />
        ))}
      </List.Section>
    </List>
  );
}
