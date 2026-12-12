## isonim_email/review/brief.nim — the review-brief generator.
##
## Renders the "expected on the screenshot" block for one
## (story, family, viewport, scheme) from the story's rendered semantic
## tree: the authoring tree through validate → P5 styles → P7 a11y (the
## `renderPipeline` passes up to lowering — lowering consumes the tree,
## so the brief stops before it). `tools/review/brief_driver.nim` emits
## one `brief-<family>-<viewport>-<scheme>.md` per combination; the
## static half of the brief is
## `tools/review/email-visual-review-brief.md`.
##
## Trees reach the brief through a side registry (`registerStoryTree`):
## `Story` fuses template + data into a bytes-only `render` closure
## (stories.nim), so the semantic tree is registered alongside by the
## driver and the tests. A story without one fails loudly.
##
## Pure tree building plus pure passes: identical on the C and JS
## targets.

import std/[strutils, tables, unicode]
import ../renderer
import ../stories
import ../target
import ../diagnostics
import ../passes/lint
import ../passes/validate
import ../passes/styles
import ../passes/a11y
import ../passes/layout
import ../style/tokens
import ../patterns
import ../primitives
import ../navigation
import ../content
import ../lower/button_style
import ../lower/table_style
import ../lower/conditional
import ../raw
from ../lower/image import altStyle, altFitsOneLine

## The client families an edit to this module can change: read by
## the capture CLI to pick the families of an `--affected` run.
const affects*: set[ClientFamily] = {}

type
  StoryTreeProc* = proc(): EmailNode {.closure.}
    ## Builds a fresh semantic tree for a story (one call per brief:
    ## the passes mutate, so trees are never shared).

  BriefError* = object of ValueError
    ## Unknown brief family, or a story with no registered tree.

var storyTrees = initTable[string, StoryTreeProc]()
var storyDarkModes = initTable[string, DarkModeStrategy]()

proc registerStoryTree*(name: string; build: StoryTreeProc;
    darkMode = dmAccommodate) =
  ## Registers the tree builder for `name`, with the dark mode the story
  ## renders under (a `designed` story's brief reads its dark palette
  ## from the tokens, as the render does). Re-registering replaces:
  ## tests re-register fixtures freely.
  if name.len == 0:
    raise newException(BriefError, "story name must not be empty")
  if build == nil:
    raise newException(BriefError,
      "story '" & name & "' has no tree builder")
  storyTrees[name] = build
  storyDarkModes[name] = darkMode

proc hasStoryTree*(name: string): bool =
  ## True when `name` has a registered tree builder.
  name in storyTrees

proc storyHasTree*(story: Story): bool =
  ## True when the briefs of `story` have a tree to be written from: a
  ## registered one, or the story's own (the `story` template's).
  story.name in storyTrees or story.tree != nil

# ----------------------------------------------------------------------------
# Capture-matrix mirror (duplicate by design)
# ----------------------------------------------------------------------------
# Families, viewports and schemes repeat the `email-shots.ts` matrix
# constants (`FAMILIES`, `NAMED_VIEWPORTS`, the default `--schemes`):
# TS/Nim sharing is awkward, so the two are duplicated with this
# comment — update both together. The dark stance, display names and
# backend labels below are the brief's own working table.

const briefFamilies* = ["apple", "thunderbird", "chromium-baseline",
  "gmailWeb", "ganga", "outlookWeb", "imagesOff", "wordApprox"]
  ## Backend-A capture families (mirrors `FAMILIES`).

const briefViewports* = [("mobile", 375), ("desktop", 800)]
  ## Named viewports (mirrors `NAMED_VIEWPORTS`).

const briefSchemes* = ["light", "dark", "forced-dark"]
  ## Colour schemes (mirrors the `--schemes` vocabulary).

proc checkFamily(family: string) =
  if family notin briefFamilies:
    raise newException(BriefError, "unknown brief family '" & family &
      "' (known: " & briefFamilies.join(", ") & ")")

proc familyApproximation*(family: string): bool =
  ## True when backend A emulates the family (mirrors the
  ## `approximation` flag of `FAMILIES`).
  checkFamily(family)
  family != "apple"

proc familyHonoursDark*(family: string): bool =
  ## True when the family applies dark mode to the body. Gmail web
  ## does not; GANGA strips all head CSS, so `@dark` head rules
  ## cannot apply (families.nim); the Word engine has no email dark
  ## mode. `imagesOff` inherits Chromium: the transform only swaps
  ## images for alt-text boxes.
  checkFamily(family)
  family notin ["gmailWeb", "ganga", "wordApprox"]

proc familyDisplay*(family: string): string =
  ## The family name as readers see it in the "Not expected" line.
  checkFamily(family)
  case family
  of "apple": "Apple Mail"
  of "thunderbird": "Thunderbird"
  of "chromium-baseline": "the baseline engine"
  of "gmailWeb": "Gmail web"
  of "ganga": "GANGA"
  of "outlookWeb": "Outlook web"
  of "imagesOff": "images-off rendering"
  else: "Word-engine Outlook" # wordApprox; checkFamily ruled out else

proc familyLintFamily*(family: string): tuple[found: bool;
    fam: ClientFamily] =
  ## The `ClientFamily` whose declared degradations apply to `family`.
  ## `wordApprox` reads `cfOutlookWord` (it approximates classic
  ## Outlook — never a stand-in for Word);
  ## `imagesOff`
  ## and `chromium-baseline` have none (alt-text path / no
  ## degradations).
  checkFamily(family)
  case family
  of "apple": (true, cfApple)
  of "thunderbird": (true, cfThunderbird)
  of "gmailWeb": (true, cfGmailWeb)
  of "ganga": (true, cfGanga)
  of "outlookWeb": (true, cfOutlookWeb)
  of "wordApprox": (true, cfOutlookWord)
  else: (false, cfApple)

proc audienceLintFamily(family: string): tuple[found: bool;
    fam: ClientFamily] =
  ## As `familyLintFamily`, for a real client's audience family too:
  ## `yahoo` has real clients (hosted Yahoo Mail) but no backend-A
  ## emulation.
  if family == "yahoo": (true, cfYahoo) else: familyLintFamily(family)

proc viewportWidth*(viewport: string): int =
  ## The layout width: named widths from `NAMED_VIEWPORTS`, else the
  ## leading number of a custom viewport (`600@2x` → 600), else the
  ## target breakpoint.
  for (name, width) in briefViewports:
    if viewport == name:
      return width
  var width = 0
  var digits = 0
  for c in viewport:
    if c notin {'0' .. '9'}:
      break
    width = width * 10 + (c.ord - '0'.ord)
    inc digits
    if width > 100_000:
      break
  if digits > 0:
    return width
  defaultTarget().breakpoint

proc viewportLabel*(viewport: string): string =
  ## `mobile 375` for named viewports, the token as-is otherwise.
  for (name, width) in briefViewports:
    if viewport == name:
      return name & " " & $width
  viewport

proc declaredDegradations*(): seq[ExpectedDegradation] =
  ## The components' declared fallbacks known so far. Component work
  ## extends this list with the CSS their lowering emits (the lint.nim
  ## seed precedent).
  @[
    expectDegradation(lkProperty, "border-radius", {cfOutlookWord},
      "button corners render square; only the label text is a link " &
      "(R-BTN-02)"),
  ]

# ----------------------------------------------------------------------------
# Tree readers
# ----------------------------------------------------------------------------

proc normKey(key: string): string =
  ## Style-key comparison form: lower-cased, `@variant:` prefix
  ## dropped, snake_case folded to kebab-case. The brief walks the
  ## pre-lowering tree either side of P5 normalisation, so both
  ## spellings match.
  var k = key.toLowerAscii()
  if k.startsWith("@"):
    let sep = k.find(':')
    if sep > 0:
      k = k[sep + 1 .. ^1]
  k.replace("_", "-")

proc styleValue(node: EmailNode; prop: string): string =
  ## First style value for `prop` under either spelling, or "".
  let want = normKey(prop)
  for key, value in node.styles.pairs:
    if normKey(key) == want:
      return value
  ""

proc attrValue(node: EmailNode; name: string): string =
  ## First attribute value for `name` (case-insensitive), or "".
  let want = name.toLowerAscii()
  for key, value in node.attrs.pairs:
    if key.toLowerAscii() == want:
      return value
  ""

proc collectText(node: EmailNode): string =
  ## Every descendant `enText` payload in document order (the lint.nim
  ## collector, restated — that one is private).
  if node == nil:
    return ""
  if node.kind == enText:
    return node.text
  for c in node.children:
    result.add(collectText(c))

proc tagLower(node: EmailNode): string =
  if node.kind == enElement: node.tag.toLowerAscii() else: ""

proc docBackground(doc: EmailNode): string =
  ## The document background, mirroring lower/document.nim's fallback
  ## order (attrs, then styles, then the `#ffffff` default).
  let a = attrValue(doc, "background_color")
  if a.len > 0:
    return a
  let s = styleValue(doc, "background-color")
  if s.len > 0:
    return s
  "#ffffff"

