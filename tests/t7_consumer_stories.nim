## The fixture consumer's story module (`tests/consumer/`), as the
## story tools see it once they have compiled it in (`ISONIM_EMAIL_STORIES`,
## `tools/capture/story_module.nim`): `registerStories` registers its
## stories, in its order, with their groups and descriptions, and
## registers nothing a second time; each story renders as its template
## renders, with no error, its image published to the capture fixture
## host and its text part; `registerStoryTrees` gives each story the
## tree its capture briefs are written from.
##
## `t7_consumer_driver` builds the drivers from the same module and
## checks what they write against this registry.
##
## Backend-independent (registry, pure pipeline, the module's compile-time
## image), so `just test` also runs it on JS.
import std/[strutils, unittest]
import isonim_email
import consumer/quillmoor_emails
import consumer/quillmoor_stories

const expected = [
  ("quillmoorWelcome", "onboarding", "Welcome, Robin"),
  ("quillmoorInvite", "onboarding", "Coastal Survey"),
  ("quillmoorSignInCode", "security", "Your sign-in code"),
]

suite "a consumer's story module":
  test "registerStories registers its stories, in order, once":
    registerStories()
    registerStories()
    var names: seq[string]
    for (name, _, _) in expected:
      names.add(name)
    check listStories() == names
    var i = 0
    for s in stories():
      check s.name == expected[i][0]
      check s.group == expected[i][1]
      check s.description.len > 0
      inc i
    check i == expected.len

  test "each story renders without an error, its image on the fixture host":
    for (name, _, heading) in expected:
      let r = renderStoryDiagnosed(getStory(name))
      check r.error == ""
      for d in r.diagnostics:
        check d.severity != sevError
      check heading in r.html
      check heading in r.text
      check "Quillmoor Ltd., 7 Sample Lane" in r.text
      check "src=\"https://x.test/" in r.html
      check "/quillmoor-mark.png\"" in r.html

  test "a story renders what its template renders":
    let store = memoryAssetStore("https://x.test")
    let direct = renderEmail(transactionalLayout, welcome(), assets = store)
    let (html, text) = getStory("quillmoorWelcome").render()
    check html == direct.html
    check text == direct.text
    let code = renderEmail(securityCodeLayout, signInCode(),
      assets = memoryAssetStore("https://x.test"))
    check getStory("quillmoorSignInCode").render().html == code.html

  test "registerStoryTrees gives every story its brief's tree":
    for (name, _, _) in expected:
      check not hasStoryTree(name)
    registerStoryTrees()
    for (name, _, heading) in expected:
      check hasStoryTree(name)
      let brief = expectedBlock(getStory(name), "chromium-baseline",
        "desktop", "light")
      check brief.startsWith("### Expected: " & name & " ")
      check heading in brief
      check "\"Quillmoor\"" in brief
