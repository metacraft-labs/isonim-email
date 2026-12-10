// tools/capture/story_module.ts — a consumer's story module for the story
// tools: which module, where its drivers are built, and the build itself.
//
// The story driver (build_stories.nim) and the brief driver
// (tools/review/brief_driver.nim) register this repository's own stories
// by default. A repository with its own emails names a Nim module that
// registers its stories (`registerStories*()`, and optionally
// `registerStoryTrees*()` for the capture briefs; see
// tools/capture/story_module.nim) in ISONIM_EMAIL_STORIES, and the tools
// compile it into drivers of its own:
//
//   - `just email-shots-build` (and so `just email-shots`) runs
//     `node tools/capture/story_module.ts build <nim flags…>`, which
//     builds both drivers into build/capture/stories-<key>/ when a source
//     is newer than them;
//   - `just email-shots` then uses those drivers and keeps its runs under
//     build/email-shots/stories-<key>/, apart from this repository's own
//     runs, so an --affected run compares with a run of the same stories;
//   - `just email-preview --stories <module>` (or the same variable)
//     compiles the module into its preview driver and watches its
//     directory.
//
// The key names the module and its extra import paths
// (ISONIM_EMAIL_STORIES_PATH, separated like PATH, each relative to the
// module's directory unless absolute): two consumers never share a
// driver. Unset or empty means this repository's own stories.
//
// Run with:
//   node tools/capture/story_module.ts build [NIM FLAG…]
//   node tools/capture/story_module.ts list      (prints the module, key,
//                                                 drivers as JSON)

import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import {
  existsSync,
  mkdirSync,
  readdirSync,
  realpathSync,
  statSync,
} from "node:fs";
import { delimiter, dirname, isAbsolute, join, resolve } from "node:path";
import { pathToFileURL } from "node:url";

const scriptDir = dirname(new URL(import.meta.url).pathname);
const repoRoot = resolve(scriptDir, "..", "..");

/** A consumer's story module, resolved. */
export interface StoryModule {
  /** The module's real path (absolute, `.nim`). */
  module: string;
  /** Extra `--path:` directories (absolute). */
  paths: string[];
  /** Names this module and its paths: the drivers' directory suffix. */
  key: string;
}

/** Where a story module's drivers and runs live under `root`. */
export interface StoryModuleDirs {
  /** build/capture/stories-<key> */
  dir: string;
  /** The story driver (`build-stories`). */
  driver: string;
  /** The brief driver (`brief-driver`). */
  briefDriver: string;
  /** build/email-shots/stories-<key>: the module's capture runs. */
  shotsRoot: string;
}

export class StoryModuleError extends Error {}

/** The key of a module and its paths (12 hex digits of a sha256). */
export function storyModuleKey(module: string, paths: string[]): string {
  return createHash("sha256")
    .update([module, ...paths].join("\0"))
    .digest("hex")
    .slice(0, 12);
}

/**
 * Resolves `module` (relative to `cwd`) and `pathList` (separated like
 * PATH, each relative to the module's directory). The module must be an
 * existing `.nim` file; a path that is not a directory is refused.
 */
export function resolveStoryModule(
  module: string,
  cwd: string,
  pathList = "",
): StoryModule {
  const given = resolve(cwd, module);
  if (!given.endsWith(".nim"))
    throw new StoryModuleError(
      `the story module must be a .nim file, not ${given}`,
    );
  if (!existsSync(given) || !statSync(given).isFile())
    throw new StoryModuleError(`no story module at ${given}`);
  const real = realpathSync(given);
  const paths: string[] = [];
  for (const entry of pathList.split(delimiter)) {
    if (entry.trim() === "") continue;
    const p = isAbsolute(entry) ? entry : resolve(dirname(real), entry);
    if (!existsSync(p) || !statSync(p).isDirectory())
      throw new StoryModuleError(
        `ISONIM_EMAIL_STORIES_PATH names ${p}, which is not a directory`,
      );
    paths.push(realpathSync(p));
  }
  return { module: real, paths, key: storyModuleKey(real, paths) };
}

/**
 * The story module ISONIM_EMAIL_STORIES names in `env` (relative to
 * `cwd`), or null when it is unset or empty.
 */
export function storyModuleFromEnv(
  env: NodeJS.ProcessEnv,
  cwd: string,
): StoryModule | null {
  const module = env.ISONIM_EMAIL_STORIES ?? "";
  if (module === "") return null;
  return resolveStoryModule(module, cwd, env.ISONIM_EMAIL_STORIES_PATH ?? "");
}

/** The directories of `m`'s drivers and runs in the checkout `root`. */
export function storyModuleDirs(
  m: StoryModule,
  root = repoRoot,
): StoryModuleDirs {
  const dir = join(root, "build", "capture", `stories-${m.key}`);
  return {
    dir,
    driver: join(dir, "build-stories"),
    briefDriver: join(dir, "brief-driver"),
    shotsRoot: join(root, "build", "email-shots", `stories-${m.key}`),
  };
}