proc splitSize(value: string): tuple[num, unit: string] =
  var i = 0
  while i < value.len and value[i] in {'0' .. '9', '.', ' '}:
    inc i
  (value[0 ..< i].strip(), value[i .. ^1].strip().toLowerAscii())

proc formatSize(value: string): string =
  ## `140px` → `140 px`; anything else passes through.
  let (num, unit) = splitSize(value)
  if num.len > 0 and unit in ["px", "em", "rem", "pt"]:
    num & " " & unit
  else:
    value

proc joinNames(names: seq[string]): string =
  case names.len
  of 0: ""
  of 1: names[0]
  of 2: names[0] & " and " & names[1]
  else: names[0 .. ^2].join(", ") & " and " & names[^1]

# ----------------------------------------------------------------------------
# Present-list lines (one per element, in document order)
# ----------------------------------------------------------------------------

proc headingLine(node: EmailNode; firstH1: var bool): string =
  let text = collectText(node).strip()
  if tagLower(node) == "h1":
    if not firstH1:
      firstH1 = true
      return "Heading \"" & text & "\" (largest text)."
    return "Heading \"" & text & "\"."
  "Heading " & tagLower(node) & " \"" & text & "\"."

proc textOutsideIf(node: EmailNode): string =
  ## The text of `node` without what a `mailIf` inside it targets (that
  ## part shows in some clients only; its own line says which).
  if node == nil:
    return ""
  if node.kind == enText:
    return node.text
  if node.kind == enElement and node.tag == "mailIf":
    return ""
  for c in node.children:
    result.add(textOutsideIf(c))

proc paragraphLine(node: EmailNode): string =
  let text = textOutsideIf(node).strip()
  const maxLen = 45
  let shown =
    if text.runeLen > maxLen: text.runeSubStr(0, maxLen) & "…"
    else: text
  "Paragraph beginning \"" & shown & "\"."

proc buttonLine(node: EmailNode): string =
  let label = collectText(node).strip()
  let title =
    if label.len > 0: "\"" & label & "\""
    else: "(no label)"
  var parts: seq[string] = @[]
  let bg = styleValue(node, "background-color")
  if bg.len > 0:
    parts.add("filled " & bg)
  else:
    parts.add("no fill")
  let fg = styleValue(node, "color")
  if fg.len > 0:
    parts.add(fg & " label")
  let bc = styleValue(node, "border-color")
  if bc.len > 0 and styleValue(node, "border-style").toLowerAscii() notin
      ["", "none"]:
    parts.add(styleValue(node, "border-width") & " " & bc & " border")
  if styleValue(node, "text-decoration").toLowerAscii() == "underline":
    parts.add("underlined")
  let rad = styleValue(node, "border-radius")
  if rad.len > 0:
    parts.add("rounded " & rad)
  if styleValue(node, "width").strip() == "100%":
    parts.add("full-width")
  "Button " & title & ": " & parts.join(", ") & "."

proc imageLine(node: EmailNode; bg, inherited: string):
    tuple[line, alt: string] =
  let alt = attrValue(node, "alt")
  let shown = if alt.len > 0: alt else: "(no alt)"
  var role = "Image"
  if "logo" in alt.toLowerAscii():
    role = "Logo image"
  elif "hero" in alt.toLowerAscii():
    role = "Hero image"
  var parts: seq[string] = @[]
  var width = styleValue(node, "width")
  if width.len == 0:
    width = attrValue(node, "width")
  if width.len > 0:
    parts.add("~" & formatSize(width) & " wide")
  var height = styleValue(node, "height")
  if height.len == 0:
    height = attrValue(node, "height")
  if height.len > 0:
    parts.add(formatSize(height) & " tall")
  let align = attrValue(node, "align")
  if align.len > 0:
    parts.add(align & "-aligned")
  elif inherited == "center":
    parts.add("centred")
  parts.add("on " & bg)
  (role & " \"" & shown & "\", " & parts.join(", ") & ".", alt)

proc countTag(node: EmailNode; tag: string): int =
  if node == nil:
    return 0
  if tagLower(node) == tag:
    inc result
  for c in node.children:
    result += countTag(c, tag)

proc rowTexts(node: EmailNode; acc: var seq[string]) =
  ## The text of every `tr` under `node`, in document order.
  if node == nil:
    return
  if tagLower(node) == "tr":
    var cells: seq[string] = @[]
    for c in node.children:
      if tagLower(c) in ["td", "th"]:
        cells.add(collectText(c).strip())
    acc.add(if cells.len > 0: cells.join(" | ")
      else: collectText(node).strip())
    return
  for c in node.children:
    rowTexts(c, acc)

type CssMode* = enum
  ## How a client treats the message's `<style>` blocks, as far as the
  ## column arrangement is concerned.
  cmHeadCss  ## kept: media queries apply
  cmNoCss    ## removed (GANGA, a sanitiser that strips them)
  cmWord     ## Word's ghost tables: desktop widths, never stacked

proc rawLine(node: EmailNode; view: BriefView): string =
  ## A `mailRaw`'s markup is the author's, emitted as written: the line
  ## names the text it shows in the brief's client (Word's conditional
  ## content only in Word, the rest only elsewhere) and the alt text of
  ## its images.
  var text = ""
  var alts: seq[string] = @[]
  proc walk(n: EmailNode) =
    if (n.kind == enMsoIf and not view.word) or
        (n.kind == enNotMso and view.word):
      return
    if n.kind == enText:
      text.add(n.text & " ")
    elif n.kind == enElement and n.tag == "img":
      alts.add("\"" & n.attrs.getOrDefault("alt", "") & "\"")
    for c in n.children:
      walk(c)
  for c in node.children:
    if c.kind == enRaw:
      for n in readRaw(c.text).nodes:
        walk(n)
  let t = strutils.splitWhitespace(text).join(" ")
  result = "Raw markup written by the author (as written, not generated: its " &
    "colours are the ones written, with no dark pair of their own; a " &
    "client that recolours the whole message in dark recolours them too)" &
    (if t.len > 0: ", showing \"" & (if t.runeLen > 80:
      t.runeSubStr(0, 80) & "…" else: t) & "\"" else: "")
  if alts.len > 0:
    result &= "; images with alt text " & alts.join(", ") & " (shown as " &
      "that text with images off)"
  result &= "."

proc ifShown(node: EmailNode; view: BriefView): tuple[shown: bool;
    who: string] =
  ## Whether a `mailIf`'s content shows in the brief's client, and whom
  ## it is meant for.
  case ifForm(node)
  of ifMso: (view.word, "classic Outlook (Word)")
  of ifNotMso: (not view.word, "every client but classic Outlook")
  of ifThunderbird:
    (view.real and view.client == "thunderbird", "Thunderbird")
  of ifMsoAndThunderbird:
    (view.word or (view.real and view.client == "thunderbird"),
      "classic Outlook and Thunderbird")
  of ifInvalid: (true, "(invalid mailIf)")

proc tableLine(node: EmailNode; width, breakpoint: int;
    mode = cmHeadCss; view = BriefView()): string =
  let rows = countTag(node, "tr")
  var title = "Table"
  let caption = attrValue(node, "caption")
  if caption.len > 0:
    title &= " \"" & caption & "\""
  result = title & ": " & $rows &
    (if rows == 1: " row" else: " rows")
  # The rows' text, so a reviewer can check each is on screen (up to
  # five; longer tables name the first five).
  var texts: seq[string] = @[]
  rowTexts(node, texts)
  var shown: seq[string] = @[]
  for t in texts:
    if t.len > 0 and shown.len < 5:
      shown.add("\"" & t & "\"")
  if shown.len > 0:
    result &= ": " & shown.join(", ") &
      (if texts.len > shown.len: ", …" else: "")
  result &= "."
  if tagLower(node) == "mailtable":
    if caption.len > 0:
      result &= " The caption \"" & caption & "\" is for screen readers " &
        "and is not visible."
    result &= " Header cells bold, every cell with a thin line under it" &
      (if attrValue(node, "striped").toLowerAscii() == "true":
        ", every second body row shaded" else: "") & "."
    case tableMode(node)
    of "stack":
      # Mobile-first: stacked inline; the table comes back from the
      # breakpoint up where media queries apply, and in Thunderbird by
      # its own class; Word gets its own copy, a table.
      let thunderbird = view.real and view.client == "thunderbird"
      let stacked = not view.word and not thunderbird and
        (not view.headCss or not view.mediaQueries or width < breakpoint)
      if stacked:
        result &= " **Stacked** in this client: the header row hidden, " &
          "each row a group of \"label: value\" lines, one per cell" &
          (if width >= breakpoint: " (the table's desktop form needs " &
            "media queries this client does not apply)" else: "") & "."
      else:
        result &= " A table with its columns side by side here."
    of "scroll":
      if width < breakpoint and mode == cmHeadCss:
        result &= " At this width the table keeps its desktop width and " &
          "scrolls sideways inside the message: its last columns are " &
          "off screen until scrolled, and a phone draws no scrollbar (an " &
          "option the author chose), while the page " &
          "itself is never wider than the screen."
    else:
      discard

