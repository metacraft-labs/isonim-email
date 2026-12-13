## The container and data patterns: what each expands into, its
## plain-text form, its accessibility obligations and its own
## diagnostics (layout-patterns.md §4.3: `mailCard`, `mailCallout`,
## `mailCodeBlock`, `codeInline`, `mailQuote`; §4.4: `mailKeyValue`,
## `mailLineItems`, `mailStatTiles`, `mailStepper`, `mailTimeline`,
## `mailEvent`, `mailUsageMeter`, `mailStatement`), and the checks they
## brought: text on its own element's background, the stepper's,
## timeline's and usage meter's own tables (R-TBL-01), their visually
## hidden status line, and a meter's colours against its track in both
## schemes (non-text contrast, 3:1).
##
## Every test renders a hand-built tree through the full pipeline
## (`renderTree`). Backend-independent (tree building + pure passes), so
## `just test` also runs it on JS. No test doubles.
import std/[algorithm, math, sequtils, strutils, tables, unittest]
import isonim_email
from isonim_email/style/metrics import measureText

const photo = "https://cdn.example.com/a/photo.png"

proc el(r: EmailRenderer; parent: EmailNode; tag: string;
    attrs: openArray[(string, string)] = [];
    styles: openArray[(string, string)] = []; text = ""): EmailNode =
  result = r.createElement(tag)
  for (k, v) in attrs:
    r.setAttribute(result, k, v)
  for (k, v) in styles:
    r.setStyle(result, k, v)
  if text.len > 0:
    r.setTextContent(result, text)
  if parent != nil:
    r.appendChild(parent, result)

proc newDoc(r: EmailRenderer; rtl = false): (EmailNode, EmailNode) =
  ## A document and its first section, with an `h1` and an `h2` (so an
  ## `h3` follows without a skipped level).
  let doc = r.el(nil, "mailDocument", [("lang", if rtl: "ar" else: "en"),
    ("dir", if rtl: "rtl" else: "ltr"), ("title", "Patterns")])
  let s = r.el(doc, "mailSection")
  discard r.el(s, "h1", text = "Patterns")
  discard r.el(s, "h2", text = "Section")
  (doc, s)

proc codesOf(diags: openArray[EmailDiagnostic]): seq[string] =
  for d in diags:
    result.add(d.code)

proc find(n: EmailNode; tag: string): EmailNode =
  if n == nil:
    return nil
  if n.kind == enElement and n.tag == tag:
    return n
  for c in n.children:
    let f = find(c, tag)
    if f != nil:
      return f
  nil

proc findAll(n: EmailNode; tag: string; acc: var seq[EmailNode]) =
  if n.kind == enElement and n.tag == tag:
    acc.add(n)
  for c in n.children:
    findAll(c, tag, acc)

proc all(n: EmailNode; tag: string): seq[EmailNode] =
  findAll(n, tag, result)

proc body(text: string): string =
  ## The text part after the document's two headings.
  let at = text.find("Section\n-------\n\n")
  if at < 0: text else: text[at + "Section\n-------\n\n".len .. ^1]

proc borderKeys(n: EmailNode): seq[string] =
  ## The border declarations of `n`, its radius aside.
  for k in n.styles.keys:
    if k.startsWith("border") and "radius" notin k:
      result.add(k)

proc designed(): EmailTarget =
  result = defaultTarget()
  result.darkMode = dmDesigned

# --- mailCard --------------------------------------------------------------------

proc cardDoc(attrs: openArray[(string, string)]): RenderedEmail =
  let r = EmailRenderer()
  let (doc, s) = r.newDoc()
  let c = r.el(s, "mailCard", attrs)
  discard r.el(c, "p", text = "Its body.")
  renderTree(doc)

suite "mailCard":
  test "test_card_is_a_box_of_its_parts":
    # rule: R-TBL-09
    let res = cardDoc([("title", "A card"), ("image", photo),
      ("image_alt", "A photo"), ("cta", "Open"),
      ("cta_href", "https://example.com/open"), ("variant", "elevated")])
    check not hasErrors(res.diagnostics)
    let box = res.semantic.find("mailCard").find("mailBox")
    require box != nil
    check box.attrs["shadow"] == "sm"
    check box.borderKeys.len > 0
    let stack = box.find("mailStack")
    let parts = stack.children.filterIt(it.kind == enElement).mapIt(it.tag)
    check parts == @["htmlOnly", "h3", "div", "mailButton"]
    check "box-shadow:0 1px 3px" in res.html
    check "border:1px solid #e5e7eb" in res.html
    # Text: the title underlined, the body, the CTA; never the image.
    check res.text.body == "A card\n------\n\nIts body.\n\n" &
      "Open: https://example.com/open\n"
    check "photo" notin res.text
    # The heading level is the context's; a plain card has no border.
    let plain = cardDoc([("title", "A card"), ("level", "h2"),
      ("variant", "plain")])
    check not hasErrors(plain.diagnostics)
    check plain.semantic.find("mailCard").find("h2") != nil
    check plain.semantic.find("mailCard").find("mailBox").borderKeys.len == 0
    check "border:1px solid" notin plain.html
    check plain.text.body.startsWith("A card\n------\n\nIts body.\n")

  test "test_card_props_are_checked":
    check codeVocabBadValue in codesOf(cardDoc([("variant",
      "shiny")]).diagnostics)
    check codeVocabBadValue in codesOf(cardDoc([("level", "h1")]).diagnostics)
    # A CTA needs its destination.
    check codeVocabBadValue in codesOf(cardDoc([("cta", "Open")]).diagnostics)
    check codeVocabBadValue notin codesOf(cardDoc([("cta", "Open"),
      ("cta_href", "https://example.com/")]).diagnostics)

# --- mailCallout -----------------------------------------------------------------

proc calloutDoc(attrs: openArray[(string, string)]; rtl = false;
    t = defaultTarget()): RenderedEmail =
  let r = EmailRenderer()
  let (doc, s) = r.newDoc(rtl)
  let c = r.el(s, "mailCallout", attrs)
  discard r.el(c, "p", text = "Its body.")
  renderTree(doc, target = t)

suite "mailCallout":
  test "test_callout_title_starts_with_the_tone_word":
    let res = calloutDoc([("tone", "warning"), ("title", "Disk almost full")])
    check not hasErrors(res.diagnostics)
    check ">Warning: Disk almost full</p>" in res.html
    check res.text.body == "WARNING: Disk almost full\nIts body.\n"
    # A title that already carries the word is not prefixed again.
    let carried = calloutDoc([("tone", "warning"),
      ("title", "Warning: disk almost full")])
    check ">Warning: disk almost full</p>" in carried.html
    check "Warning: Warning" notin carried.html
    check carried.text.body.startsWith("WARNING: disk almost full\n")
    # Without a title, the tone word alone; a label replaces the word.
    check ">Error</p>" in calloutDoc([("tone", "danger")]).html
    check calloutDoc([("tone", "danger")]).text.body.startsWith("ERROR\n")
    let own = calloutDoc([("tone", "info"), ("label", "Heads up"),
      ("title", "New region")])
    check ">Heads up: New region</p>" in own.html
    check own.text.body.startsWith("HEADS UP: New region\n")
    check codeVocabBadValue in codesOf(calloutDoc([("tone",
      "loud")]).diagnostics)

  test "test_callout_accent_is_a_painted_cell":
    # rule: R-TBL-10
    let res = calloutDoc([("tone", "warning"), ("title", "Careful")])
    let sb = res.semantic.find("mailCallout").find("mailSidebar")
    require sb != nil
    check sb.attrs["fixed"] == "4px" and sb.attrs["switch_below"] == "0"
    # The accent paints its whole cell (the row's height), never a
    # border-left; the panel is the tone's background.
    check "<td width=\"4\" valign=\"top\" bgcolor=\"#9a6700\"" in res.html
    check "border-left" notin res.html
    check "background-color:#fff8c5" in res.html
    # Right to left the accent is on the right: the row is `rtl`.
    let rtl = calloutDoc([("tone", "warning"), ("label", "تحذير")],
      rtl = true)
    check not hasErrors(rtl.diagnostics)
    check "dir=\"rtl\"" in rtl.html
    # Designed dark: the accent and the panel take their dark pairs.
    let dark = calloutDoc([("tone", "warning")], t = designed())
    check not hasErrors(dark.diagnostics)
    check "#d29922" in dark.html and "#3d2e00" in dark.html

