import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

import {
  OBSIDIAN_SUPPORTED_EXTENSIONS,
  buildObsidianOpenUri,
  createObsidianLinkHandler,
  extractClickPathSpec,
  findRemoteVaultCandidates,
  hasHiddenPathSegment,
  inferPlatform,
  matchVaultByPath,
  normalizePosixPath,
  obsidianConfigPath,
  parseObsidianVaults,
  resolveObsidianClick,
} from "../../herdr/mods/session-sidebar/lib/obsidian_link.js";

function makeRealFsDeps(homeDir, obsidianConfigObj, platform = "macos") {
  const configPath = obsidianConfigPath(homeDir, platform);
  const configText = obsidianConfigObj === null ? null : JSON.stringify(obsidianConfigObj);
  return {
    homeDir,
    platform,
    readTextFile: async (p) => (p === configPath ? configText : null),
    realpath: async (p) => {
      try {
        return fs.realpathSync.native(p);
      } catch {
        return null;
      }
    },
    isRegularFile: async (p) => {
      try {
        return fs.statSync(p).isFile();
      } catch {
        return false;
      }
    },
  };
}

test("obsidianConfigPath resolves macOS, Linux, and Windows config locations", () => {
  assert.equal(
    obsidianConfigPath("/Users/alex", "macos"),
    "/Users/alex/Library/Application Support/obsidian/obsidian.json",
  );
  assert.equal(
    obsidianConfigPath("/home/alex", "linux"),
    "/home/alex/.config/obsidian/obsidian.json",
  );
  assert.equal(
    obsidianConfigPath("/Users/alex", "windows"),
    "/Users/alex/AppData/Roaming/obsidian/obsidian.json",
  );
  assert.equal(obsidianConfigPath("", "macos"), null);
});

test("normalizePosixPath collapses slashes and resolves . and .. safely", () => {
  assert.equal(normalizePosixPath("/Users/alex//obsidian/./parasidian/"), "/Users/alex/obsidian/parasidian");
  assert.equal(
    normalizePosixPath("/Users/alex/obsidian/parasidian/../parasidian-backup/secret.md"),
    "/Users/alex/obsidian/parasidian-backup/secret.md",
  );
  assert.equal(normalizePosixPath("/Users/alex/obsidian/../../../../etc/passwd"), "/etc/passwd");
  assert.equal(normalizePosixPath("/"), "/");
  assert.equal(normalizePosixPath("a/b/../c/./note.md"), "a/b/../c/./note.md".replace("b/../", "").replace("./", ""));
});

test("parseObsidianVaults handles valid multi-vault config, tilde paths, and corrupt/missing JSON", () => {
  assert.deepEqual(parseObsidianVaults(null, "/Users/alex"), []);
  assert.deepEqual(parseObsidianVaults("", "/Users/alex"), []);
  assert.deepEqual(parseObsidianVaults("{broken", "/Users/alex"), []);
  assert.deepEqual(parseObsidianVaults(JSON.stringify({ vaults: null }), "/Users/alex"), []);

  const raw = JSON.stringify({
    vaults: {
      v_old: { path: "~/obsidian/archive/", ts: 100, open: false },
      v_open: { path: "/Users/alex/obsidian/parasidian", ts: 200, open: true },
      v_invalid_rel: { path: "relative/vault", ts: 300 },
      v_invalid_root: { path: "/", ts: 400 },
      v_invalid_empty: { path: "", ts: 500 },
    },
  });
  const vaults = parseObsidianVaults(raw, "/Users/alex");
  assert.equal(vaults.length, 2);
  assert.equal(vaults[0].id, "v_open");
  assert.equal(vaults[0].path, "/Users/alex/obsidian/parasidian");
  assert.equal(vaults[0].name, "parasidian");
  assert.equal(vaults[0].open, true);
  assert.equal(vaults[1].id, "v_old");
  assert.equal(vaults[1].path, "/Users/alex/obsidian/archive");
  assert.equal(vaults[1].name, "archive");
});

