// tools/capture/providers/browser_teardown.test.ts — a capture's
// browsers leave nothing in $TMPDIR, and a run stopped by SIGTERM or
// SIGINT closes them before it exits.
//
// Playwright launches Chromium with --disable-dev-shm-usage, so Chromium
// backs its shared memory with `.org.chromium.Chromium.XXXXXX` files it
// creates in $TMPDIR and unlinks at once; a Chromium process that dies
// between the two leaves the file there. The first test checks, while a
// capture runs, where the files Chromium holds open are: in a directory
// of the browser's own that goes with it, never in the run's $TMPDIR
// itself. The others stop a capture run (the browser-emulation provider
// under email-shots' signal teardown, its captures held open by an image
// that never loads) with a signal, and check that no browser process of
// the run is alive when it exits and that its $TMPDIR is left empty (no
// Playwright profile or artifacts directory, no shared-memory file).
//
// No test doubles: the real provider and harness with the dev shell's
// pinned Chromium (run under `nix develop`, which sets
// PLAYWRIGHT_BROWSERS_PATH). Linux only: the browsers' open files and
// processes are read from /proc. Every run here has a $TMPDIR of its
// own, so other tests running beside these are not seen. Run with:
//   node --test tools/capture/providers/browser_teardown.test.ts

import { after, before, describe, it } from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createHash } from "node:crypto";
import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  readlinkSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { BrowserEmulationProvider } from "./browser_emulation.ts";
import type { CaptureRequest, SessionCtx, StoryMessage } from "./types.ts";

const providersDir = dirname(fileURLToPath(import.meta.url));
const linux = process.platform === "linux";
const SHM = ".org.chromium.Chromium.";

// A page that holds its capture open: an image far below the fold with
// loading="lazy" never starts loading, so the provider's image wait runs
// to its timeout (5 s).
const HELD =
  '<div style="height:40000px"></div>' +
  '<img loading="lazy" width="10" height="10" alt="" ' +
  'src="https://x.test/0000000000000000/never.png">';

function message(story: string, html: string): StoryMessage {
  return { story, mime: Buffer.from(`Subject: ${story}\r\n\r\n${html}`), html };
}

function sha(m: StoryMessage): string {
  return createHash("sha256").update(m.mime).digest("hex");
}

const pids = (): number[] =>
  readdirSync("/proc")
    .filter((d) => /^\d+$/.test(d))
    .map(Number);

// Every file under `dir` some process holds open (a deleted file is
// still named, with " (deleted)" after it).
function openFilesUnder(dir: string): string[] {
  const out: string[] = [];
  for (const pid of pids()) {
    let fds: string[];
    try {
      fds = readdirSync(`/proc/${pid}/fd`);
    } catch {
      continue;
    }
    for (const fd of fds) {
      try {
        const t = readlinkSync(`/proc/${pid}/fd/${fd}`);
        if (t.startsWith(dir + "/")) out.push(t.replace(/ \(deleted\)$/, ""));
      } catch {
        // Closed meanwhile.
      }
    }
  }
  return out;
}

// The live (not zombie) processes descended from `root`: the browsers
// a run launched, and their children. (Chromium rewrites its own
// environment block for its process titles, so a browser is found by
// its ancestry, not its TMPDIR.)
function liveDescendants(root: number): number[] {
  const parent = new Map<number, number>();
  const live = new Set<number>();
  for (const pid of pids()) {
    try {
      const stat = readFileSync(`/proc/${pid}/stat`, "latin1");
      const f = stat.slice(stat.lastIndexOf(")") + 2).split(" ");
      parent.set(pid, Number(f[1]));
      if (f[0] !== "Z") live.add(pid);
    } catch {
      // Gone meanwhile.
    }
  }
  const out: number[] = [];
  for (const pid of live) {
    let p = parent.get(pid);
    while (p !== undefined && p > 1 && p !== root) p = parent.get(p);
    if (p === root) out.push(pid);
  }
  return out;
}

function alive(pid: number): boolean {
  try {
    const stat = readFileSync(`/proc/${pid}/stat`, "latin1");
    return stat.slice(stat.lastIndexOf(")") + 2)[0] !== "Z";
  } catch {
    return false;
  }
}