# --- mailCodeBlock / codeInline -------------------------------------------------------

suite "mailCodeBlock and codeInline":
  test "test_code_block_wraps_and_keeps_its_indentation":
    let r = EmailRenderer()
    let (doc, s) = r.newDoc()
    let c = r.el(s, "mailCodeBlock")
    r.appendChild(c, r.createTextNode("\nproc main() =\n  if ok:\n\techo " &
      "\"hi\"\n"))
    let res = renderTree(doc)
    check not hasErrors(res.diagnostics)
    let pre = res.html.split("<pre")[1].split("</pre>")[0]
    check "white-space:pre-wrap;word-break:break-word;" &
      "overflow-wrap:anywhere;" in pre
    check "&#x27;Courier New&#x27;, monospace" in pre
    check "overflow-x" notin res.html and "overflow:scroll" notin res.html
    # Left to right, at the start of its line, in any message.
    check "<pre dir=\"ltr\"" in res.html
    check "direction:ltr;text-align:left;" in pre
    # Leading indentation is no-break spaces (a tab four of them); the
    # newline after `<pre>` is dropped.
    check ">proc main() =\n\u00a0\u00a0if ok:\n\u00a0\u00a0\u00a0\u00a0echo" in
      pre.replace("&nbsp;", "\u00a0")
    # Text: the code verbatim, indented four spaces.
    check res.text.body == "    proc main() =\n      if ok:\n        echo " &
      "\"hi\"\n"
    # Block content is refused.
    let r2 = EmailRenderer()
    let (doc2, s2) = r2.newDoc()
    discard r2.el(r2.el(s2, "mailCodeBlock"), "p", text = "x")
    check codeVocabBadValue in codesOf(renderTree(doc2).diagnostics)

  test "test_code_inline_is_code_in_the_line":
    let r = EmailRenderer()
    let (doc, s) = r.newDoc()
    let p = r.el(s, "p", text = "Run ")
    discard r.el(p, "codeInline", text = "just test")
    r.appendChild(p, r.createTextNode(" first."))
    let res = renderTree(doc)
    check not hasErrors(res.diagnostics)
    check "<code dir=\"ltr\" style=\"" in res.html
    let code = res.html.split("<code")[1].split("</code>")[0]
    check "background-color:#e5e7eb" in code
    check "word-break:break-word" in code
    check "Menlo, Consolas, &#x27;Courier New&#x27;, monospace" in code
    check res.text.body == "Run just test first.\n"

# --- mailQuote -----------------------------------------------------------------------

proc quoteDoc(attrs: openArray[(string, string)]): RenderedEmail =
  let r = EmailRenderer()
  let (doc, s) = r.newDoc()
  let q = r.el(s, "mailQuote", attrs)
  r.appendChild(q, r.createTextNode("It just works."))
  renderTree(doc)

suite "mailQuote":
  test "test_quote_is_quoted_and_attributed":
    let res = quoteDoc([("name", "Ada Lovelace"), ("role", "CTO, Acme")])
    check not hasErrors(res.diagnostics)
    check "“It just works.”" in res.html
    check "<blockquote" notin res.html
    check res.text.body == "“It just works.”\n\n— Ada Lovelace, CTO, Acme\n"
    # The large glyph is decoration, hidden from screen readers, and
    # replaces the inline marks; the text part keeps them.
    let glyph = quoteDoc([("name", "Ada"), ("glyph", "true")])
    check not hasErrors(glyph.diagnostics)
    check "aria-hidden=\"true\"" in glyph.html.split("“")[0].split(
      "<p")[^1]
    check "“It just" notin glyph.html
    check glyph.text.body.startsWith("“It just works.”\n")
    # An avatar sits beside the name in a media object, decorative.
    let avatar = quoteDoc([("name", "Ada"), ("avatar", photo)])
    check not hasErrors(avatar.diagnostics)
    let m = avatar.semantic.find("mailMediaObject")
    check m != nil and m.attrs["stack"] == "never"
    check "alt=\"\"" in avatar.html
    check codeVocabBadValue in codesOf(quoteDoc([("role",
      "CTO")]).diagnostics)

# --- mailKeyValue ------------------------------------------------------------------

proc kvDoc(rows: openArray[(string, string)]; attrs: openArray[(string,
    string)] = [("caption", "Summary")]; rtl = false;
    span = SourceSpan()): RenderedEmail =
  ## `span`: the source span the authoring templates would record.
  let r = EmailRenderer()
  let (doc, s) = r.newDoc(rtl)
  let k = r.el(s, "mailKeyValue", attrs)
  k.origin = span
  for (label, value) in rows:
    discard r.el(k, "mailKeyValueRow", [("label", label)], text = value)
  renderTree(doc)

suite "mailKeyValue":
  test "test_key_value_text_is_label_value_lines":
    let res = kvDoc([("Subtotal", "$120.00"), ("Tax", "$12.00"),
      ("Total", "$132.00")], [("caption", "Summary"), ("total_row", "true")])
    check not hasErrors(res.diagnostics)
    # `label: value` lines, written by the pattern: the table walk would
    # write `Subtotal | $120.00`.
    check res.text.body == "Subtotal: $120.00\nTax: $12.00\nTotal: $132.00\n"
    check "|" notin res.text

  test "test_key_value_is_a_real_table_with_row_headers":
    # rule: R-A11Y-09
    let long = "Paid with the card ending 4242 on 3 October"
    let res = kvDoc([("Subtotal", "$120.00"), ("Payment", long),
      ("Total", "$132.00")], [("caption", "Summary"), ("total_row", "true")])
    check not hasErrors(res.diagnostics)
    check "role=\"table\"" in res.html
    check res.html.count("<th scope=\"row\"") == 3
    check ">Summary</caption>" in res.html
    # A short label keeps its line.
    check "white-space:nowrap" in res.html.split("<th scope=\"row\"")[1].split(">")[0]
    # Short values never wrap; a long one does.
    let cells = res.html.split("<td align=\"right\"")
    check cells.len == 4
    check "white-space:nowrap" in cells[1].split(">")[0]
    check "white-space:nowrap" notin cells[2].split(">")[0]
    check "white-space:nowrap" in cells[3].split(">")[0]
    # The total row: bold under a rule; the others regular weight.
    check "font-weight:700;" in cells[3].split(">")[0]
    check "border-top-width:1px" in cells[3].split(">")[0]
    check "font-weight:400;" in cells[1].split(">")[0]
    # Never stacks.
    check "e-tbl-" notin res.html
    # Right to left the labels are on the right.
    let rtl = kvDoc([("المجموع", "١٠٠")], rtl = true)
    check "<th scope=\"row\" align=\"right\"" in rtl.html
    # A data table needs its caption. The error names the pattern
    # written, not the `mailTable` it builds.
    check codeA11yTableCaption in codesOf(kvDoc([("A", "1")], []).diagnostics)
    let unnamed = kvDoc([("A", "1")], [], span = SourceSpan(
      file: "billing.nim", line: 7, col: 5)).diagnostics.filterIt(
      it.code == codeA11yTableCaption)
    require unnamed.len == 1
    check unnamed[0].message.startsWith("mailKeyValue without a caption: ")
    check codeVocabBadValue in codesOf(kvDoc([]).diagnostics)

# --- mailLineItems ------------------------------------------------------------------

proc itemsDoc(attrs: openArray[(string, string)]; thumb = false;
    rtl = false): RenderedEmail =
  let r = EmailRenderer()
  let (doc, s) = r.newDoc(rtl)
  var a = @[("caption", "Order 1042")]
  for x in attrs:
    a.add(x)
  let l = r.el(s, "mailLineItems", a)
  discard r.el(l, "mailLineItem", [("description", "Wireless keyboard"),
    ("detail", "SKU KB-42 · $49.00 each"), ("qty", "1"), ("amount", "$49.00"),
    ("thumb", if thumb: photo else: "")])
  discard r.el(l, "mailLineItem", [("description", "USB-C cable"),
    ("qty", "2"), ("amount", "$18.00")])
  renderTree(doc)