proc familyCssMode*(family: string): CssMode =
  ## A backend-A family's mode: GANGA strips every `<style>`, the Word
  ## approximation lays out the ghost tables; the rest keep head CSS.
  checkFamily(family)
  case family
  of "ganga": cmNoCss
  of "wordApprox": cmWord
  else: cmHeadCss

proc columnCount(node: EmailNode): int =
  for c in node.children:
    if tagLower(c) in ["mailcolumn", "mailgroup"]:
      inc result
  if result == 0:
    for c in node.children:
      if c.kind == enElement:
        inc result

proc columnsLine(node: EmailNode; width, breakpoint: int;
    mode: CssMode): string =
  ## Stacked vs side-by-side from the row's strategy, the client's
  ## treatment of head CSS and the viewport width (the strategy table
  ## of the column documentation): `cells` and `stack = never` never
  ## stack; with head CSS the other strategies stack below the
  ## breakpoint; without it a hybrid row (and a section's own columns)
  ## stacks at every width, a Fab Four row still switches at the
  ## breakpoint (inline `calc`), and a stacking cell row stays side by
  ## side; Word shows every row side by side. Cell rows add that their
  ## cells share one height.
  var strategy =
    if tagLower(node) == "mailcolumns":
      attrValue(node, "strategy").toLowerAscii()
    elif attrValue(node, "stack").toLowerAscii() == "never": "never"
    else: "hybrid"
  if strategy.len == 0:
    strategy = "hybrid"
  let narrow = width < breakpoint
  let stacked = case mode
    of cmWord: false
    of cmHeadCss: strategy notin ["cells", "never"] and narrow
    of cmNoCss:
      case strategy
      of "hybrid": true
      of "fabfour": narrow
      else: false
  result = "Columns (" & $columnCount(node) & "): " &
    (if stacked: "stacked" else: "side-by-side") & " at this width."
  if not stacked and strategy in ["cells", "cellsstacking"]:
    result.add(" The cells share one height.")
  if stacked and strategy == "hybrid" and mode == cmNoCss and not narrow:
    result.add(" Without the head CSS these columns stack at every " &
      "width: that is their safe fallback (R-LAY-01).")
  if stacked and strategy == "fabfour" and mode == cmNoCss:
    result.add(" Without the head CSS the stacked columns keep their " &
      "half-gutter side offsets and have no gap between them " &
      "(declared, R-LAY-18).")

proc sectionDirection(node: EmailNode): string =
  ## A section's direction: its own, else the nearest ancestor's
  ## `dir` (the document's).
  let own = attrValue(node, "direction").toLowerAscii()
  if own.len > 0:
    return own
  var p = node.parent
  while p != nil:
    let d = attrValue(p, "dir").toLowerAscii()
    if d.len > 0:
      return d
    p = p.parent
  "ltr"

proc patternLines(node: EmailNode; view: BriefView;
    expected: bool): seq[string] =
  ## A pattern's own declaration for `view` (`patterns.nim`): its
  ## expected elements, or its degradations. A pattern whose props do
  ## not parse says so instead of failing the brief.
  let def = patternOf(node.tag)
  try:
    if expected: def.expectedElements(node, view)
    else: def.degradations(node, view)
  except PatternError as e:
    @["(" & node.tag & ": " & e.msg & ")"]

proc backgroundLine(node: EmailNode; bg: string; view: BriefView): string =
  ## A band with a background image (catalogue R-VML-01): what the
  ## image and its fallback colour must look like in this client.
  var src = styleValue(node, "background-image")
  if src.toLowerAscii().startsWith("url("):
    src = src[4 ..< ^1].strip(chars = {'\'', '"', ' '})
  let name = src.split('/')[^1]
  var size = styleValue(node, "background-size")
  if size.len == 0:
    size = "cover"
  var pos = attrValue(node, "background_position")
  if pos.len == 0:
    pos = "center center"
  let tiled = attrValue(node, "background_repeat").toLowerAscii() == "repeat"
  let height = styleValue(node, "height")
  let minHeight = styleValue(node, "min-height")
  let fallback = if bg.len > 0: bg else: "the page colour"
  let what = case tagLower(node)
    of "mailhero": "Hero"
    of "mailwrapper": "Wrapper (around the sections below)"
    else: "Band"
  result = what & " with a background image (" & name & ", " &
    (if tiled: "tiled" else: size & " at " & pos) & ")"
  if height.len > 0:
    result.add(", " & height & " tall")
  elif minHeight.len > 0:
    result.add(", at least " & minHeight & " tall")
  result.add(": its text sits over the image. The fallback colour " &
    fallback & " shows behind the image, and instead of it when images " &
    "are blocked; the text must stay readable on both, and nothing may " &
    "be cut at the band's edges.")
  if view.word:
    if tagLower(node) == "mailhero" and height.len > 0:
      result.add(" In Word the image is a VML rectangle (in the " &
        "approximation, a dashed box with a small \"VML\" tag that " &
        "shows the image) the hero's size, its text inside it.")
    else:
      result.add(" In Word this band shows its fallback colour only, " &
        "no image: its rectangle would have to grow with the content, " &
        "which is not used by default.")

proc walkItems(node: EmailNode; bg: string; width, breakpoint: int;
               items: var seq[string]; images: var seq[string];
               firstH1: var bool; align = "center";
               mode = cmHeadCss; view = BriefView()) =
  ## Present-list lines plus image alts, in document order. Containers
  ## recurse silently; only `mailColumns` (and multi-column
  ## `mailSection`) add an arrangement line of their own. `align` is
  ## the horizontal alignment content inherits: the document skeleton
  ## centres its content cell, and a container's own `align` attribute
  ## or `text-align` style replaces it.
  if node == nil:
    return
  if node.kind != enElement:
    for c in node.children:
      walkItems(c, bg, width, breakpoint, items, images, firstH1, align,
        mode, view)
    return
  var curBg = bg
  let nodeBg = styleValue(node, "background-color")
  if nodeBg.len > 0:
    curBg = nodeBg
  var curAlign = align
  let ownAlign = attrValue(node, "align")
  let ownText = styleValue(node, "text-align")
  if ownAlign.len > 0:
    curAlign = ownAlign.toLowerAscii()
  elif ownText.len > 0:
    curAlign = ownText.toLowerAscii()
  elif tagLower(node) in ["mailsection", "mailstack"]:
    # A section aligns its content to the start of its direction and a
    # stack to its own `align`, both left by default: they set the
    # alignment of what they hold whatever the skeleton's cell says.
    curAlign = if tagLower(node) == "mailsection" and
        sectionDirection(node) == "rtl": "right" else: "left"
  if tagLower(node) in ["mailsection", "mailwrapper", "mailhero"] and
      styleValue(node, "background-image").len > 0:
    items.add(backgroundLine(node, curBg, view))
  if isPattern(node.tag):
    # A primitive or pattern: its own declaration, then its content.
    items.add(patternLines(node, view, expected = true))
    for c in node.children:
      walkItems(c, curBg, width, breakpoint, items, images, firstH1,
        curAlign, mode, view)
    return
  case tagLower(node)
  of "h1", "h2", "h3", "h4", "h5", "h6":
    items.add(headingLine(node, firstH1))
  of "p", "mailtext":
    items.add(paragraphLine(node))
  of "mailbutton", "button":
    items.add(buttonLine(node))
  of "mailimage", "img":
    let (line, alt) = imageLine(node, curBg, align)
    items.add(line)
    images.add(alt)
  of "mailtable", "table":
    items.add(tableLine(node, width, breakpoint, mode, view))
  of "mailraw":
    items.add(rawLine(node, view))
  of "mailif":
    let (shown, who) = ifShown(node, view)
    if shown:
      items.add("Content meant for " & who & " only (mailIf), shown here:")
      for c in node.children:
        walkItems(c, curBg, width, breakpoint, items, images, firstH1,
          curAlign, mode, view)
    else:
      let t = collectText(node).strip()
      items.add("NOT shown in this client: content meant for " & who &
        " only (mailIf)" & (if t.len > 0: ", beginning \"" &
        (if t.runeLen > 40: t.runeSubStr(0, 40) & "…" else: t) & "\""
        else: "") & ". It must not appear.")
  of "mailcolumns":
    items.add(columnsLine(node, width, breakpoint, mode))
    for c in node.children:
      walkItems(c, curBg, width, breakpoint, items, images, firstH1,
        curAlign, mode, view)
  of "mailsection":
    var cols = 0
    for c in node.children:
      if tagLower(c) in ["mailcolumn", "mailgroup"]:
        inc cols
    if cols >= 2:
      items.add(columnsLine(node, width, breakpoint, mode))
    for c in node.children:
      walkItems(c, curBg, width, breakpoint, items, images, firstH1,
        curAlign, mode, view)
  else:
    for c in node.children:
      walkItems(c, curBg, width, breakpoint, items, images, firstH1,
        curAlign, mode, view)

