// tools/capture/story_module.test.ts — a consumer's story module through
// the capture tools: the module resolved (tools/capture/story_module.ts),
// its drivers built by `just email-shots-build` with ISONIM_EMAIL_STORIES
// set, and `just email-shots`'s CLI capturing one of its stories.
//
// The consumer is the fixture one, tests/consumer/quillmoor_stories.nim.
// Everything runs for real: `just`, the Nim compiles, the drivers, the
// capture CLI and backend a's Chromium. What a test writes goes to a
// scratch directory of its own (removed in `after`), apart from the
// drivers, which `just email-shots-build` keeps where the CLI looks for
// them, build/capture/stories-<key>/ (a directory no other test uses).
// Run with:
//   node --test tools/capture/story_module.test.ts

import { after, before, describe, it } from "node:test";
import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  realpathSync,
  rmSync,
  symlinkSync,
  utimesSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { delimiter, dirname, join, resolve } from "node:path";
import { DERIVED_ASSETS_DIR } from "./fixture_host.ts";
import {
  StoryModuleError,
  resolveStoryModule,
  storyDriversUpToDate,
  storyModuleDirs,
  storyModuleFromEnv,
  storyModuleKey,
  storyModuleNimArgs,
  storyModuleSourceDirs,
} from "./story_module.ts";

const scriptDir = dirname(new URL(import.meta.url).pathname);
const repoRoot = resolve(scriptDir, "..", "..");
const consumerDir = join(repoRoot, "tests", "consumer");
const fixtureModule = join(consumerDir, "quillmoor_stories.nim");
const BUILD_TIMEOUT_MS = 20 * 60_000;

const QUILLMOOR = [
  ["quillmoorWelcome", "onboarding"],
  ["quillmoorInvite", "onboarding"],
  ["quillmoorSignInCode", "security"],
];

interface Listed {
  story: string;
  group: string;
  description: string;
}

function list(driver: string, env: NodeJS.ProcessEnv = {}): Listed[] {
  const out = execFileSync(driver, ["--list"], {
    env: { ...process.env, ...env },
    encoding: "utf8",
  });
  return (JSON.parse(out) as { stories: Listed[] }).stories;
}

/** The environment without the story-module variables, so a developer's
 *  own setting does not leak into a test. */
function cleanEnv(extra: NodeJS.ProcessEnv = {}): NodeJS.ProcessEnv {
  const env = { ...process.env, ...extra };
  if (extra.ISONIM_EMAIL_STORIES === undefined) delete env.ISONIM_EMAIL_STORIES;
  if (extra.ISONIM_EMAIL_STORIES_PATH === undefined)
    delete env.ISONIM_EMAIL_STORIES_PATH;
  return env;
}

let scratch: string;

before(() => {
  scratch = mkdtempSync(join(tmpdir(), "isonim-email-story-module-"));
});

after(() => {
  if (scratch) rmSync(scratch, { recursive: true, force: true });
});