suite "mailLineItems":
  test "test_line_items_are_three_columns":
    # rule: R-TBL-18
    let res = itemsDoc([], thumb = true)
    check not hasErrors(res.diagnostics)
    let table = res.semantic.find("mailLineItems").find("table")
    require table != nil
    # At most three columns: the thumbnail is a sidebar inside the
    # description cell, never a fourth.
    for row in table.all("tr"):
      check row.children.filterIt(it.kind == enElement).len == 3
    check table.find("tbody").find("mailSidebar") != nil
    check table.find("mailTable") == nil
    check res.html.count("<th scope=\"col\"") == 3
    # A thumbnail description claims its longest word at 320px: the
    # sidebar sits in a box of the measured minimum (48px thumbnail,
    # 12px gap, the word), which fits beside the other columns.
    let stack = defaultTheme().lightFor("font.body")
    let boxes = table.find("tbody").all("mailSidebar").mapIt(it.parent)
    check boxes.len >= 1
    for b in boxes:
      check b.tag == "div"
      let mw = parseInt(b.styles["min-width"][0 ..< ^2])
      check mw >= 60 + int(measureText("Wireless", stack, 16.0).width)
      check mw < 288
    check res.html.count("white-space:nowrap") >= 6
    check res.semantic.find("mailTable").attrs["mobile"] == "keep"
    check "e-tbl-" notin res.html
    # Text: as a table; the detail in brackets after the description.
    check res.text.body == "Order 1042\nItem | Qty | Amount\n" &
      "Wireless keyboard (SKU KB-42 · $49.00 each) | 1 | $49.00\n" &
      "USB-C cable | 2 | $18.00\n"

  test "test_line_items_without_quantities_have_two_columns":
    let r = EmailRenderer()
    let (doc, s) = r.newDoc()
    let l = r.el(s, "mailLineItems", [("caption", "C")])
    discard r.el(l, "mailLineItem", [("description", "Lamp"),
      ("amount", "$9.00")])
    let res = renderTree(doc)
    check not hasErrors(res.diagnostics)
    check res.html.count("<th scope=\"col\"") == 2
    check res.text.body == "C\nItem | Amount\nLamp | $9.00\n"
    # The outer cells are flush with the text around the table.
    check "padding:8px 12px 8px 0" in res.html
    check "padding:8px 0 8px 12px" in res.html

  test "test_line_items_as_cards":
    let res = itemsDoc([("mobile", "cards")])
    check not hasErrors(res.diagnostics)
    check res.semantic.find("mailLineItems").all("mailKeyValue").len == 2
    check "<th scope=\"col\"" notin res.html
    check "@media" notin res.html.split("</head>")[1]
    check res.text.body == "Item: Wireless keyboard (SKU KB-42 · $49.00 " &
      "each)\nQty: 1\nAmount: $49.00\n\nItem: USB-C cable\nQty: 2\n" &
      "Amount: $18.00\n"
    # A card's thumbnail sits beside its list, never in a value.
    let r0 = EmailRenderer()
    let (doc0, s0) = r0.newDoc()
    let l0 = r0.el(s0, "mailLineItems", [("caption", "C"),
      ("mobile", "cards")])
    discard r0.el(l0, "mailLineItem", [("description", "Lamp"),
      ("amount", "$9.00"), ("thumb", photo)])
    let thumbCard = renderTree(doc0)
    check not hasErrors(thumbCard.diagnostics)
    let side = thumbCard.semantic.find("mailBox").find("mailSidebar")
    check side != nil and side.find("mailKeyValue") != nil
    check codeVocabBadValue in codesOf(itemsDoc([("mobile",
      "stack")]).diagnostics)
    let r = EmailRenderer()
    let (doc, s) = r.newDoc()
    discard r.el(r.el(s, "mailLineItems", [("caption", "C")]),
      "mailLineItem", [("description", "No amount")])
    check codeVocabBadValue in codesOf(renderTree(doc).diagnostics)

# --- mailStatTiles ---------------------------------------------------------------

proc statsDoc(n: int; t = defaultTarget()): RenderedEmail =
  let r = EmailRenderer()
  let (doc, s) = r.newDoc()
  let tiles = r.el(s, "mailStatTiles")
  for i in 1 .. n:
    discard r.el(tiles, "mailStat", [("value", $(i * 120) & " ms"),
      ("label", "Stat " & $i), ("tone", if i == 2: "success" else: "")])
  renderTree(doc, target = t)

suite "mailStatTiles":
  test "test_stat_tiles_are_cells_or_a_grid":
    # rule: R-TBL-11
    let three = statsDoc(3)
    check not hasErrors(three.diagnostics)
    check codeLayoutMinColumn notin codesOf(three.diagnostics)
    let cols = three.semantic.find("mailColumns")
    require cols != nil
    check cols.attrs["strategy"] == "cells"
    for c in cols.all("mailColumn"):
      check c.styles["min_width"] == "72px"
    # The number and its unit are one text node.
    check ">240 ms</p>" in three.html
    check "color:#1a7f37" in three.html and "#dafbe1" in three.html
    check three.text.body == "Stat 1: 120 ms\nStat 2: 240 ms\nStat 3: " &
      "360 ms\n"
    let four = statsDoc(4)
    check not hasErrors(four.diagnostics)
    let grid = four.semantic.find("mailGrid")
    check grid != nil and grid.attrs["columns"] == "4" and
      grid.attrs["mobile_columns"] == "2"
    check four.semantic.find("mailStatTiles").find("mailColumns") != nil
    check codeVocabBadValue in codesOf(statsDoc(1).diagnostics)
    check codeVocabBadValue in codesOf(statsDoc(5).diagnostics)

# --- mailStepper -----------------------------------------------------------------

proc stepperDoc(labels: openArray[string]; current: string;
    attrs: openArray[(string, string)] = []; rtl = false): RenderedEmail =
  let r = EmailRenderer()
  let (doc, s) = r.newDoc(rtl)
  var a = @attrs
  if current.len > 0:
    a.add(("current", current))
  let st = r.el(s, "mailStepper", a)
  for l in labels:
    discard r.el(st, "mailStep", text = l)
  renderTree(doc)

const fourSteps = ["Ordered", "Shipped", "Out for delivery", "Delivered"]

