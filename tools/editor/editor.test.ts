// tools/editor/editor.test.ts — the reference email editor
// (examples/editor/, `just email-editor-build`) mounted in the pinned
// Chromium, served by tools/editor/serve.ts.
//
// The editor lists every reference email in its sidebar; each one,
// selected there, previews in the editor's page frame as the message's
// HTML (its images loaded from the bytes the render published), and the
// preview the editor holds for it carries the message's text part. A
// rebuild reaches the open editor over its hot-reload channel and swaps
// the bundle in place, keeping the selected story; a failed build sends
// the compiler's output instead.
//
// The reference emails' names are read from examples/reference_set.nim
// (the `entry(...)` calls of `referenceEmails`), not from the bundle, so a
// story the workspace dropped is a failure here. The headless workspace
// test (tests/t7_editor_workspace.nim) checks the same previews against
// the stories' own renders, on C and JS.
//
// Needs build/email-editor/ (`just test-email-editor` builds it first).

import { after, before, describe, it } from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import type { Browser, Page } from "playwright-core";
import { launchChromium } from "../web/static_page.ts";
import {
  defaultOptions,
  type EditorServer,
  sseEvent,
  startEditorServer,
} from "./serve.ts";

const scriptDir = dirname(new URL(import.meta.url).pathname);
const repoRoot = resolve(scriptDir, "..", "..");

