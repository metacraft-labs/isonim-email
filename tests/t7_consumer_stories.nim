## The fixture consumer (`tests/consumer/`): a repository's own emails
## registered by its story driver module
## (`tests/consumer/stories/lumen_stories.nim`), the module the story
## drivers, the preview server and `just email-shots` compile in with
## `--driver` (`tools/capture/story_driver.nim`, `story_driver.ts`).
##
## The module honours the driver contract: `registerStories` registers
## the consumer's three stories, in order, in their group, once however
## often it is called; each renders with no error, its own images
## published to the capture fixture host; and `registerStoryTrees` gives
## every story the tree its review briefs are written from. The drivers
## built for the module are exercised end to end by
## `tools/capture/story_driver.test.ts`.
##
## `t7_consumer_stories.nims` puts the consumer's sources on the search
## path, as `--driver-path tests/consumer/src` does for the drivers.
##
## Backend-independent (registry and pure pipeline), so `just test`
## also runs it on JS.
import std/[strutils, unittest]
import isonim_email
import consumer/stories/lumen_stories
import lumen_notices

const expected = ["lumenRenewal", "lumenRenewalLongNames", "lumenInvite"]

registerStories()

suite "a consumer's story driver module":
  test "test_consumer_driver_registers_its_stories_in_order":
    var names: seq[string] = @[]
    for s in stories():
      names.add(s.name)
      check s.group == storyGroup
      check s.description.len > 0
    check names == @expected

  test "test_consumer_driver_registers_once":
    registerStories()
    registerStories()
    check listStories() == @expected

  test "test_consumer_stories_render_without_error":
    for name in expected:
      let res = renderStoryDiagnosed(getStory(name))
      check res.error == ""
      for d in res.diagnostics:
        check d.severity != sevError
      check res.html.startsWith("<!doctype html")
      check res.text.len > 0
      # The consumer's own logo, published to the fixture host the
      # preview server and the captures serve offline.
      check (previewHost & "/") in res.html
      check "/lumen-mark.png" in res.html

  test "test_consumer_stories_carry_their_fixture_data":
    let renewal = getStory("lumenRenewal").render()
    check "Your plan renews soon" in renewal.html
    check sampleRenewal().amount in renewal.html
    check sampleRenewal().renewsOn in renewal.text
    let long = getStory("lumenRenewalLongNames").render()
    check sampleRenewalLongNames().customer in long.html
    let invite = getStory("lumenInvite").render()
    check ("Join " & sampleInvite().team & " on Lumen") in invite.html
    check sampleInvite().acceptUrl in invite.text

  test "test_consumer_stories_render_deterministically":
    for name in expected:
      check getStory(name).render() == getStory(name).render()

  test "test_consumer_driver_registers_a_tree_per_story":
    for name in expected:
      check not hasStoryTree(name)
    registerStoryTrees()
    for name in expected:
      check hasStoryTree(name)
    let brief = expectedBlock(getStory("lumenInvite"), "apple", "desktop",
      "light")
    check brief.startsWith("### Expected: lumenInvite — apple")
    check ("Heading \"Join " & sampleInvite().team & " on Lumen\"") in brief
    check "Button \"Accept the invitation\"" in brief
