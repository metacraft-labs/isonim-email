# Previewing and capturing your own stories

<!-- markdownlint-disable-file MD013 -->

The story registry drives this repository's previews, captures and
goldens. A repository that sends its own emails with isonim-email uses
the same tools on its own stories: it writes one Nim module that
registers them, and names that module to the tools. The tools then
compile their story drivers for it, and serve its stories instead of
this repository's.

## The story driver module

A story driver module is a Nim module that exports:

- `proc registerStories*()` (required): registers every story, with the
  `story` template or with `registerStory(Story(name:, group:,
  description:, render:))`. The render closure returns the HTML and the
  text part, notes its diagnostics with `noteStoryDiagnostics` and raises
  `StoryError` on an error. The tools call it once per run; guard it if
  your own code calls it again (`hasStory`), since `registerStory`
  refuses a duplicate name.
- `proc registerStoryTrees*()` (optional): registers, with
  `registerStoryTree(name, build)`, the semantic tree each story renders
  from. `just email-shots` writes its review briefs from these trees, so
  a capture run needs one for every story it captures. A story
  registered with the `story` template brings its own (its template
  run on its data), and a registered tree replaces it. The preview
  server and `build-stories` do not use them.

Stories use fixed data: a story renders the same bytes every time.

```nim
import isonim_email
import lumen_notices        # your templates, from your own sources

proc registerStories*() =
  if not hasStory("lumenInvite"):
    registerStory(Story(name: "lumenInvite", group: "lumen",
      description: "A team invitation.",
      render: proc(): StoryHtml =
        let res = renderEmail(teamInvite, sampleInvite())
        noteStoryDiagnostics(res.diagnostics)
        (res.html, res.text)))

proc registerStoryTrees*() =
  registerStoryTree("lumenInvite",
    proc(): EmailNode = teamInvite(EmailRenderer(), sampleInvite()))
```

`tests/consumer/` is a complete fixture consumer, laid out as another
repository would be: its templates (`src/lumen_notices.nim`), its images
(`assets/`) and its driver module (`stories/lumen_stories.nim`).

## Naming the module

Every tool takes the module the same way:

- the module: `--driver MODULE.nim`, or `ISONIM_EMAIL_STORY_DRIVER`;
- more search paths: `--driver-path DIR` (repeatable), or
  `ISONIM_EMAIL_STORY_PATHS` (separated by `:`).

A relative path is taken from this checkout's root. The module's own
directory is always on the search path; add the directories your module
imports from (your sources) with `--driver-path`. Your repository's
`config.nims` is not read: the drivers are programs of this repository,
compiled with its configuration (the library and its sibling checkouts)
plus your paths.

```sh
# List the stories (JSON), render them for a preview, or build their MIME.
just build-stories --driver tests/consumer/stories/lumen_stories.nim \
  --driver-path tests/consumer/src --list
just build-stories --driver … --driver-path … --preview build/lumen-preview
just build-stories --driver … --driver-path … build/lumen-mime lumenInvite

# Serve them on http://127.0.0.1:4610/, rebuilt when your files change.
just email-preview --driver ../my-app/emails/stories.nim --driver-path ../my-app/src

# Capture them.
ISONIM_EMAIL_STORY_DRIVER=../my-app/emails/stories.nim \
ISONIM_EMAIL_STORY_PATHS=../my-app/src \
  just email-shots --full --schemes light,dark
```

Without a module, every tool serves this repository's stories, as it
always has.

## What the tools do with it

- The drivers for a module are built into
  `build/story-drivers/<module>-<hash>/` (the hash covers the module and
  its search paths), so this repository's drivers
  (`build/capture/build-stories`, `build/review/brief-driver`) are never
  overwritten. A driver is rebuilt when a Nim source or a compiled-in
  image is newer than it, under this repository's sources or your
  directories.
- `build-stories --list` names the module in its `driver` field (empty
  for this repository's stories).
- The preview server watches your module's directory and each
  `--driver-path` directory as well as its own, and links a diagnostic
  to your source lines.
- `email-shots --driver` accepts either a built `build-stories` binary or
  a `.nim` module; with a module, both drivers are built for it.

## Images

The preview server and the captures render offline: an image loads only
from the capture fixture host, `https://x.test`. To see your own images
there, publish them to that host while previewing and write their bytes
to the directory the tools name in `ISONIM_EMAIL_DERIVED_ASSETS`, under
their published names; the fixture host serves that directory. The
fixture consumer's `previewStore` in `stories/lumen_stories.nim` does
exactly this. Images published to a host the browser can reach need
nothing more in the preview, but the captures do not load them.

## Tests

`tests/t7_consumer_stories.nim` checks the fixture consumer's module
against the contract on C and JS. `tools/capture/story_driver.test.ts`
builds the drivers for it, runs `--list`, `--preview` and the MIME and
brief builds, runs `email-shots` up to its captures, and serves the
consumer from a copy outside the checkout through the preview server
(its stories, its images, its sources and a rebuild on change).