test("hasHiddenPathSegment rejects .obsidian, .git, .trash, and dotfiles at any depth", () => {
  assert.equal(hasHiddenPathSegment(".obsidian/workspace.json"), true);
  assert.equal(hasHiddenPathSegment("Personal/.obsidian/config.md"), true);
  assert.equal(hasHiddenPathSegment(".git/HEAD"), true);
  assert.equal(hasHiddenPathSegment(".trash/old-note.md"), true);
  assert.equal(hasHiddenPathSegment("Personal/.DS_Store"), true);
  assert.equal(hasHiddenPathSegment("Personal/E-ink Tablets/requirements/must-haves.md"), false);
  assert.equal(hasHiddenPathSegment("Personal/v1.2/spec.md"), false);
});

test("matchVaultByPath enforces strict boundary, longest-prefix nested vaults, and rejects prefix collisions", () => {
  const vaults = [
    { id: "outer", path: "/Users/alex/obsidian", realPath: "/Users/alex/obsidian", name: "obsidian" },
    {
      id: "inner",
      path: "/Users/alex/obsidian/parasidian",
      realPath: "/Users/alex/obsidian/parasidian",
      name: "parasidian",
    },
  ];

  // Nested vault must select inner (longest prefix)
  const nested = matchVaultByPath("/Users/alex/obsidian/parasidian/Personal/note.md", vaults);
  assert.equal(nested?.vault.id, "inner");
  assert.equal(nested?.relativePath, "Personal/note.md");

  // Outer vault catches direct children outside inner
  const outer = matchVaultByPath("/Users/alex/obsidian/inbox.md", vaults);
  assert.equal(outer?.vault.id, "outer");
  assert.equal(outer?.relativePath, "inbox.md");

  // Sibling prefix collision must NOT match
  const onlyParasidian = [vaults[1]];
  assert.equal(
    matchVaultByPath("/Users/alex/obsidian/parasidian-backup/note.md", onlyParasidian),
    null,
  );
  // Vault root directory itself must NOT match
  assert.equal(matchVaultByPath("/Users/alex/obsidian/parasidian", onlyParasidian), null);
  // Traversal escaping vault must NOT match
  assert.equal(
    matchVaultByPath("/Users/alex/obsidian/parasidian/../parasidian-backup/note.md", onlyParasidian),
    null,
  );
  // .obsidian inside vault must NOT match
  assert.equal(
    matchVaultByPath("/Users/alex/obsidian/parasidian/.obsidian/app.json", onlyParasidian),
    null,
  );
});