async function waitFor(ok: () => boolean, ms: number): Promise<boolean> {
  const t0 = Date.now();
  while (Date.now() - t0 < ms) {
    if (ok()) return true;
    await new Promise((r) => setTimeout(r, 100));
  }
  return ok();
}

let scratch = "";
before(() => {
  scratch = mkdtempSync(join(tmpdir(), "browser-teardown-test-"));
});
after(() => {
  if (scratch !== "") rmSync(scratch, { recursive: true, force: true });
});

describe("browser temp files", { skip: !linux }, () => {
  it("Chromium's shared-memory files are never in the run's $TMPDIR, and its own go with it", async () => {
    const tmp = join(scratch, "tmp-inproc");
    mkdirSync(tmp);
    const held = message("held", HELD);
    const req: CaptureRequest = {
      id: "a-chromium-baseline-chromium-mobile-light-on",
      story: held.story,
      mimeSha256: sha(held),
      provider: "browser-emulation",
      backend: "a",
      family: "chromium-baseline",
      clientId: "chromium",
      viewport: { name: "mobile", width: 375, dpr: 1 },
      scheme: "light",
      images: "on",
    };
    const ctx: SessionCtx = {
      run: "bt1",
      session: null,
      runDir: join(scratch, "run-inproc"),
      planned: [req],
      assert: false,
      cold: false,
      services: {},
    };
    mkdirSync(ctx.runDir);
    const saved = process.env.TMPDIR;
    process.env.TMPDIR = tmp;
    const provider = new BrowserEmulationProvider(process.env);
    const seen = new Set<string>();
    try {
      await provider.prepare(ctx);
      const capture = (async () => {
        for await (const r of provider.capture(
          [req],
          new Map([[sha(held), held]]),
          ctx,
        ))
          assert.equal(r.request.story, "held");
      })();
      // Sampled while the capture holds its page open.
      let done = false;
      void capture.finally(() => (done = true));
      while (!done) {
        for (const f of openFilesUnder(tmp)) if (f.includes(SHM)) seen.add(f);
        await new Promise((r) => setTimeout(r, 100));
      }
      await capture;
    } finally {
      await provider.dispose();
      if (saved === undefined) delete process.env.TMPDIR;
      else process.env.TMPDIR = saved;
    }
    assert.ok(seen.size > 0, "no shared-memory file of Chromium's was seen");
    const inTmp = [...seen].filter((f) => dirname(f) === tmp);
    assert.deepEqual(inTmp, [], "Chromium made its files in $TMPDIR itself");
    for (const f of seen)
      assert.equal(existsSync(dirname(f)), false, `${dirname(f)} outlived it`);
    assert.deepEqual(readdirSync(tmp), [], "left in $TMPDIR");
  });
});

// A capture run as email-shots runs it: the signal teardown installed
// first, then the providers assessed and the plan executed. Every
// capture is held open, on four stories at three widths, so the run is
// still capturing when the signal comes.
const CHILD = `
import { createHash } from "node:crypto";
import { assessProviders, candidateProviders, executePlan, messageMap, routeRequests } from "${providersDir}/harness.ts";
import { installSignalTeardown } from "${providersDir}/services.ts";
import { BrowserEmulationProvider } from "${providersDir}/browser_emulation.ts";
const [run, runDir] = process.argv.slice(2);
installSignalTeardown();
const HELD = ${JSON.stringify(HELD)};
const messages = ["s1", "s2", "s3", "s4"].map((story) => {
  const html = HELD + "<p>" + story + "</p>";
  return { story, mime: Buffer.from("Subject: " + story + "\\r\\n\\r\\n" + html), html };
});
const sha = (m) => createHash("sha256").update(m.mime).digest("hex");
const p = new BrowserEmulationProvider(process.env);
const spec = { stories: messages.map((m) => ({ story: m.story, mimeSha256: sha(m) })), families: ["chromium-baseline"], clients: null, backends: null,
  viewports: [{ name: "320", width: 320, dpr: 1 }, { name: "mobile", width: 375, dpr: 1 }, { name: "desktop", width: 800, dpr: 1 }], schemes: ["light"], images: ["on"] };
const { availability, services } = await assessProviders(candidateProviders([p], spec), { run, runDir }, {});
await executePlan([p], availability, routeRequests([p], availability, spec), messageMap(messages),
  { run, session: null, runDir, library: { commit: "c", dirty: false, tree_hash: "t" }, cacheRoot: runDir + "/.cache", noCache: true, assert: false, cold: false, services }, () => {});
`;

