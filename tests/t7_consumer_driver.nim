## The story and brief drivers built from a consumer's story module: the
## fixture consumer (`tests/consumer/quillmoor_stories.nim`) compiled in
## with `-d:isonimEmailStories`, as `just email-shots-build` and
## `just email-preview` do (`tools/capture/story_module.nim`).
##
## - `build-stories --list` lists the module's stories, in its order with
##   their groups and descriptions, and nothing of this repository's own,
##   whatever this repository's story-set variables say;
## - `--preview` writes each story's HTML and text part as the story
##   renders them in this process, and its image into the directory
##   `ISONIM_EMAIL_DERIVED_ASSETS` names, as the fixture host serves it;
## - the MIME build writes each story's message;
## - the brief driver writes the briefs from the module's trees, and
##   refuses the stories of a module that registers none;
## - a module named by a relative path, or one with no `registerStories`,
##   does not compile, and the compiler says why.
##
## This repository's own drivers (no define) are checked against the
## same `--list` in `tools/capture/story_module.test.ts`.
##
## C backend only: compiles the drivers with `nim c` and runs them.
import std/[json, os, osproc, strutils, unittest]
import isonim_email
import consumer/quillmoor_stories

const repoRoot = parentDir(parentDir(currentSourcePath()))
const module = repoRoot / "tests" / "consumer" / "quillmoor_stories.nim"

let work = getTempDir() / ("isonim-email-consumer-driver-" &
  $getCurrentProcessId())
removeDir(work)
createDir(work)

proc compile(source, output, storyModule: string):
    tuple[output: string; exitCode: int] =
  ## `nim c` of `source` with `storyModule` compiled in, from the
  ## repository root, as the Justfile compiles the drivers.
  let nim = findExe("nim")
  doAssert nim.len > 0, "nim not on PATH (run under nix develop)"
  var args = @[nim, "c", "--hints:off", "--styleCheck:usages",
    "--styleCheck:error", "--path:src", "--path:tests", "--path:examples"]
  let map = repoRoot / "build" / "tailwind-styles.json"
  if fileExists(map):
    args.add("-d:tailwindStylesPathOverride=" & map)
  args.add("-d:isonimEmailStories=" & storyModule)
  args.add("--out:" & output)
  args.add("--nimcache:" & output & "-nimcache")
  args.add(source)
  execCmdEx(quoteShellCommand(args), workingDir = repoRoot)

proc run(bin: string; args: openArray[string];
    env: openArray[(string, string)] = []):
    tuple[output: string; exitCode: int] =
  ## Runs `bin` with `args`, stdout and stderr together, with `env` set
  ## for it only.
  var line = ""
  for (k, v) in env:
    line.add(k & "=" & quoteShell(v) & " ")
  line.add(quoteShellCommand(@[bin] & @args))
  execCmdEx("env " & line, workingDir = repoRoot)

let storyDriver = work / "build-stories"
let briefDriver = work / "brief-driver"
block:
  let built = compile("tools/capture/build_stories.nim", storyDriver,
    module)
  doAssert built.exitCode == 0, built.output
  let briefs = compile("tools/review/brief_driver.nim", briefDriver, module)
  doAssert briefs.exitCode == 0, briefs.output

registerStories()
registerStoryTrees()

suite "the story driver built from a consumer's module":
  test "--list lists the module's stories and nothing else":
    for env in [@[("ISONIM_CAPTURE_LAYOUT", ""),
        ("ISONIM_CAPTURE_FIXTURES", "")],
        @[("ISONIM_CAPTURE_LAYOUT", "1"), ("ISONIM_CAPTURE_FIXTURES", "1")]]:
      let (output, code) = run(storyDriver, ["--list"], env)
      check code == 0
      let listed = parseJson(output)["stories"]
      var want = newJArray()
      for s in stories():
        want.add(%*{"story": s.name, "group": s.group,
          "description": s.description})
      check listed == want
      check listed.len == 3

  test "--preview writes each story as it renders here, and its image":
    let outDir = work / "preview"
    let assets = work / "derived"
    let (output, code) = run(storyDriver, ["--preview", outDir],
      [("ISONIM_EMAIL_DERIVED_ASSETS", assets)])
    check code == 0
    if code != 0:
      echo output
    let manifest = parseJson(readFile(outDir / "manifest.json"))["stories"]
    check manifest.len == 3
    var i = 0
    for s in stories():
      let entry = manifest[i]
      check entry["story"].getStr == s.name
      check entry["group"].getStr == s.group
      check not entry.hasKey("error")
      let r = renderStoryDiagnosed(s)
      check readFile(outDir / s.name & ".html") == r.html
      check readFile(outDir / s.name & ".txt") == r.text
      check entry["diagnostics"].len == r.diagnostics.len
      inc i
    for name in ["quillmoor-mark.png", "quillmoor-mark-dark.png"]:
      check readFile(assets / name) ==
        readFile(repoRoot / "tests" / "consumer" / "assets" / name)

  test "the MIME build writes each story's message":
    let outDir = work / "mime"
    let (output, code) = run(storyDriver, [outDir])
    check code == 0
    if code != 0:
      echo output
    let manifest = parseJson(readFile(outDir / "manifest.json"))["stories"]
    check manifest.len == 3
    for entry in manifest:
      let name = entry["story"].getStr
      let eml = readFile(outDir / entry["eml"].getStr)
      check ("Subject: [shots] " & name) in eml
      check "multipart/alternative" in eml
      check entry["mime_sha256"].getStr == sha256Hex(eml)
      check readFile(outDir / entry["html"].getStr) ==
        getStory(name).render().html

  test "an unknown story is refused, naming the module's stories":
    let (output, code) = run(storyDriver, [work / "unknown", "receipt"])
    check code == 1
    check "unknown story 'receipt'" in output
    check "quillmoorWelcome" in output

suite "the brief driver built from a consumer's module":
  test "it writes the briefs from the module's trees":
    let outDir = work / "briefs"
    let (output, code) = run(briefDriver, ["quillmoorSignInCode", outDir,
      "chromium-baseline,gmailWeb", "desktop", "light,dark"])
    check code == 0
    if code != 0:
      echo output
    for family in ["chromium-baseline", "gmailWeb"]:
      for scheme in ["light", "dark"]:
        check readFile(outDir / "brief-" & family & "-desktop-" & scheme &
          ".md") == expectedBlock(getStory("quillmoorSignInCode"), family,
          "desktop", scheme)

  test "a module that registers no trees: its stories have no briefs":
    let noTrees = work / "no_trees.nim"
    writeFile(noTrees, "import \"" & module & "\" as fixture\n" &
      "proc registerStories*() = fixture.registerStories()\n")
    let bin = work / "brief-driver-no-trees"
    let built = compile("tools/review/brief_driver.nim", bin, noTrees)
    check built.exitCode == 0
    if built.exitCode != 0:
      echo built.output
    let (output, code) = run(bin, ["quillmoorWelcome", work / "nobriefs"])
    check code == 1
    check "'quillmoorWelcome' has no registered tree builder" in output

suite "a story module that cannot be compiled in":
  test "a relative path is refused, naming the rule":
    let r = compile("tools/capture/build_stories.nim", work / "relative",
      "tests/consumer/quillmoor_stories.nim")
    check r.exitCode != 0
    check "must name the story module by an absolute path" in r.output

  test "a module with no registerStories names what is missing":
    let empty = work / "empty_stories.nim"
    writeFile(empty, "import isonim_email\n")
    let r = compile("tools/capture/build_stories.nim", work / "empty", empty)
    check r.exitCode != 0
    check "registerStories" in r.output

removeDir(work)