describe("resolving a story module", () => {
  it("resolves a relative module against the directory given", () => {
    const m = resolveStoryModule("quillmoor_stories.nim", consumerDir);
    assert.equal(m.module, realpathSync(fixtureModule));
    assert.deepEqual(m.paths, []);
    assert.equal(m.key, storyModuleKey(m.module, []));
    assert.match(m.key, /^[0-9a-f]{12}$/);
    // The same module by another route, a link, is the same module.
    const link = join(scratch, "linked.nim");
    symlinkSync(fixtureModule, link);
    assert.deepEqual(resolveStoryModule(link, "/"), m);
  });

  it("takes extra paths relative to the module, and keys on them", () => {
    const dir = join(scratch, "consumer-repo");
    mkdirSync(join(dir, "emails"), { recursive: true });
    mkdirSync(join(dir, "src"), { recursive: true });
    writeFileSync(join(dir, "emails", "stories.nim"), "");
    const bare = resolveStoryModule("emails/stories.nim", dir);
    const withPaths = resolveStoryModule(
      "emails/stories.nim",
      dir,
      ["../src", "", join(dir, "emails")].join(delimiter),
    );
    assert.deepEqual(withPaths.paths, [
      realpathSync(join(dir, "src")),
      realpathSync(join(dir, "emails")),
    ]);
    assert.notEqual(withPaths.key, bare.key);
    assert.deepEqual(storyModuleNimArgs(withPaths), [
      `-d:isonimEmailStories=${withPaths.module}`,
      `--path:${withPaths.paths[0]}`,
      `--path:${withPaths.paths[1]}`,
    ]);
    // The module's directory is watched once, the paths beside it.
    assert.deepEqual(storyModuleSourceDirs(withPaths), [
      realpathSync(join(dir, "emails")),
      realpathSync(join(dir, "src")),
    ]);
  });

  it("refuses what is not a module, naming it", () => {
    assert.throws(
      () => resolveStoryModule("missing.nim", scratch),
      (e: Error) =>
        e instanceof StoryModuleError &&
        e.message.includes(join(scratch, "missing.nim")),
    );
    assert.throws(
      () => resolveStoryModule("quillmoor_emails", consumerDir),
      /must be a \.nim file/,
    );
    assert.throws(
      () => resolveStoryModule("quillmoor_stories.nim", consumerDir, "nope"),
      /ISONIM_EMAIL_STORIES_PATH names .*nope, which is not a directory/,
    );
  });

  it("reads ISONIM_EMAIL_STORIES; unset or empty means this repository's", () => {
    assert.equal(storyModuleFromEnv({}, consumerDir), null);
    assert.equal(
      storyModuleFromEnv({ ISONIM_EMAIL_STORIES: "" }, consumerDir),
      null,
    );
    const m = storyModuleFromEnv(
      { ISONIM_EMAIL_STORIES: "consumer/quillmoor_stories.nim" },
      join(repoRoot, "tests"),
    );
    assert.equal(m?.module, realpathSync(fixtureModule));
  });

  it("keeps each module's drivers and runs in a directory of its own", () => {
    const m = resolveStoryModule(fixtureModule, "/");
    const d = storyModuleDirs(m, "/r");
    assert.deepEqual(d, {
      dir: `/r/build/capture/stories-${m.key}`,
      driver: `/r/build/capture/stories-${m.key}/build-stories`,
      briefDriver: `/r/build/capture/stories-${m.key}/brief-driver`,
      shotsRoot: `/r/build/email-shots/stories-${m.key}`,
    });
  });

  it("calls the drivers stale when a source of theirs is newer", () => {
    // A checkout of its own: the module, and the directories the drivers
    // are built from, with files whose times the test sets.
    const root = join(scratch, "stale-root");
    for (const d of ["src", join("tools", "capture"), join("tools", "review")])
      mkdirSync(join(root, d), { recursive: true });
    mkdirSync(join(root, "mod", "assets"), { recursive: true });
    const source = join(root, "src", "lib.nim");
    const moduleFile = join(root, "mod", "stories.nim");
    const image = join(root, "mod", "assets", "logo.png");
    for (const f of [source, moduleFile, image]) writeFileSync(f, "");
    const m = resolveStoryModule(moduleFile, "/");
    const d = storyModuleDirs(m, root);
    assert.equal(storyDriversUpToDate(m, root), false, "nothing built yet");
    mkdirSync(d.dir, { recursive: true });
    writeFileSync(d.driver, "");
    writeFileSync(d.briefDriver, "");
    const at = (f: string, s: number): void => utimesSync(f, s, s);
    for (const f of [source, moduleFile, image]) at(f, 1000);
    at(d.driver, 2000);
    at(d.briefDriver, 2000);
    assert.equal(storyDriversUpToDate(m, root), true);
    at(image, 3000);
    assert.equal(storyDriversUpToDate(m, root), false, "the module's image");
    at(image, 1000);
    at(source, 3000);
    assert.equal(storyDriversUpToDate(m, root), false, "the library");
    at(source, 1000);
    at(d.briefDriver, 500);
    assert.equal(storyDriversUpToDate(m, root), false, "the older driver");
  });
});