describe("a capture run stopped by a signal", { skip: !linux }, () => {
  const childScript = () => join(scratch, "run.ts");
  before(() => writeFileSync(childScript(), CHILD));

  let seq = 0;
  for (const [signal, code] of [
    ["SIGTERM", 143],
    ["SIGINT", 130],
  ] as const) {
    it(`${signal}: exits ${code} with its browsers closed and its $TMPDIR empty`, async () => {
      const run = `bt-${process.pid}-${++seq}`;
      const tmp = join(scratch, `tmp-${run}`);
      const runDir = join(scratch, `run-${run}`);
      mkdirSync(tmp);
      mkdirSync(runDir);
      // The child records, at its exit, which of its browsers are still
      // alive: its own exit listener is installed before any launch, so
      // it runs before Playwright's (which kills them).
      const probe = join(scratch, `alive-${run}.json`);
      const preload = join(scratch, `probe-${run}.mjs`);
      writeFileSync(
        preload,
        `import { readdirSync, readFileSync, writeFileSync } from "node:fs";
process.on("exit", () => {
  const parent = new Map(), live = new Set();
  for (const pid of readdirSync("/proc").filter((d) => /^\\d+$/.test(d)).map(Number)) {
    try {
      const stat = readFileSync("/proc/" + pid + "/stat", "latin1");
      const f = stat.slice(stat.lastIndexOf(")") + 2).split(" ");
      parent.set(pid, Number(f[1]));
      if (f[0] !== "Z") live.add(pid);
    } catch {}
  }
  const alive = [...live].filter((pid) => {
    let p = parent.get(pid);
    while (p !== undefined && p > 1 && p !== process.pid) p = parent.get(p);
    return p === process.pid;
  });
  writeFileSync(${JSON.stringify(probe)}, JSON.stringify(alive));
});
`,
      );
      const child = spawn(
        process.execPath,
        ["--import", preload, childScript(), run, runDir],
        {
          env: { ...process.env, TMPDIR: tmp },
          stdio: ["ignore", "ignore", "pipe"],
        },
      );
      const browsers = new Set<number>();
      let stderr = "";
      child.stderr!.on("data", (d: Buffer) => (stderr += d.toString()));
      const exit = new Promise<{ code: number | null; signal: string | null }>(
        (ok) => child.once("exit", (c, s) => ok({ code: c, signal: s })),
      );
      try {
        // Capturing: a renderer of the run's Chromium is up.
        const up = await waitFor(() => {
          if (child.exitCode !== null) return true;
          const now = liveDescendants(child.pid!);
          for (const pid of now) browsers.add(pid);
          return now.some((pid) => {
            try {
              return readFileSync(`/proc/${pid}/cmdline`, "latin1").includes(
                "--type=renderer",
              );
            } catch {
              return false;
            }
          });
        }, 120000);
        assert.ok(
          up && child.exitCode === null,
          `the run did not start capturing: ${stderr}`,
        );
        for (const pid of liveDescendants(child.pid!)) browsers.add(pid);
        child.kill(signal);
        assert.deepEqual(await exit, { code, signal: null }, stderr);
        assert.deepEqual(
          JSON.parse(readFileSync(probe, "utf8")),
          [],
          "browser processes still alive when the run exited",
        );
        assert.ok(
          await waitFor(() => ![...browsers].some(alive), 5000),
          "browser processes outlived the run",
        );
        assert.deepEqual(readdirSync(tmp), [], "left in the run's $TMPDIR");
      } finally {
        if (child.exitCode === null && child.signalCode === null)
          child.kill("SIGKILL");
        await exit;
        for (const pid of [...browsers].filter(alive))
          try {
            process.kill(pid, "SIGKILL");
          } catch {
            // Gone meanwhile.
          }
      }
    });
  }
});
