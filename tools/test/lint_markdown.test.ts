// tools/test/lint_markdown.test.ts — `just lint-markdown`, run for real.
//
// The recipe lints this repository's own Markdown: exactly the documents
// git tracks, under markdownlint-cli2's rules, and its exit status is
// the checker's. Nothing else in the work tree is read: not the
// dependency trees direnv links under .direnv/, not untracked notes, and
// not a symlink loop in an untracked directory. A missing checker, or a
// `git ls-files` that fails, fails the recipe instead of passing it.
//
// No test doubles: each case makes a scratch git repository and runs the
// repository's real Justfile in it (`just --justfile … --working-directory
// …`) with the dev shell's real `just`, `git` and markdownlint-cli2. The
// "missing checker" case runs the same recipe with markdownlint-cli2
// taken off PATH.
//
// Run with:
//   node --test tools/test/lint_markdown.test.ts

import { describe, it, after } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import {
  mkdirSync,
  mkdtempSync,
  readdirSync,
  rmSync,
  statSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { delimiter, dirname, join, resolve } from "node:path";

const scriptDir = dirname(new URL(import.meta.url).pathname);
const repoRoot = resolve(scriptDir, "..", "..");
const justfile = join(repoRoot, "Justfile");
const scratch = mkdtempSync(join(tmpdir(), "isonim-email-lint-md-"));
after(() => rmSync(scratch, { recursive: true, force: true }));

const CHECKER = "markdownlint-cli2";

// A document the default rules accept, and one they reject (MD025: a
// second top-level heading).
const clean = "# Title\n\nSome text.\n";
const violating = "# Title\n\nSome text.\n\n# A second title\n";

function onPath(name: string, path = process.env.PATH ?? ""): boolean {
  return path.split(delimiter).some((d) => {
    try {
      return statSync(join(d, name)).isFile();
    } catch {
      return false;
    }
  });
}

// The tools the recipe needs come from the dev shell: their absence is a
// failure of this test, not a reason to skip it.
for (const tool of ["just", "git", CHECKER])
  assert.ok(onPath(tool), `${tool} is not on PATH (run inside nix develop)`);

function git(dir: string, ...args: string[]): void {
  const r = spawnSync("git", args, { cwd: dir, encoding: "utf8" });
  assert.equal(r.status, 0, `git ${args.join(" ")}: ${r.stderr}`);
}

// A scratch git repository holding `files`, of which `tracked` are added
// to the index (the recipe reads the index, so no commit is needed).
function repo(
  name: string,
  files: Record<string, string>,
  tracked: string[],
): string {
  const dir = join(scratch, name);
  rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
  git(dir, "init", "-q");
  for (const [path, body] of Object.entries(files)) {
    mkdirSync(dirname(join(dir, path)), { recursive: true });
    writeFileSync(join(dir, path), body);
  }
  if (tracked.length > 0) git(dir, "add", "--", ...tracked);
  return dir;
}

interface Run {
  status: number;
  out: string;
}

function lint(dir: string, env: Record<string, string> = {}): Run {
  const childEnv: Record<string, string | undefined> = {
    ...process.env,
    // Never let git find a repository above the scratch directory.
    GIT_CEILING_DIRECTORIES: scratch,
    ...env,
  };
  delete childEnv.NODE_TEST_CONTEXT;
  const r = spawnSync(
    "just",
    [
      "--justfile",
      justfile,
      "--working-directory",
      dir,
      "lint-markdown",
    ],
    {
      encoding: "utf8",
      env: childEnv,
      stdio: ["ignore", "pipe", "pipe"],
      timeout: 120_000,
    },
  );
  return { status: r.status ?? 1, out: `${r.stdout}${r.stderr}` };
}

// The number of files markdownlint-cli2 says it linted.
function linted(out: string): number {
  const m = /^Linting: (\d+) file\(s\)$/m.exec(out);
  assert.ok(m !== null, `no "Linting:" line in:\n${out}`);
  return Number(m[1]);
}

// PATH with markdownlint-cli2 taken out: a directory that holds it is
// replaced by a copy of its other entries (as symlinks).
function pathWithoutChecker(): string {
  const dirs = (process.env.PATH ?? "").split(delimiter);
  const out: string[] = [];
  dirs.forEach((d, i) => {
    let entries: string[];
    try {
      entries = readdirSync(d);
    } catch {
      return;
    }
    if (!entries.includes(CHECKER)) {
      out.push(d);
      return;
    }
    const shadow = join(scratch, "path", String(i));
    mkdirSync(shadow, { recursive: true });
    for (const e of entries)
      if (e !== CHECKER) symlinkSync(join(d, e), join(shadow, e));
    out.push(shadow);
  });
  const path = out.join(delimiter);
  assert.ok(!onPath(CHECKER, path), "markdownlint-cli2 is still on PATH");
  assert.ok(onPath("just", path) && onPath("git", path));
  return path;
}

// Tracked documents, including names a glob would misread.
const trackedDocs = [
  "README.md",
  "docs/guide.md",
  "docs/a name with spaces.md",
  "docs/[brackets] (parens) #hash !bang.md",
];

describe("just lint-markdown", () => {
  it("lints exactly the tracked documents, not foreign or untracked trees", () => {
    const files: Record<string, string> = {};
    for (const d of trackedDocs) files[d] = clean;
    // What direnv leaves in a dev checkout: dependency sources with
    // their own Markdown, which this repository's rules do not govern.
    files[".direnv/flake-inputs/dep/README.md"] = violating;
    files[".direnv/flake-inputs/dep/docs/notes.md"] = violating;
    // An untracked note in the work tree.
    files["scratch-notes.md"] = violating;
    const dir = repo("inventory", files, trackedDocs);
    // A symlink loop in an untracked directory.
    mkdirSync(join(dir, "gen"));
    symlinkSync("..", join(dir, "gen", "loop"));
    const r = lint(dir);
    assert.equal(r.status, 0, r.out);
    assert.equal(linted(r.out), trackedDocs.length, r.out);
    assert.doesNotMatch(r.out, /\.direnv|scratch-notes|gen\/loop|ELOOP/);
  });

  it("fails when any one tracked document has a violation", () => {
    for (const bad of trackedDocs) {
      const files: Record<string, string> = {};
      for (const d of trackedDocs) files[d] = d === bad ? violating : clean;
      const r = lint(repo("violation", files, trackedDocs));
      assert.notEqual(r.status, 0, `${bad} passed:\n${r.out}`);
      assert.ok(r.out.includes(`${bad}:5`), `${bad} not reported:\n${r.out}`);
      assert.match(r.out, /MD025/);
    }
  });

  it("fails when markdownlint-cli2 is not on PATH", () => {
    const dir = repo("no-checker", { "README.md": clean }, ["README.md"]);
    const r = lint(dir, { PATH: pathWithoutChecker() });
    assert.notEqual(r.status, 0, r.out);
    assert.match(r.out, /markdownlint-cli2/);
  });

  it("fails when git cannot list the tracked documents", () => {
    // Not a git repository: `git ls-files` fails.
    const dir = join(scratch, "not-a-repo");
    mkdirSync(dir, { recursive: true });
    writeFileSync(join(dir, "README.md"), clean);
    const r = lint(dir);
    assert.notEqual(r.status, 0, r.out);
  });

  it("passes on this repository's own tracked documents, all of them", () => {
    const ls = spawnSync("git", ["ls-files", "-z", "--", "*.md"], {
      cwd: repoRoot,
      encoding: "utf8",
    });
    assert.equal(ls.status, 0, ls.stderr);
    const docs = ls.stdout.split("\0").filter((p) => p !== "");
    assert.ok(docs.length > 0);
    const r = lint(repoRoot, { GIT_CEILING_DIRECTORIES: "" });
    assert.equal(r.status, 0, r.out);
    assert.equal(linted(r.out), docs.length, r.out);
  });
});