suite "mailStepper":
  test "test_stepper_requires_status_text":
    # Without its current step the status cannot be written.
    let missing = stepperDoc(fourSteps, "")
    check codesOf(missing.diagnostics).filterIt(it[0] == 'E') ==
      @[codePatternMissingText]
    check codePatternMissingText in codesOf(stepperDoc(fourSteps,
      "7").diagnostics)
    check codePatternMissingText in codesOf(stepperDoc(["Ordered", "",
      "Delivered"], "2").diagnostics)
    # With it: the text part's line and the hidden status line.
    let res = stepperDoc(fourSteps, "2")
    check not hasErrors(res.diagnostics)
    check codePatternMissingText notin codesOf(res.diagnostics)
    check "Step 2 of 4: Shipped. Next: Out for delivery.\n" in res.text
    check "Step 4 of 4: Delivered.\n" in stepperDoc(fourSteps, "4").text
    check ">Current step: Shipped (2 of 4)</p>" in res.html
    let hidden = res.html.split(">Current step:")[0].split("<p")[^1]
    check "position:absolute;width:1px;height:1px;" in hidden
    check "clip:rect(0 0 0 0);" in hidden
    # The labels are the HTML's; the text part has its one line.
    check "Ordered" notin res.text.body

  test "test_stepper_is_a_fixed_two_row_table":
    let res = stepperDoc(fourSteps, "3")
    check not hasErrors(res.diagnostics)
    # Its own table, which R-TBL-01 allows: no W-TBL-UNEXPECTED, and the
    # visually hidden line's dropped position is declared.
    check codeTblUnexpected notin codesOf(res.diagnostics)
    check codeSupportUnsupported notin codesOf(res.diagnostics)
    let st = res.semantic.find("mailStepper")
    let table = st.find("table")
    require table != nil
    let rows = table.children.filterIt(it.kind == enElement and
      it.tag == "tr")
    check rows.len == 2
    check rows[0].children.len == 4 and rows[1].children.len == 4
    for td in rows[0].children:
      check td.attrs["aria-hidden"] == "true" and td.attrs["width"] == "25%"
    # Two steps done (a check), the third current, the fourth a ring.
    check res.html.count(">✓</td>") == 2
    check ">3</td>" in res.html and ">4</td>" in res.html
    check "border-radius:14px" in res.html
    check "border:2px solid #e5e7eb" in res.html
    # Connectors: 2px cells, the accent up to the current step.
    check res.html.count("height=\"2\" bgcolor=\"#1f6feb\"") == 4
    check res.html.count("height=\"2\" bgcolor=\"#e5e7eb\"") == 2
    # The steps stay in the tree around their labels; never stacked.
    check st.all("mailStep").len == 4
    check "e-cells-stack" notin res.html and "@media" notin
      res.html.split("</head>")[1]

  test "test_stepper_step_counts":
    let long = stepperDoc(["A", "B", "C", "D", "E", "F"], "2")
    check codePatternStepperLong in codesOf(long.diagnostics)
    check codePatternStepperLong notin codesOf(stepperDoc(["A", "B", "C",
      "D", "E"], "2").diagnostics)
    check codeVocabBadValue in codesOf(stepperDoc(["A", "B"], "1").diagnostics)
    # Own wording for both lines (a translation).
    let own = stepperDoc(["أ", "ب", "ج"], "2", [("status", "الحالية: ب"),
      ("text", "الخطوة ٢ من ٣")], rtl = true)
    check not hasErrors(own.diagnostics)
    check ">الحالية: ب</p>" in own.html
    check "الخطوة ٢ من ٣\n" in own.text
    check "dir=\"rtl\"" in own.html

  test "test_stepper_label_words_never_break":
    # A step whose longest word does not fit its equal share of a phone's
    # band (288px) is widened to it; the others share the rest, never
    # below their own words. The current step is measured bold.
    let stack = defaultTheme().lightFor("font.body")
    let labels = @["Ordered", "Paid", "Packed", "Shipped", "Delivered"]
    let w = stepWidths(labels, stack, 3)
    require w.len == 5
    var total = 0.0
    for i, x in w:
      check x >= longestWordPx(labels[i], stack, bold = i == 2) + 4.0 -
        0.001
      total += x
    check abs(total - stepperNarrowPx) < 0.01
    # Vacuity: equal shares would have broken a word.
    check longestWordPx("Delivered", stack, bold = false) + 4.0 >
      stepperNarrowPx / 5.0
    check w[4] > stepperNarrowPx / 5.0
    # Five steps of longer words cannot fit a phone together.
    check stepWidths(@["Ordered", "Payment confirmed", "Packed", "Shipped",
      "Delivered"], stack, 3).len == 0
    let res = stepperDoc(labels, "3")
    check not hasErrors(res.diagnostics)
    let rows = res.semantic.find("mailStepper").find("table").children
      .filterIt(it.kind == enElement and it.tag == "tr")
    check rows.len == 2
    var pct = 0.0
    for i, td in rows[0].children:
      let share = td.attrs["width"]
      check share.endsWith("%")
      check abs(parseFloat(share[0 ..< ^1]) - w[i] / stepperNarrowPx *
        100.0) < 0.01
      check rows[1].children[i].attrs["width"] == share
      pct += parseFloat(share[0 ..< ^1])
    check abs(pct - 100.0) < 0.05
    # Short labels keep equal columns.
    let short = stepperDoc(["A", "B", "C"], "2")
    for td in short.semantic.find("mailStepper").find("tr").children:
      check td.attrs["width"] == "33.33%"

  test "test_stepper_turns_vertical_when_its_words_cannot_fit":
    let labels = ["Ordered", "Reference Supercalifragilisticexpialidocious",
      "Shipped", "Delivered"]
    check stepWidths(@labels, defaultTheme().lightFor("font.body"),
      2).len == 0
    let res = stepperDoc(labels, "2")
    check not hasErrors(res.diagnostics)
    check codeTblUnexpected notin codesOf(res.diagnostics)
    let table = res.semantic.find("mailStepper").find("table")
    check table.styles["table-layout"] == "fixed"
    let rows = table.children.filterIt(it.kind == enElement and
      it.tag == "tr")
    # A row per step and a connector row between two steps.
    check rows.len == 7
    for i, row in rows:
      let cells = row.children.filterIt(it.kind == enElement)
      check cells.len == 2
      check cells[0].attrs["width"] == "28"
      check cells[0].attrs["aria-hidden"] == "true"
      if i mod 2 == 1:
        # The connector: a 2px line between 13px halves, 16px tall.
        let line = cells[0].find("table").find("tr").children
          .filterIt(it.kind == enElement)
        check line.mapIt(it.attrs["width"]) == @["13", "2", "13"]
        check line[1].attrs["height"] == "16"
      else:
        check cells[1].find("p") != nil
    # Done and current reached: the first connector is the accent.
    check res.html.count("width=\"2\" height=\"16\" bgcolor=\"#1f6feb\"") == 1
    check res.html.count("width=\"2\" height=\"16\" bgcolor=\"#e5e7eb\"") == 2
    check res.html.count(">✓</td>") == 1
    # The labels and the text part are the same as the horizontal form's.
    check stepLabels(res.semantic.find("mailStepper")).len == 4
    check "Step 2 of 4: Reference Supercalifragilisticexpialidocious. " &
      "Next: Shipped." in res.text
    check "Current step: Reference" in res.html
    # Right to left: the label's padding faces the track.
    let rtl = stepperDoc(["أ", "Supercalifragilisticexpialidociousnessless",
      "ج"], "1", rtl = true)
    check "padding:4px 12px 0 0" in rtl.html

# --- mailTimeline ----------------------------------------------------------------

proc timelineDoc(rtl = false): RenderedEmail =
  let r = EmailRenderer()
  let (doc, s) = r.newDoc(rtl)
  let t = r.el(s, "mailTimeline")
  for (time, what) in [("09:12 UTC", "Investigating elevated errors."),
      ("09:40 UTC", "A fix is deployed."), ("10:05 UTC", "Resolved.")]:
    discard r.el(t, "mailTimelineEvent", [("time", time)], text = what)
  renderTree(doc)

suite "mailTimeline":
  test "test_timeline_line_is_a_cell":
    # rule: R-TBL-10
    let res = timelineDoc()
    check not hasErrors(res.diagnostics)
    check codeTblUnexpected notin codesOf(res.diagnostics)
    let table = res.semantic.find("mailTimeline").find("table")
    require table != nil
    let rows = table.children.filterIt(it.kind == enElement and
      it.tag == "tr")
    check rows.len == 6
    for row in rows:
      check row.children.len == 5
    # Fixed layout inline: where head CSS is stripped, an unbroken word
    # in the text cell breaks there instead of widening the table and
    # squeezing the track to nothing.
    check table.styles.getOrDefault("table-layout", "") == "fixed"
    # The line: the middle track cell of each event's second row, 2px,
    # painted; the last event draws none.
    check res.html.count("width=\"2\" bgcolor=\"#e5e7eb\"") == 2
    # The dots: three painted cells, the outer two rounded.
    check res.html.count("bgcolor=\"#1f6feb\"") == 9
    check "border-top-left-radius:8px" in res.html
    check res.text.body == "09:12 UTC — Investigating elevated errors.\n" &
      "09:40 UTC — A fix is deployed.\n10:05 UTC — Resolved.\n"
    # Right to left the dot's rounded sides are mirrored.
    let rtl = timelineDoc(rtl = true)
    check "dir=\"rtl\"" in rtl.html
    let firstDot = rtl.html.split("bgcolor=\"#1f6feb\"")[1].split(">")[0]
    check "border-top-right-radius:8px" in firstDot

# --- mailEvent -------------------------------------------------------------------

proc eventDoc(attrs: openArray[(string, string)]): RenderedEmail =
  let r = EmailRenderer()
  let (doc, s) = r.newDoc()
  var a = @[("month", "Oct"), ("day", "14")]
  for x in attrs:
    a.add(x)
  let e = r.el(s, "mailEvent", a)
  discard r.el(e, "h3", text = "Launch party")
  renderTree(doc)