proc linksUnder(node: EmailNode; acc: var seq[tuple[text, href: string]]) =
  ## (text, href) of every `a`/`mailNavLink` in document order.
  if node == nil:
    return
  if tagLower(node) in ["a", "mailnavlink"]:
    let text = collectText(node).strip()
    acc.add((text, attrValue(node, "href")))
  if tagLower(node) == "mailfooter":
    # A footer pattern's links are its props.
    for (key, label, fallback) in [("unsubscribe", "unsubscribe_label",
        "Unsubscribe"), ("preferences", "preferences_label", "Preferences")]:
      let href = attrValue(node, key)
      if href.len > 0:
        let text = attrValue(node, label)
        acc.add(((if text.len > 0: text else: fallback), href))
  for c in node.children:
    linksUnder(c, acc)

proc footerLine(doc: EmailNode): string =
  ## The message's last top-level child is its footer when it bears
  ## links (an earlier band's links, a header's, are not a footer); the
  ## line names its links and the unsubscribe presence.
  var links: seq[tuple[text, href: string]] = @[]
  var last: EmailNode = nil
  for c in doc.children:
    if c.kind == enElement:
      last = c
  if last != nil:
    linksUnder(last, links)
  if links.len == 0:
    return "Footer: none (no links, no unsubscribe)."
  var names: seq[string] = @[]
  var unsub = false
  for (text, href) in links:
    names.add("\"" & (if text.len > 0: text else: "(no text)") & "\"")
    if "unsub" in text.toLowerAscii() or "unsub" in href.toLowerAscii():
      unsub = true
  "Footer: links " & joinNames(names) & "; " &
    (if unsub: "unsubscribe link present." else: "no unsubscribe link.")

proc darkOverrides(doc: EmailNode): tuple[bg, fg: seq[string]] =
  ## Distinct `@dark:` background/text colours, first-seen. Read off
  ## the pre-pass tree: P5 splits variants out into head declarations.
  if doc == nil:
    return (@[], @[])
  if doc.kind == enElement:
    for key, value in doc.styles.pairs:
      if key.toLowerAscii().startsWith("@dark:"):
        case normKey(key)
        of "background-color":
          if value notin result.bg:
            result.bg.add(value)
        of "color":
          if value notin result.fg:
            result.fg.add(value)
        else:
          discard
  for c in doc.children:
    let sub = darkOverrides(c)
    for v in sub.bg:
      if v notin result.bg:
        result.bg.add(v)
    for v in sub.fg:
      if v notin result.fg:
        result.fg.add(v)

proc directionLine(doc: EmailNode): string =
  ## "" for a left-to-right document; for a right-to-left one, the line
  ## that tells a reviewer what to expect of it.
  if attrValue(doc, "dir").toLowerAscii() != "rtl":
    return ""
  let lang = attrValue(doc, "lang")
  "Direction: right to left (`dir=\"rtl\"`" &
    (if lang.len > 0: ", lang `" & lang & "`" else: "") &
    "): words run from the right (a sentence's final full stop sits " &
    "at its left end); the skeleton's centred content cell still " &
    "centres headings, text and images."

proc familyDarkNote(family: string): string =
  ## What the family's client does to the message in a dark scheme on
  ## top of the message's own dark rules ("" when nothing).
  if family == "outlookWeb":
    return "Outlook web also recolours the message itself (partial " &
      "inversion: light backgrounds turn dark, dark text turns light); " &
      "that is expected, not a defect, as long as text stays legible."
  ""

proc designedPalette(head: seq[HeadDecl]): tuple[bg, fg: seq[string];
    swaps: int] =
  ## The dark colours P5 gives a `designed` tree (its own `@dark:` and
  ## the token-driven pairs, catalogue R-DRK-02), first-seen.
  for d in head:
    if d.variant != "dark":
      continue
    if d.prop == "background-color" and d.value notin result.bg:
      result.bg.add(d.value)
    elif d.prop == "color" and d.value notin result.fg:
      result.fg.add(d.value)

proc darkSwaps(doc: EmailNode): seq[string] =
  ## The alt text of every `dark_src` image (R-IMG-06), in order.
  if doc == nil:
    return
  if doc.kind == enElement and doc.tag == "mailImage" and
      doc.attrs.getOrDefault("dark_src", "").len > 0:
    result.add(doc.attrs.getOrDefault("alt", ""))
  for c in doc.children:
    result.add(darkSwaps(c))

proc swapLine(alts: seq[string]; swapped: bool;
    why = "this client does not apply the dark rules"): string =
  ## The dark-image pairs in a dark capture: whether this client shows
  ## the dark image or the light one (and why not).
  if alts.len == 0:
    return ""
  var names: seq[string] = @[]
  for a in alts:
    names.add("\"" & a & "\"")
  let (verb, its) = if alts.len == 1: ("shows", "its") else: ("show", "their")
  if swapped:
    "Dark images: " & names.join(", ") & " " & verb & " " & its &
      " dark image (`dark_src`) in this scheme; never both images."
  else:
    "Dark images: " & names.join(", ") & " " & verb & " " & its &
      " light image here (" & why & "), " &
      "which must still read on the background around it; never both " &
      "images."

proc darkLine(dark: tuple[bg, fg: seq[string]]; scheme: string): string =
  var parts: seq[string] = @[]
  if dark.bg.len > 0:
    parts.add("background " & dark.bg.join(", "))
  if dark.fg.len > 0:
    parts.add("text " & dark.fg.join(", "))
  if parts.len == 0:
    return "Dark palette (" & scheme &
      "): no @dark overrides — same as light."
  "Dark palette (" & scheme & "): " & parts.join(", ") & "."

# ----------------------------------------------------------------------------
# Declared degradations
# ----------------------------------------------------------------------------

proc stylePresent(node: EmailNode; prop, value: string): bool =
  if node == nil:
    return false
  if node.kind == enElement:
    let want = normKey(prop)
    for key, got in node.styles.pairs:
      if normKey(key) == want and
          (value.len == 0 or
            got.strip().toLowerAscii() == value.strip().toLowerAscii()):
        return true
  for c in node.children:
    if stylePresent(c, prop, value):
      return true
  false

proc tagPresent(node: EmailNode; tag: string): bool =
  if node == nil:
    return false
  if tagLower(node) == tag.toLowerAscii():
    return true
  for c in node.children:
    if tagPresent(c, tag):
      return true
  false

proc attrPresent(node: EmailNode; name: string): bool =
  if node == nil:
    return false
  if node.kind == enElement and attrValue(node, name).len > 0:
    return true
  for c in node.children:
    if attrPresent(c, name):
      return true
  false

proc declarationApplies(doc: EmailNode; d: ExpectedDegradation): bool =
  ## True when the declaration's construct appears in the tree. Names
  ## match in the declaration key space (lint.nim), with `_`/`-`
  ## folded: the tree may sit either side of P5 normalisation.
  case d.kind
  of lkProperty:
    stylePresent(doc, d.name, "")
  of lkValue:
    let sep = d.name.find('=')
    if sep <= 0:
      return false
    stylePresent(doc, d.name[0 ..< sep], d.name[sep + 1 .. ^1])
  of lkElement:
    tagPresent(doc, d.name)
  of lkAttribute:
    attrPresent(doc, d.name)
  of lkSelector, lkAtRule:
    # Head-CSS matching needs the P6 tree; the brief stops before
    # lowering, so no selector/at-rule declaration can apply here.
    # (None is declared yet.)
    false

proc patternDegradations(node: EmailNode; view: BriefView;
    acc: var seq[string]) =
  ## Every pattern's declared degradations for `view`, once each, in
  ## document order.
  if node == nil:
    return
  if node.kind == enElement and isPattern(node.tag):
    for line in patternLines(node, view, expected = false):
      if line notin acc:
        acc.add(line)
  for c in node.children:
    patternDegradations(c, view, acc)

const webkitAltOffset* = "with images off, WebKit draws an image's alt " &
  "text from just above the image's box, which keeps only one alt " &
  "line's height: the alt can touch whatever sits directly above the " &
  "image (the row above, in a grid), and a rounded image clips its top"
  ## Measured on the WebKit build captured here with a bare `img`.

proc altDropLines(node: EmailNode; acc: var seq[string]) =
  ## The images whose alt WebKit cannot show with images off: an alt
  ## that does not fit the image's width on one line (`W-IMG-ALT-FIT`).
  if node == nil:
    return
  if node.kind == enElement and node.tag == "mailImage":
    let alt = node.attrs.getOrDefault("alt", "")
    let w = node.styles.getOrDefault("width", "").strip()
    if alt.len > 0 and w.endsWith("px"):
      try:
        let px = int(parseFloat(w[0 ..< ^2]))
        let fits = altFitsOneLine(alt, px, altStyle(defaultTheme()))
        if fits and webkitAltOffset notin acc:
          acc.add(webkitAltOffset)
        if px <= 280 and not fits:
          acc.add("with images off, the " & $px & "px image \"" & alt &
            "\" shows no alt text (WebKit draws an alt only when it " &
            "fits the image's width on one line)")
      except ValueError:
        discard
  for c in node.children:
    altDropLines(c, acc)

