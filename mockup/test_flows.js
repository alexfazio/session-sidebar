#!/usr/bin/env node
"use strict";

const fs = require("node:fs");
const path = require("node:path");
const { pathToFileURL } = require("node:url");

function loadPuppeteer() {
  for (const mod of ["puppeteer-core", "puppeteer"]) {
    try {
      return require(mod);
    } catch (_) {
      // Try next candidate
    }
  }
  console.error(
    "Error: neither puppeteer-core nor puppeteer could be resolved. Set NODE_PATH to a directory containing puppeteer-core."
  );
  process.exit(2);
}

function resolveChromePath() {
  if (process.env.CHROME_PATH && fs.existsSync(process.env.CHROME_PATH)) {
    return process.env.CHROME_PATH;
  }
  const candidates = [
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    "/Applications/Chromium.app/Contents/MacOS/Chromium",
    "/usr/bin/google-chrome",
    "/usr/bin/chromium",
    "/usr/bin/chromium-browser",
  ];
  for (const candidate of candidates) {
    if (fs.existsSync(candidate)) {
      return candidate;
    }
  }
  console.error(
    "Error: Chrome/Chromium executable not found. Set CHROME_PATH to a Chromium-based browser binary."
  );
  process.exit(2);
}

async function main() {
  const puppeteer = loadPuppeteer();
  const executablePath = resolveChromePath();

  const mockupDir = __dirname;
  const htmlPath = path.join(mockupDir, "session-sidebar-mockup.html");
  const flowsPath = path.join(mockupDir, "interaction-test-flows.js");

  if (!fs.existsSync(htmlPath)) {
    throw new Error(`Missing mockup HTML: ${htmlPath}`);
  }
  if (!fs.existsSync(flowsPath)) {
    throw new Error(`Missing interaction test flows: ${flowsPath}`);
  }

  const { harness, flows } = (0, eval)(fs.readFileSync(flowsPath, "utf8"));
  const flowEntries = Object.entries(flows);

  const browser = await puppeteer.launch({
    executablePath,
    headless: "new",
    args: ["--no-sandbox", "--disable-setuid-sandbox"],
  });

  let passed = 0;
  let failed = 0;

  try {
    const page = await browser.newPage();
    await page.setViewport({ width: 1087, height: 900, deviceScaleFactor: 1 });
    await page.goto(pathToFileURL(htmlPath).href, { waitUntil: "load" });

    globalThis.rtab = {
      async run(fn, opts) {
        const args = (opts && opts.args) || [];
        return fn({ page }, ...args);
      },
    };

    const runFlow = (0, eval)(harness);

    for (const [name, body] of flowEntries) {
      const result = await runFlow(body, 200);
      const ok = result.fails.length === 0 && result.errors.length === 0;
      if (ok) {
        passed += 1;
        console.log(`PASS  ${name}`);
      } else {
        failed += 1;
        console.error(`FAIL  ${name}`);
        for (const f of result.fails) {
          console.error(`  fail:  ${f}`);
        }
        for (const e of result.errors) {
          console.error(`  error: ${e}`);
        }
      }
    }
  } finally {
    delete globalThis.rtab;
    await browser.close();
  }

  console.log(`\nMockup flows: ${passed}/${flowEntries.length} passed, ${failed} failed.`);
  if (failed > 0 || passed !== 16) {
    process.exit(1);
  }
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : String(err));
  process.exit(1);
});
