// tools/capture/story_driver.ts — the story drivers for a consumer's own
// stories.
//
// The story driver (build_stories.nim) and the brief driver
// (../review/brief_driver.nim) register this repository's stories. A
// repository with its own emails writes a Nim module that registers its
// stories (the contract is in story_driver.nim: `registerStories`, and
// `registerStoryTrees` for the review briefs) and names it here; the
// drivers are then compiled with `-d:isonimEmailStoryDriver=<module>` and
// serve that module's stories instead of this repository's.
//
// The module is named by `--driver MODULE.nim` (the preview server,
// `email-shots`, `just build-stories`) or by ISONIM_EMAIL_STORY_DRIVER;
// a relative path is taken from this checkout's root (where `just` runs
// its recipes). Its directory is on the compile's search path; more
// directories (the consumer's own sources) come from `--driver-path DIR`
// (repeatable) or ISONIM_EMAIL_STORY_PATHS (path-delimiter separated).
// The consumer's config.nims is not read: the driver is compiled as a
// program of this repository.
//
// Each module (with its search paths) gets drivers of its own, in
// build/story-drivers/<module>-<key>/, so this repository's drivers
// (build/capture/build-stories, build/review/brief-driver, which
// `just email-shots-build` builds) are never overwritten. A driver is
// rebuilt when a Nim source or a compiled-in image under this
// repository's sources or the consumer's directories is newer than it.
//
// CLI (`just build-stories` runs the second):
//   node tools/capture/story_driver.ts build [--driver M] [--driver-path D]…
//     builds both drivers and prints {"driver", "buildStories",
//     "briefDriver"} as JSON
//   node tools/capture/story_driver.ts run [--driver M] [--driver-path D]…
//       [build-stories arguments…]
//     builds the story driver and runs it with the remaining arguments
//     (`--list`, `--preview OUT`, `OUT [STORY…]`)
// With no module named, both use this repository's drivers.

import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import {
  type Stats,
  existsSync,
  mkdirSync,
  readdirSync,
  statSync,
} from "node:fs";
import { basename, delimiter, dirname, join, resolve } from "node:path";
import { pathToFileURL } from "node:url";

const scriptDir = dirname(new URL(import.meta.url).pathname);
export const repoRoot = resolve(scriptDir, "..", "..");

export const DRIVER_ENV = "ISONIM_EMAIL_STORY_DRIVER";
export const PATHS_ENV = "ISONIM_EMAIL_STORY_PATHS";

export class StoryDriverError extends Error {}

/** Which stories the drivers serve. */
export interface StoryDriver {
  /** The consumer's driver module (absolute), "" for this repository's
   *  own stories. */
  module: string;
  /** The compile's extra search paths (absolute): the module's directory
   *  first, then the named ones. Empty for this repository's stories. */
  paths: string[];
  /** A short hash of the module and its paths, naming its build
   *  directory; "" for this repository's stories. */
  key: string;
}

export const BUILTIN: StoryDriver = { module: "", paths: [], key: "" };

/** The story driver named by `driver` (else $ISONIM_EMAIL_STORY_DRIVER)
 *  with the search paths `paths` (else $ISONIM_EMAIL_STORY_PATHS),
 *  relative paths taken from `base`. Throws StoryDriverError for a
 *  module that is not a `.nim` file or a path that is not a directory. */
export function resolveStoryDriver(opts: {
  driver?: string;
  paths?: string[];
  env?: Record<string, string | undefined>;
  base?: string;
}): StoryDriver {
  const env = opts.env ?? process.env;
  const base = opts.base ?? repoRoot;
  const named = opts.driver ?? env[DRIVER_ENV] ?? "";
  const extra =
    opts.paths !== undefined && opts.paths.length > 0
      ? opts.paths
      : (env[PATHS_ENV] ?? "").split(delimiter).filter((p) => p !== "");
  if (named === "") {
    if (extra.length > 0)
      throw new StoryDriverError(
        "story driver paths given without a driver module (--driver or " +
          `${DRIVER_ENV})`,
      );
    return BUILTIN;
  }
  const module = resolve(base, named);
  if (!module.endsWith(".nim"))
    throw new StoryDriverError(
      `story driver ${module}: not a Nim module (.nim)`,
    );
  if (!existsSync(module) || !statSync(module).isFile())
    throw new StoryDriverError(`story driver ${module}: no such file`);
  const paths = [dirname(module)];
  for (const p of extra) {
    const dir = resolve(base, p);
    if (!existsSync(dir) || !statSync(dir).isDirectory())
      throw new StoryDriverError(
        `story driver path ${dir}: no such directory`,
      );
    if (!paths.includes(dir)) paths.push(dir);
  }
  const key = createHash("sha256")
    .update([module, ...paths].join("\0"))
    .digest("hex")
    .slice(0, 12);
  return { module, paths, key };
}