test("extractClickPathSpec handles local paths, file:// URIs, spaces/%20, #heading vs #L5, :line:col, tilde, cwd, and remote", () => {
  // Local resolved path with OSC 8 file:// URI containing %20
  const localOsc8 = extractClickPathSpec(
    {
      link: {
        kind: "file",
        raw: "file:///Users/alex/obsidian/parasidian/Personal/E-ink%20Tablets/requirements/must-haves.md",
        path: "/Users/alex/obsidian/parasidian/Personal/E-ink Tablets/requirements/must-haves.md",
      },
      source: { terminal: "t1", machine: null, cwd: "/Users/alex", pane: "p1", tab: "tb1", space: "s1" },
    },
    { homeDir: "/Users/alex" },
  );
  assert.equal(
    localOsc8?.candidatePath,
    "/Users/alex/obsidian/parasidian/Personal/E-ink Tablets/requirements/must-haves.md",
  );
  assert.equal(localOsc8?.subpath, null);
  assert.equal(localOsc8?.isRemote, false);

  // Local file:// URI with real heading anchor preserves subpath, ignores #L12 line anchor
  const withHeading = extractClickPathSpec(
    {
      link: {
        kind: "file",
        raw: "file:///Users/alex/obsidian/parasidian/note.md#Key%20Decisions",
        path: "/Users/alex/obsidian/parasidian/note.md",
      },
      source: { terminal: "t1", machine: null, cwd: "/Users/alex", pane: null, tab: null, space: null },
    },
    { homeDir: "/Users/alex" },
  );
  assert.equal(withHeading?.subpath, "Key Decisions");

  const withLineAnchor = extractClickPathSpec(
    {
      link: {
        kind: "file",
        raw: "file:///Users/alex/obsidian/parasidian/note.md#L12-L20",
        path: "/Users/alex/obsidian/parasidian/note.md",
      },
      source: { terminal: "t1", machine: null, cwd: "/Users/alex", pane: null, tab: null, space: null },
    },
    { homeDir: "/Users/alex" },
  );
  assert.equal(withLineAnchor?.subpath, null);

  // Local file://<hostname>/... where Herdr leaves link.path null
  const hostOsc8 = extractClickPathSpec(
    {
      link: {
        kind: "file",
        raw: "file://alex-mbp.local/Users/alex/obsidian/parasidian/Personal/E-ink%20Tablets/note.md",
        path: null,
      },
      source: { terminal: "t1", machine: null, cwd: "/Users/alex", pane: null, tab: null, space: null },
    },
    { homeDir: "/Users/alex" },
  );
  assert.equal(hostOsc8?.candidatePath, "/Users/alex/obsidian/parasidian/Personal/E-ink Tablets/note.md");

  // Local plain relative path with :line:col when path is null
  const relWithLine = extractClickPathSpec(
    {
      link: {
        kind: "file",
        raw: "requirements/must-haves.md:14:3",
        path: null,
        line: 14,
        column: 3,
      },
      source: {
        terminal: "t1",
        machine: null,
        cwd: "/Users/alex/obsidian/parasidian/Personal/E-ink Tablets",
        pane: null,
        tab: null,
        space: null,
      },
    },
    { homeDir: "/Users/alex" },
  );
  assert.equal(
    relWithLine?.candidatePath,
    "/Users/alex/obsidian/parasidian/Personal/E-ink Tablets/requirements/must-haves.md",
  );

  // Remote SSH path with tilde and line anchor
  const remoteTilde = extractClickPathSpec(
    {
      link: {
        kind: "file",
        raw: "~/obsidian/parasidian/Paradigma/Company/hetzner-billing-20-oct.md#L5",
        path: null,
        line: 5,
      },
      source: {
        terminal: "hetzner/t9",
        machine: "hetzner-devbox",
        cwd: "/home/alex/projects/paradigma",
        pane: null,
        tab: null,
        space: null,
      },
    },
    { homeDir: "/Users/alex" },
  );
  assert.equal(remoteTilde?.isRemote, true);
  assert.equal(remoteTilde?.candidatePath, "~/obsidian/parasidian/Paradigma/Company/hetzner-billing-20-oct.md");

  // Non-file link is ignored
  assert.equal(
    extractClickPathSpec(
      { link: { kind: "url", raw: "https://obsidian.md", url: "https://obsidian.md" }, source: {} },
      { homeDir: "/Users/alex" },
    ),
    null,
  );
});

test("buildObsidianOpenUri encodes vault ID, path slashes, spaces, Unicode, and optional subpath", () => {
  assert.equal(
    buildObsidianOpenUri({
      vaultId: "d6bb2be2f9a24a07",
      relativePath: "Personal/E-ink Tablets/requirements/must-haves.md",
    }),
    "obsidian://open?vault=d6bb2be2f9a24a07&file=Personal%2FE-ink%20Tablets%2Frequirements%2Fmust-haves.md",
  );
  assert.equal(
    buildObsidianOpenUri({
      vaultId: "d6bb2be2f9a24a07",
      relativePath: "Notes/Café & Résumé.md",
      subpath: "Top Picks",
    }),
    "obsidian://open?vault=d6bb2be2f9a24a07&file=Notes%2FCaf%C3%A9%20%26%20R%C3%A9sum%C3%A9.md%23Top%20Picks",
  );
});

test("findRemoteVaultCandidates maps synced remote Linux/macOS vault paths cleanly and rejects escapes", () => {
  const vaults = [
    { id: "v_main", path: "/Users/alex/obsidian/parasidian", realPath: "/Users/alex/obsidian/parasidian", name: "parasidian", open: true, ts: 200 },
    { id: "v_sub", path: "/Users/alex/obsidian/notes", realPath: "/Users/alex/obsidian/notes", name: "notes", open: false, ts: 100 },
  ];

  const c1 = findRemoteVaultCandidates("/home/alex/obsidian/parasidian/Personal/E-ink Tablets/must-haves.md", vaults);
  assert.equal(c1.length, 1);
  assert.equal(c1[0].vault.id, "v_main");
  assert.equal(c1[0].relativePath, "Personal/E-ink Tablets/must-haves.md");
  assert.equal(c1[0].localCandidatePath, "/Users/alex/obsidian/parasidian/Personal/E-ink Tablets/must-haves.md");

  const c2 = findRemoteVaultCandidates("~/obsidian/parasidian/Paradigma/billing.md", vaults);
  assert.equal(c2[0].localCandidatePath, "/Users/alex/obsidian/parasidian/Paradigma/billing.md");

  // Sibling prefix collision on remote machine
  assert.deepEqual(
    findRemoteVaultCandidates("/home/alex/obsidian/parasidian-backup/note.md", vaults),
    [],
  );

  // .obsidian internal file on remote machine
  assert.deepEqual(
    findRemoteVaultCandidates("/home/alex/obsidian/parasidian/.obsidian/workspace.json", vaults),
    [],
  );

  // .. traversal escaping vault on remote machine
  assert.deepEqual(
    findRemoteVaultCandidates("/home/alex/obsidian/parasidian/../../.ssh/id_rsa", vaults),
    [],
  );
});

