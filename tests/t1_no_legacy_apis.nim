## Grep gate: no retired asynchronous IsoNim API in this repository. Reads
## the checkout's files; no doubles.
##
## IsoNim answers asynchronous questions with async values
## (`isonim/services/async_value`): they drop the answer of a replaced
## question, derive loading and pending from what has arrived, and end with
## their owner. The older resource, suspense and transition API is
## deprecated. An email is rendered once, so a template's async state has to
## be settled before the render (the residue check refuses it otherwise);
## this gate keeps the library, its examples and its tests off the old API:
##
##  1. No Nim file mentions the old resource, suspense or transition API
##     (`createResource`, `createDeferredResource`, `createServerResource`,
##     `ResourceState`, `SuspenseContext`, `newSuspenseContext`,
##     `useTransition`, `startTransition`, or an import of
##     `isonim/core/resource`, `suspense` or `transition`).
##  2. No code in `src/`, `examples/`, `tools/` or `bench/` keeps a
##     generation counter (an identifier named `gen`, `generation`, `epoch`
##     or ending in `Generation`, `Gen` or `Epoch` that is incremented) or a
##     stale guard comparing against one, a hand-written loading flag (a
##     `createSignal` named loading, pending, busy, fetching or in flight, or
##     one holding an `AsyncState`), or a phase enum (an enum named `*Phase`,
##     `*State`, `*Status` or `*Stage` with a loading, pending, fetching,
##     in-flight, awaiting, waiting or refreshing member): the wiring an
##     async value replaces. The tests, which build such state on purpose to
##     check that the render refuses it, are checked for rule 1 only.
##
## The rules and the list of retired names are IsoNim's
## (`isonim/testing/legacy_api_gate`, whose module documentation states each
## one), so this gate follows that list when it changes. Text after a `#` (a
## comment) is ignored, as are string literals for rule 2. This file is not
## scanned: it spells the names it looks for.
##
## Vacuity: the first suite runs the scanner over planted snippets and
## requires each rule to fire on its snippet and stay quiet on a clean one,
## and the last case requires the tree scan to have read the library, the
## examples, the tools, the benchmark and the tests, so a scanner that
## silently matches nothing fails here rather than passing the real tree.
##
## C only: it reads the checkout's files.

import std/[os, unittest]
import isonim/testing/legacy_api_gate

proc scan(file, text: string; product: bool): seq[LegacyApiFinding] =
  scanSource(file, text, product)

proc repoRoot(): string = currentSourcePath().parentDir.parentDir

proc scanRepo(): LegacyApiScan =
  ## The Nim sources: the library, the examples, the tools and the
  ## benchmark under both rules; the tests (their stories and compile-fail
  ## fixtures included) under rule 1. `minFiles` sits a little under
  ## today's counts (89, 5, 5, 4 and 138), so removing a module does not
  ## trip it but losing a directory does.
  scanSite(repoRoot(),
    [
      ScanRoot(dir: "src", product: true, minFiles: 80),
      ScanRoot(dir: "examples", product: true, minFiles: 4),
      ScanRoot(dir: "tools", product: true, minFiles: 4),
      ScanRoot(dir: "bench", product: true, minFiles: 3),
      ScanRoot(dir: "tests", product: false, minFiles: 120),
    ],
    required = ["src/isonim_email/renderer.nim",
                "src/isonim_email/render.nim",
                "examples/reference_set.nim",
                "tests/t1_no_hydration_residue.nim"],
    skipFiles = [currentSourcePath()])

suite "no_legacy_apis -- the scanner sees what it must (vacuity)":
  test "each rule fires on its planted use":
    check scan("x.nim", "let r = createResource(fetchIt)", false).len == 1
    check scan("x.nim", "import isonim/core/resource", false).len == 1
    check scan("x.nim", "  if s of SignalState[ResourceState]:", false).len == 1
    check scan("x.nim", "  startTransition(proc() = discard)", false).len == 1
    let counter = "proc onInput(d: var Debouncer): int =\n  inc d.gen\n  d.gen\n" &
      "proc shouldFire(d: Debouncer; token: int): bool =\n  token == d.gen\n"
    let found = scan("x.nim", counter, true)
    check found.len == 2
    check found[0].rule == "generation-counter"
    check found[1].rule == "generation-guard"
    check scan("x.nim", "let isLoading = createSignal(false)", true)[0].rule ==
      "loading-flag"
    check scan("x.nim", "  let status = createSignal(asLoading)", true)[0].rule ==
      "loading-flag"
    let phase = "type\n  SendPhase* = enum\n    spIdle, spPending, spSent\n"
    check scan("x.nim", phase, true)[0].rule == "phase-enum SendPhase"

  test "clean code, comments and test-only rule 2 stay quiet":
    check scan("x.nim", "# createResource was the old way", false).len == 0
    check scan("x.nim", "let user = createAsync(question, load)", true).len == 0
    check scan("x.nim", "let status = createSignal(asLoading)", false).len == 0
    check scan("x.nim", "inc d.gen", false).len == 0 # rule 2: product code only
    check scan("x.nim", "echo \"inc gen\"", true).len == 0

suite "no_legacy_apis -- the checkout":
  test "no old resource/suspense/transition API, no hand-written async wiring":
    let findings = scanRepo().findings
    for f in findings: checkpoint $f
    check findings.len == 0

  test "the scan covers the repository (a scan that reads nothing would pass)":
    let scanned = scanRepo()
    for g in scanned.coverageGaps: checkpoint g
    check scanned.coverageGaps.len == 0
    check scanned.files.len >= 215