suite "mailEvent":
  test "test_event_requires_its_date_line":
    let missing = eventDoc([])
    check codesOf(missing.diagnostics).filterIt(it[0] == 'E') ==
      @[codePatternMissingText]
    let res = eventDoc([("date_text", "Tuesday, 14 October 2026, 18:00 " &
      "CEST"), ("location", "Berlin"), ("google", "https://g.example.com/e"),
      ("ics", "https://example.com/e.ics")])
    check not hasErrors(res.diagnostics)
    # The tile is decoration: hidden from screen readers and the text.
    check ">OCT</p>" in res.html
    let month = res.html.split(">OCT</p>")[0].split("<p")[^1]
    check "aria-hidden=\"true\"" in month
    check "OCT" notin res.text and "\n14\n" notin res.text
    check res.text.body == "Launch party\n------------\n\nTuesday, 14 " &
      "October 2026, 18:00 CEST\n\nBerlin\n\nGoogle Calendar " &
      "(https://g.example.com/e)\nApple Calendar (.ics) " &
      "(https://example.com/e.ics)\n"
    check res.semantic.find("mailEvent").find("mailSidebar").attrs[
      "fixed"] == "64px"
    check codeVocabBadValue in codesOf(eventDoc([("day", "")]).diagnostics)

# --- mailUsageMeter ---------------------------------------------------------------

proc meterDoc(attrs: openArray[(string, string)];
    rows: openArray[(string, string)] = []; rtl = false;
    t = defaultTarget()): RenderedEmail =
  ## A meter of build minutes: its label and value, `attrs` added.
  let r = EmailRenderer()
  let (doc, s) = r.newDoc(rtl)
  var a = @[("label", "Build minutes"), ("value", "1,000 of 2,000 min")]
  for x in attrs:
    a.add(x)
  let m = r.el(s, "mailUsageMeter", a)
  for (label, value) in rows:
    discard r.el(m, "mailUsageRow", [("label", label)], text = value)
  renderTree(doc, target = t)

proc barCells(res: RenderedEmail): seq[EmailNode] =
  ## The cells of the meter's bar: the row of its `aria-hidden` table.
  let m = res.semantic.find("mailUsageMeter")
  if m == nil:
    return
  for t in m.all("table"):
    if t.attrs.getOrDefault("aria-hidden") == "true":
      for td in t.all("td"):
        result.add(td)

proc colourOf(t: EmailTheme; key: string; dark: bool): Rgba =
  ## A theme colour in the light or the designed dark scheme.
  parseColor(if dark: t.darkFor(key) else: t.lightFor(key))

proc parts(used, limit, projected: float): seq[(MeterPart, int)] =
  ## `meterParts` as plain pairs.
  meterParts(used, limit, projected).mapIt((it.part, it.bp))

proc barHtml(res: RenderedEmail): string =
  ## The bar's table in the HTML.
  let at = res.html.find("aria-hidden=\"true\" style=\"width:100%;" &
    "table-layout:fixed;border-collapse:separate !important;")
  if at < 0:
    return ""
  let a = res.html.rfind("<table", last = at)
  res.html[a ..< res.html.find("</table>", at) + "</table>".len]

