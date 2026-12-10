// tools/capture/story_driver.test.ts — a consumer's own stories in the
// story drivers, the preview server and the capture CLI.
//
// The fixture consumer (tests/consumer/: its templates, its images and
// its story driver module, lumen_stories.nim) is built for real: the
// story and brief drivers compiled with `nim c` for its module, run, and
// served by the real preview server over HTTP. The consumer is also
// copied outside this checkout, as another repository would be, for the
// preview server's watching and source links. Without a module, the
// story driver is this repository's (built by `just email-shots-build`,
// which `just test-ts` runs first).
//
// Every build of a consumer's drivers goes to build/story-drivers/ (the
// fixture's key, which no other test uses) or to this file's scratch
// directory; the scratch directory and the server are removed in
// `after`.
// Run with:
//   node --test tools/capture/story_driver.test.ts

import { after, before, describe, it } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import {
  cpSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readdirSync,
  rmSync,
  utimesSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { delimiter, dirname, join, resolve } from "node:path";
import {
  BUILTIN,
  DRIVER_ENV,
  PATHS_ENV,
  StoryDriverError,
  buildName,
  buildStoryDrivers,
  driverBinaries,
  driverNimFlags,
  newestSource,
  resolveStoryDriver,
  takeDriverArgs,
} from "./story_driver.ts";
import {
  type BuildStatus,
  type PreviewServer,
  defaultOptions,
  startPreviewServer,
} from "../preview/server.ts";

const scriptDir = dirname(new URL(import.meta.url).pathname);
const repoRoot = resolve(scriptDir, "..", "..");
const cli = join(scriptDir, "story_driver.ts");
const consumer = join(repoRoot, "tests", "consumer");
const MODULE = join(consumer, "stories", "lumen_stories.nim");
const SRC = join(consumer, "src");
const LUMEN = ["lumenRenewal", "lumenRenewalLongNames", "lumenInvite"];
const BUILD_TIMEOUT_MS = 15 * 60_000;

/** The environment with no story driver named. */
function cleanEnv(): NodeJS.ProcessEnv {
  const env = { ...process.env };
  delete env[DRIVER_ENV];
  delete env[PATHS_ENV];
  return env;
}

function run(
  cmd: string,
  args: string[],
  env: NodeJS.ProcessEnv = cleanEnv(),
): { status: number; out: string; err: string } {
  const r = spawnSync(cmd, args, {
    cwd: repoRoot,
    env,
    encoding: "utf8",
    timeout: BUILD_TIMEOUT_MS,
    maxBuffer: 64 * 1024 * 1024,
  });
  return {
    status: r.status ?? 1,
    out: r.stdout as string,
    err: `${r.stderr as string}${r.error ? String(r.error) : ""}`,
  };
}

interface Listed {
  driver: string;
  stories: { story: string; group: string; description: string }[];
}

function listed(out: string): Listed {
  return JSON.parse(out) as Listed;
}

let scratch: string;

before(() => {
  scratch = mkdtempSync(join(tmpdir(), "story-driver-test-"));
});

after(() => {
  rmSync(scratch, { recursive: true, force: true });
});

describe("resolving a story driver module", () => {
  it("is this repository's stories when nothing names one", () => {
    assert.deepEqual(resolveStoryDriver({ env: {} }), BUILTIN);
    assert.deepEqual(driverNimFlags(BUILTIN), []);
    assert.deepEqual(driverBinaries(BUILTIN, "/r"), {
      buildStories: "/r/build/capture/build-stories",
      briefDriver: "/r/build/review/brief-driver",
    });
  });

  it("takes --driver over the environment, relative to the checkout", () => {
    const viaEnv = resolveStoryDriver({
      env: { [DRIVER_ENV]: MODULE, [PATHS_ENV]: SRC },
    });
    const viaFlag = resolveStoryDriver({
      driver: "tests/consumer/stories/lumen_stories.nim",
      paths: ["tests/consumer/src"],
      env: { [DRIVER_ENV]: "elsewhere/nothing.nim" },
      base: repoRoot,
    });
    assert.deepEqual(viaFlag, viaEnv);
    assert.equal(viaFlag.module, MODULE);
    // The module's own directory first, then the named ones.
    assert.deepEqual(viaFlag.paths, [dirname(MODULE), SRC]);
    assert.match(viaFlag.key, /^[0-9a-f]{12}$/);
    assert.deepEqual(driverNimFlags(viaFlag), [
      `-d:isonimEmailStoryDriver=${MODULE}`,
      `--path:${dirname(MODULE)}`,
      `--path:${SRC}`,
    ]);
    assert.equal(
      driverBinaries(viaFlag, "/r").buildStories,
      `/r/build/story-drivers/lumen_stories-${viaFlag.key}/build-stories`,
    );
  });

  it("splits ISONIM_EMAIL_STORY_PATHS on the path delimiter, once each", () => {
    const d = resolveStoryDriver({
      env: {
        [DRIVER_ENV]: MODULE,
        [PATHS_ENV]: [SRC, "", dirname(MODULE), SRC].join(delimiter),
      },
    });
    assert.deepEqual(d.paths, [dirname(MODULE), SRC]);
  });

  it("keys each module and set of paths apart", () => {
    const alone = resolveStoryDriver({ driver: MODULE, env: {} });
    const withSrc = resolveStoryDriver({
      driver: MODULE,
      paths: [SRC],
      env: {},
    });
    assert.notEqual(alone.key, withSrc.key);
    assert.equal(
      resolveStoryDriver({ driver: MODULE, paths: [SRC], env: {} }).key,
      withSrc.key,
    );
    assert.equal(buildName(withSrc), `lumen_stories-${withSrc.key}`);
  });

  it("refuses what is not a module, or a path that is not a directory", () => {
    const refused = (o: Parameters<typeof resolveStoryDriver>[0]) =>
      assert.throws(() => resolveStoryDriver(o), StoryDriverError);
    refused({ driver: join(consumer, "assets", "lumen-mark.png"), env: {} });
    refused({ driver: join(consumer, "stories", "missing.nim"), env: {} });
    refused({ driver: MODULE, paths: [join(consumer, "nowhere")], env: {} });
    refused({ driver: MODULE, paths: [MODULE], env: {} });
    // Paths alone name no stories.
    refused({ env: { [PATHS_ENV]: SRC } });
  });

  it("takes --driver and --driver-path out of any argument list", () => {
    assert.deepEqual(
      takeDriverArgs([
        "--list",
        "--driver",
        "m.nim",
        "out",
        "--driver-path",
        "a",
        "--driver-path",
        "b",
        "s1",
      ]),
      { driver: "m.nim", paths: ["a", "b"], rest: ["--list", "out", "s1"] },
    );
    assert.throws(() => takeDriverArgs(["--driver"]), StoryDriverError);
  });

  it("finds the newest Nim source or image, skipping dot directories", () => {
    const dir = join(scratch, "newest");
    mkdirSync(join(dir, "a", ".hidden"), { recursive: true });
    const old = new Date("2026-01-01T00:00:00Z");
    const mid = new Date("2026-02-01T00:00:00Z");
    const late = new Date("2026-03-01T00:00:00Z");
    const file = (p: string, t: Date): void => {
      writeFileSync(join(dir, p), "x");
      utimesSync(join(dir, p), t, t);
    };
    file("one.nim", old);
    file("a/two.png", mid);
    file("a/notes.md", late);
    file("a/.hidden/three.nim", late);
    assert.equal(newestSource([dir]), mid.getTime());
    assert.equal(newestSource([join(dir, "missing")]), 0);
  });
});

describe("the story drivers built for the fixture consumer", () => {
  it("lists the consumer's stories and none of this repository's", () => {
    const r = run(process.execPath, [
      cli,
      "run",
      "--driver",
      "tests/consumer/stories/lumen_stories.nim",
      "--driver-path",
      "tests/consumer/src",
      "--list",
    ]);
    assert.equal(r.status, 0, r.err);
    const l = listed(r.out);
    assert.equal(l.driver, MODULE);
    assert.deepEqual(
      l.stories.map((s) => s.story),
      LUMEN,
    );
    for (const s of l.stories) {
      assert.equal(s.group, "lumen");
      assert.ok(s.description.length > 0, s.story);
    }
  });

  it("names the module through the environment just the same", () => {
    const env = {
      ...cleanEnv(),
      [DRIVER_ENV]: MODULE,
      [PATHS_ENV]: SRC,
    };
    const r = run(process.execPath, [cli, "run", "--list"], env);
    assert.equal(r.status, 0, r.err);
    assert.deepEqual(
      listed(r.out).stories.map((s) => s.story),
      LUMEN,
    );
  });

  it("lists this repository's stories, and none of the consumer's, without one", () => {
    const r = run(process.execPath, [cli, "run", "--list"]);
    assert.equal(r.status, 0, r.err);
    const l = listed(r.out);
    assert.equal(l.driver, "");
    const names = l.stories.map((s) => s.story);
    assert.ok(names.includes("canary"), names.join(", "));
    for (const s of LUMEN) assert.ok(!names.includes(s), s);
  });

  it("refuses a consumer whose sources are not on the search path", () => {
    const r = run(process.execPath, [cli, "run", "--driver", MODULE, "--list"]);
    assert.equal(r.status, 1);
    assert.match(r.err, /build-stories failed to compile for/);
    assert.match(r.err, /lumen_notices/);
  });

  it("renders the consumer's stories for the preview, its images included", () => {
    const out = join(scratch, "preview");
    const assets = join(scratch, "derived");
    const r = run(
      process.execPath,
      [cli, "run", "--driver", MODULE, "--driver-path", SRC, "--preview", out],
      { ...cleanEnv(), ISONIM_EMAIL_DERIVED_ASSETS: assets },
    );
    assert.equal(r.status, 0, r.err);
    const manifest = JSON.parse(
      readFileSync(join(out, "manifest.json"), "utf8"),
    ) as { stories: { story: string; error?: string; html?: string }[] };
    assert.deepEqual(
      manifest.stories.map((s) => s.story),
      LUMEN,
    );
    for (const s of manifest.stories) {
      assert.equal(s.error, undefined, `${s.story}: ${s.error}`);
      const html = readFileSync(join(out, `${s.story}.html`), "utf8");
      assert.match(html, /https:\/\/x\.test\/[0-9a-f]{16}\/lumen-mark\.png/);
      assert.ok(existsSync(join(out, `${s.story}.txt`)), s.story);
    }
    assert.deepEqual(readdirSync(assets).sort(), [
      "lumen-mark-dark.png",
      "lumen-mark.png",
    ]);
  });

  it("builds the consumer's MIME and its review briefs", () => {
    const bins = buildStoryDrivers(
      resolveStoryDriver({ driver: MODULE, paths: [SRC], env: {} }),
      { log: () => {} },
    );
    const out = join(scratch, "mime");
    const built = run(bins.buildStories, [out, "lumenInvite"]);
    assert.equal(built.status, 0, built.err);
    const eml = readFileSync(join(out, "lumenInvite.eml"), "utf8");
    assert.match(eml, /^Subject: \[shots\] lumenInvite\r?$/m);
    assert.match(eml, /multipart\/alternative/);
    const briefs = join(scratch, "briefs");
    const briefed = run(bins.briefDriver, [
      "lumenInvite",
      briefs,
      "apple",
      "desktop",
      "light",
    ]);
    assert.equal(briefed.status, 0, briefed.err);
    const brief = readFileSync(
      join(briefs, "brief-apple-desktop-light.md"),
      "utf8",
    );
    assert.match(brief, /^### Expected: lumenInvite — apple/);
    assert.match(brief, /Heading "Join Northwind Design on Lumen"/);
    // A story the module does not have is refused like any other.
    const unknown = run(bins.buildStories, [join(scratch, "x"), "canary"]);
    assert.equal(unknown.status, 1);
    assert.match(unknown.err, /unknown story 'canary'/);
  });

  it("refuses a driver module at compile time when it is not an absolute .nim file", () => {
    for (const [define, reason] of [
      [
        "tests/consumer/stories/lumen_stories.nim",
        /must be an absolute path to a \.nim module/,
      ],
      [join(consumer, "stories", "missing.nim"), /names no file/],
      [join(consumer, "assets", "lumen-mark.png"), /must name a \.nim module/],
    ] as const) {
      const r = run("nim", [
        "check",
        "--hints:off",
        "--warnings:off",
        "--path:src",
        "--path:tests",
        "--path:examples",
        `-d:isonimEmailStoryDriver=${define}`,
        "tools/capture/build_stories.nim",
      ]);
      assert.notEqual(r.status, 0, define);
      assert.match(`${r.out}${r.err}`, reason, define);
    }
  });
});

describe("email-shots with a story driver module", () => {
  it("builds and briefs the consumer's stories before it captures", () => {
    const out = join(scratch, "shots");
    const r = run(process.execPath, [
      join(scriptDir, "email-shots.ts"),
      "--driver",
      "tests/consumer/stories/lumen_stories.nim",
      "--driver-path",
      "tests/consumer/src",
      "--backends",
      "a",
      "--families",
      "chromium-baseline",
      "--viewports",
      "desktop",
      "--schemes",
      "light",
      "--full",
      "--no-cache",
      "--out",
      out,
      "lumenInvite",
    ]);
    // Whether the capture itself succeeds depends on the providers this
    // machine has (their own suites cover them); the run's first steps,
    // the stories and their briefs, are the module's.
    assert.match(r.out, new RegExp(`the stories of ${MODULE}`), r.err);
    const manifest = JSON.parse(
      readFileSync(join(out, "manifest.json"), "utf8"),
    ) as { stories: { story: string }[] };
    assert.deepEqual(
      manifest.stories.map((s) => s.story),
      ["lumenInvite"],
    );
    assert.ok(existsSync(join(out, "lumenInvite.eml")));
    assert.match(
      readFileSync(
        join(out, "lumenInvite", "brief-chromium-baseline-desktop-light.md"),
        "utf8",
      ),
      /^### Expected: lumenInvite — chromium-baseline/,
    );
  });

  it("refuses a module and a binary driver together", () => {
    const both = run(process.execPath, [
      join(scriptDir, "email-shots.ts"),
      "--driver",
      MODULE,
      "--driver",
      join(repoRoot, "build", "no-such-driver"),
    ]);
    assert.equal(both.status, 2, both.err);
    assert.match(both.err, /either a binary or a MODULE\.nim/);
  });
});

describe("the preview server over a consumer in another directory", () => {
  let server: PreviewServer;
  let copy: string;
  let module: string;

  async function settled(): Promise<BuildStatus> {
    const deadline = Date.now() + BUILD_TIMEOUT_MS;
    for (;;) {
      const s = server.status();
      if (s.state !== "building") return s;
      assert.ok(Date.now() < deadline, "the preview build finishes");
      await Promise.race([
        server.nextBuild(),
        new Promise((r) => setTimeout(r, 1000)),
      ]);
    }
  }

  async function get(path: string): Promise<Response> {
    return fetch(new URL(path, server.url));
  }

  before(async () => {
    // The consumer as another repository: outside this checkout.
    copy = join(scratch, "lumen-repo");
    cpSync(consumer, copy, { recursive: true });
    module = join(copy, "stories", "lumen_stories.nim");
    server = await startPreviewServer({
      ...defaultOptions(),
      out: join(scratch, "email-preview"),
      port: 0,
      tailwind: false,
      watch: true,
      storyDriver: resolveStoryDriver({
        driver: module,
        paths: [join(copy, "src")],
        env: {},
      }),
    });
    const s = await settled();
    assert.equal(s.state, "ok", s.log);
  });

  after(async () => {
    await server?.close();
  });

  it("lists and renders the consumer's stories", async () => {
    const r = await get("/api/stories");
    assert.equal(r.status, 200);
    const body = (await r.json()) as {
      stories: { story: string; group: string; refused: boolean }[];
    };
    assert.deepEqual(
      body.stories.map((s) => s.story),
      LUMEN,
    );
    for (const s of body.stories) assert.equal(s.refused, false, s.story);
    const html = await (await get("/render?story=lumenInvite")).text();
    assert.match(html, /Join Northwind Design on Lumen/);
    const text = await (await get("/text?story=lumenRenewal")).text();
    assert.match(text, /1 March 2027/);
  });

  it("serves the consumer's own images", async () => {
    const html = await (await get("/render?story=lumenInvite")).text();
    const src = /\/x\.test\/[0-9a-f]{16}\/lumen-mark\.png/.exec(html);
    assert.ok(src !== null, "the logo points at the preview's image host");
    const img = await get(src[0]);
    assert.equal(img.status, 200);
    assert.equal(img.headers.get("content-type"), "image/png");
    assert.deepEqual(
      Buffer.from(await img.arrayBuffer()),
      readFileSync(join(copy, "assets", "lumen-mark.png")),
    );
  });

  it("reads the consumer's sources, and nothing else outside the root", async () => {
    const own = join(copy, "src", "lumen_notices.nim");
    const ok = await get(`/source?file=${encodeURIComponent(own)}&line=3`);
    assert.equal(ok.status, 200);
    assert.match(await ok.text(), /fixture consumer/);
    const elsewhere = join(scratch, "elsewhere.nim");
    writeFileSync(elsewhere, "discard\n");
    const no = await get(`/source?file=${encodeURIComponent(elsewhere)}`);
    assert.equal(no.status, 404);
  });

  it("rebuilds when the consumer's driver module changes", async () => {
    const changed = readFileSync(module, "utf8").replace(
      "A team invitation with one button that accepts it.",
      "A team invitation, edited.",
    );
    const next = server.nextBuild();
    writeFileSync(module, changed);
    await next;
    const s = await settled();
    assert.equal(s.state, "ok", s.log);
    const r = await get("/api/stories");
    const body = (await r.json()) as {
      stories: { story: string; description: string }[];
    };
    assert.equal(
      body.stories.find((x) => x.story === "lumenInvite")?.description,
      "A team invitation, edited.",
    );
  });
});