proc hasList(node: EmailNode): bool =
  if node == nil:
    return false
  if node.kind == enElement and node.tag in ["ul", "ol"]:
    return true
  if node.kind == enElement and node.tag == "mailMarkdown":
    # A Markdown body's lists are in its source: read it as it expands.
    try:
      let ctx = ExpandCtx(r: EmailRenderer(), target: defaultTarget())
      for c in markdownNodes(ctx, node, readProps[MarkdownProps](node)):
        if hasList(c):
          return true
    except PatternError:
      discard
  for c in node.children:
    if hasList(c):
      return true
  false

const webkitListMarkers* = "list items show no bullet or number: the " &
  "WebKit builds captured here (Playwright's WebKit, WebKitGTK) draw " &
  "no list markers, even for an unstyled list; the items keep their " &
  "indent"
  ## A capture-environment limit, not the message's: declared so a
  ## reviewer does not report it as a defect.

const webkitStrike* = "struck-through text shows a line under it, not " &
  "through it: the WebKit builds captured here (Playwright's WebKit, " &
  "WebKitGTK) draw `line-through` low, even when it is written inline; " &
  "the words are the same"
  ## A capture-environment limit, not the message's (a probe of a bare
  ## `<s>`, a `<del>` and an inline `text-decoration:line-through` draws
  ## the same): declared so a reviewer does not report it.

proc hasStrike(node: EmailNode): bool =
  if node == nil:
    return false
  if node.kind == enElement:
    if node.tag in ["s", "del", "strike"] or
        "line-through" in node.styles.getOrDefault("text-decoration", ""):
      return true
    if node.tag == "mailMarkdown" and
        node.attrs.getOrDefault("src", "").contains("~~"):
      return true
  for c in node.children:
    if hasStrike(c):
      return true
  false

const alwaysDefect* = "\nAlways a defect, in every client: text cut at " &
  "any edge of the capture (the tops of the first line's letters " &
  "missing, glyphs on the first or last pixel row or column).\n"
  ## The standing check every brief ends with: a client's degradations
  ## never excuse clipped text.

proc buttonForms(node: EmailNode; forms: var seq[string]) =
  ## The Word forms (`lower/button_style.wordForm`) of the tree's
  ## buttons, each once.
  if node == nil:
    return
  if node.kind == enElement and node.tag == "mailButton":
    let f = wordForm(node)
    if f notin forms:
      forms.add(f)
  for c in node.children:
    buttonForms(c, forms)

proc wordButtonLines(doc: EmailNode; lines: var seq[string]) =
  ## What the Word approximation shows of buttons Word does not draw
  ## as a table (R-BTN-04, R-BTN-05).
  var forms: seq[string] = @[]
  buttonForms(doc, forms)
  if "vml" in forms:
    lines.add("fixed-width rounded buttons are VML in Word: this " &
      "approximation draws each as a flat box labelled \"VML\" with a " &
      "dashed outline (R-BTN-04)")
  if "spacers" in forms:
    lines.add("buttons with Word spacers get their padding in Word from " &
      "mso-text-raise and mso-font-width, which this approximation " &
      "does not apply: their labels sit unpadded (R-BTN-05)")

proc spacerButtonAtTheRight(node: EmailNode; rtl: bool): bool =
  ## A Word-spacer button placed at the right of its line: aligned
  ## right, or at the start of right-to-left text.
  if node == nil:
    return false
  if node.kind == enElement and node.tag == "mailButton" and
      wordForm(node) == "spacers":
    let a = attrValue(node, "align").toLowerAscii()
    if a == "right" or (a.len == 0 and rtl):
      return true
  for c in node.children:
    if spacerButtonAtTheRight(c, rtl):
      return true
  false

proc clientButtonLines(id, scheme: string; doc: EmailNode;
    lines: var seq[string]; mode = dmAccommodate) =
  ## What two real clients do to the Word-spacers option's buttons,
  ## measured on the buttons' story set: Thunderbird's dark adaptation
  ## clears the backgrounds of links (only a `darkMode = none` message is
  ## adapted, R-DRK-08), and litehtml (Claws Mail) places a
  ## right-aligned inline block one padding width past the line's end.
  var forms: seq[string] = @[]
  buttonForms(doc, forms)
  if id == "thunderbird" and scheme != "light" and mode == dmNone:
    if "spacers" in forms:
      lines.add("dark: a button with Word spacers has its fill on its " &
        "link, and Thunderbird's dark adaptation clears a link's " &
        "background: its label shows without the fill (R-BTN-05)")
  if id == "claws-mail" and spacerButtonAtTheRight(doc,
      directionLine(doc).len > 0):
    lines.add("a right-aligned button with Word spacers (an inline " &
      "block) sits one padding width past the right edge of the text " &
      "(litehtml places a right-aligned inline block by its content box) " &
      "(R-BTN-05)")

proc degradationLines(family: string; doc: EmailNode;
                      images: seq[string];
                      view = BriefView()): seq[string] =
  ## `imagesOff` names the alt texts replacing images; every other
  ## family lists the declared degradations whose construct the tree
  ## carries, then the patterns' own for this client.
  if family == "imagesOff":
    for alt in images:
      result.add("\"" & (if alt.len > 0: alt else: "(no alt)") &
        "\" shown as alt text (images off)")
  else:
    let (found, fam) = audienceLintFamily(family)
    if found:
      for d in declaredDegradations():
        if fam in d.families and declarationApplies(doc, d):
          result.add(if d.note.len > 0: d.note
                     else: d.name & " degrades as declared")
      if fam == cfOutlookWord:
        wordButtonLines(doc, result)
      if fam == cfApple:
        altDropLines(doc, result)
        if hasList(doc):
          result.add(webkitListMarkers)
        if hasStrike(doc):
          result.add(webkitStrike)
  patternDegradations(doc, view, result)
  if result.len == 0:
    result.add("(none)")

proc notExpectedLine(family: string; images: seq[string]): string =
  var parts: seq[string] = @[]
  if not familyHonoursDark(family):
    parts.add("dark colours (" & familyDisplay(family) &
      " does not apply dark mode to the body)")
  if family == "imagesOff" and images.len > 0:
    var alts: seq[string] = @[]
    for alt in images:
      alts.add("\"" & (if alt.len > 0: alt else: "(no alt)") & "\"")
    parts.add("hero images (shown as alt text: " & alts.join(", ") & ")")
  if parts.len == 0:
    "(none)"
  else:
    parts.join("; ")

# ----------------------------------------------------------------------------
# The block
# ----------------------------------------------------------------------------

proc renderedTree(story: Story): tuple[doc: EmailNode;
    dark: tuple[bg, fg: seq[string]]; swaps: seq[string]] =
  ## The story's rendered semantic tree: a fresh builder tree through
  ## validate → P5 → P7, plus its dark palette: under `designed` the
  ## dark values P5 gives it (its own and the tokens'), otherwise the
  ## pre-pass `@dark:` snapshot.
  # A registered tree wins; a `story`-template story brings its own.
  var build: StoryTreeProc
  var mode = dmAccommodate
  if story.name in storyTrees:
    build = storyTrees[story.name]
    mode = storyDarkModes.getOrDefault(story.name, dmAccommodate)
  elif story.tree != nil:
    build = story.tree
    mode = story.treeDarkMode
  else:
    raise newException(BriefError, "story '" & story.name &
      "' has no registered tree builder" &
      " — register one with registerStoryTree")
  let doc = build()
  var dark = darkOverrides(doc)
  let found = validate(doc)
  if hasErrors(found):
    raise newException(BriefError, "story '" & story.name &
      "' tree failed validation: " & $found.len &
      " diagnostic(s), first: " & found[0].message)
  # Widths for the patterns' declarations (how many items fit a row).
  discard solveLayout(doc, defaultTheme(), defaultTarget())
  var t = defaultTarget()
  t.darkMode = mode
  let styled = applyStyles(doc, defaultTheme(), t)
  if mode == dmDesigned:
    let pal = designedPalette(styled.head)
    dark = (pal.bg, pal.fg)
  discard applyA11y(doc)
  (doc, dark, if mode == dmDesigned: darkSwaps(doc) else: @[])

proc familyView*(family, viewport: string): BriefView =
  ## The `BriefView` of a backend-A family at `viewport`.
  let mode = familyCssMode(family)
  let (found, fam) = familyLintFamily(family)
  BriefView(client: family, audience: found, family: fam,
    headCss: mode != cmNoCss, mediaQueries: mode == cmHeadCss,
    word: mode == cmWord, width: viewportWidth(viewport),
    breakpoint: defaultTarget().breakpoint)

