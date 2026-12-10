## The reference email editor's browser entry point: `nim js` builds
## this into `build/email-editor/email_editor.js`, which
## `examples/editor/index.html` loads (`just email-editor-build`,
## `just email-editor-serve`).
##
## It builds the workspace (`email_editor_workspace.nim`) and hands it
## to the editor's `mountEditor`, which attaches the editor shell to the
## page. The stories render here, in the browser, when one is selected:
## the bundle carries the library and the reference emails, so the
## preview is the library's own render, not a file made beforehand.
##
## Besides the editor's own page handle, the bundle installs
## `window.__isonimEmailEditor`, read by the headless test
## (`examples/editor/editor.test.ts`): `stories()` lists the sidebar
## groups the workspace handed over, `current()` the preview the editor
## holds for the selected story (status, story, the HTML and the text
## part).

when not defined(js):
  {.error: "examples/editor/main.nim is the editor bundle; compile it with `nim js`".}

import std/json
import isonim/core/[computation, signals]
import isonim/editor
import isonim/editor/browser
import email_editor_workspace

proc storiesJson(ws: EditorWorkspace): cstring =
  var groups = newJArray()
  for g in ws.storyGroups:
    var items = newJArray()
    for item in g.items:
      items.add(%*{"group": item.group, "name": item.name,
        "description": item.description, "kind": $item.kind})
    groups.add(%*{"name": g.name, "items": items})
  cstring($groups)

proc previewJson(vm: EditorVM): cstring =
  let p = vm.preview.current.val
  cstring($(%*{"status": $p.status, "group": p.story.group,
    "name": p.story.name, "title": p.title, "html": p.documentHtml,
    "text": p.bodyText}))

proc installEmailEditorHandle(vm: EditorVM; ws: EditorWorkspace) =
  let listing = storiesJson(ws)
  let stories = proc(): cstring = listing
  let current = proc(): cstring = previewJson(vm)
  {.emit: ["globalThis.__isonimEmailEditor = {stories: () => JSON.parse(",
    stories, "()), current: () => JSON.parse(", current, "())};"].}

proc main() =
  let ws = emailEditorWorkspace()
  let vm = mountEditor(ws)
  installEmailEditorHandle(vm, ws)

main()