suite "mailUsageMeter":
  test "test_usage_meter_bar_is_a_fixed_row_of_painted_cells":
    # rule: R-TBL-01
    # rule: R-TBL-05
    # rule: R-TBL-16
    # rule: R-A11Y-05
    # rule: R-OL-09
    let res = meterDoc([("used", "1000"), ("limit", "2000"),
      ("projected", "1500")])
    check res.diagnostics.len == 0
    # Its own tables, which R-TBL-01 allows: no W-TBL-UNEXPECTED.
    check codeTblUnexpected notin codesOf(res.diagnostics)
    # One row of three cells from the start side: used, the projection
    # beyond it, the rest of the allowance; their widths sum to 100%.
    let cells = res.barCells
    require cells.len == 3
    check cells.mapIt(it.attrs["width"]) == @["50%", "25%", "25%"]
    check cells.mapIt(it.attrs["height"]) == @["8", "4", "8"]
    for td in cells:
      # Spacer cells: hidden, sized by attribute and CSS, never empty.
      check td.attrs["aria-hidden"] == "true"
      check td.styles["width"] == td.attrs["width"]
      check td.styles["height"] == td.attrs["height"] & "px"
      check td.styles["font-size"] == "0.01px"
      check td.styles["line-height"] == "0"
      check td.children.len == 1 and td.children[0].kind == enText and
        td.children[0].text == "\u00a0"
    let bar = res.barHtml
    require bar.len > 0
    check bar.count("<td ") == 3
    check "<tr>" in bar and bar.count("<tr") == 1
    # Painted as background and `bgcolor` (Word reads the attribute):
    # the used part in the tone (below 80%: the accent), the rest the
    # track.
    let tds = bar.split("<td ")[1 .. ^1]
    check "bgcolor=\"#1f6feb\"" in tds[0]
    check "background-color:#1f6feb;" in tds[0]
    check "bgcolor=\"#e5e7eb\"" in tds[1] and "bgcolor=\"#e5e7eb\"" in tds[2]
    # The projection: an outline in the tone around the track, 2px on
    # its top, bottom and end sides (its start meets the used part), the
    # cell 4px high so the row stays 8px.
    check "border-top-width:2px;border-top-style:solid;" &
      "border-top-color:#1f6feb;" in tds[1]
    check "border-bottom-color:#1f6feb;" in tds[1]
    check "border-right-color:#1f6feb;" in tds[1]
    check "border-left" notin tds[1]
    check "border-" notin tds[0].replace("border-top-left-radius", "").
      replace("border-bottom-left-radius", "")
    # Rounded ends (square in Word): the radius on the end cells, on a
    # table whose borders are not collapsed.
    check "border-top-left-radius:4px;border-bottom-left-radius:4px;" in
      tds[0]
    check "radius" notin tds[1]
    check "border-top-right-radius:4px;border-bottom-right-radius:4px;" in
      tds[2]
    # The label and the value above the bar, in their own row: the value
    # at the end, kept on its line.
    check ">Build minutes</td>" in res.html
    let value = res.html.split(">1,000 of 2,000 min</td>")[0].split(
      "<td ")[^1]
    check "align=\"right\"" in value and "white-space:nowrap;" in value
    check "table-layout:auto !important;" in res.html.split(
      ">Build minutes</td>")[0].split("<table ")[^1]

  test "test_usage_meter_text_and_lines":
    # The status and projection lines under the bar, and the text part:
    # the label and value, then the same lines.
    let res = meterDoc([("used", "1000"), ("limit", "2000"),
      ("projected", "1500")])
    check ">50% used<br>Projected: 75% by the end of the period</p>" in
      res.html
    check res.text.body == "Build minutes: 1,000 of 2,000 min\n" &
      "50% used\nProjected: 75% by the end of the period\n"
    # The lines are small type in the text's own colour: never the
    # secondary grey, which the inversion models read below 4.5:1.
    let lines = res.html.split(">50% used<br>")[0].split("<p ")[^1]
    check "font-size:14px;" in lines and "color:#111827;" in lines
    check "#4b5563" notin res.html
    # Without a projection, one line; the author's own wording wins.
    let plain = meterDoc([("used", "1000"), ("limit", "2000")])
    check ">50% used</p>" in plain.html
    check "Projected" notin plain.html
    check plain.text.body == "Build minutes: 1,000 of 2,000 min\n50% used\n"
    let own = meterDoc([("used", "1000"), ("limit", "2000"),
      ("projected", "1500"), ("status", "Half of your minutes"),
      ("projection", "About 1,500 min by 30 November")])
    check ">Half of your minutes<br>About 1,500 min by 30 November</p>" in
      own.html
    check "About 1,500 min by 30 November\n" in own.text
    # The percentage is never rounded to the limit from either side, or
    # down to none: `100` is the limit itself.
    check ">99% used</p>" in meterDoc([("used", "1999"),
      ("limit", "2000")]).html
    check ">100% used</p>" in meterDoc([("used", "2000"),
      ("limit", "2000")]).html
    check ">101% used<br>Projected: 101% by the end of the period</p>" in
      meterDoc([("used", "2001"), ("limit", "2000"),
        ("projected", "2009")]).html
    check "><1% used</p>" in meterDoc([("used", "1"),
      ("limit", "2000")]).html.replace("&lt;", "<")
    # A long value wraps rather than widen the row past a phone.
    let long = meterDoc([("used", "1"), ("limit", "2"),
      ("value", "1 of 2 seats on the Team plan this month")])
    let marker = ">1 of 2 seats on the Team plan this month</td>"
    require marker in long.html
    let cell = long.html.split(marker)[0].split("<td ")[^1]
    check "align=\"right\"" in cell
    check "white-space:nowrap" notin cell

  test "test_usage_meter_attribution_rows":
    # rule: R-A11Y-09
    let res = meterDoc([("used", "1640"), ("limit", "2000"),
      ("value", "1,640 of 2,000 min")], [("api-server", "920 min"),
      ("web-frontend", "540 min"), ("docs-site", "180 min")])
    check not hasErrors(res.diagnostics)
    # A data table under the bar, named for screen readers after the
    # meter; each row a row header and its value.
    check "role=\"table\"" in res.html
    check ">Build minutes by source</caption>" in res.html
    check res.html.count("<th scope=\"row\"") == 3
    check ">api-server</th>" in res.html and ">920 min</td>" in res.html
    let barAt = res.html.find("border-collapse:separate !important;")
    check barAt >= 0 and res.html.find(">api-server</th>") > barAt
    # The text part: the meter's lines, then a `label: value` line per
    # row; never the table walk's `|`.
    check res.text.body == "Build minutes: 1,640 of 2,000 min\n82% used\n" &
      "api-server: 920 min\nweb-frontend: 540 min\ndocs-site: 180 min\n"
    check "|" notin res.text
    # The author's caption; the rows hold nothing but their values.
    let own = meterDoc([("used", "1"), ("limit", "2"),
      ("rows_caption", "Minutes per project")], [("api", "1 min")])
    check ">Minutes per project</caption>" in own.html
    check own.semantic.find("mailUsageMeter").all("mailUsageRow").len == 0

  test "test_usage_meter_tones":
    # `auto`: primary below `warn_at` percent, warning from it or when
    # the projection passes the limit, danger at the limit.
    proc tone(used, projected: float; warnAt = 80.0;
        own = "auto"): string =
      meterTone(UsageMeterProps(label: "x", used: used, limit: 100.0,
        value: "x", projected: projected, tone: own, warn_at: warnAt))
    check tone(50.0, 0.0) == "primary"
    check tone(79.4, 0.0) == "primary"
    check tone(80.0, 0.0) == "warning"
    check tone(50.0, 101.0) == "warning"
    check tone(50.0, 100.0) == "primary"
    check tone(100.0, 0.0) == "danger"
    check tone(150.0, 0.0) == "danger"
    check tone(85.0, 0.0, warnAt = 90.0) == "primary"
    check tone(150.0, 0.0, own = "success") == "success"
    # The threshold reads the percentage the status line writes: `80%
    # used` is warning at `warn_at` 80 though 79.6% is below it, and a
    # quotient a hair under the whole number is that number.
    check tone(79.6, 0.0) == "warning"
    check tone(99.7, 0.0, warnAt = 100.0) == "primary"
    check tone(50.0, 100.4) == "warning"
    check meterTone(UsageMeterProps(label: "x", used: 1160.0, limit: 2000.0,
      value: "x", tone: "auto", warn_at: 58.0)) == "warning"
    check ">80% used</p>" in meterDoc([("used", "1592"),
      ("limit", "2000")]).html
    check "bgcolor=\"#9a6700\"" in meterDoc([("used", "1592"),
      ("limit", "2000")]).barHtml
    check meterColour("primary") == "color.accent.primary"
    check meterColour("neutral") == "color.text.secondary"
    check meterColour("danger") == "color.status.danger"
    # At or past the limit the bar is one cell, the tone end to end, with
    # both ends rounded; the status says how far past.
    let over = meterDoc([("used", "2280"), ("limit", "2000"),
      ("projected", "2600")])
    check not hasErrors(over.diagnostics)
    let cells = over.barCells
    require cells.len == 1
    check cells[0].attrs["width"] == "100%"
    let bar = over.barHtml
    check "bgcolor=\"#cf222e\"" in bar
    check "border-top-left-radius:4px;border-bottom-left-radius:4px;" &
      "border-top-right-radius:4px;border-bottom-right-radius:4px;" in bar
    check ">114% used<br>Projected: 130% by the end of the period</p>" in
      over.html
    # An explicit tone paints the bar in it.
    check "bgcolor=\"#1a7f37\"" in meterDoc([("used", "1"), ("limit", "2"),
      ("tone", "success")]).barHtml
    check "bgcolor=\"#4b5563\"" in meterDoc([("used", "1"), ("limit", "2"),
      ("tone", "neutral")]).barHtml

  test "test_usage_meter_colours_stand_out_from_their_track":
    # rule: R-DRK-04
    # Non-text contrast (WCAG 1.4.11, 3:1): every tone's fill and
    # outline against the track and against the card, in the light and
    # the designed dark scheme. No lint checks a bar's colours (they
    # carry no text), so the palette is pinned here.
    let t = defaultTheme()
    for tone in meterTones:
      if tone == "auto":
        continue
      for dark in [false, true]:
        let fill = colourOf(t, meterColour(tone), dark)
        for against in [meterTrack, "color.surface.card"]:
          let ratio = contrastRatio(fill, colourOf(t, against, dark))
          checkpoint(tone & " on " & against & (if dark: " (dark): "
            else: ": ") & $ratio)
          check ratio >= 3.0
    # Under darkMode = designed the bar's colours take their dark pairs.
    var designedTarget = defaultTarget()
    designedTarget.darkMode = dmDesigned
    let res = meterDoc([("used", "1000"), ("limit", "2000"),
      ("projected", "1500")], t = designedTarget)
    check res.diagnostics.len == 0
    let block3 = res.html.split("(prefers-color-scheme: dark)")[1].split(
      "</style>")[0]
    check "background-color:#4c8dff !important" in block3
    check "background-color:#2f343d !important" in block3
    check "border-top-color:#4c8dff !important" in block3

  test "test_usage_meter_segments":
    # From the start: used (up to the limit), the projection beyond it
    # (up to the limit), the rest; in hundredths of a percent.
    check parts(0.0, 100.0, 0.0) == @[(mpRest, 10000)]
    check parts(50.0, 100.0, 0.0) == @[(mpUsed, 5000), (mpRest, 5000)]
    check parts(50.0, 100.0, 75.0) == @[(mpUsed, 5000), (mpAhead, 2500),
      (mpRest, 2500)]
    check parts(50.0, 100.0, 150.0) == @[(mpUsed, 5000), (mpAhead, 5000)]
    check parts(100.0, 100.0, 0.0) == @[(mpUsed, 10000)]
    check parts(120.0, 100.0, 150.0) == @[(mpUsed, 10000)]
    check parts(0.0, 100.0, 40.0) == @[(mpAhead, 4000), (mpRest, 6000)]
    # The same shares of any limit.
    check parts(1640.0, 2000.0, 1900.0) == @[(mpUsed, 8200),
      (mpAhead, 1300), (mpRest, 500)]
    # A segment that exists is never narrower than 1%: a sliver of use,
    # a projection just past it, the last of the allowance. The width
    # comes from the projection or the rest, so the used part stays what
    # the status line says; from the used part only when neither can
    # spare it.
    check parts(0.01, 100.0, 0.0) == @[(mpUsed, meterLeastBp),
      (mpRest, 10000 - meterLeastBp)]
    check parts(99.99, 100.0, 0.0) == @[(mpUsed, 10000 - meterLeastBp),
      (mpRest, meterLeastBp)]
    check parts(50.0, 100.0, 50.2) == @[(mpUsed, 5000),
      (mpAhead, meterLeastBp), (mpRest, 4980 - (meterLeastBp - 20))]
    check parts(1800.0, 2000.0, 1802.0) == @[(mpUsed, 9000),
      (mpAhead, meterLeastBp), (mpRest, 900)]
    check parts(50.0, 100.0, 99.95) == @[(mpUsed, 5000),
      (mpAhead, 4995 - (meterLeastBp - 5)), (mpRest, meterLeastBp)]
    check parts(99.9, 100.0, 99.95) == @[(mpUsed, 9990 - 2 * meterLeastBp +
      10), (mpAhead, meterLeastBp), (mpRest, meterLeastBp)]
    # Every split sums to the whole bar, in order, each part at least 1%.
    for used in [0.0, 0.004, 0.3, 1.0, 33.3, 50.0, 98.7, 99.6, 99.999,
        100.0, 140.0]:
      for projected in [0.0, used, used + 0.2, used + 10.0, 99.95, 100.0,
          100.4, 250.0]:
        if projected > 0.0 and projected < used:
          continue
        let split = parts(used, 100.0, projected)
        checkpoint($used & " / " & $projected & ": " & $split)
        check split.len > 0
        check split.mapIt(it[1]).foldl(a + b) == 10000
        for (part, bp) in split:
          check bp >= meterLeastBp
        check split.mapIt(it[0]) == split.mapIt(it[0]).deduplicate()
        check split.mapIt(ord(it[0])).isSorted()
        check (mpUsed in split.mapIt(it[0])) == (used > 0.0)
        # Where the others can always spare a sliver's width, the used
        # part is exactly the share the status line states.
        if used >= 1.0 and used <= 98.0:
          check split[0] == (mpUsed, int(round(used * 100.0)))
    check bpPercent(8235) == "82.35%"
    check bpPercent(8250) == "82.5%"
    check bpPercent(8200) == "82%"
    check bpPercent(1305) == "13.05%"
    check bpPercent(5) == "0.05%"
    check bpPercent(10000) == "100%"
    check wholePercent(0.0) == "0"
    check wholePercent(0.4) == "<1"
    check wholePercent(82.0) == "82"
    check wholePercent(99.6) == "99"
    check wholePercent(100.0) == "100"
    check wholePercent(100.2) == "101"
    check wholePercent(100.5) == "101"
    check wholePercent(114.2) == "114"
    # A unit mix-up writes a large number, never one past `int`'s range.
    check wholePercent(1e19) == "1000000000"
    check wholePercent(3e9) == "1000000000"
    check shownPercent(0.4) == 0.4
    check shownPercent(79.5) == 80.0
    check shownPercent(99.5) == 99.0

  test "test_usage_meter_mirrors_right_to_left":
    # rule: R-TBL-14
    let res = meterDoc([("label", "دقائق البناء"),
      ("value", "١٬٠٠٠ من ٢٬٠٠٠ دقيقة"), ("used", "1000"),
      ("limit", "2000"), ("projected", "1500")], rtl = true)
    check res.diagnostics.len == 0
    let tds = res.barHtml.split("<td ")[1 .. ^1]
    require tds.len == 3
    # The used part starts on the right; the projection's outline closes
    # on its left; the ends round on their own sides.
    check "border-top-right-radius:4px;border-bottom-right-radius:4px;" in
      tds[0]
    check "border-left-color:#1f6feb;" in tds[1]
    check "border-right" notin tds[1]
    check "border-top-left-radius:4px;border-bottom-left-radius:4px;" in
      tds[2]
    check "<td align=\"right\" valign=\"bottom\"" in res.html
    check "<td align=\"left\" valign=\"bottom\"" in res.html
    check "padding:0 16px 0 0;" in res.html
    # A projection with nothing used yet is the first cell: its outline
    # closes on both sides.
    let ahead = meterDoc([("used", "0"), ("limit", "2000"),
      ("projected", "500")]).barHtml.split("<td ")[1 .. ^1]
    require ahead.len == 2
    check "border-left-color:#1f6feb;" in ahead[0]
    check "border-right-color:#1f6feb;" in ahead[0]

  test "test_usage_meter_props_are_checked":
    proc bad(attrs: openArray[(string, string)];
        rows: openArray[(string, string)] = []): bool =
      codeVocabBadValue in codesOf(meterDoc(attrs, rows).diagnostics)
    let fine = [("used", "1"), ("limit", "2")]
    check not bad(fine)
    check not bad(fine, [("api", "1 min")])
    check bad([("used", "1"), ("limit", "2"), ("label", "")])
    check bad([("used", "1")])
    check bad([("used", "1"), ("limit", "0")])
    check bad([("used", "1"), ("limit", "-5")])
    check bad([("used", "-1"), ("limit", "2")])
    check bad([("used", "nan"), ("limit", "2")])
    check bad([("used", "1"), ("limit", "inf")])
    check bad([("used", "one"), ("limit", "2")])
    # A projection is at least what is used; 0 is none.
    check bad([("used", "1"), ("limit", "2"), ("projected", "0.5")])
    check not bad([("used", "1"), ("limit", "2"), ("projected", "0")])
    check bad([("used", "1"), ("limit", "2"), ("warn_at", "0")])
    check bad([("used", "1"), ("limit", "2"), ("warn_at", "120")])
    check bad([("used", "1"), ("limit", "2"), ("tone", "purple")])
    # A row says which source and how much.
    check bad(fine, [("", "1 min")])
    check bad(fine, [("api", "")])
    # The refusals say what is needed: a missing limit reads as 0.
    proc said(attrs: openArray[(string, string)]): string =
      for d in meterDoc(attrs).diagnostics:
        if d.code == codeVocabBadValue:
          result.add(d.message)
    check "needs a limit above 0, not 0.0" in said([("used", "1")])
    check "limit = inf is not a finite number" in said([("used", "1"),
      ("limit", "inf")])

  test "test_usage_meter_requires_its_value":
    # The bar is decoration, hidden from screen readers and the text
    # part: the usage in words is its text alternative (P1).
    let missing = meterDoc([("used", "1"), ("limit", "2"), ("value", " ")])
    check codesOf(missing.diagnostics).filterIt(it[0] == 'E') ==
      @[codePatternMissingText]
    check "mailUsageMeter without value" in missing.diagnostics.filterIt(
      it.code == codePatternMissingText)[0].message
    check codePatternMissingText notin codesOf(meterDoc([("used", "1"),
      ("limit", "2")]).diagnostics)

  test "test_usage_meter_brief_says_what_the_bar_draws":
    # The review brief describes the bar it draws: no track at the limit
    # (the tone covers it), an empty track with nothing used, and the
    # emphasised attribution rows bold.
    proc brief(attrs: openArray[(string, string)];
        rows: openArray[(string, string)] = []; bold = ""): seq[string] =
      let r = EmailRenderer()
      let (_, s) = r.newDoc()
      var a = @[("label", "Build minutes"), ("value", "1,000 of 2,000 min")]
      for x in attrs:
        a.add(x)
      let m = r.el(s, "mailUsageMeter", a)
      for (label, value) in rows:
        discard r.el(m, "mailUsageRow", [("label", label),
          ("emphasis", $(label == bold))], text = value)
      patternOf("mailUsageMeter").expectedElements(m,
        familyView("apple", "desktop"))
    let half = brief([("used", "1000"), ("limit", "2000"),
      ("projected", "1500")])
    require half.len == 1
    check "above a thin bar filled 50% from the left side in the accent " &
      "colour (blue) on a grey track, then an outline in the same colour " &
      "from there to 75% (the projection); under it, in smaller text, " &
      "the status line and the projection line." in half[0]
    let full = brief([("used", "2100"), ("limit", "2000")])
    check "above a thin bar filled to its end in red;" in full[0]
    check "track" notin full[0]
    let empty = brief([("used", "0"), ("limit", "2000")])
    check "above a thin empty bar (its grey track);" in empty[0]
    check "filled" notin empty[0]
    let ahead = brief([("used", "0"), ("limit", "2000"),
      ("projected", "500")])
    check "a thin empty bar (its grey track) but for an outline in the " &
      "accent colour (blue) from the left side to 25% (the projection)" in
      ahead[0]
    let rows = brief([("used", "1000"), ("limit", "2000")], [("web",
      "600 min"), ("All projects", "1,000 min")], bold = "All projects")
    require rows.len == 2
    check "2 attribution rows (\"web\", \"All projects\")" in rows[1]
    check rows[1].endsWith("edge; the emphasised row \"All projects\" bold.")

