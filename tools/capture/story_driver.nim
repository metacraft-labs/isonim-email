## tools/capture/story_driver.nim — a consumer's own stories in the
## story drivers.
##
## The story drivers (`build_stories.nim`, `../review/brief_driver.nim`)
## register this repository's stories by default. Compiled with
## `-d:isonimEmailStoryDriver=<absolute path to a .nim module>`, they
## register that module's stories instead, and nothing of this
## repository's: the driver module is a consumer's, in its own
## repository, and the preview server, the captures and
## `just build-stories` build drivers of their own for it
## (`story_driver.ts`, which also adds the module's directory and any
## `ISONIM_EMAIL_STORY_PATHS` to the compile's search path).
##
## The driver module's contract:
##
## - `proc registerStories*()` (required): registers every story, with
##   the `story` template or `registerStory`. Called once per driver run.
## - `proc registerStoryTrees*()` (optional): registers, with
##   `registerStoryTree`, the semantic tree each story renders from. The
##   review briefs of `just email-shots` are written from these trees,
##   so a capture run needs one per captured story (a story registered
##   with the `story` template brings its own: its template run on its
##   data); the preview server and `build-stories` do not.
##
## `tests/consumer/` is a fixture consumer laid out as another
## repository would be.
import std/[macros, os, strutils]

const isonimEmailStoryDriver* {.strdefine.} = ""
  ## The consumer's driver module, an absolute path; empty for this
  ## repository's own stories.

const hasStoryDriver* = isonimEmailStoryDriver.len > 0
  ## True when the drivers were compiled for a consumer's module.

macro importStoryDriver*(): untyped =
  ## `import "<the driver module>" as storyDriverModule`, emitted at the
  ## call site (top level of a driver), or nothing without a driver.
  ## Refuses, at compile time, a path that is relative or names no
  ## `.nim` file.
  result = newStmtList()
  if not hasStoryDriver:
    return
  let path = isonimEmailStoryDriver
  if not isAbsolute(path):
    error("isonimEmailStoryDriver must be an absolute path to a .nim " &
      "module, got '" & path & "'")
  if not path.endsWith(".nim"):
    error("isonimEmailStoryDriver must name a .nim module, got '" &
      path & "'")
  if not fileExists(path):
    error("isonimEmailStoryDriver names no file: '" & path & "'")
  result.add(nnkImportStmt.newTree(nnkInfix.newTree(ident("as"),
    newLit(path[0 .. ^5]), ident("storyDriverModule"))))
