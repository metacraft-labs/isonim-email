## The fixture consumer's story module: the module a consumer names to
## the story tools (`ISONIM_EMAIL_STORIES=…/quillmoor_stories.nim`, or
## `just email-preview --stories …`) so that previews, captures and the
## story driver's `--list` show its stories, and only those.
##
## The tools compile it into the story driver and the brief driver
## (`tools/capture/story_module.nim`). The contract:
##
## - `registerStories*()` registers every story (`registerStory`, or the
##   `story` template), each render closure returning `(html, text)` and
##   raising `StoryError` on an error diagnostic;
## - `registerStoryTrees*()`, optional, registers the authoring tree of
##   each story (`registerStoryTree`), from which the capture briefs are
##   written.
##
## The images are published to the capture fixture host
## (`https://x.test`); under `ISONIM_EMAIL_DERIVED_ASSETS`, which the
## preview server and the capture CLI set, each one is also written to
## that directory, which they serve as the fixture host. Nothing here
## imports this repository's own story kit (`tests/stories/`): a
## consumer has only the library.
##
## Backend-independent (tree building and the render), so its tests
## run on C and JS (`tests/t7_consumer_stories.nim`).
import isonim_email
import quillmoor_emails
when not defined(js):
  import std/os

const fixtureHost = "https://x.test"
  ## The capture fixture host.

proc fixtureAssets(): AssetStore =
  ## The fixture host as an asset store; each published image also
  ## written to `ISONIM_EMAIL_DERIVED_ASSETS` when that is set.
  var hook: UploadHook = nil
  when not defined(js):
    let dir = getEnv("ISONIM_EMAIL_DERIVED_ASSETS")
    if dir.len > 0:
      hook = proc(a: AssetRef): string =
        let path = dir / assetBaseName(a.name)
        if a.bytes.len > 0 and (not fileExists(path) or
            readFile(path) != a.bytes):
          createDir(dir)
          writeFile(path, a.bytes)
        hostedUrl(fixtureHost, a)
  memoryAssetStore(fixtureHost, hook)

type QuillmoorStory = object
  name, group, description: string
  tree: proc(): EmailNode {.closure.}
  render: proc(): RenderedEmail {.closure.}

template entry(n, g, desc: string; tpl, data: untyped): QuillmoorStory =
  QuillmoorStory(name: n, group: g, description: desc,
    tree: proc(): EmailNode = renderAuthoringTree(tpl, data),
    render: proc(): RenderedEmail =
      renderEmail(tpl, data, assets = fixtureAssets()))

proc quillmoorStories*(): seq[QuillmoorStory] =
  ## The stories, in the order they are registered.
  @[
    entry("quillmoorWelcome", "onboarding", "Welcome: the workspace " &
      "is ready, three first steps in Markdown, one button.",
      transactionalLayout, welcome()),
    entry("quillmoorInvite", "onboarding", "Invitation to a shared " &
      "notebook, with its expiry.", transactionalLayout, invite()),
    entry("quillmoorSignInCode", "security", "One-time sign-in code " &
      "with a magic link and the didn't-request-this warning.",
      securityCodeLayout, signInCode()),
  ]

proc storyOf(s: QuillmoorStory): StoryRenderProc =
  ## The render closure: the HTML and text part, or a `StoryError`
  ## naming the first error; the diagnostics noted for the preview
  ## server and the editor.
  result = proc(): StoryHtml =
    let res = s.render()
    noteStoryDiagnostics(res.diagnostics)
    for d in res.diagnostics:
      if d.severity == sevError:
        raise newException(StoryError, "story '" & s.name & "': " &
          d.code & ": " & d.message)
    (res.html, res.text)

proc registerStories*() =
  ## Registers every story. Building twice in one program registers
  ## nothing the second time (`registerStory` refuses a duplicate).
  for s in quillmoorStories():
    if not hasStory(s.name):
      registerStory(Story(name: s.name, group: s.group,
        description: s.description, render: storyOf(s)))

proc registerStoryTrees*() =
  ## The trees the capture briefs of those stories are written from.
  for s in quillmoorStories():
    registerStoryTree(s.name, s.tree)
