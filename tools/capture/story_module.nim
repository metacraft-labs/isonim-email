## tools/capture/story_module.nim — a consumer's story module, compiled
## into the story driver (`build_stories.nim`) and the brief driver
## (`tools/review/brief_driver.nim`).
##
## By default the drivers register this repository's own stories. Built
## with `-d:isonimEmailStories=<absolute path of a .nim module>`, they
## register that module's stories instead, and only those. The module
## exports:
##
## - `registerStories*()` (required): registers every story, with
##   `registerStory` or the `story` template;
## - `registerStoryTrees*()` (optional): registers each story's
##   authoring tree with `registerStoryTree`, which the capture briefs
##   are written from. Without it, `--list`, `--preview` and the MIME
##   build work, and the brief driver refuses the module's stories.
##
## The tools that build the drivers pass the define: `just
## email-shots-build` and `just email-shots` from `ISONIM_EMAIL_STORIES`,
## `just email-preview` from `--stories` or the same variable. Extra
## import paths the module needs (its own `src/`, say) go in
## `ISONIM_EMAIL_STORIES_PATH`, separated like `PATH`.
import std/macros

const isonimEmailStories* {.strdefine.} = ""
  ## The consumer's story module: an absolute path, `""` for this
  ## repository's own stories.

const hasConsumerStories* = isonimEmailStories.len > 0
  ## True when the drivers are built for a consumer's story module.

macro importConsumerStories*(): untyped =
  ## `import "<isonimEmailStories>" as consumerStories`, at the call
  ## site (top level).
  let path = isonimEmailStories
  if path.len == 0:
    error("importConsumerStories: -d:isonimEmailStories is not set")
  if not (path[0] == '/' or (path.len > 2 and path[1] == ':' and
      path[2] in {'\\', '/'})):
    error("-d:isonimEmailStories must name the story module by an " &
      "absolute path, not '" & path & "'")
  result = nnkImportStmt.newTree(nnkInfix.newTree(ident"as",
    newLit(path), ident"consumerStories"))
