import { execFile } from "child_process";
import { existsSync } from "fs";
import { homedir } from "os";
import { promisify } from "util";

const execFileAsync = promisify(execFile);

export function resolveClackBinary(): string {
  const candidates = [
    "/usr/local/bin/clack",
    `${homedir()}/.local/bin/clack`,
    "/Applications/Clackity.app/Contents/MacOS/clack",
  ];
  for (const path of candidates) {
    if (existsSync(path)) return path;
  }
  return "/Applications/Clackity.app/Contents/MacOS/clack";
}

export async function runClack(args: string[]): Promise<string> {
  const bin = resolveClackBinary();
  const { stdout } = await execFileAsync(bin, args);
  return stdout.trim();
}

export async function runClackJSON<T>(args: string[]): Promise<T> {
  const out = await runClack(args);
  return JSON.parse(out) as T;
}
