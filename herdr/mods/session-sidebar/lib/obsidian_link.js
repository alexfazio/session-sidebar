// Pure, zero-Node-dependency resolver for routing Cmd-clicked Obsidian vault files to obsidian://open.
// Works identically in Herdr's QuickJS mod runtime and Node.js unit tests.

// Exact extensions natively openable by Obsidian (verified against Obsidian 1.15.1 viewRegistry tables).
export const OBSIDIAN_SUPPORTED_EXTENSIONS = new Set([
  "md", "canvas", "base", // Notes, Canvas, Bases
  "pdf", // Documents
  "bmp", "png", "jpg", "jpeg", "gif", "svg", "webp", "avif", // Images
  "mp3", "wav", "m4a", "3gp", "flac", "ogg", "oga", "opus", // Audio
  "mp4", "webm", "ogv", "mov", "mkv", // Video
]);

const LINE_FRAGMENT_RE = /^L\d+(?:-L?\d+)?$/;
const TRAILING_COORDINATE_RE = /(?::\d+(?::\d+|-\d+)?|#L\d+(?:-L?\d+)?)$/;
const PERCENT_ESCAPE_RE = /%[0-9A-Fa-f]{2}/;

export function obsidianConfigPath(homeDir, platform = "macos") {
  if (typeof homeDir !== "string" || !homeDir.trim()) return null;
  const cleanHome = normalizePosixPath(homeDir.trim());
  if (platform === "macos") {
    return `${cleanHome}/Library/Application Support/obsidian/obsidian.json`;
  }
  if (platform === "linux") {
    return `${cleanHome}/.config/obsidian/obsidian.json`;
  }
  if (platform === "windows") {
    return `${cleanHome}/AppData/Roaming/obsidian/obsidian.json`;
  }
  return null;
}

export function normalizePosixPath(input) {
  if (typeof input !== "string" || input.length === 0) return "";
  const isAbs = input.startsWith("/");
  const parts = input.split("/");
  const stack = [];
  for (const part of parts) {
    if (!part || part === ".") continue;
    if (part === "..") {
      if (stack.length > 0 && stack[stack.length - 1] !== "..") {
        stack.pop();
      } else if (!isAbs) {
        stack.push("..");
      }
    } else {
      stack.push(part);
    }
  }
  if (isAbs) {
    return stack.length === 0 ? "/" : `/${stack.join("/")}`;
  }
  return stack.join("/");
}

function expandTildeLocal(rawPath, homeDir) {
  if (!homeDir) return rawPath;
  if (rawPath === "~") return normalizePosixPath(homeDir);
  if (rawPath.startsWith("~/")) {
    return normalizePosixPath(`${homeDir}/${rawPath.slice(2)}`);
  }
  return rawPath;
}

function safeDecodeURIComponent(value) {
  if (typeof value !== "string" || !PERCENT_ESCAPE_RE.test(value)) return value;
  return value.replace(/(?:%[0-9A-Fa-f]{2})+/g, (seq) => {
    try {
      return decodeURIComponent(seq);
    } catch {
      return seq;
    }
  });
}

function stripOuterWrappers(text) {
  let out = text.trim();
  if (
    (out.startsWith("<") && out.endsWith(">"))
    || (out.startsWith("\"") && out.endsWith("\""))
    || (out.startsWith("'") && out.endsWith("'"))
  ) {
    out = out.slice(1, -1).trim();
  }
  return out;
}

function parseFileUri(raw) {
  if (!/^file:\/\//i.test(raw)) return null;
  let rest = raw.slice("file://".length);
  let fragment = null;
  const hashIdx = rest.indexOf("#");
  if (hashIdx !== -1) {
    fragment = rest.slice(hashIdx + 1);
    rest = rest.slice(0, hashIdx);
  }
  const queryIdx = rest.indexOf("?");
  if (queryIdx !== -1) {
    rest = rest.slice(0, queryIdx);
  }
  const slashIdx = rest.indexOf("/");
  if (slashIdx === -1) return null;
  const host = rest.slice(0, slashIdx);
  const rawPathname = rest.slice(slashIdx);
  const decodedPath = rawPathname
    .split("/")
    .map((seg) => safeDecodeURIComponent(seg))
    .join("/");
  let subpath = null;
  if (fragment && !LINE_FRAGMENT_RE.test(fragment)) {
    const decodedFrag = safeDecodeURIComponent(fragment).trim();
    if (decodedFrag) subpath = decodedFrag;
  }
  return {
    host,
    path: normalizePosixPath(decodedPath),
    subpath,
  };
}

export function parseObsidianVaults(rawJson, homeDir = "") {
  if (typeof rawJson !== "string" || !rawJson.trim()) return [];
  let parsed;
  try {
    parsed = JSON.parse(rawJson);
  } catch {
    return [];
  }
  const entries = parsed?.vaults;
  if (!entries || typeof entries !== "object" || Array.isArray(entries)) return [];

  const vaults = [];
  for (const [id, entry] of Object.entries(entries)) {
    if (typeof id !== "string" || !id.trim()) continue;
    const rawPath = entry?.path;
    if (typeof rawPath !== "string" || !rawPath.trim()) continue;
    const expanded = expandTildeLocal(rawPath.trim(), homeDir);
    const normalized = normalizePosixPath(expanded);
    if (!normalized.startsWith("/") || normalized === "/") continue;
    const segments = normalized.split("/").filter(Boolean);
    const name = segments[segments.length - 1] ?? "";
    if (!name) continue;
    vaults.push({
      id: id.trim(),
      path: normalized,
      name,
      ts: typeof entry.ts === "number" && Number.isFinite(entry.ts) ? entry.ts : 0,
      open: Boolean(entry.open),
    });
  }

  vaults.sort((a, b) => {
    if (a.open !== b.open) return a.open ? -1 : 1;
    if (a.ts !== b.ts) return b.ts - a.ts;
    if (a.path.length !== b.path.length) return b.path.length - a.path.length;
    return a.id.localeCompare(b.id);
  });
  return vaults;
}

export function hasHiddenPathSegment(relativePath) {
  if (typeof relativePath !== "string" || !relativePath) return true;
  const segments = relativePath.split("/");
  for (const seg of segments) {
    if (!seg || seg === "." || seg === ".." || seg.startsWith(".")) {
      return true;
    }
  }
  return false;
}

export function getFileExtension(filePath) {
  if (typeof filePath !== "string" || !filePath) return "";
  const slashIdx = filePath.lastIndexOf("/");
  const base = slashIdx === -1 ? filePath : filePath.slice(slashIdx + 1);
  if (!base || base.startsWith(".") && base.indexOf(".", 1) === -1) return "";
  const dotIdx = base.lastIndexOf(".");
  if (dotIdx <= 0 || dotIdx === base.length - 1) return "";
  return base.slice(dotIdx + 1).toLowerCase();
}

export function isObsidianSupportedExtension(ext) {
  return typeof ext === "string" && OBSIDIAN_SUPPORTED_EXTENSIONS.has(ext.toLowerCase());
}

export function extractClickPathSpec(click, { homeDir = "" } = {}) {
  if (!click || click.link?.kind !== "file") return null;
  const raw = typeof click.link.raw === "string" ? stripOuterWrappers(click.link.raw) : "";
  const isRemote = Boolean(click.source?.machine);
  const cwd = typeof click.source?.cwd === "string" ? click.source.cwd.trim() : "";

  let subpath = null;
  if (raw && /^file:\/\//i.test(raw)) {
    const uri = parseFileUri(raw);
    if (uri) subpath = uri.subpath;
  }

  // Local clicks where Herdr already verified/resolved the path (preserving literal filenames with : or #).
  if (!isRemote && typeof click.link.path === "string" && click.link.path.trim()) {
    const localPath = normalizePosixPath(expandTildeLocal(click.link.path.trim(), homeDir));
    if (!localPath.startsWith("/")) return null;
    return { candidatePath: localPath, subpath, isRemote: false, fromFileUri: /^file:\/\//i.test(raw) };
  }

  if (!raw) return null;

  if (/^file:\/\//i.test(raw)) {
    const uri = parseFileUri(raw);
    if (!uri || !uri.path.startsWith("/")) return null;
    return { candidatePath: uri.path, subpath: uri.subpath, isRemote, fromFileUri: true };
  }

  const stripped = raw.replace(TRAILING_COORDINATE_RE, "");
  if (!stripped) return null;

  if (isRemote) {
    if (stripped.startsWith("~/")) {
      const tail = normalizePosixPath(stripped.slice(2));
      if (!tail || tail === ".." || tail.startsWith("../")) return null;
      return { candidatePath: `~/${tail}`, subpath: null, isRemote: true, fromFileUri: false };
    }
    if (stripped.startsWith("/")) {
      return { candidatePath: normalizePosixPath(stripped), subpath: null, isRemote: true, fromFileUri: false };
    }
    if (cwd) {
      if (cwd.startsWith("~/")) {
        const joinedTail = normalizePosixPath(`${cwd.slice(2)}/${stripped}`);
        if (!joinedTail || joinedTail === ".." || joinedTail.startsWith("../")) return null;
        return { candidatePath: `~/${joinedTail}`, subpath: null, isRemote: true, fromFileUri: false };
      }
      if (cwd.startsWith("/")) {
        return {
          candidatePath: normalizePosixPath(`${cwd}/${stripped}`),
          subpath: null,
          isRemote: true,
          fromFileUri: false,
        };
      }
    }
    return null;
  }

  // Local plain path fallback when Herdr left link.path null (e.g., unresolved/percent-encoded/wikilink).
  let resolved = expandTildeLocal(stripped, homeDir);
  if (!resolved.startsWith("/")) {
    if (!cwd) return null;
    const expandedCwd = expandTildeLocal(cwd, homeDir);
    if (!expandedCwd.startsWith("/")) return null;
    resolved = `${expandedCwd}/${resolved}`;
  }
  const normalized = normalizePosixPath(resolved);
  if (!normalized.startsWith("/")) return null;
  return { candidatePath: normalized, subpath: null, isRemote: false, fromFileUri: false };
}

function compareText(value, caseInsensitive) {
  return caseInsensitive ? value.toLowerCase() : value;
}

export function matchVaultByPath(absPath, vaults, { caseInsensitive = false, useRealPathOnly = false } = {}) {
  if (typeof absPath !== "string" || !absPath.startsWith("/") || !Array.isArray(vaults)) return null;
  const normPath = normalizePosixPath(absPath).normalize("NFC");
  if (!normPath.startsWith("/") || normPath === "/") return null;
  const cmpPath = compareText(normPath, caseInsensitive);

  let best = null;
  let bestLen = -1;

  for (const vault of vaults) {
    const roots = [];
    if (vault.realPath) roots.push(vault.realPath);
    if (!useRealPathOnly && vault.path && vault.path !== vault.realPath) roots.push(vault.path);

    for (const rawRoot of roots) {
      const root = normalizePosixPath(rawRoot).normalize("NFC");
      if (!root.startsWith("/") || root === "/") continue;
      const prefix = `${root}/`;
      const cmpPrefix = compareText(prefix, caseInsensitive);
      if (cmpPath.startsWith(cmpPrefix) && root.length > bestLen) {
        const relativePath = normPath.slice(prefix.length);
        if (!relativePath || hasHiddenPathSegment(relativePath)) continue;
        best = { vault, relativePath };
        bestLen = root.length;
      }
    }
  }
  return best;
}

export function findRemoteVaultCandidates(remotePath, vaults, { caseInsensitive = false } = {}) {
  if (typeof remotePath !== "string" || !remotePath || !Array.isArray(vaults) || vaults.length === 0) {
    return [];
  }

  const results = [];
  const seenKeys = new Set();
  const pushCandidate = (vault, relativePath) => {
    if (!relativePath || hasHiddenPathSegment(relativePath)) return;
    const localCandidatePath = `${vault.path}/${relativePath}`;
    const key = `${vault.id}\0${relativePath}`;
    if (seenKeys.has(key)) return;
    seenKeys.add(key);
    results.push({ vault, relativePath, localCandidatePath });
  };

  const nfcRemote = remotePath.normalize("NFC");

  // 1. Direct full-path match (e.g., macOS-to-macOS remote with identical vault path)
  if (nfcRemote.startsWith("/")) {
    const direct = matchVaultByPath(nfcRemote, vaults, { caseInsensitive });
    if (direct) {
      pushCandidate(direct.vault, direct.relativePath);
    }
  }

  // 2. Synced vault folder-name segment match (e.g. /home/alex/obsidian/parasidian/... or ~/obsidian/parasidian/...)
  let segmentSource = nfcRemote;
  if (segmentSource.startsWith("~/")) {
    segmentSource = segmentSource.slice(2);
  } else if (segmentSource.startsWith("/")) {
    segmentSource = normalizePosixPath(segmentSource).slice(1);
  }
  const segments = segmentSource.split("/").filter(Boolean);
  if (segments.length < 2) return results;
  if (segments.includes("..")) return results;

  for (const vault of vaults) {
    const vaultName = (vault.name || "").normalize("NFC");
    if (!vaultName) continue;
    const targetName = compareText(vaultName, caseInsensitive);
    // Scan from deepest folder segment upward (excluding final file segment)
    for (let i = segments.length - 2; i >= 0; i -= 1) {
      if (compareText(segments[i], caseInsensitive) === targetName) {
        const relativePath = segments.slice(i + 1).join("/");
        pushCandidate(vault, relativePath);
      }
    }
  }

  return results;
}

export function buildObsidianOpenUri({ vaultId, relativePath, subpath = null }) {
  const cleanRel = typeof relativePath === "string" ? relativePath.replace(/^\/+/, "") : "";
  const fileParam = subpath ? `${cleanRel}#${subpath}` : cleanRel;
  return `obsidian://open?vault=${encodeURIComponent(vaultId)}&file=${encodeURIComponent(fileParam)}`;
}

async function probeVaultFile(tryPath, canonicalVaults, { realpath, isRegularFile, caseInsensitive }) {
  const resolved = await realpath(tryPath);
  if (!resolved) return { exists: false, hit: null };
  if (!(await isRegularFile(resolved))) return { exists: true, hit: null };
  const resolvedExt = getFileExtension(resolved);
  if (!isObsidianSupportedExtension(resolvedExt)) return { exists: true, hit: null };
  const match = matchVaultByPath(resolved, canonicalVaults, {
    caseInsensitive,
    useRealPathOnly: true,
  });
  if (!match) return { exists: true, hit: null };
  return {
    exists: true,
    hit: {
      vault: match.vault,
      relativePath: match.relativePath,
      resolvedPath: resolved,
    },
  };
}

async function resolveCandidatePath(candidatePath, { fromFileUri }, canonicalVaults, probeDeps) {
  const baseVariants = [candidatePath];
  if (!fromFileUri && PERCENT_ESCAPE_RE.test(candidatePath)) {
    const decoded = safeDecodeURIComponent(candidatePath);
    if (decoded && decoded !== candidatePath) {
      baseVariants.push(decoded);
    }
  }
  const missingBases = [];
  for (const base of baseVariants) {
    const { exists, hit } = await probeVaultFile(base, canonicalVaults, probeDeps);
    if (hit) return hit;
    if (exists) {
      // Exact path exists as a directory, non-vault file, or unsupported file type: pass cleanly.
      return null;
    }
    missingBases.push(base);
  }
  // Only attempt extensionless wikilink `.md` fallback when the exact target does not exist on disk.
  if (getFileExtension(candidatePath) === "") {
    for (const base of missingBases) {
      const { hit } = await probeVaultFile(`${base}.md`, canonicalVaults, probeDeps);
      if (hit) return hit;
    }
  }
  return null;
}

export async function resolveObsidianClick(
  click,
  { homeDir = "", platform = "macos", readTextFile, realpath, isRegularFile } = {},
) {
  if (!click || click.link?.kind !== "file") return null;
  if (typeof readTextFile !== "function" || typeof realpath !== "function" || typeof isRegularFile !== "function") {
    return null;
  }

  const configPath = obsidianConfigPath(homeDir, platform);
  if (!configPath) return null;

  const rawConfig = await readTextFile(configPath);
  const vaults = parseObsidianVaults(rawConfig, homeDir);
  if (vaults.length === 0) return null;

  const spec = extractClickPathSpec(click, { homeDir });
  if (!spec) return null;

  // Fast path: skip all filesystem probes when the clicked path has an explicit non-Obsidian extension.
  const ext = getFileExtension(spec.candidatePath);
  if (ext !== "" && !isObsidianSupportedExtension(ext)) {
    return null;
  }

  const caseInsensitive = platform === "macos";

  // Canonicalize registered vault roots so symlinked vaults and realpaths match strictly.
  const canonicalVaults = [];
  for (const vault of vaults) {
    const realRoot = await realpath(vault.path);
    if (!realRoot) continue;
    canonicalVaults.push({ ...vault, realPath: normalizePosixPath(realRoot) });
  }
  if (canonicalVaults.length === 0) return null;

  const probeDeps = { realpath, isRegularFile, caseInsensitive };
  const formatHit = (hit, remoteMapped) => ({
    uri: buildObsidianOpenUri({
      vaultId: hit.vault.id,
      relativePath: hit.relativePath,
      subpath: spec.subpath,
    }),
    vault: hit.vault,
    relativePath: hit.relativePath,
    resolvedPath: hit.resolvedPath,
    remoteMapped,
  });

  if (!spec.isRemote) {
    const hit = await resolveCandidatePath(spec.candidatePath, spec, canonicalVaults, probeDeps);
    return hit ? formatHit(hit, false) : null;
  }

  // Remote SSH terminal: map synced vault segment to registered local vault and confirm local file exists.
  const remoteCandidates = findRemoteVaultCandidates(spec.candidatePath, canonicalVaults, {
    caseInsensitive,
  });
  for (const candidate of remoteCandidates) {
    const hit = await resolveCandidatePath(
      candidate.localCandidatePath,
      spec,
      canonicalVaults,
      probeDeps,
    );
    if (hit) return formatHit(hit, true);
  }
  return null;
}

export function inferPlatform(windowPlatform, homeDir = "") {
  if (windowPlatform === "macos" || windowPlatform === "linux" || windowPlatform === "windows") {
    return windowPlatform;
  }
  if (typeof homeDir === "string" && homeDir.startsWith("/Users/")) return "macos";
  if (typeof homeDir === "string" && homeDir.startsWith("/")) return "linux";
  return "macos";
}

export function createObsidianLinkHandler({
  getHome,
  getPlatform,
  readTextFile,
  realpath,
  isRegularFile,
  openUri,
}) {
  return async function handleObsidianLink(click) {
    try {
      const homeDir = typeof getHome === "function" ? getHome() : "";
      const platform = inferPlatform(
        typeof getPlatform === "function" ? getPlatform() : null,
        homeDir,
      );
      if (platform === "windows") return "pass";

      const resolved = await resolveObsidianClick(click, {
        homeDir,
        platform,
        readTextFile,
        realpath,
        isRegularFile,
      });
      if (!resolved) return "pass";

      const opened = await openUri(resolved.uri, platform);
      return opened ? "handled" : "pass";
    } catch {
      return "pass";
    }
  };
}
