import { Action, ActionPanel, Detail } from "@raycast/api";
import { useEffect, useState } from "react";
import { runClack, runClackJSON } from "./clack";

interface ClackStatus {
  enabled: boolean;
  effectivelyMuted: boolean;
  activeSoundpack: string;
  activeMousepack: string;
  volume: number;
  cleaningMode: boolean;
  gamingMode: boolean;
  musicAware: boolean;
  musicMuted: boolean;
  headphoneOnly: boolean;
  headphonesConnected: boolean;
  outputDevice: string;
  latencyFrames: number;
  idleSleep: boolean;
  engineSleeping: boolean;
  pitchVariation: number;
  spatialWidth: number;
  wpm: number;
  sessionClacks: number;
}

export default function Command() {
  const [status, setStatus] = useState<ClackStatus | null>(null);
  const [loading, setLoading] = useState(true);

  const refresh = () => {
    setLoading(true);
    runClackJSON<ClackStatus>(["status"])
      .then(setStatus)
      .finally(() => setLoading(false));
  };

  useEffect(() => {
    refresh();
  }, []);

  const md = status
    ? `# Clackity Status

- **State:** ${status.effectivelyMuted ? "Muted" : "Active"}
- **Keyboard Switch:** ${status.activeSoundpack}
- **Mouse Soundpack:** ${status.activeMousepack}
- **Volume:** ${status.volume}%
- **Output Device:** ${status.outputDevice} (${status.headphonesConnected ? "Headphones" : "Speakers"})
- **Latency:** ${status.latencyFrames} frames
- **Idle Engine Sleep:** ${status.idleSleep ? (status.engineSleeping ? "Sleeping (0% CPU)" : "Awake") : "Disabled"}
- **Pitch Variation:** ±${status.pitchVariation}% · **Spatial Width:** ${Math.round(status.spatialWidth * 100)}%
- **Music Aware:** ${status.musicAware ? (status.musicMuted ? "Muted (Playing)" : "Enabled") : "Off"}
- **Headphone-Only:** ${status.headphoneOnly ? "On" : "Off"}
- **Cleaning Mode:** ${status.cleaningMode ? "Locked" : "Off"}
- **Odometer:** ${status.sessionClacks} clacks · ${status.wpm} WPM`
    : "Clackity is not running.";

  return (
    <Detail
      isLoading={loading}
      markdown={md}
      actions={
        <ActionPanel>
          <Action title="Refresh" onAction={refresh} />
          <Action title="Open Settings" onAction={() => runClack(["settings"])} />
        </ActionPanel>
      }
    />
  );
}