/** The `nim c` switches that select `d`'s stories. */
export function driverNimFlags(d: StoryDriver): string[] {
  if (d.module === "") return [];
  return [
    `-d:isonimEmailStoryDriver=${d.module}`,
    ...d.paths.map((p) => `--path:${p}`),
  ];
}

/** The directories a change to `d`'s stories happens in, outside this
 *  repository's own sources. */
export function driverSourceDirs(d: StoryDriver): string[] {
  return d.paths;
}

export interface DriverBinaries {
  buildStories: string;
  briefDriver: string;
}

/** Where `d`'s drivers are built under `root`. */
export function driverBinaries(
  d: StoryDriver,
  root = repoRoot,
): DriverBinaries {
  if (d.module === "")
    return {
      buildStories: join(root, "build", "capture", "build-stories"),
      briefDriver: join(root, "build", "review", "brief-driver"),
    };
  const dir = join(root, "build", "story-drivers", buildName(d));
  return {
    buildStories: join(dir, "build-stories"),
    briefDriver: join(dir, "brief-driver"),
  };
}

/** `d`'s build directory name: the module's name and its key. */
export function buildName(d: StoryDriver): string {
  return `${basename(d.module, ".nim")}-${d.key}`;
}

const SOURCE_FILE = /\.(nim|png|gif)$/;

/** The newest modification time (ms) of a Nim source or compiled-in
 *  image under `dirs` (dot directories skipped). */
export function newestSource(dirs: string[]): number {
  let newest = 0;
  const walk = (dir: string): void => {
    let names: string[];
    try {
      names = readdirSync(dir);
    } catch {
      return;
    }
    for (const name of names) {
      if (name.startsWith(".")) continue;
      const p = join(dir, name);
      let st: Stats;
      try {
        st = statSync(p);
      } catch {
        continue;
      }
      if (st.isDirectory()) walk(p);
      else if (SOURCE_FILE.test(name) && st.mtimeMs > newest)
        newest = st.mtimeMs;
    }
  };
  for (const d of dirs) walk(d);
  return newest;
}

export interface BuildOptions {
  /** The checkout whose drivers are built. */
  root?: string;
  /** The Tailwind map the drivers compile against. */
  tailwindMap?: string;
  /** Rebuild even when the binary is newer than every source. */
  force?: boolean;
  /** Progress lines (default: stderr). */
  log?: (line: string) => void;
}

const DRIVER_SOURCES: Record<keyof DriverBinaries, string> = {
  buildStories: join("tools", "capture", "build_stories.nim"),
  briefDriver: join("tools", "review", "brief_driver.nim"),
};

/** Compiles `d`'s drivers (`which`, default both) unless up to date, and
 *  returns their paths. Throws StoryDriverError with the compiler's
 *  output when a compile fails. */
