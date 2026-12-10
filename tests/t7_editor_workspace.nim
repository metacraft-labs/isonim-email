## The reference email editor's workspace (`examples/editor/`), headless:
## the workspace the editor bundle mounts, driven through the editor's own
## view model (`createEditorVM`, the model `mountEditor` builds), with no
## browser.
##
## Every reference email is listed once, in the reference set's order, as
## a page of the `reference` group; selecting each one in the editor gives
## a rendered Web preview whose page is the story's own HTML (its
## published images pointed at their bytes, nothing else changed) and
## whose text part is the story's text part; the editor opens on the first
## story, offers the Web only, and is read-only; another platform gets no
## preview.
##
## The bundle itself, mounted in the pinned Chromium with every story
## selected from its sidebar, is `tools/editor/editor.test.ts`.
##
## Backend-independent (registry, pure pipeline, the editor's view
## models), so `just test-email-editor` runs it on C and JS.
import std/[options, strutils, unittest]
import isonim/core/computation
import isonim/editor/types except SourceSpan
import isonim/editor/viewmodels
import isonim/editor/workspace
import isonim_email
import isonim_email/editor_stories
import editor/email_editor_workspace
import reference_set

let ws = emailEditorWorkspace()

proc countOf(s, sub: string): int =
  var at = s.find(sub)
  while at >= 0:
    inc result
    at = s.find(sub, at + sub.len)

suite "the reference email editor's workspace":
  test "test_editor_workspace_lists_every_reference_email":
    let want = referenceEmails()
    check want.len > 0
    check ws.storyGroups.len == 1
    let g = ws.storyGroups[0]
    check g.name == editorStoryGroup
    check g.kind == skPage
    check g.items.len == want.len
    for i, e in want:
      if i >= g.items.len:
        break
      let item = g.items[i]
      check item.name == e.name
      check item.description == e.description
      check item.group == editorStoryGroup
      check item.kind == skPage
    # Registering again (a hot swap rebuilds the workspace) adds nothing.
    check emailEditorWorkspace().storyGroups[0].items.len == want.len

  test "test_editor_workspace_opens_on_the_first_story_web_only_read_only":
    check ws.allowedPlatforms == emailEditorPlatforms
    check ws.initialView == evPagePreview
    check ws.initialStory.isSome
    check ws.initialStory.get.name == referenceEmails()[0].name
    check not ws.permissions.writeSource
    check ws.editAdapter == nil

  test "test_editor_workspace_previews_every_story_through_the_editor":
    let vm = createEditorVM(ws)
    for i, item in ws.storyGroups[0].items:
      let r = StoryRef(group: item.group, name: item.name, kind: item.kind,
        index: i)
      vm.setSelectedStory(r)
      let p = vm.preview.current.val
      checkpoint item.name
      check p.status == ppsRendered
      check p.story.group == item.group
      check p.story.name == item.name
      # The message's HTML and its text part, as the story renders them.
      let direct = renderStoryDiagnosed(getStory(item.name))
      check direct.error == ""
      check p.documentHtml.startsWith("<!doctype html>")
      check p.documentHtml.strip.endsWith("</html>")
      check p.documentHtml == inlinePublishedImages(direct.html)
      check p.bodyText == direct.text
      check p.bodyText.strip.len > 0
      # Every image the render published points at its bytes; the only
      # fixture-host URL left is the image a story means to be missing.
      check countOf(p.documentHtml, editorFixtureHost & "/") ==
        countOf(p.documentHtml, missingImage)
      if editorFixtureHost & "/" in direct.html.replace(missingImage, ""):
        check "data:image/" in p.documentHtml

  test "test_editor_workspace_previews_on_the_web_only":
    let item = ws.storyGroups[0].items[0]
    let r = StoryRef(group: item.group, name: item.name, kind: item.kind)
    check ws.previewHook(r, pbWeb).status == ppsRendered
    for platform in PreviewBackend:
      if platform notin emailEditorPlatforms:
        check ws.previewHook(r, platform).status == ppsUnsupportedStory
    let unknown = StoryRef(group: editorStoryGroup, name: "noSuchEmail",
      kind: skPage)
    check ws.previewHook(unknown, pbWeb).status == ppsUnsupportedStory

  test "test_editor_workspace_inlines_only_published_images":
    let page = "<img src=\"" & missingImage & "\"><a href=\"" &
      editorFixtureHost & "/unsubscribe?u=1\">x</a>"
    check inlinePublishedImages(page) == page