# --- mailStatement --------------------------------------------------------------

proc statementDoc(attrs: openArray[(string, string)];
    lines: openArray[(string, string, string)] = [("Pro plan",
      "1 November 2026", "$49.00"), ("Payment received", "",
      "−$49.00")]; rtl = false; t = defaultTarget();
    span = SourceSpan()): RenderedEmail =
  ## A statement of `lines` (label, detail, amount), `attrs` added to its
  ## caption and closing balance; `span` as `kvDoc`'s.
  let r = EmailRenderer()
  let (doc, s) = r.newDoc(rtl)
  var a = @[("caption", "Statement for November 2026"),
    ("closing", "$0.00")]
  for x in attrs:
    a.add(x)
  let st = r.el(s, "mailStatement", a)
  st.origin = span
  for (label, detail, amount) in lines:
    discard r.el(st, "mailStatementLine", [("label", label),
      ("detail", detail)], text = amount)
  renderTree(doc, target = t)

suite "mailStatement":
  test "test_statement_amounts_are_key_value_rows":
    # rule: R-A11Y-09
    # rule: R-TBL-18
    let res = statementDoc([("period", "1–30 November 2026"),
      ("opening", "$12.00"), ("closing", "$12.00"),
      ("note", "Nothing to pay.")])
    check res.diagnostics.len == 0
    # One data table: the opening balance, the lines, the closing
    # balance; every label a row header, every amount at the end.
    check res.html.count("role=\"table\"") == 1
    check ">Statement for November 2026</caption>" in res.html
    check res.html.count("<th scope=\"row\"") == 4
    var at = 0
    for head in [">Opening balance</th>", ">Pro plan<br><span ",
        ">Payment received</th>", ">Closing balance</th>"]:
      let i = res.html.find(head)
      checkpoint(head)
      check i > at
      at = max(i, at)
    let cells = res.html.split("<td align=\"right\"")
    check cells.len == 5
    # Amounts never wrap; the closing balance is the total row, bold
    # under a rule; the others regular.
    for c in cells[1 .. ^1]:
      check "white-space:nowrap;" in c.split(">")[0]
    check "font-weight:700;" in cells[4].split(">")[0]
    check "border-top-width:1px" in cells[4].split(">")[0]
    check "font-weight:400;" in cells[2].split(">")[0]
    check ">−$49.00</td>" in res.html
    # A line's detail is a second line under its label, smaller and
    # regular, in the label's colour (after a break Word keeps).
    check "Pro plan<br><span " in res.html
    let detail = res.html.split(">1 November 2026</span>")[0].split(
      "<span ")[^1]
    check "font-size:14px;" in detail and "font-weight:400;" in detail
    check "#4b5563" notin res.html
    # The period above the rows and the note under them, small.
    let period = res.html.find(">1–30 November 2026</p>")
    check period >= 0 and period < res.html.find("role=\"table\"")
    let closing = res.html.find(">Closing balance</th>")
    check closing >= 0 and res.html.find(">Nothing to pay.</p>") > closing
    # Never stacks.
    check "e-tbl-" notin res.html
    # The text part: the period, a `label (detail): amount` line per row,
    # the note.
    check res.text.body == "1–30 November 2026\n" &
      "Opening balance: $12.00\nPro plan (1 November 2026): $49.00\n" &
      "Payment received: −$49.00\nClosing balance: $12.00\n" &
      "Nothing to pay.\n"
    check "|" notin res.text

  test "test_statement_labels_and_emphasis":
    # Without an opening balance the rows start with the lines; the
    # labels are the author's (a translation), and an emphasised line
    # (a subtotal) is bold without a rule.
    let r = EmailRenderer()
    let (doc, s) = r.newDoc(rtl = true)
    let st = r.el(s, "mailStatement", [("caption", "كشف الحساب"),
      ("closing", "٤٦٫٠٠ ر.س"), ("closing_label", "الرصيد الختامي")])
    discard r.el(st, "mailStatementLine", [("label", "المجموع الفرعي"),
      ("emphasis", "true")], text = "٤٦٫٠٠ ر.س")
    let res = renderTree(doc)
    check res.diagnostics.len == 0
    check "<th scope=\"row\" align=\"right\"" in res.html
    check res.html.count("<th scope=\"row\"") == 2
    check "Opening balance" notin res.html
    let cells = res.html.split("<td align=\"left\"")
    require cells.len == 3
    check "font-weight:700;" in cells[1].split(">")[0]
    check "border-top" notin cells[1].split(">")[0]
    check "border-top-width:1px" in cells[2].split(">")[0]
    check res.text.body == "المجموع الفرعي: ٤٦٫٠٠ ر.س\n" &
      "الرصيد الختامي: ٤٦٫٠٠ ر.س\n"
    # Only the period and note it is given: none, no stack around the
    # table.
    check res.semantic.find("mailStatement").find("mailStack") == nil

  test "test_statement_props_are_checked":
    proc bad(attrs: openArray[(string, string)];
        lines: openArray[(string, string, string)] = [("Pro plan", "",
          "$49.00")]): bool =
      codeVocabBadValue in codesOf(statementDoc(attrs, lines).diagnostics)
    check not bad([])
    check not bad([], [])
    # Alone (no opening balance, no lines) the closing balance totals
    # nothing: bold, with no rule above it.
    let lone = statementDoc([], [])
    check lone.diagnostics.len == 0
    let only = lone.html.split("<td align=\"right\"")
    require only.len == 2
    check "font-weight:700;" in only[1].split(">")[0]
    check "border-top" notin only[1].split(">")[0]
    check bad([("closing", " ")])
    check bad([], [("", "", "$1.00")])
    check bad([], [("Pro plan", "", "")])
    # The rows' table is named for screen readers: without a caption,
    # the data table's own error, as `mailKeyValue`'s.
    check codesOf(statementDoc([("caption", "")]).diagnostics).filterIt(
      it[0] == 'E') == @[codeA11yTableCaption]
    let uncaptioned = statementDoc([("caption", "")], span = SourceSpan(
      file: "billing.nim", line: 40, col: 5)).diagnostics.filterIt(
      it.code == codeA11yTableCaption)
    require uncaptioned.len == 1
    check uncaptioned[0].message.startsWith(
      "mailStatement without a caption: ")
    # An empty label is no label: the default stands.
    let unnamed = statementDoc([("opening", "$1.00"), ("opening_label", ""),
      ("closing_label", " ")])
    check unnamed.diagnostics.len == 0
    check ">Opening balance</th>" in unnamed.html
    check ">Closing balance</th>" in unnamed.html

  test "test_statement_brief_says_what_the_rows_draw":
    # The review brief promises unwrapped amounts only when every amount
    # is short enough to be kept on its line, names a bold subtotal, and
    # draws no rule over a closing balance that is alone.
    proc brief(lines: openArray[(string, string, string)];
        bold = ""): string =
      let r = EmailRenderer()
      let (_, s) = r.newDoc()
      let st = r.el(s, "mailStatement", [("caption", "Statement"),
        ("closing", "$0.00")])
      for (label, detail, amount) in lines:
        discard r.el(st, "mailStatementLine", [("label", label),
          ("detail", detail), ("emphasis", $(label == bold))],
          text = amount)
      let said = patternOf("mailStatement").expectedElements(st,
        familyView("apple", "desktop"))
      require said.len == 1
      said[0]
    let short = brief([("Pro plan", "", "$49.00")])
    check "2 rows (\"Pro plan\", \"Closing balance\")" in short
    check "never stacked, an amount never wrapped;" in short
    check "; the last row, \"Closing balance\" \"$0.00\", bold under a " &
      "thin rule." in short
    let long = brief([("Pro plan", "", "$49.00, charged as €45.10")])
    check "never wrapped" notin long
    let subtotal = brief([("Pro plan", "", "$49.00"), ("Subtotal", "",
      "$49.00")], bold = "Subtotal")
    check "; the emphasised row \"Subtotal\" bold; the last row" in subtotal
    let lone = brief([])
    check "1 row (\"Closing balance\")" in lone
    check "; the row bold, no rule above it." in lone
    check "thin rule" notin lone

# --- What the patterns brought ------------------------------------------------------

suite "text on its own background":
  test "test_text_sits_on_its_own_background":
    # rule: R-A11Y-07
    proc pairDiags(fg, bg: string; text = "Label"): seq[string] =
      let r = EmailRenderer()
      let (doc, s) = r.newDoc()
      discard r.el(s, "p", styles = [("color", fg), ("background-color", bg)],
        text = text)
      codesOf(renderTree(doc).diagnostics)
    # White on its own blue reads; white on its own white does not.
    check codeA11yContrast notin pairDiags("#ffffff", "#1f6feb")
    check codeA11yContrast in pairDiags("#ffffff", "#ffffff")
    # A painted cell with no text to read is not text.
    check codeA11yContrast notin pairDiags("#111827", "#1f2937", "\u00a0")