proc expectedBlock*(story: Story; family, viewport, scheme: string): string =
  ## The expected-screenshot block for one (story, family, viewport,
  ## scheme): the `Present, top to bottom` list from the rendered
  ## semantic tree, the family's declared degradations, and what is
  ## not expected here. Ends with a newline (file-ready).
  checkFamily(family)
  let width = viewportWidth(viewport)
  let breakpoint = defaultTarget().breakpoint
  let (doc, dark, swaps) = renderedTree(story)
  var items: seq[string] = @[]
  var images: seq[string] = @[]
  var firstH1 = false
  let view = familyView(family, viewport)
  walkItems(doc, docBackground(doc), width, breakpoint, items, images,
    firstH1, mode = familyCssMode(family), view = view)
  items.add(footerLine(doc))
  if familyHonoursDark(family) and scheme != "light":
    let note = familyDarkNote(family)
    items.add(darkLine(dark, scheme) & (if note.len > 0: " " & note else: ""))
  if scheme != "light" and swaps.len > 0:
    items.add(swapLine(swaps, familyHonoursDark(family)))
  let backendKind =
    if familyApproximation(family): "emulation" else: "local engine"
  result = "### Expected: " & story.name & " — " & family & " — " &
    viewportLabel(viewport) & " — " & scheme & " — backend A (" &
    backendKind & ")\n"
  let direction = directionLine(doc)
  if direction.len > 0:
    result.add("\n" & direction & "\n")
  result.add("\nPresent, top to bottom:\n")
  for i, item in items:
    result.add($(i + 1) & ". " & item & "\n")
  result.add("\nExpected degradations in this client:\n")
  for d in degradationLines(family, doc, images, view):
    result.add("- " & d & "\n")
  result.add("\nNot expected here: " & notExpectedLine(family, images) &
    ".\n")
  result.add(alwaysDefect)

# ----------------------------------------------------------------------------
# Real-client briefs
# ----------------------------------------------------------------------------
# A capture made by a real client (a provider other than backend A) gets
# a brief of its own: the same `Present` list, plus what that client is
# and what it is expected to show. The statements are the recorded
# behaviour of each client: the sanitiser evidence in
# `tools/capture/emulation/RULES.md` and the clients' dark modes and
# crops as the providers document them. Mirrors the client descriptors
# of `tools/capture/providers/` (client id, backend, family): update both
# together. `briefClientMismatch` lets the driver refuse a drifted pair.

type
  RealClient* = object
    ## What a brief says about one real client.
    id*: string            ## the client id (`ClientDescriptor.clientId`)
    display*: string       ## the name readers see
    backend*: string       ## the serving provider's backend label
    family*: string        ## its capture family
    engine*: string        ## what renders the message
    audience*: string      ## the audience family it is ("" = none)
    headCss*: bool         ## the message's `<style>` blocks reach the render
    noMediaQueries*: bool  ## the head CSS applies, but no `@media` rule
                           ## does (rows of columns lay out as without CSS)
    darkRules*: bool       ## in its dark scheme the message's own
                           ## `prefers-color-scheme: dark` rules can apply
                           ## (or, in Thunderbird, their copies)
    noDarkSwap*: bool      ## the dark palette applies but the dark-image
                           ## swap does not (Thunderbird, R-DRK-08)
    shows*: seq[string]    ## sanitiser and engine behaviour, one line each
    dark*: seq[string]     ## dark-scheme behaviour ("" scheme lines)
    degradations*: seq[string] ## expected differences from the design
    rtlDegradation*: string    ## an extra expected difference for a
                               ## right-to-left story ("" = none)
    notExpected*: seq[string]  ## what a reviewer must not expect here
    listRow*: bool             ## the capture is the message's row in the
                               ## inbox list, not its body

const verificationNote = "This client stands in for no audience " &
  "family: it shows how a real, independent sanitiser and engine " &
  "treat the message, not how Gmail, Outlook or Apple Mail render it."

const darkTextDefect = "Every text keeps its own colour: text that " &
  "turns light on the message's light background (invisible or " &
  "faint) is a defect (R-TXT-02), not dark mode."

const gmailSanitiser = "Gmail keeps the message's head `<style>` (up " &
  "to its size limit) and rewrites its class names; width media queries " &
  "apply, other media features do not."

const gmailClip = "A message over about 102 KB is clipped behind " &
  "\"[Message clipped] View entire message\" (R-SIZE-01)."

const hostedImages = "Images load through the webmail's image proxy from " &
  "a public address only; until the story's images are published at " &
  "one, they cannot load (the capture's provenance says so)."

const hostedImagesDegradation = "the story's images do not load until " &
  "they are published at a public address: empty or broken image boxes " &
  "with their alt text, the layout around them unchanged"

const outlookSanitiser = "Outlook.com keeps the message's `<style>` " &
  "blocks with every class name prefixed `x_`; its media-query support " &
  "is partial."

const outlookDark = "Dark: Outlook.com's dark theme recolours the body " &
  "itself (light backgrounds darkened, dark text lightened) and marks " &
  "what it changed with `data-ogsc`/`data-ogsb`, which the message's " &
  "dark copies key on (R-DRK-03); the light capture is the same message " &
  "with the per-message background toggle on (a light body)."