test("resolveObsidianClick end-to-end against real temp filesystem (symlinks, spaces, Unicode, nested vaults, assets, folders, remote sync, adversarial pass-through)", async () => {
  const tmpRoot = fs.realpathSync.native(fs.mkdtempSync(path.join(os.tmpdir(), "obsidian-link-test-")));
  try {
    const homeDir = path.join(tmpRoot, "home");
    const vaultRoot = path.join(homeDir, "obsidian", "parasidian");
    const nestedVaultRoot = path.join(vaultRoot, "SubVault");
    const siblingBackup = path.join(homeDir, "obsidian", "parasidian-backup");
    const externalRepo = path.join(homeDir, "GitHub", "paradigma");
    const realSymlinkTargetVault = path.join(tmpRoot, "external-drive", "synced-vault");
    const symlinkedVaultEntry = path.join(homeDir, "vault-symlink");

    fs.mkdirSync(path.join(vaultRoot, "Personal", "E-ink Tablets", "requirements"), { recursive: true });
    fs.mkdirSync(path.join(vaultRoot, "Notes"), { recursive: true });
    fs.mkdirSync(path.join(vaultRoot, ".obsidian", "plugins", "demo"), { recursive: true });
    fs.mkdirSync(path.join(vaultRoot, "scripts"), { recursive: true });
    fs.mkdirSync(nestedVaultRoot, { recursive: true });
    fs.mkdirSync(siblingBackup, { recursive: true });
    fs.mkdirSync(externalRepo, { recursive: true });
    fs.mkdirSync(realSymlinkTargetVault, { recursive: true });
    fs.symlinkSync(realSymlinkTargetVault, symlinkedVaultEntry);

    const notePath = path.join(vaultRoot, "Personal", "E-ink Tablets", "requirements", "must-haves.md");
    const canvasPath = path.join(vaultRoot, "Notes", "board.canvas");
    const basePath = path.join(vaultRoot, "Notes", "items.base");
    const pdfPath = path.join(vaultRoot, "Notes", "paper.pdf");
    const imgPath = path.join(vaultRoot, "Notes", "diagram.png");
    const unicodeNote = path.join(vaultRoot, "Notes", "Café résumé.md");
    const nestedNote = path.join(nestedVaultRoot, "inside.md");
    const obsidianInternal = path.join(vaultRoot, ".obsidian", "workspace.json");
    const obsidianPluginJs = path.join(vaultRoot, ".obsidian", "plugins", "demo", "main.js");
    const vaultScriptPy = path.join(vaultRoot, "scripts", "sync.py");
    const backupNote = path.join(siblingBackup, "secret.md");
    const repoAgentsMd = path.join(externalRepo, "AGENTS.md");
    const symlinkVaultNote = path.join(realSymlinkTargetVault, "linked.md");

    for (const file of [
      notePath,
      canvasPath,
      basePath,
      pdfPath,
      imgPath,
      unicodeNote,
      nestedNote,
      obsidianInternal,
      obsidianPluginJs,
      vaultScriptPy,
      backupNote,
      repoAgentsMd,
      symlinkVaultNote,
    ]) {
      fs.writeFileSync(file, "content\n", "utf8");
    }

    // External symlink pointing INTO vault
    const externalSymlinkToVault = path.join(tmpRoot, "shortcut.md");
    fs.symlinkSync(notePath, externalSymlinkToVault);

    // Extensionless external symlink pointing INTO vault .md
    const extensionlessSymlinkToVault = path.join(tmpRoot, "quick-note");
    fs.symlinkSync(notePath, extensionlessSymlinkToVault);

    // Symlink INSIDE vault pointing OUTSIDE vault (must NOT open in Obsidian)
    const escapingSymlink = path.join(vaultRoot, "Notes", "escape-agents.md");
    fs.symlinkSync(repoAgentsMd, escapingSymlink);

    const obsidianJson = {
      vaults: {
        id_parasidian: { path: vaultRoot, ts: 200, open: true },
        id_nested: { path: nestedVaultRoot, ts: 150, open: false },
        id_symvault: { path: symlinkedVaultEntry, ts: 100, open: false },
      },
    };
    const deps = makeRealFsDeps(homeDir, obsidianJson, "macos");
    const localSrc = { terminal: "t1", machine: null, cwd: homeDir, pane: "p1", tab: "tb1", space: "s1" };

    // 1. Standard vault markdown note with spaces
    const rNote = await resolveObsidianClick(
      { link: { kind: "file", raw: notePath, path: notePath }, source: localSrc },
      deps,
    );
    assert.equal(
      rNote?.uri,
      "obsidian://open?vault=id_parasidian&file=Personal%2FE-ink%20Tablets%2Frequirements%2Fmust-haves.md",
    );

    // 2. Supported vault assets (.canvas, .base, .pdf, .png) + Unicode
    for (const [assetPath, expectedFile] of [
      [canvasPath, "Notes%2Fboard.canvas"],
      [basePath, "Notes%2Fitems.base"],
      [pdfPath, "Notes%2Fpaper.pdf"],
      [imgPath, "Notes%2Fdiagram.png"],
      [unicodeNote, encodeURIComponent("Notes/Café résumé.md")],
    ]) {
      const res = await resolveObsidianClick(
        { link: { kind: "file", raw: assetPath, path: assetPath }, source: localSrc },
        deps,
      );
      assert.equal(res?.uri, `obsidian://open?vault=id_parasidian&file=${expectedFile}`);
    }

    // 3. Nested vault chooses inner vault ID (longest prefix)
    const rNested = await resolveObsidianClick(
      { link: { kind: "file", raw: nestedNote, path: nestedNote }, source: localSrc },
      deps,
    );
    assert.equal(rNested?.uri, "obsidian://open?vault=id_nested&file=inside.md");

    // 4. Vault registered via symlink works whether clicked through symlink OR real path
    const viaSymlink = path.join(symlinkedVaultEntry, "linked.md");
    const rSym1 = await resolveObsidianClick(
      { link: { kind: "file", raw: viaSymlink, path: viaSymlink }, source: localSrc },
      deps,
    );
    assert.equal(rSym1?.uri, "obsidian://open?vault=id_symvault&file=linked.md");
    const rSym2 = await resolveObsidianClick(
      { link: { kind: "file", raw: symlinkVaultNote, path: symlinkVaultNote }, source: localSrc },
      deps,
    );
    assert.equal(rSym2?.uri, "obsidian://open?vault=id_symvault&file=linked.md");

    // 5. External symlinks pointing into a vault resolve into that vault
    const rExtSym = await resolveObsidianClick(
      { link: { kind: "file", raw: externalSymlinkToVault, path: externalSymlinkToVault }, source: localSrc },
      deps,
    );
    assert.equal(
      rExtSym?.uri,
      "obsidian://open?vault=id_parasidian&file=Personal%2FE-ink%20Tablets%2Frequirements%2Fmust-haves.md",
    );
    const rExtSymNoExt = await resolveObsidianClick(
      { link: { kind: "file", raw: extensionlessSymlinkToVault, path: extensionlessSymlinkToVault }, source: localSrc },
      deps,
    );
    assert.equal(
      rExtSymNoExt?.uri,
      "obsidian://open?vault=id_parasidian&file=Personal%2FE-ink%20Tablets%2Frequirements%2Fmust-haves.md",
    );

    // 6. Extensionless wikilink-style note path resolves to .md
    const noExtPath = notePath.slice(0, -3);
    const rNoExt = await resolveObsidianClick(
      { link: { kind: "file", raw: noExtPath, path: null }, source: localSrc },
      deps,
    );
    assert.equal(
      rNoExt?.uri,
      "obsidian://open?vault=id_parasidian&file=Personal%2FE-ink%20Tablets%2Frequirements%2Fmust-haves.md",
    );

    // 7. Plain path with %20 encoding (not file://) still resolves cleanly
    const pctPlain = path.join(vaultRoot, "Personal", "E-ink%20Tablets", "requirements", "must-haves.md");
    const rPctPlain = await resolveObsidianClick(
      { link: { kind: "file", raw: pctPlain, path: null }, source: localSrc },
      deps,
    );
    assert.equal(
      rPctPlain?.uri,
      "obsidian://open?vault=id_parasidian&file=Personal%2FE-ink%20Tablets%2Frequirements%2Fmust-haves.md",
    );

    // 8. Plain path with :line / #L5 opens the note cleanly (no broken filename)
    const rLine = await resolveObsidianClick(
      {
        link: { kind: "file", raw: `${notePath}:18:4`, path: notePath, line: 18, column: 4 },
        source: localSrc,
      },
      deps,
    );
    assert.equal(
      rLine?.uri,
      "obsidian://open?vault=id_parasidian&file=Personal%2FE-ink%20Tablets%2Frequirements%2Fmust-haves.md",
    );

    // 9. Remote SSH terminal maps synced vault path to local vault and verifies local existence
    const remoteSrc = {
      terminal: "hetzner/t2",
      machine: "hetzner-devbox",
      cwd: "/home/alex/obsidian/parasidian/Personal",
      pane: "p2",
      tab: "tb2",
      space: "s2",
    };
    const rRemoteAbs = await resolveObsidianClick(
      {
        link: {
          kind: "file",
          raw: "file://hetzner-devbox/home/alex/obsidian/parasidian/Personal/E-ink%20Tablets/requirements/must-haves.md",
          path: null,
        },
        source: remoteSrc,
      },
      deps,
    );
    assert.equal(rRemoteAbs?.remoteMapped, true);
    assert.equal(
      rRemoteAbs?.uri,
      "obsidian://open?vault=id_parasidian&file=Personal%2FE-ink%20Tablets%2Frequirements%2Fmust-haves.md",
    );

    const rRemoteRel = await resolveObsidianClick(
      {
        link: { kind: "file", raw: "E-ink Tablets/requirements/must-haves.md:9", path: null, line: 9 },
        source: remoteSrc,
      },
      deps,
    );
    assert.equal(
      rRemoteRel?.uri,
      "obsidian://open?vault=id_parasidian&file=Personal%2FE-ink%20Tablets%2Frequirements%2Fmust-haves.md",
    );

    // Remote nonexistent note MUST pass (no false positive)
    const rRemoteMissing = await resolveObsidianClick(
      {
        link: { kind: "file", raw: "/home/alex/obsidian/parasidian/Personal/does-not-exist.md", path: null },
        source: remoteSrc,
      },
      deps,
    );
    assert.equal(rRemoteMissing, null);

    // 10. STRICT PASS-THROUGH INVARIANTS (must all return null -> "pass")
    const mustPassCases = [
      // Repo markdown outside vault
      { link: { kind: "file", raw: repoAgentsMd, path: repoAgentsMd }, source: localSrc },
      // Sibling prefix collision
      { link: { kind: "file", raw: backupNote, path: backupNote }, source: localSrc },
      // .. traversal escaping vault
      {
        link: { kind: "file", raw: `${vaultRoot}/../parasidian-backup/secret.md`, path: null },
        source: localSrc,
      },
      // Symlink inside vault pointing outside vault
      { link: { kind: "file", raw: escapingSymlink, path: escapingSymlink }, source: localSrc },
      // .obsidian internals
      { link: { kind: "file", raw: obsidianInternal, path: obsidianInternal }, source: localSrc },
      { link: { kind: "file", raw: obsidianPluginJs, path: obsidianPluginJs }, source: localSrc },
      // Unsupported code file inside vault (.py)
      { link: { kind: "file", raw: vaultScriptPy, path: vaultScriptPy }, source: localSrc },
      // Vault folder directory (must pass to Finder, not trigger Obsidian "File not found")
      {
        link: {
          kind: "file",
          raw: path.join(vaultRoot, "Personal", "E-ink Tablets", "requirements"),
          path: path.join(vaultRoot, "Personal", "E-ink Tablets", "requirements"),
        },
        source: localSrc,
      },
      // Vault root itself
      { link: { kind: "file", raw: vaultRoot, path: vaultRoot }, source: localSrc },
      // Nonexistent note inside vault
      {
        link: { kind: "file", raw: path.join(vaultRoot, "Notes", "ghost.md"), path: null },
        source: localSrc,
      },
    ];
    for (const click of mustPassCases) {
      const res = await resolveObsidianClick(click, deps);
      assert.equal(res, null, `Expected pass-through for ${click.link.raw}, got ${JSON.stringify(res)}`);
    }

    // 11. Missing obsidian.json gracefully passes everything
    const missingDeps = makeRealFsDeps(homeDir, null, "macos");
    assert.equal(
      await resolveObsidianClick(
        { link: { kind: "file", raw: notePath, path: notePath }, source: localSrc },
        missingDeps,
      ),
      null,
    );

    // 12. Fast-path check: non-Obsidian extension performs ZERO filesystem probes
    let probeCalls = 0;
    const countingDeps = {
      ...deps,
      realpath: async (p) => {
        probeCalls += 1;
        return deps.realpath(p);
      },
      isRegularFile: async (p) => {
        probeCalls += 1;
        return deps.isRegularFile(p);
      },
    };
    const rCode = await resolveObsidianClick(
      { link: { kind: "file", raw: vaultScriptPy, path: vaultScriptPy }, source: localSrc },
      countingDeps,
    );
    assert.equal(rCode, null);
    assert.equal(probeCalls, 0);
    assert.equal(OBSIDIAN_SUPPORTED_EXTENSIONS.has("md"), true);
    assert.equal(OBSIDIAN_SUPPORTED_EXTENSIONS.has("py"), false);

    // 13. Directory with sibling folder-note (requirements/ + requirements.md) still passes directory to Finder
    const siblingFolderNote = path.join(vaultRoot, "Personal", "E-ink Tablets", "requirements.md");
    fs.writeFileSync(siblingFolderNote, "folder note\n", "utf8");
    const rDirWithSiblingNote = await resolveObsidianClick(
      {
        link: {
          kind: "file",
          raw: path.join(vaultRoot, "Personal", "E-ink Tablets", "requirements"),
          path: path.join(vaultRoot, "Personal", "E-ink Tablets", "requirements"),
        },
        source: localSrc,
      },
      deps,
    );
    assert.equal(rDirWithSiblingNote, null);

    // 14. Percent-encoded UTF-8 file:// URI + NFD vs NFC vault path normalization
    const encodedUtf8Uri = `file://${encodeURI(unicodeNote)}#Section%20One`;
    const rUtf8Uri = await resolveObsidianClick(
      { link: { kind: "file", raw: encodedUtf8Uri, path: null }, source: localSrc },
      deps,
    );
    assert.equal(
      rUtf8Uri?.uri,
      `obsidian://open?vault=id_parasidian&file=${encodeURIComponent("Notes/Café résumé.md#Section One")}`,
    );

    const nfdMatch = matchVaultByPath(
      "/Users/alex/obsidian/Cafe\u0301/Notes/re\u0301sume\u0301.md",
      [{ id: "v_cafe", path: "/Users/alex/obsidian/Caf\u00e9", realPath: "/Users/alex/obsidian/Caf\u00e9", name: "Caf\u00e9" }],
    );
    assert.equal(nfdMatch?.vault.id, "v_cafe");
    assert.equal(nfdMatch?.relativePath, "Notes/r\u00e9sum\u00e9.md");

    // 15. Two vaults with identical folder basename disambiguate cleanly by vaultId
    const dupVaultA = path.join(homeDir, "work", "notes");
    const dupVaultB = path.join(homeDir, "personal", "notes");
    fs.mkdirSync(dupVaultA, { recursive: true });
    fs.mkdirSync(dupVaultB, { recursive: true });
    const dupNoteA = path.join(dupVaultA, "work-only.md");
    const dupNoteB = path.join(dupVaultB, "personal-only.md");
    fs.writeFileSync(dupNoteA, "a\n", "utf8");
    fs.writeFileSync(dupNoteB, "b\n", "utf8");
    const dupDeps = makeRealFsDeps(
      homeDir,
      {
        vaults: {
          id_work_notes: { path: dupVaultA, ts: 500, open: true },
          id_personal_notes: { path: dupVaultB, ts: 100, open: false },
        },
      },
      "macos",
    );
    const rDupLocalB = await resolveObsidianClick(
      { link: { kind: "file", raw: dupNoteB, path: dupNoteB }, source: localSrc },
      dupDeps,
    );
    assert.equal(rDupLocalB?.uri, "obsidian://open?vault=id_personal_notes&file=personal-only.md");
    const rDupRemoteB = await resolveObsidianClick(
      { link: { kind: "file", raw: "/home/alex/sync/notes/personal-only.md", path: null }, source: remoteSrc },
      dupDeps,
    );
    assert.equal(rDupRemoteB?.uri, "obsidian://open?vault=id_personal_notes&file=personal-only.md");
  } finally {
    fs.rmSync(tmpRoot, { recursive: true, force: true });
  }
});

