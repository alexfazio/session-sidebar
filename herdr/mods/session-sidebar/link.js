// Native Herdr terminal link handler for Session Sidebar.
// Routes Cmd-clicked files inside registered Obsidian vaults to obsidian://open;
// passes every non-vault, directory, and unsupported file straight to Herdr's native opener.

import { exec, home, readTextFile, window } from "herdr";
import { createObsidianLinkHandler } from "./lib/obsidian_link.js";

const EXEC_TIMEOUT_MS = 3000;
const OPEN_TIMEOUT_MS = 5000;

async function realpath(targetPath) {
  try {
    const res = await exec("realpath", ["-q", "--", targetPath], { timeout: EXEC_TIMEOUT_MS });
    if (res.code !== 0) return null;
    const out = res.stdout.trim();
    return out || null;
  } catch {
    return null;
  }
}

async function isRegularFile(targetPath) {
  try {
    const res = await exec("test", ["-f", targetPath], { timeout: EXEC_TIMEOUT_MS });
    return res.code === 0;
  } catch {
    return false;
  }
}

async function openUri(uri, platform) {
  const command = platform === "linux" ? "xdg-open" : "/usr/bin/open";
  const res = await exec(command, [uri], { timeout: OPEN_TIMEOUT_MS });
  return res.code === 0;
}

export const handleLink = createObsidianLinkHandler({
  getHome: home,
  getPlatform: () => window()?.platform ?? null,
  readTextFile,
  realpath,
  isRegularFile,
  openUri,
});
