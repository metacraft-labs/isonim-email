// tools/preview/consumer.test.ts — `just email-preview --stories MODULE`:
// the preview server over a consumer's story module, end to end over
// real HTTP, with the story driver compiled and run by the server and a
// real file change in the module.
//
// The module is a copy of the fixture consumer (tests/consumer/) in a
// scratch directory outside this checkout, as another repository's would
// be, so the reload test edits the copy and never a file the other test
// recipes compile. The server builds from this checkout (its own sources
// are not edited here) and must list the module's stories only, render
// them as the module's driver does, serve the image the module publishes,
// and rebuild when a file beside the module changes.
//
// Everything the test starts (the server, its builds) is stopped in
// `after`, and the scratch directory is removed.
// Run with:
//   node --test tools/preview/consumer.test.ts

import { after, before, describe, it } from "node:test";
import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import {
  cpSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { resolveStoryModule } from "../capture/story_module.ts";
import {
  type BuildStatus,
  type PreviewServer,
  previewHtml,
  startPreviewServer,
} from "./server.ts";

const scriptDir = dirname(new URL(import.meta.url).pathname);
const repoRoot = resolve(scriptDir, "..", "..");
const BUILD_TIMEOUT_MS = 15 * 60_000;

let scratch: string;
let consumer: string;
let server: PreviewServer;

interface Listed {
  story: string;
  group: string;
  description: string;
}

/** Waits for the build after now to finish. */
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
  const r = await fetch(new URL(path, server.url));
  assert.equal(r.status, 200, `GET ${path}`);
  return r;
}

before(async () => {
  scratch = mkdtempSync(join(tmpdir(), "isonim-email-preview-consumer-"));
  consumer = join(scratch, "consumer-repo", "emails");
  cpSync(join(repoRoot, "tests", "consumer"), consumer, { recursive: true });
  server = await startPreviewServer({
    root: repoRoot,
    out: join(scratch, "out"),
    port: 0,
    tailwindMap: join(repoRoot, "build", "tailwind-styles.json"),
    tailwind: false,
    watch: true,
    debounceMs: 200,
    stories: resolveStoryModule("quillmoor_stories.nim", consumer),
  });
  const s = await settled();
  assert.equal(s.state, "ok", `the first build succeeds:\n${s.log}`);
});

after(async () => {
  await server?.close();
  if (scratch) rmSync(scratch, { recursive: true, force: true });
});

describe("the email preview server over a consumer's story module", () => {
  it("lists the module's stories only, as its driver does", async () => {
    const api = (await (await get("api/stories")).json()) as {
      stories: Listed[];
    };
    assert.deepEqual(
      api.stories.map((s) => [s.story, s.group]),
      [
        ["quillmoorWelcome", "onboarding"],
        ["quillmoorInvite", "onboarding"],
        ["quillmoorSignInCode", "security"],
      ],
    );
    // The server's own driver, run as the capture CLI runs one: the same
    // list, groups and descriptions.
    const driver = join(scratch, "out", "driver", "build-stories");
    const listed = JSON.parse(
      execFileSync(driver, ["--list"], { encoding: "utf8" }),
    ) as { stories: Listed[] };
    assert.deepEqual(
      api.stories.map((s) => [s.story, s.group, s.description]),
      listed.stories.map((s) => [s.story, s.group, s.description]),
    );
  });

  it("renders a story as the driver writes it, its image served", async () => {
    const driver = join(scratch, "out", "driver", "build-stories");
    const oracle = join(scratch, "oracle");
    const ran = spawnSync(driver, ["--preview", oracle, "quillmoorWelcome"], {
      env: {
        ...process.env,
        ISONIM_EMAIL_DERIVED_ASSETS: join(scratch, "oracle-assets"),
      },
      encoding: "utf8",
    });
    assert.equal(ran.status, 0, ran.stderr);
    const html = readFileSync(join(oracle, "quillmoorWelcome.html"), "utf8");
    const served = await (
      await get("render?story=quillmoorWelcome&family=&images=on&scheme=light")
    ).text();
    assert.equal(served, previewHtml(html, "", "on", "light"));
    assert.match(served, /Welcome, Robin/);

    // The logo the module publishes, from the server's fixture host:
    // the module's own bytes.
    const src = /src="(\/x\.test\/[0-9a-f]{16}\/quillmoor-mark\.png)"/.exec(
      served,
    )?.[1];
    assert.ok(src, "the logo is on the fixture host");
    const logo = Buffer.from(await (await get(src)).arrayBuffer());
    assert.deepEqual(
      logo,
      readFileSync(join(consumer, "assets", "quillmoor-mark.png")),
    );

    const text = await (await get("text?story=quillmoorWelcome")).text();
    assert.equal(
      text,
      readFileSync(join(oracle, "quillmoorWelcome.txt"), "utf8"),
    );
  });

  it(
    "rebuilds when a file beside the module changes",
    { timeout: BUILD_TIMEOUT_MS },
    async () => {
      const emails = join(consumer, "quillmoor_emails.nim");
      const before = readFileSync(emails, "utf8");
      assert.ok(before.includes(`heading: "Welcome, Robin"`));
      const generation = server.status().generation;
      writeFileSync(
        emails,
        before.replace(`heading: "Welcome, Robin"`, `heading: "Hello, Robin"`),
      );
      const deadline = Date.now() + BUILD_TIMEOUT_MS;
      let s = server.status();
      while (s.generation === generation || s.state === "building") {
        assert.ok(Date.now() < deadline, "a rebuild follows the change");
        await Promise.race([
          server.nextBuild(),
          new Promise((r) => setTimeout(r, 1000)),
        ]);
        s = server.status();
      }
      assert.equal(s.state, "ok", s.log);
      const served = await (
        await get(
          "render?story=quillmoorWelcome&family=&images=on&scheme=light",
        )
      ).text();
      assert.match(served, /Hello, Robin/);
      assert.doesNotMatch(served, /Welcome, Robin/);
    },
  );
});