const realClients*: array[15, RealClient] = [
  RealClient(id: "roundcube", display: "Roundcube 1.6 (Elastic skin)",
    backend: "selfhosted-webmail", family: "verification",
    engine: "Chromium, behind Roundcube's washtml sanitiser",
    audience: "", headCss: true, darkRules: true,
    shows: @[
      "Roundcube keeps the message's `<style>` blocks, scopes every " &
        "selector under its message wrapper and prefixes class names " &
        "(`v1…`): the message's responsive and dark rules apply " &
        "inside the message.",
      "Conditional comments are removed with their content; `role` " &
        "and `aria-*` attributes are removed (not visible).",
      "Remote images load (from the local assets host)."],
    dark: @[
      "Dark: Roundcube's Elastic skin turns its own chrome dark; " &
        "Roundcube does not recolour the message. The message keeps " &
        "its own backgrounds and text colours (a light message inside " &
        "dark chrome is expected) unless its own dark rules change " &
        "them.",
      darkTextDefect],
    degradations: @[],
    notExpected: @["Gmail-, Outlook- or Apple-Mail-specific rendering " &
      "(this client stands in for none of them)"]),
  RealClient(id: "snappymail", display: "SnappyMail 2.38",
    backend: "selfhosted-webmail", family: "verification",
    engine: "Chromium, behind SnappyMail's HTML cleaner",
    audience: "", headCss: false, darkRules: false,
    shows: @[
      "SnappyMail removes every `<style>` block, class and id of the " &
        "message: only inline styles reach the page.",
      "Hidden elements (the preheader) are removed.",
      "An image's `width` attribute becomes inline " &
        "`width:100%;max-width:{w}px`, so images keep their designed " &
        "width.",
      "SnappyMail removes `min-width`; a Fab Four row keeps its lower " &
        "bound from its `max()` width, so its columns sit side by side " &
        "on a wide screen and stack on a narrow one (R-LAY-18)."],
    dark: @[
      "Dark: SnappyMail has no dark mode; its dark scheme is the " &
        "NightShine theme, whose chrome is dark and whose own text " &
        "colour is light. The message keeps its inline backgrounds (a " &
        "light message inside dark chrome is expected).",
      darkTextDefect],
    degradations: @[
      "no head CSS (no responsive, dark or hover rules): the message " &
        "must still be correct with inline styles only (R-CSS-01)"],
    notExpected: @["Gmail-, Outlook- or Apple-Mail-specific rendering " &
      "(this client stands in for none of them)",
      "the message's own dark colours (SnappyMail strips its dark rules)"]),
  RealClient(id: "thunderbird", display: "Thunderbird",
    backend: "linux-desktop", family: "thunderbird", engine: "Gecko",
    audience: "thunderbird", headCss: true, darkRules: true,
    noDarkSwap: true,
    shows: @[
      "Thunderbird renders the message in Gecko with its `<style>` " &
        "blocks; remote images load from the assets host only.",
      "Thunderbird resizes large images to the message pane: every " &
        "image must still show at its designed size, never stretched " &
        "to the column width.",
      "The crop is the message pane only: no Thunderbird headers or " &
        "toolbars."],
    dark: @[
      "Dark: Thunderbird's dark theme. Thunderbird applies no `@media` " &
        "rule in a message (it removes them), and recolours a message " &
        "on its own (light backgrounds cleared, dark text turned light, " &
        "borders and images kept) unless the message's root says the " &
        "message handles its own colours, which every message with the " &
        "colour-scheme metas does (R-DRK-08)."],
    degradations: @[],
    notExpected: @[]),
  RealClient(id: "evolution", display: "Evolution 3.58",
    backend: "linux-desktop", family: "verification",
    engine: "WebKitGTK",
    audience: "", headCss: true, darkRules: true,
    shows: @[
      "Evolution renders the message's HTML in WebKitGTK with its " &
        "`<style>` blocks; remote images load from the assets host " &
        "only.",
      "The crop is the message's own frame: no Evolution header block."],
    dark: @[
      "Dark: GTK's dark theme. The message sees " &
        "`prefers-color-scheme: dark`, and Evolution does not adapt " &
        "message colours: the message keeps its own backgrounds.",
      darkTextDefect],
    degradations: @[],
    notExpected: @["Gmail-, Outlook- or Apple-Mail-specific rendering " &
      "(this client stands in for none of them)"]),
  RealClient(id: "geary", display: "Geary 46", backend: "linux-desktop",
    family: "verification", engine: "WebKitGTK",
    audience: "", headCss: true, darkRules: true,
    shows: @[
      "Geary renders the message in WebKitGTK with its `<style>` " &
        "blocks; its remote images are shown through Geary's own " &
        "\"Show\" control.",
      "The crop is the open email's body in Geary's conversation " &
        "viewer: no Geary headers."],
    dark: @[
      "Dark: GTK's dark theme. The message sees " &
        "`prefers-color-scheme: dark`; Geary does not adapt message " &
        "colours, and its message view keeps a dark text colour.",
      darkTextDefect],
    degradations: @[],
    notExpected: @["Gmail-, Outlook- or Apple-Mail-specific rendering " &
      "(this client stands in for none of them)"]),
  RealClient(id: "kmail", display: "KMail 6.7", backend: "linux-desktop",
    family: "verification", engine: "QtWebEngine (Chromium)",
    audience: "", headCss: true, darkRules: true,
    shows: @[
      "KMail renders the message in QtWebEngine with its `<style>` " &
        "blocks; external references (the images) are loaded through " &
        "KMail's own notice.",
      "KMail draws its own header block (subject, sender, date) inside " &
        "the message view, above the email; it is in the crop and is " &
        "not part of the email."],
    dark: @[
      "Dark: Breeze Dark around the message. The message sees " &
        "`prefers-color-scheme: dark`; KMail does not adapt message " &
        "colours, and its message view keeps a dark text colour.",
      darkTextDefect],
    degradations: @[
      "a full-width band stops about 20 px short of each side: KMail " &
        "lays the message out inside its own page margin (its header " &
        "block shares it), while the page colour fills the view behind " &
        "it (R-LAY-09; reaching the edge would take a negative margin, " &
        "R-TBL-04)"],
    notExpected: @["Gmail-, Outlook- or Apple-Mail-specific rendering " &
      "(this client stands in for none of them)"]),
  RealClient(id: "claws-mail", display: "Claws Mail 4.4",
    backend: "linux-desktop", family: "verification",
    engine: "litehtml (Claws Mail's HTML viewer plugin)",
    audience: "", headCss: true, noMediaQueries: true, darkRules: false,
    shows: @[
      "litehtml is a deliberately weak renderer with partial CSS " &
        "support (no engine quirks): a stress test for graceful " &
        "degradation. Plainer styling is expected; every element must " &
        "still be present, legible, in order and aligned as in the " &
        "other clients.",
      "The crop is the viewer's viewport, without its scroll bar."],
    dark: @[],
    degradations: @[
      "simpler typography and spacing than in a browser engine",
      "rows of columns arranged as without head CSS: litehtml applies " &
        "no media query, so columns that take their desktop width from " &
        "one stack at every width; a Fab Four row, sized by calc(), may " &
        "wrap early",
      "a width litehtml cannot parse (max(), calc()) does not cap its " &
        "box: a grid's items take the full row, one per row, and a " &
        "switching sidebar stacks",
      "an unbroken word longer than its box is not broken: the box " &
        "widens to hold it",
      "a `darkMode = designed` message shows its dark palette although " &
        "the capture is light: litehtml's media-feature table has no " &
        "`prefers-color-scheme`, and it drops a condition it does not " &
        "know and keeps the rule, so the dark block always applies; the " &
        "dark palette must then be complete and legible (one logo of a " &
        "pair, the dark one)"],
    rtlDegradation: "right-to-left text: litehtml has no bidirectional " &
      "reordering, so the words of an Arabic or Hebrew line appear in " &
      "left-to-right order (each word itself is shaped correctly), and a " &
      "two-cell row (a sidebar) is not mirrored: its first cell stays on " &
      "the left",
    notExpected: @["Gmail-, Outlook- or Apple-Mail-specific rendering " &
      "(this client stands in for none of them)",
      "dark colours in a message without a designed dark palette (Claws " &
        "Mail is captured in light only)"]),
  RealClient(id: "gmail-web", display: "Gmail (web, desktop)",
    backend: "b", family: "gmailWeb",
    engine: "Chromium, behind Gmail's sanitiser, after real delivery",
    audience: "gmailWeb", headCss: true, darkRules: false,
    shows: @[gmailSanitiser, gmailClip, hostedImages,
      "The crop is the opened message's body only: no Gmail header, " &
        "toolbar or sender line."],
    dark: @[],
    degradations: @[hostedImagesDegradation],
    notExpected: @["the message's dark palette (Gmail web applies no " &
      "`prefers-color-scheme` rule)"]),
  RealClient(id: "gmail-mobile-web", display: "Gmail mobile web (a " &
      "phone's browser, not the Gmail app)",
    backend: "b", family: "gmailWeb",
    engine: "Chromium as an iPhone browser, behind Gmail's sanitiser, " &
      "after real delivery",
    audience: "gmailWeb", headCss: true, darkRules: false,
    shows: @[gmailSanitiser, gmailClip, hostedImages,
      "This is the web UI Gmail serves a phone's browser; the Gmail apps " &
        "render on their own and are not this capture.",
      "The crop is the opened message's body only."],
    dark: @[],
    degradations: @[hostedImagesDegradation],
    notExpected: @["the message's dark palette (Gmail's web UI applies " &
      "no `prefers-color-scheme` rule)", "the Gmail app's rendering"]),
  RealClient(id: "gmail-list", display: "Gmail (web, desktop), inbox list",
    backend: "b", family: "gmailWeb", engine: "Chromium, Gmail's inbox list",
    audience: "gmailWeb", headCss: false, darkRules: false, listRow: true,
    shows: @["Gmail's row: the sender's display name, then the subject " &
      "and, after a dash, the preview line, cut where the row ends."],
    dark: @[], degradations: @[], notExpected: @[]),
  RealClient(id: "yahoo-web", display: "Yahoo Mail (web, desktop)",
    backend: "b", family: "yahoo",
    engine: "Chromium, behind Yahoo Mail's sanitiser, after real delivery",
    audience: "yahoo", headCss: true, darkRules: false,
    shows: @["Yahoo Mail keeps the message's `<style>` blocks and " &
      "rewrites its class names; `screen` and width/height media " &
      "queries apply, other media features do not.", hostedImages,
      "The crop is the opened message's body only: no Yahoo header or " &
        "toolbar."],
    dark: @[],
    degradations: @[hostedImagesDegradation],
    notExpected: @["the message's dark palette (Yahoo Mail does not " &
      "apply `prefers-color-scheme`)"]),
  RealClient(id: "yahoo-list", display: "Yahoo Mail (web), inbox list",
    backend: "b", family: "yahoo", engine: "Chromium, Yahoo Mail's inbox list",
    audience: "yahoo", headCss: false, darkRules: false, listRow: true,
    shows: @["Yahoo Mail's row: the sender's display name, the subject " &
      "and the preview line under or after it."],
    dark: @[], degradations: @[], notExpected: @[]),
  RealClient(id: "outlook-web", display: "Outlook.com (web, desktop)",
    backend: "b", family: "outlookWeb",
    engine: "Chromium, behind Outlook.com's sanitiser, after real delivery",
    audience: "outlookWeb", headCss: true, darkRules: true,
    shows: @[outlookSanitiser, hostedImages,
      "The crop is the element named \"Message body\": no Outlook " &
        "header, toolbar or reading-pane chrome."],
    dark: @[outlookDark],
    degradations: @[hostedImagesDegradation],
    notExpected: @[]),
  RealClient(id: "outlook-mobile-web", display: "Outlook.com mobile web " &
      "(a phone's browser, not the Outlook app)",
    backend: "b", family: "outlookWeb",
    engine: "Chromium as an iPhone browser, behind Outlook.com's " &
      "sanitiser, after real delivery",
    audience: "outlookWeb", headCss: true, darkRules: true,
    shows: @[outlookSanitiser, hostedImages,
      "This is the web UI served to a phone's browser; the Outlook apps " &
        "are not this capture.",
      "The crop is the element named \"Message body\"."],
    dark: @[outlookDark],
    degradations: @[hostedImagesDegradation],
    notExpected: @["the Outlook app's rendering"]),
  RealClient(id: "outlook-list", display: "Outlook.com (web), inbox list",
    backend: "b", family: "outlookWeb",
    engine: "Chromium, Outlook.com's message list",
    audience: "outlookWeb", headCss: false, darkRules: false, listRow: true,
    shows: @["Outlook.com's row: the sender's display name, the subject " &
      "and the preview line under it."],
    dark: @[], degradations: @[], notExpected: @[]),
]