test("createObsidianLinkHandler enforces handled/pass contract, error fallback, and headless platform inference", async () => {
  assert.equal(inferPlatform("macos", "/home/alex"), "macos");
  assert.equal(inferPlatform(null, "/Users/alex"), "macos");
  assert.equal(inferPlatform(null, "/home/alex"), "linux");

  const openedUris = [];
  const config = JSON.stringify({
    vaults: { v1: { path: "/Users/alex/obsidian/parasidian", ts: 1, open: true } },
  });
  const baseDeps = {
    getHome: () => "/Users/alex",
    getPlatform: () => null, // headless link handler where window() can be null
    readTextFile: async () => config,
    realpath: async (p) => p,
    isRegularFile: async (p) => p.endsWith(".md"),
    openUri: async (uri, platform) => {
      openedUris.push({ uri, platform });
      return true;
    },
  };

  const handler = createObsidianLinkHandler(baseDeps);

  // Vault file -> "handled"
  const r1 = await handler({
    link: {
      kind: "file",
      raw: "/Users/alex/obsidian/parasidian/note.md",
      path: "/Users/alex/obsidian/parasidian/note.md",
    },
    source: { terminal: "t1", machine: null, cwd: "/Users/alex" },
  });
  assert.equal(r1, "handled");
  assert.deepEqual(openedUris, [
    { uri: "obsidian://open?vault=v1&file=note.md", platform: "macos" },
  ]);

  // Non-vault file -> "pass" and zero openUri calls
  const r2 = await handler({
    link: { kind: "file", raw: "/Users/alex/GitHub/repo/AGENTS.md", path: "/Users/alex/GitHub/repo/AGENTS.md" },
    source: { terminal: "t1", machine: null, cwd: "/Users/alex/GitHub/repo" },
  });
  assert.equal(r2, "pass");
  assert.equal(openedUris.length, 1);

  // If openUri fails (e.g., Obsidian uninstalled -> non-zero exit) -> "pass"
  const failOpen = createObsidianLinkHandler({ ...baseDeps, openUri: async () => false });
  assert.equal(
    await failOpen({
      link: { kind: "file", raw: "/Users/alex/obsidian/parasidian/note.md", path: "/Users/alex/obsidian/parasidian/note.md" },
      source: { terminal: "t1", machine: null, cwd: "/Users/alex" },
    }),
    "pass",
  );

  // If readTextFile throws -> never crashes, returns "pass"
  const throwingRead = createObsidianLinkHandler({
    ...baseDeps,
    readTextFile: async () => {
      throw new Error("EACCES");
    },
  });
  assert.equal(
    await throwingRead({
      link: { kind: "file", raw: "/Users/alex/obsidian/parasidian/note.md", path: "/Users/alex/obsidian/parasidian/note.md" },
      source: { terminal: "t1", machine: null, cwd: "/Users/alex" },
    }),
    "pass",
  );

  // Windows returns "pass" without calling openUri
  let winOpened = false;
  const winHandler = createObsidianLinkHandler({
    ...baseDeps,
    getPlatform: () => "windows",
    openUri: async () => {
      winOpened = true;
      return true;
    },
  });
  assert.equal(
    await winHandler({
      link: { kind: "file", raw: "/Users/alex/obsidian/parasidian/note.md", path: "/Users/alex/obsidian/parasidian/note.md" },
      source: { terminal: "t1", machine: null, cwd: "/Users/alex" },
    }),
    "pass",
  );
  assert.equal(winOpened, false);
});

test("link.js static boundary check: exports handleLink and uses zero shell interpolation", () => {
  const linkSource = fs.readFileSync(
    path.resolve(import.meta.dirname, "../../herdr/mods/session-sidebar/link.js"),
    "utf8",
  );
  assert.match(linkSource, /export\s+(?:async\s+function|const)\s+handleLink\b/);
  assert.doesNotMatch(linkSource, /\b(?:sh|bash|zsh)\b/);
});
