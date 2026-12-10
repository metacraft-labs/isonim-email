## tests/consumer/stories/lumen_stories.nim — the fixture consumer's
## story driver module.
##
## What a repository with its own emails writes to preview and capture
## them with this repository's tools (`docs/consumer-stories.md`):
##
##   just build-stories --driver tests/consumer/stories/lumen_stories.nim \
##     --path tests/consumer/src --list
##
## The contract (`tools/capture/story_driver.nim`): `registerStories`
## registers every story; `registerStoryTrees` registers the tree each
## one renders from, which `just email-shots` writes its review briefs
## from. The stories render with fixed, fictional data
## (`lumen_notices`'s samples).
##
## Images: each render publishes the consumer's images to the capture
## fixture host (`https://x.test`), and, when the preview server or the
## capture CLI names a directory in `ISONIM_EMAIL_DERIVED_ASSETS`, writes
## them there under their published names, where that host serves them
## from. A consumer whose images already live on a host the browser can
## reach publishes them there instead.
##
## Backend-independent: registering and rendering also run on JS
## (`tests/t7_consumer_stories.nim`).
import isonim_email
import lumen_notices
when not defined(js):
  import std/os

const
  storyGroup* = "lumen"
    ## The one group of the fixture consumer's stories.
  previewHost* = "https://x.test"
    ## The capture fixture host, which the preview server and the
    ## captures serve offline.

proc previewStore(): AssetStore =
  ## The images published to the fixture host, and written where it
  ## serves them from when a driver run names that directory.
  var hook: UploadHook = nil
  when not defined(js):
    let dir = getEnv("ISONIM_EMAIL_DERIVED_ASSETS")
    if dir.len > 0:
      hook = proc (a: AssetRef): string =
        let path = dir / assetBaseName(a.name)
        if a.bytes.len > 0 and (not fileExists(path) or
            readFile(path) != a.bytes):
          createDir(dir)
          writeFile(path, a.bytes)
        hostedUrl(previewHost, a)
  memoryAssetStore(previewHost, hook)

proc storyOf[T](name: string; tpl: EmailTemplate[T]; data: T):
    StoryRenderProc =
  ## The render closure: the HTML and text part, with the render's
  ## diagnostics noted for the preview server, and refused (a
  ## `StoryError`) on an error diagnostic.
  result = proc(): StoryHtml =
    let res = renderEmail(tpl, data, assets = previewStore())
    noteStoryDiagnostics(res.diagnostics)
    for d in res.diagnostics:
      if d.severity == sevError:
        raise newException(StoryError, "story '" & name & "': " &
          d.code & ": " & d.message)
    (res.html, res.text)

type
  LumenStory* = tuple[name, description: string; render: StoryRenderProc;
    tree: proc(): EmailNode {.closure.}]

proc lumenStories*(): seq[LumenStory] =
  ## The fixture consumer's stories, in the order they are listed.
  let renewal = sampleRenewal()
  let renewalLong = sampleRenewalLongNames()
  let invite = sampleInvite()
  @[
    (name: "lumenRenewal",
      description: "A plan renewal reminder: the plan, its date and " &
        "amount, and a link to manage it.",
      render: storyOf("lumenRenewal", renewalReminder, renewal),
      tree: proc(): EmailNode = renewalReminder(EmailRenderer(), renewal)),
    (name: "lumenRenewalLongNames",
      description: "The renewal reminder with long names, a long plan " &
        "and a long link.",
      render: storyOf("lumenRenewalLongNames", renewalReminder,
        renewalLong),
      tree: proc(): EmailNode =
        renewalReminder(EmailRenderer(), renewalLong)),
    (name: "lumenInvite",
      description: "A team invitation with one button that accepts it.",
      render: storyOf("lumenInvite", teamInvite, invite),
      tree: proc(): EmailNode = teamInvite(EmailRenderer(), invite)),
  ]

proc registerStories*() =
  ## Registers the fixture consumer's stories, once: a second call (a
  ## second workspace built in the same program) registers nothing.
  for s in lumenStories():
    if not hasStory(s.name):
      registerStory(Story(name: s.name, group: storyGroup,
        description: s.description, render: s.render))

proc registerStoryTrees*() =
  ## The trees the stories' review briefs are written from.
  for s in lumenStories():
    registerStoryTree(s.name, s.tree)