proc realClient*(id: string): RealClient =
  ## The brief's knowledge of client `id`; raises `BriefError` for a
  ## client it does not know (a new client needs its statements first).
  for c in realClients:
    if c.id == id:
      return c
  var known: seq[string] = @[]
  for c in realClients:
    known.add(c.id)
  raise newException(BriefError, "unknown real client '" & id &
    "' (known: " & known.join(", ") & ")")

proc briefClientMismatch*(backend, family, id: string): string =
  ## "" when the brief knows `id` as served by `backend` in `family`,
  ## otherwise why not (the driver refuses a drifted pair).
  let c = realClient(id)
  if c.backend != backend or c.family != family:
    return "client '" & id & "' is " & c.backend & "/" & c.family &
      " in the brief generator, not " & backend & "/" & family
  ""

proc clientBriefName*(backend, family, id, viewport,
    scheme: string): string =
  ## The brief file of one real-client capture: the capture's name
  ## without its `-<images>.png`.
  "brief-" & backend & "-" & family & "-" & id & "-" & viewport & "-" &
    scheme & ".md"

proc thunderbirdDarkLine(mode: DarkModeStrategy): string =
  ## What Thunderbird's dark scheme does to a message of strategy `mode`
  ## (R-DRK-08).
  case mode
  of dmNone:
    "This message (`darkMode = none`) has no colour-scheme metas, so " &
      "Thunderbird recolours it: light backgrounds cleared to its dark " &
      "page and dark text turned light are expected; text must stay " &
      "legible and the hierarchy unchanged."
  of dmAccommodate:
    "This message (`darkMode = accommodate`) keeps its light design on " &
      "Thunderbird's dark page, as in the clients that honour its " &
      "colour-scheme metas: its own colours throughout, nothing " &
      "recoloured by Thunderbird."
  of dmDesigned:
    "This message (`darkMode = designed`) shows its dark palette (the " &
      "Present list's) through its Thunderbird copies, as the clients " &
      "that apply its dark rules do; colours it gives no dark value " &
      "(raw colours, and text over a background image) keep their light " &
      "values."

proc listRowBlock(story: Story; c: RealClient; viewport,
    scheme: string): string =
  ## The expected block of an inbox-list row capture: the row's sender,
  ## subject and preview line (the preheader, R-PRE-02), not the body.
  let (doc, _, _) = renderedTree(story)
  let pre = attrValue(doc, "preheader")
  result = "### Expected: " & story.name & " — " & c.id & " (" &
    c.family & ") — " & viewportLabel(viewport) & " — " & scheme &
    " — " & c.backend & " (real client, inbox list row)\n"
  result.add("\nClient: " & c.display & ".\n")
  result.add("This is the real client of the `" & c.audience &
    "` audience family, not an emulation. The capture is the message's " &
    "row in the inbox list, taken before the message is opened.\n")
  result.add("\nPresent, left to right:\n")
  result.add("1. The sender: the display name of the story's From (the " &
    "address behind it is the test sender's).\n")
  result.add("2. The subject, after the capture's run token `[es:…]` " &
    "(the harness's, not part of the design).\n")
  if pre.len > 0:
    result.add("3. The preview line, starting with the preheader \"" & pre &
      "\" (R-PRE-02).\n")
  else:
    result.add("3. The preview line: the body's first text (the story " &
      "sets no preheader).\n")
  result.add("\nWhat this client is expected to show:\n")
  for line in c.shows:
    result.add("- " & line & "\n")
  result.add("\nExpected degradations in this client:\n- (none)\n")
  result.add("\nNot expected here: the message body; after the " &
    "preheader, any mark of its hidden padding (a visible `͏`, a box or " &
    "a run of odd spaces) is a defect (R-PRE-02).\n")

proc clientExpectedBlock*(story: Story; id, viewport,
    scheme: string): string =
  ## The expected-screenshot block for one real-client capture: the
  ## `Present` list from the story's tree, then what the client stands
  ## in for, what it is expected to show (sanitiser, dark behaviour,
  ## crop), its expected degradations and what is not expected there.
  ## Ends with a newline (file-ready).
  let c = realClient(id)
  if c.listRow:
    return listRowBlock(story, c, viewport, scheme)
  let width = viewportWidth(viewport)
  let breakpoint = defaultTarget().breakpoint
  let (doc, dark, swaps) = renderedTree(story)
  var items: seq[string] = @[]
  var images: seq[string] = @[]
  var firstH1 = false
  let (aud, audFam) =
    if c.audience.len > 0: audienceLintFamily(c.audience)
    else: (false, cfApple)
  let view = BriefView(client: c.id, audience: aud, family: audFam,
    headCss: c.headCss, mediaQueries: c.headCss and not c.noMediaQueries,
    word: false, width: width, breakpoint: breakpoint, real: true)
  walkItems(doc, docBackground(doc), width, breakpoint, items, images,
    firstH1, mode = if c.headCss and not c.noMediaQueries: cmHeadCss
      else: cmNoCss, view = view)
  items.add(footerLine(doc))
  if scheme != "light":
    if c.darkRules and c.headCss:
      items.add(darkLine(dark, scheme))
    else:
      items.add("Dark palette (" & scheme & "): the message's own dark " &
        "rules do not apply in this client; it keeps its light colours.")
    if swaps.len > 0:
      if c.noDarkSwap:
        items.add(swapLine(swaps, false, "this client applies the dark " &
          "palette but not the image swap, which needs a media query"))
      else:
        items.add(swapLine(swaps, c.darkRules and c.headCss))
  result = "### Expected: " & story.name & " — " & c.id & " (" &
    c.family & ") — " & viewportLabel(viewport) & " — " & scheme &
    " — " & c.backend & " (real client)\n"
  result.add("\nClient: " & c.display & ", rendering with " & c.engine &
    ".\n")
  if c.audience.len > 0:
    result.add("This is the real client of the `" & c.audience &
      "` audience family, not an emulation.\n")
  else:
    result.add(verificationNote & "\n")
  let direction = directionLine(doc)
  if direction.len > 0:
    result.add("\n" & direction & "\n")
  result.add("\nPresent, top to bottom:\n")
  for i, item in items:
    result.add($(i + 1) & ". " & item & "\n")
  result.add("\nWhat this client is expected to show:\n")
  for line in c.shows:
    result.add("- " & line & "\n")
  if scheme != "light":
    for line in c.dark:
      result.add("- " & line & "\n")
    if c.id == "thunderbird":
      result.add("- " & thunderbirdDarkLine(
        storyDarkModes.getOrDefault(story.name, dmAccommodate)) & "\n")
  result.add("\nExpected degradations in this client:\n")
  var degr = c.degradations
  if c.rtlDegradation.len > 0 and directionLine(doc).len > 0:
    degr.add(c.rtlDegradation)
  if c.engine == "WebKitGTK" and hasList(doc):
    degr.add(webkitListMarkers)
  if c.engine == "WebKitGTK" and hasStrike(doc):
    degr.add(webkitStrike)
  clientButtonLines(c.id, scheme, doc, degr,
    storyDarkModes.getOrDefault(story.name, dmAccommodate))
  if c.audience.len > 0:
    for d in degradationLines(c.audience, doc, images, view):
      if d != "(none)" and d notin degr:
        degr.add(d)
  else:
    var own: seq[string] = @[]
    patternDegradations(doc, view, own)
    for d in own:
      if d notin degr:
        degr.add(d)
  if degr.len == 0:
    degr.add("(none)")
  for d in degr:
    result.add("- " & d & "\n")
  result.add("\nNot expected here: " &
    (if c.notExpected.len == 0: "(none)" else: c.notExpected.join("; ")) &
    ".\n")
  result.add(alwaysDefect)

proc numberedItems(`block`: string): seq[string] =
  ## The `N. text` items of an expected block, numbers stripped. Only
  ## the `Present` list is numbered (degradations are `-` bullets),
  ## so every numbered line anywhere in the block is an element.
  for line in `block`.splitLines():
    let stripped = line.strip()
    var i = 0
    while i < stripped.len and stripped[i] in {'0' .. '9'}:
      inc i
    if i > 0 and i + 1 < stripped.len and stripped[i] == '.' and
        stripped[i + 1] == ' ':
      result.add(stripped[i + 2 .. ^1])

proc diffExpectedBlocks*(baseline, current: string): seq[string] =
  ## Baseline `Present` items absent from the current block, in
  ## baseline order — the mechanical half of methodology checklist
  ## item 7 (a reviewer diffing what was approved against what the
  ## tree renders now). Item identity is the full line text.
  let now = numberedItems(current)
  for item in numberedItems(baseline):
    if item notin now:
      result.add(item)
