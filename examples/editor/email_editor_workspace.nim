## The reference email editor: an IsoNim editor workspace over this
## library's reference emails (`examples/reference_set.nim`).
##
## This is the workspace a consumer repository builds for its own
## emails, with the library's reference set standing in for the
## consumer's templates. It has three parts, each the consumer's to
## write the same way:
##
## 1. **Registration.** `registerEditorStories` registers every
##    reference email as a story in the registry (`isonim_email/stories`),
##    group `reference`. A story renders the email with a fixed fixture
##    and an asset store, and is refused when its render reports an
##    error, exactly as the capture and preview drivers register them.
## 2. **The workspace.** `emailEditorWorkspace` hands the registry to
##    the editor through `isonim_email/editor_stories`: the sidebar
##    groups (`emailStoryGroups()`), the preview hook
##    (`emailPreviewHook()`) and the platforms an email previews on
##    (`emailEditorPlatforms`, the Web only).
## 3. **Images in the preview.** The stories publish their images to the
##    capture fixture host (`https://x.test/<hash>/<name>`, the URL form
##    of R-IMG-07 on a reserved host), so the message's HTML is the one
##    the captures and goldens see. That host does not exist outside the
##    capture harness, so the workspace's preview hook points each image
##    the render published at its bytes (a `data:` URL) before the
##    editor shows the page. Only the preview changes: the image a story
##    means to be missing (`missingImage`) stays missing, and the text
##    part is untouched. A consumer publishing to a real host has no need
##    of this step.
##
## Everything here builds on the C and JS targets: the editor bundle
## (`examples/editor/main.nim`, `nim js`) renders each story in the
## browser when it is selected, and the workspace test
## (`tests/t7_editor_workspace.nim`) runs it on both.
import std/[algorithm, base64, options, strutils, tables]
import isonim/editor/types except SourceSpan
import isonim/editor/workspace
import isonim_email
import isonim_email/editor_stories
import reference_set

const
  editorFixtureHost* = "https://x.test"
    ## The host the stories publish their images to: the capture
    ## fixture host, so a story's HTML is the one the captures render.
  editorWorkspaceTitle* = "isonim-email reference emails"
    ## The workspace's title in the editor.
  editorStoryGroup* = "reference"
    ## The registry group (and so the sidebar group) of every story.

var publishedImages = initTable[string, string]()
  ## Every image a story's render published, by its hosted URL, as a
  ## `data:` URL holding its bytes (filled by the stories' asset store).

proc dataUrl(a: AssetRef): string =
  "data:" & a.mime & ";base64," & encode(a.bytes)

proc editorAssetStore*(): AssetStore =
  ## An asset store on the fixture host that keeps the bytes of each
  ## image it publishes, for the preview hook to inline.
  memoryAssetStore(editorFixtureHost, proc (a: AssetRef): string =
    result = hostedUrl(editorFixtureHost, a)
    if a.bytes.len > 0:
      publishedImages[result] = dataUrl(a))

proc storyOf(e: ReferenceEmail): StoryRenderProc =
  ## The story's render closure: the HTML and text part, or a
  ## `StoryError` naming the first error; the render's diagnostics are
  ## noted for the editor's readers.
  result = proc(): StoryHtml =
    let res = e.render(defaultTarget(), editorAssetStore())
    noteStoryDiagnostics(res.diagnostics)
    for d in res.diagnostics:
      if d.severity == sevError:
        raise newException(StoryError, "reference email '" & e.name &
          "': " & d.code & ": " & d.message)
    (res.html, res.text)

var registered = false

proc registerEditorStories*() =
  ## Registers every reference email as a story, once.
  if registered:
    return
  registered = true
  for e in referenceEmails():
    registerStory(Story(name: e.name, group: editorStoryGroup,
      description: e.description, render: storyOf(e)))

proc inlinePublishedImages*(html: string): string =
  ## `html` with each image a story's render published (its URL on the
  ## fixture host, wherever it appears: an `img`, a VML fill, a CSS
  ## background) pointed at its bytes; any other URL is left as it is.
  ## The longest URL is replaced first, so no URL is cut short by
  ## another that begins it.
  result = html
  if editorFixtureHost notin result:
    return
  var urls: seq[string] = @[]
  for url in publishedImages.keys:
    urls.add(url)
  urls.sort(proc (a, b: string): int = cmp(b.len, a.len))
  when defined(js):
    # On JS, Nim's string append overflows the engine's stack on a page
    # this size (a message near the budget with its images inlined), so
    # the replacing is the engine's own.
    proc replaceAll(s, sub, by: cstring): cstring {.
      importjs: "#.split(#).join(#)".}
    var page = cstring(result)
    for url in urls:
      if url in result:
        page = replaceAll(page, cstring(url), cstring(publishedImages[url]))
    result = $page
  else:
    for url in urls:
      if url in result:
        result = result.replace(url, publishedImages[url])

proc editorPreviewHook*(): ProjectPreviewHook =
  ## `emailPreviewHook()` with the published images inlined into the
  ## rendered page (see the module comment, part 3).
  let inner = emailPreviewHook()
  result = proc(story: StoryRef; platform: Platform): ProjectPreview =
    result = inner(story, platform)
    if result.status == ppsRendered:
      result.documentHtml = inlinePublishedImages(result.documentHtml)

proc emailEditorWorkspace*(): EditorWorkspace =
  ## The editor workspace over the reference emails: every story a page
  ## of its group, previewed on the Web, read-only (the default
  ## permissions: the editor shows the emails, it does not edit their
  ## source).
  registerEditorStories()
  let groups = emailStoryGroups()
  var first = none(StoryRef)
  if groups.len > 0 and groups[0].items.len > 0:
    let item = groups[0].items[0]
    first = some(StoryRef(group: item.group, name: item.name,
      kind: item.kind, index: 0))
  newEditorWorkspace(editorWorkspaceTitle, groups,
    id = "isonim-email-reference",
    description = "The isonim-email reference emails, rendered live by " &
      "the library in the browser: each story is a whole message, its " &
      "preview the message's HTML, with its plain-text part.",
    initialView = evPagePreview,
    initialStory = first,
    previewHook = editorPreviewHook(),
    allowedPlatforms = emailEditorPlatforms)
