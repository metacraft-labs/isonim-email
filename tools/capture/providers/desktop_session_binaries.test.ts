// tools/capture/providers/desktop_session_binaries.test.ts — every
// command a desktop session starts comes from the dev shell itself.
//
// A session resolves its commands (SESSION_COMMANDS in
// desktop_session.ts) on PATH. Inside the dev shell PATH also holds the
// host's directories, so a command the flake forgot is found there and
// the omission stays hidden until the session runs where only the
// shell's own packages are on PATH (a build sandbox, a CI runner with a
// different host). This test looks the commands up on the dev shell's
// PATH with every directory outside the Nix store removed.
//
// It runs only on Linux (the desktop provider is Linux-only) and only
// inside the dev shell (IN_NIX_SHELL), whose packages it checks.
import { describe, it } from "node:test";
import assert from "node:assert/strict";
import { delimiter } from "node:path";
import { SESSION_COMMANDS } from "./desktop_session.ts";
import { findExecutable } from "./requirements.ts";

const inDevShell = (process.env.IN_NIX_SHELL ?? "") !== "";
const skip =
  process.platform !== "linux"
    ? "the desktop provider is Linux-only"
    : !inDevShell
      ? "not inside the isonim-email dev shell (IN_NIX_SHELL unset)"
      : false;

describe("desktop session commands come from the dev shell", { skip }, () => {
  it("finds every session command with only Nix store directories on PATH", () => {
    const storePath = (process.env.PATH ?? "")
      .split(delimiter)
      .filter((dir) => dir.startsWith("/nix/store/"))
      .join(delimiter);
    const host = { env: { PATH: storePath }, platform: process.platform };
    const missing = SESSION_COMMANDS.filter(
      (name) => findExecutable(name, host) === null,
    );
    assert.deepEqual(
      missing,
      [],
      `not provided by the dev shell (found only outside the Nix store, if at all): ${missing.join(", ")}`,
    );
  });
});
