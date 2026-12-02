import { Action, ActionPanel, Icon, List, showHUD } from "@raycast/api";
import { useEffect, useState } from "react";
import { runClack, runClackJSON } from "./clack";

interface PackList {
  mousePacks: { name: string; uuid?: string }[];
  synthesizedMice: string[];
}

export default function Command() {
  const [data, setData] = useState<PackList | null>(null);
  const [active, setActive] = useState<string>("");
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    Promise.all([
      runClackJSON<PackList>(["ls"]),
      runClackJSON<{ activeMousepack: string }>(["status"]),
    ])
      .then(([list, status]) => {
        setData(list);
        setActive(status.activeMousepack);
      })
      .finally(() => setLoading(false));
  }, []);

  async function selectMouse(name: string) {
    await runClack(["set-mousepack", name]);
    await showHUD(`🖱️ Mouse set to ${name}`);
  }

  return (
    <List isLoading={loading} searchBarPlaceholder="Search mouse soundpacks...">
      <List.Section title="Custom Mouse Soundpacks">
        {data?.mousePacks.map((p) => (
          <List.Item
            key={p.name}
            title={p.name}
            icon={active === p.name ? Icon.CheckCircle : Icon.ComputerChip}
            accessories={active === p.name ? [{ text: "Active" }] : []}
            actions={
              <ActionPanel>
                <Action title="Select Mouse Soundpack" onAction={() => selectMouse(p.name)} />
              </ActionPanel>
            }
          />
        ))}
      </List.Section>
      <List.Section title="Synthesized Mouse Profiles">
        {data?.synthesizedMice.map((name) => (
          <List.Item
            key={name}
            title={name}
            icon={active === name ? Icon.CheckCircle : Icon.Waveform}
            accessories={active === name ? [{ text: "Active" }] : []}
            actions={
              <ActionPanel>
                <Action title="Select Mouse Profile" onAction={() => selectMouse(name)} />
              </ActionPanel>
            }
          />
        ))}
      </List.Section>
    </List>
  );
}