describe("the capture tools over the fixture consumer", () => {
  const m = resolveStoryModule(fixtureModule, "/");
  const dirs = storyModuleDirs(m);

  it(
    "just email-shots-build builds the module's drivers; this repository's list its own",
    { timeout: BUILD_TIMEOUT_MS },
    () => {
      // Run from the consumer's directory, the module named relative to it.
      const built = spawnSync(
        "just",
        ["--justfile", join(repoRoot, "Justfile"), "email-shots-build"],
        {
          cwd: consumerDir,
          env: cleanEnv({ ISONIM_EMAIL_STORIES: "quillmoor_stories.nim" }),
          encoding: "utf8",
          timeout: BUILD_TIMEOUT_MS,
        },
      );
      assert.equal(built.status, 0, `${built.stdout}\n${built.stderr}`);
      assert.ok(existsSync(dirs.driver), dirs.driver);
      assert.ok(existsSync(dirs.briefDriver), dirs.briefDriver);

      // The module's driver: its stories, whatever the variables of this
      // repository's own story sets say.
      for (const env of [
        {},
        { ISONIM_CAPTURE_LAYOUT: "1", ISONIM_CAPTURE_FIXTURES: "1" },
      ])
        assert.deepEqual(
          list(dirs.driver, env).map((s) => [s.story, s.group]),
          QUILLMOOR,
        );

      // This repository's driver (`just email-shots-build` without the
      // variable, a prerequisite of the TS tests): its own set, none of
      // the module's.
      const own = join(repoRoot, "build", "capture", "build-stories");
      assert.ok(existsSync(own), `${own} is built (just email-shots-build)`);
      const ownNames = list(own).map((s) => s.story);
      assert.deepEqual(ownNames.slice(0, 3), ["canary", "receipt", "alert"]);
      assert.ok(!ownNames.some((n) => n.startsWith("quillmoor")));

      // A second build with nothing changed compiles nothing.
      const again = spawnSync(
        "just",
        ["--justfile", join(repoRoot, "Justfile"), "email-shots-build"],
        {
          cwd: consumerDir,
          env: cleanEnv({ ISONIM_EMAIL_STORIES: fixtureModule }),
          encoding: "utf8",
          timeout: BUILD_TIMEOUT_MS,
        },
      );
      assert.equal(again.status, 0, again.stderr);
      assert.match(again.stdout, /drivers up to date/);
    },
  );

  it(
    "email-shots captures a story of the module with its drivers",
    { timeout: BUILD_TIMEOUT_MS },
    () => {
      assert.ok(existsSync(dirs.driver), "built by the test before");
      const out = join(scratch, "run");
      const shot = spawnSync(
        process.execPath,
        [
          join(repoRoot, "tools", "capture", "email-shots.ts"),
          "quillmoorSignInCode",
          "--families",
          "chromium-baseline",
          "--viewports",
          "desktop",
          "--schemes",
          "light",
          "--no-cache",
          "--out",
          out,
        ],
        {
          cwd: repoRoot,
          env: cleanEnv({ ISONIM_EMAIL_STORIES: fixtureModule }),
          encoding: "utf8",
          timeout: BUILD_TIMEOUT_MS,
        },
      );
      assert.equal(shot.status, 0, `${shot.stdout}\n${shot.stderr}`);
      assert.match(shot.stderr, /the stories of .*quillmoor_stories\.nim/);

      // The run's manifest is the module's driver's, for the story asked.
      const manifest = JSON.parse(
        readFileSync(join(out, "manifest.json"), "utf8"),
      ) as { stories: { story: string }[] };
      assert.deepEqual(
        manifest.stories.map((s) => s.story),
        ["quillmoorSignInCode"],
      );
      const run = JSON.parse(readFileSync(join(out, "run.json"), "utf8")) as {
        story_module?: string;
      };
      assert.equal(run.story_module, m.module);

      // The brief, from the module's tree, and the capture itself.
      const brief = readFileSync(
        join(
          out,
          "quillmoorSignInCode",
          "brief-chromium-baseline-desktop-light.md",
        ),
        "utf8",
      );
      assert.match(brief, /^### Expected: quillmoorSignInCode /);
      assert.match(brief, /Your sign-in code/);
      const index = JSON.parse(
        readFileSync(join(out, "index.json"), "utf8"),
      ) as { story: string; status: string; png: string | null }[];
      assert.equal(index.length, 1);
      assert.equal(index[0]?.story, "quillmoorSignInCode");
      assert.equal(index[0]?.status, "done");
      assert.ok(index[0]?.png && existsSync(join(out, index[0].png)));
      // Nothing was blocked, and the module's logo is where the fixture
      // host serves the images a render publishes.
      const meta = JSON.parse(
        readFileSync(
          join(out, (index[0].png ?? "").replace(/\.png$/, ".json")),
          "utf8",
        ),
      ) as { network?: { blocked?: unknown[] } };
      assert.deepEqual(meta.network?.blocked, []);
      assert.deepEqual(
        readFileSync(join(DERIVED_ASSETS_DIR, "quillmoor-mark.png")),
        readFileSync(join(consumerDir, "assets", "quillmoor-mark.png")),
      );
    },
  );

  it("email-shots refuses a story module that is not there, naming it", () => {
    const r = spawnSync(
      process.execPath,
      [join(repoRoot, "tools", "capture", "email-shots.ts"), "--full"],
      {
        cwd: scratch,
        env: cleanEnv({ ISONIM_EMAIL_STORIES: "nowhere/stories.nim" }),
        encoding: "utf8",
      },
    );
    assert.equal(r.status, 2);
    assert.match(
      r.stderr,
      new RegExp(`no story module at ${join(scratch, "nowhere")}`),
    );
  });
});