/** The reference emails' names, in the reference set's order. */
function referenceNames(): string[] {
  const src = readFileSync(join(repoRoot, "examples", "reference_set.nim"), "utf8");
  const body = src.slice(src.indexOf("proc referenceEmails*()"));
  return [...body.matchAll(/entry\("([A-Za-z0-9]+)"/g)].map((m) => m[1] ?? "");
}

interface Preview {
  status: string;
  group: string;
  name: string;
  title: string;
  html: string;
  text: string;
}

interface Group {
  name: string;
  items: { group: string; name: string; kind: string }[];
}

/** The page's `__isonimEmailEditor` handle (examples/editor/main.nim). */
async function current(page: Page): Promise<Preview> {
  return (await page.evaluate(
    "globalThis.__isonimEmailEditor.current()",
  )) as Preview;
}

/** A started server's events on /__isonim/hmr, until `want` arrives. */
async function nextEvent(url: string, want: string): Promise<string> {
  const res = await fetch(new URL("/__isonim/hmr", url));
  assert.equal(res.headers.get("content-type"), "text/event-stream");
  const reader = res.body!.getReader();
  let seen = "";
  try {
    for (;;) {
      const { value, done } = await reader.read();
      if (done) return seen;
      seen += new TextDecoder().decode(value);
      if (seen.includes(`event: ${want}\n`) && seen.endsWith("\n\n")) return seen;
    }
  } finally {
    await reader.cancel();
  }
}

/** A root with the two watched directories, for the rebuild tests. */
function watchedRoot(): string {
  const root = mkdtempSync(join(tmpdir(), "email-editor-"));
  mkdirSync(join(root, "src"));
  mkdirSync(join(root, "examples"));
  return root;
}

describe("the reference email editor", () => {
  const names = referenceNames();
  let server: EditorServer;
  let browser: Browser;
  let page: Page;
  const pageErrors: string[] = [];

  before(async () => {
    server = await startEditorServer({ ...defaultOptions(), port: 0, watch: false });
    browser = await launchChromium();
    page = await browser.newPage({ viewport: { width: 1400, height: 900 } });
    page.on("pageerror", (e) => pageErrors.push(e.message));
    await page.goto(server.url);
    await page.waitForFunction("globalThis.__isonimEmailEditor !== undefined");
  });

  after(async () => {
    await browser?.close();
    await server?.close();
  });

  it("serves the page, the bundle and the hot-reload channel only", async () => {
    const pageRes = await fetch(server.url);
    assert.equal(pageRes.status, 200);
    assert.match(await pageRes.text(), /<script src="email_editor\.js">/);
    const js = await fetch(new URL("/email_editor.js?build=3&hot=1", server.url));
    assert.equal(js.status, 200);
    assert.match(js.headers.get("content-type") ?? "", /javascript/);
    assert.equal((await fetch(new URL("/x.test/a/b.png", server.url))).status, 404);
    assert.equal(
      (await fetch(server.url, { method: "POST", body: "x" })).status,
      405,
    );
  });

  it("lists every reference email in its sidebar", async () => {
    assert.ok(names.length > 0, "no reference emails found in the source");
    const groups = (await page.evaluate(
      "globalThis.__isonimEmailEditor.stories()",
    )) as Group[];
    assert.deepEqual(
      groups.map((g) => g.name),
      ["reference"],
    );
    assert.deepEqual(
      groups[0]?.items.map((i) => i.name),
      names,
    );
    await page.click('[aria-label="Toggle reference stories"]');
    for (const name of names)
      assert.equal(
        await page.locator(`[data-story-row="reference/${name}"]`).count(),
        1,
        `${name} has no sidebar row`,
      );
  });

  it("opens on the first reference email", async () => {
    const p = await current(page);
    assert.equal(p.status, "ppsRendered");
    assert.equal(p.name, names[0]);
  });

  it("previews every story selected from the sidebar: its HTML and its text part", async () => {
    for (const name of names) {
      await page.click(`[data-story-row="reference/${name}"]`);
      await page.waitForFunction(
        `globalThis.__isonimEmailEditor.current().name === ${JSON.stringify(name)}`,
      );
      const p = await current(page);
      assert.equal(p.status, "ppsRendered", name);
      assert.equal(p.group, "reference", name);
      assert.ok(p.html.startsWith("<!doctype html>"), `${name}: not a message`);
      assert.ok(p.text.trim().length > 0, `${name}: no text part`);
      const title = /<title>([^<]*)<\/title>/.exec(p.html)?.[1] ?? "";
      assert.ok(title.length > 0, `${name}: the message has no title`);
      // The page frame shows that message, its published images loaded.
      const frame = await page.waitForFunction(
        `(() => {
          const f = document.querySelector("iframe[data-page-project-frame]");
          const d = f && f.contentDocument;
          if (!d || !d.body || d.title !== ${JSON.stringify(decodeTitle(title))}) return null;
          const inlined = Array.from(d.images).filter((i) => i.src.startsWith("data:"));
          if (!inlined.every((i) => i.complete)) return null;
          return {
            words: d.body.innerText.trim().length,
            inlined: inlined.length,
            drawn: inlined.filter((i) => i.naturalWidth > 0).length,
          };
        })()`,
        undefined,
        { timeout: 30_000 },
      );
      const shown = (await frame.jsonValue()) as {
        words: number;
        inlined: number;
        drawn: number;
      };
      assert.ok(shown.words > 0, `${name}: the frame shows no text`);
      assert.equal(shown.drawn, shown.inlined, `${name}: an inlined image did not load`);
    }
    assert.deepEqual(pageErrors, []);
  });

  it("swaps a rebuilt bundle into the open editor, keeping the selected story", async () => {
    const root = watchedRoot();
    const watched = await startEditorServer({
      ...defaultOptions(),
      root,
      port: 0,
      build: ["true"],
      debounceMs: 50,
    });
    try {
      const p2 = await browser.newPage({ viewport: { width: 1400, height: 900 } });
      const errors: string[] = [];
      p2.on("pageerror", (e) => errors.push(e.message));
      await p2.goto(watched.url);
      await p2.waitForFunction("globalThis.__isonimEmailEditor !== undefined");
      const last = names[names.length - 1] ?? "";
      await p2.click('[aria-label="Toggle reference stories"]');
      await p2.click(`[data-story-row="reference/${last}"]`);
      await p2.waitForFunction(
        `globalThis.__isonimEmailEditor.current().name === ${JSON.stringify(last)}`,
      );
      // The rebuilt bundle re-runs the entry point, which installs a new
      // handle: mark this one to tell them apart.
      await p2.evaluate("globalThis.__isonimEmailEditor.before = true");
      const swapped = p2.waitForResponse(/\/email_editor\.js\?build=1&hot=/);
      writeFileSync(join(root, "examples", "changed.nim"), "discard\n");
      assert.equal((await swapped).status(), 200);
      await p2.waitForFunction(
        "globalThis.__isonimEmailEditor.before === undefined && " +
          '!document.querySelector("script[src*=\'hot=\']")',
      );
      assert.equal(
        await p2.locator("[data-isonim-unmounting]").count(),
        0,
        "the editor was mounted again instead of swapped",
      );
      const after = await current(p2);
      assert.equal(after.name, last);
      assert.equal(after.status, "ppsRendered");
      assert.deepEqual(errors, []);
      await p2.close();
    } finally {
      await watched.close();
      rmSync(root, { recursive: true, force: true });
    }
  });

  it("sends the compiler's output when a rebuild fails", async () => {
    const root = watchedRoot();
    const failing = await startEditorServer({
      ...defaultOptions(),
      root,
      port: 0,
      build: ["sh", "-c", "echo 'main.nim(3, 1) Error: undeclared identifier' >&2; exit 1"],
      debounceMs: 50,
    });
    try {
      const event = nextEvent(failing.url, "error");
      // Let the stream connect before the change.
      await new Promise((r) => setTimeout(r, 200));
      writeFileSync(join(root, "src", "broken.nim"), "x\n");
      const seen = await event;
      assert.match(seen, /event: error\ndata: main\.nim\(3, 1\) Error: undeclared identifier\n\n/);
    } finally {
      await failing.close();
      rmSync(root, { recursive: true, force: true });
    }
  });

  it("writes each line of an event's data as a field of its own", () => {
    assert.equal(sseEvent("error", "a\nb"), "event: error\ndata: a\ndata: b\n\n");
    assert.equal(sseEvent("update", "/email_editor.js?build=2"),
      "event: update\ndata: /email_editor.js?build=2\n\n");
  });
});

/** A message title as the document reports it (the serialiser escapes
 *  the five HTML characters). */
function decodeTitle(t: string): string {
  return t
    .replaceAll("&lt;", "<")
    .replaceAll("&gt;", ">")
    .replaceAll("&quot;", '"')
    .replaceAll("&#x27;", "'")
    .replaceAll("&#39;", "'")
    .replaceAll("&amp;", "&");
}