export function buildStoryDrivers(
  d: StoryDriver,
  o: BuildOptions = {},
  which: (keyof DriverBinaries)[] = ["buildStories", "briefDriver"],
): DriverBinaries {
  const root = o.root ?? repoRoot;
  const say = o.log ?? ((line: string) => process.stderr.write(`${line}\n`));
  const tailwindMap =
    o.tailwindMap ?? join(root, "build", "tailwind-styles.json");
  const bins = driverBinaries(d, root);
  const watched = [
    ...[
      "src",
      "examples",
      join("tests", "stories"),
      join("tools", "capture"),
      join("tools", "review"),
    ].map((p) => join(root, p)),
    ...driverSourceDirs(d),
  ];
  let newest: number | null = null;
  for (const kind of which) {
    const out = bins[kind];
    if (!o.force && existsSync(out)) {
      newest ??= newestSource(watched);
      if (statSync(out).mtimeMs >= newest) continue;
    }
    mkdirSync(dirname(out), { recursive: true });
    const label = d.module === "" ? "this repository's stories" : d.module;
    say(`story-driver: compiling ${basename(out)} for ${label}`);
    const r = spawnSync(
      "nim",
      [
        "c",
        "--styleCheck:usages",
        "--styleCheck:error",
        "--hints:off",
        "--warnings:off",
        "--path:src",
        "--path:tests",
        "--path:examples",
        `-d:tailwindStylesPathOverride=${tailwindMap}`,
        ...driverNimFlags(d),
        `--out:${out}`,
        `--nimcache:${out}-nimcache`,
        DRIVER_SOURCES[kind],
      ],
      { cwd: root, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 },
    );
    if (r.status !== 0)
      throw new StoryDriverError(
        `${basename(out)} failed to compile for ${label}:\n` +
          `${r.stdout ?? ""}${r.stderr ?? ""}${r.error ? String(r.error) : ""}`,
      );
  }
  return bins;
}

/** Splits the story-driver options off `args`: `--driver M` and
 *  `--driver-path D` (repeatable), in any position; the rest is kept in
 *  order. */
export function takeDriverArgs(args: string[]): {
  driver?: string;
  paths: string[];
  rest: string[];
} {
  let driver: string | undefined;
  const paths: string[] = [];
  const rest: string[] = [];
  for (let i = 0; i < args.length; i++) {
    const a = args[i] ?? "";
    if (a === "--driver" || a === "--driver-path") {
      const v = args[++i];
      if (v === undefined) throw new StoryDriverError(`${a} needs a value`);
      if (a === "--driver") driver = v;
      else paths.push(v);
    } else rest.push(a);
  }
  return { driver, paths, rest };
}

const USAGE = `usage: story_driver.ts build [--driver MODULE.nim] [--driver-path DIR]…
       story_driver.ts run [--driver MODULE.nim] [--driver-path DIR]… [build-stories arguments…]

Builds the story and brief drivers for a story driver module (a Nim
module registering a consumer's stories; default: $${DRIVER_ENV}, else
this repository's stories), and prints their paths (build) or runs the
story driver with the remaining arguments (run: --list, --preview OUT,
OUT [STORY…]). --driver-path (default: $${PATHS_ENV}) adds a directory
to the compile's search path.
`;

function main(argv: string[]): number {
  const [mode, ...args] = argv;
  if (mode !== "build" && mode !== "run") {
    process.stderr.write(USAGE);
    return mode === "--help" ? 0 : 2;
  }
  try {
    const { driver, paths, rest } = takeDriverArgs(args);
    if (mode === "build" && rest.length > 0)
      throw new StoryDriverError(`unknown argument ${rest[0]}`);
    const d = resolveStoryDriver({ driver, paths });
    const prebuilt = process.env.ISONIM_EMAIL_PREBUILT_DRIVERS ?? "";
    let bins: DriverBinaries;
    if (d.module === "" && prebuilt !== "")
      bins = {
        buildStories: join(prebuilt, "build-stories"),
        briefDriver: join(prebuilt, "brief-driver"),
      };
    else
      bins = buildStoryDrivers(
        d,
        {},
        mode === "run" ? ["buildStories"] : ["buildStories", "briefDriver"],
      );
    if (mode === "build") {
      process.stdout.write(
        `${JSON.stringify({ driver: d.module, ...bins })}\n`,
      );
      return 0;
    }
    const r = spawnSync(bins.buildStories, rest, {
      cwd: repoRoot,
      stdio: "inherit",
    });
    if (r.error) throw new StoryDriverError(String(r.error));
    return r.status ?? 1;
  } catch (e) {
    if (!(e instanceof StoryDriverError)) throw e;
    process.stderr.write(`story-driver: ${e.message}\n`);
    return 1;
  }
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href)
  process.exit(main(process.argv.slice(2)));