/** The `nim c` arguments that compile `m` into a driver. */
export function storyModuleNimArgs(m: StoryModule): string[] {
  return [
    `-d:isonimEmailStories=${m.module}`,
    ...m.paths.map((p) => `--path:${p}`),
  ];
}

/** The directories whose sources `m`'s drivers are built from, beyond
 *  this checkout's: the module's own directory and its paths. */
export function storyModuleSourceDirs(m: StoryModule): string[] {
  return [...new Set([dirname(m.module), ...m.paths])];
}

const SOURCE_FILE = /\.(nim|nims|png|gif|jpe?g)$/;
const SKIPPED_DIR = new Set(["build", "node_modules", "nimcache"]);

/** The newest modification time of a source under `dir` (0 if none). */
function newestSource(dir: string): number {
  let newest = 0;
  if (!existsSync(dir)) return 0;
  for (const e of readdirSync(dir, { withFileTypes: true })) {
    if (e.name.startsWith(".")) continue;
    const p = join(dir, e.name);
    if (e.isDirectory()) {
      if (!SKIPPED_DIR.has(e.name)) newest = Math.max(newest, newestSource(p));
    } else if (SOURCE_FILE.test(e.name)) {
      newest = Math.max(newest, statSync(p).mtimeMs);
    }
  }
  return newest;
}

/** True when both of `m`'s drivers exist and no source is newer. */
export function storyDriversUpToDate(m: StoryModule, root = repoRoot): boolean {
  const d = storyModuleDirs(m, root);
  if (!existsSync(d.driver) || !existsSync(d.briefDriver)) return false;
  const built = Math.min(
    statSync(d.driver).mtimeMs,
    statSync(d.briefDriver).mtimeMs,
  );
  const dirs = [
    join(root, "src"),
    join(root, "tools", "capture"),
    join(root, "tools", "review"),
    ...storyModuleSourceDirs(m),
  ];
  return dirs.every((dir) => newestSource(dir) <= built);
}

/**
 * Builds `m`'s story and brief drivers with `nimFlags` (the Justfile's
 * flags and paths), unless they are up to date. Returns the exit status
 * of the first compile that failed, or 0.
 */
export function buildStoryDrivers(
  m: StoryModule,
  nimFlags: string[],
  root = repoRoot,
  log: (line: string) => void = (l) => process.stdout.write(`${l}\n`),
): number {
  const d = storyModuleDirs(m, root);
  if (storyDriversUpToDate(m, root)) {
    log(`${d.dir}: drivers up to date (${m.module})`);
    return 0;
  }
  mkdirSync(d.dir, { recursive: true });
  for (const [out, source, cache] of [
    [d.driver, "tools/capture/build_stories.nim", "nimcache-build-stories"],
    [d.briefDriver, "tools/review/brief_driver.nim", "nimcache-brief-driver"],
  ] as const) {
    log(`${out}: building for ${m.module}`);
    const r = spawnSync(
      "nim",
      [
        "c",
        ...nimFlags,
        ...storyModuleNimArgs(m),
        `--out:${out}`,
        `--nimcache:${join(d.dir, cache)}`,
        source,
      ],
      { cwd: root, stdio: "inherit" },
    );
    if (r.status !== 0) return r.status ?? 1;
  }
  return 0;
}

const USAGE = `usage: story_module.ts build [NIM FLAG…]
       story_module.ts list

The story module is ISONIM_EMAIL_STORIES (a .nim file registering
stories; relative to the current directory), its extra import paths
ISONIM_EMAIL_STORIES_PATH. build compiles its story and brief drivers
into build/capture/stories-<key>/ when a source is newer; list prints
the module, its key and its drivers as JSON. Without the variable,
there is nothing to do: this repository's own drivers are built by
\`just email-shots-build\`.
`;

function main(argv: string[]): number {
  const [cmd, ...rest] = argv;
  if (cmd !== "build" && cmd !== "list") {
    process.stderr.write(USAGE);
    return cmd === "--help" ? 0 : 2;
  }
  let m: StoryModule | null;
  try {
    m = storyModuleFromEnv(process.env, process.cwd());
  } catch (e) {
    process.stderr.write(`story_module: ${(e as Error).message}\n`);
    return 1;
  }
  if (m === null) {
    process.stderr.write("story_module: ISONIM_EMAIL_STORIES is not set\n");
    return 2;
  }
  if (cmd === "list") {
    process.stdout.write(
      `${JSON.stringify({ ...m, ...storyModuleDirs(m) })}\n`,
    );
    return 0;
  }
  return buildStoryDrivers(m, rest);
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href)
  process.exit(main(process.argv.slice(2)));
