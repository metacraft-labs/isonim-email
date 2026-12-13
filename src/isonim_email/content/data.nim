## isonim_email/content/data.nim — the data patterns
## (layout-patterns.md §4.4): `mailKeyValue`, `mailLineItems`,
## `mailStatTiles`, `mailStepper`, `mailTimeline`, `mailEvent`,
## `mailUsageMeter` and `mailStatement`.
##
## - `mailKeyValue(caption, total_row)` holding `mailKeyValueRow(label,
##   emphasis)`s, each holding its value: a `mailTable` (a real table:
##   the keys are `th scope="row"`), values end-aligned and `nowrap`
##   when short, the total row bold under a rule. Its text part is
##   `label: value` lines, written by the pattern.
## - `mailLineItems(caption, mobile, item_label, qty_label,
##   amount_label, thumb_width)` holding `mailLineItem(description,
##   detail, qty, amount, thumb, thumb_alt)`s: a 3-column `mailTable`
##   (description | qty | amount) readable at 320px, the detail a second
##   line and a thumbnail a nested `mailSidebar` in the description
##   cell; `mobile = cards` makes each item a bordered `mailBox` holding
##   a `mailKeyValue`, every client's rendering.
## - `mailStatTiles` holding 2–4 `mailStat(value, label, tone)`s: a
##   `cells` row of painted tiles (2–3) or a 4-up grid that keeps two
##   per row on a phone; its text part is `label: value` lines.
## - `mailStepper(current, status, text)` holding 3–5 `mailStep`s: its
##   special lowering, a two-row table the expansion writes (markers
##   between connector halves, then the labels, each step's column at
##   least its longest word at 320px), or, when the words cannot fit a
##   phone's band together, its vertical form (a row per step, the
##   marker beside its label); a visually hidden status line, and its
##   text-part line `Step n of m: …`. More than five
##   steps is `E-PATTERN-STEPPER-LONG`, a status it cannot write
##   `E-PATTERN-MISSING-TEXT` (P1, `passes/validate.nim`). The steps stay
##   in the tree as expanded patterns around their labels, so P1 counts
##   them.
## - `mailTimeline` holding `mailTimelineEvent(time)`s: its special
##   lowering, one table of two rows per event (a 16px dot beside the
##   time, then a 2px line cell beside the text, continuous because a
##   row's cells share its height); its text part is `time — event`
##   lines.
## - `mailEvent(month, day, date_text, location, google, outlook, ics, …)`
##   holding its details: a `mailSidebar` of a date tile (hidden from
##   screen readers and the text part) beside the details, the full date
##   line, the location and the calendar links; without `date_text`,
##   `E-PATTERN-MISSING-TEXT` (P1).
## - `mailUsageMeter(label, used, limit, value, status, projected,
##   projection, tone, warn_at, rows_caption)` holding
##   `mailUsageRow(label, emphasis)`s, each holding its value: the label
##   and the value on one line above a bar, its special lowering (a
##   fixed one-row table of painted cells, the used part in the tone, the
##   projection an outline drawn with cell borders, the rest the track,
##   so Word draws it too, square-ended), the status and projection
##   lines under it, and the attribution rows as a key-value table. Its
##   text part is those lines, the rows as `label: value`.
## - `mailStatement(caption, period, opening, opening_label, closing,
##   closing_label, note)` holding `mailStatementLine(label, detail,
##   emphasis)`s, each holding its amount: the period line, then the
##   amounts as key-value rows (the opening balance first, the closing
##   balance the total row), then the note. Its text part is those
##   lines, each amount as `label: amount`.
##
## Item elements other than `mailStep` are read and placed by their
## pattern (`defineMailItem`): they never reach the output themselves.
## Importing this module registers the patterns.
##
## Pure tree building: identical on the C and JS targets.

{.used.}

import std/[math, strutils, tables, unicode]
import ../renderer
import ../target
import ../patterns
import ../style/tokens
import ../style/metrics
from ../vocabulary import restrictPatternParents
import ./kit

## The client families an edit to this module can change: read by
## the capture CLI to pick the families of an `--affected` run.
const affects*: set[ClientFamily] = allFamilies

type
  KeyValueProps* = object
    ## `mailKeyValue` (layout-patterns.md §4.4).
    caption*: string
    total_row*: bool

  KeyValueRowProps* = object
    ## `mailKeyValueRow`, an item of `mailKeyValue`.
    label*: string
    emphasis*: bool

  LineItemsProps* = object
    ## `mailLineItems`.
    caption*: string
    mobile*: string = "auto"
    item_label*: string = "Item"
    qty_label*: string = "Qty"
    amount_label*: string = "Amount"
    thumb_width*: int = 48

  LineItemProps* = object
    ## `mailLineItem`, an item of `mailLineItems`.
    description*: string
    detail*: string
    qty*: string
    amount*: string
    thumb*: string
    thumb_alt*: string

  StatTilesProps* = object ## `mailStatTiles` (no props: its stats are its content).

  StatProps* = object
    ## `mailStat`, an item of `mailStatTiles`.
    value*: string
    label*: string
    tone*: string = "neutral"

  StepperProps* = object
    ## `mailStepper`.
    current*: int
    status*: string
    text*: string

  StepProps* = object ## `mailStep`: its label is its content.

  TimelineProps* = object ## `mailTimeline` (no props: its events are its content).

  TimelineEventProps* = object
    ## `mailTimelineEvent`, an item of `mailTimeline`.
    time*: string

  EventProps* = object
    ## `mailEvent`.
    month*: string
    day*: string
    date_text*: string
    location*: string
    google*: string
    outlook*: string
    ics*: string
    google_label*: string = "Google Calendar"
    outlook_label*: string = "Outlook"
    ics_label*: string = "Apple Calendar (.ics)"

  UsageMeterProps* = object
    ## `mailUsageMeter` (layout-patterns.md §4.4). The numbers draw the
    ## bar; the strings say what it shows, as the author formats them.
    label*: string
      ## What is metered (required).
    used*: float
      ## The amount used, in the meter's unit (≥ 0).
    limit*: float
      ## The allowance, in the same unit (> 0, required).
    value*: string
      ## The usage in words, `1,640 of 2,000 min` (required).
    status*: string
      ## The line under the bar; by default `{n}% used`.
    projected*: float
      ## The amount expected at the period's end (≥ used); 0 for none.
    projection*: string
      ## The projection's line; by default
      ## `Projected: {n}% by the end of the period`.
    tone*: string = "auto"
      ## auto, primary, neutral, info, success, warning or danger.
    warn_at*: float = 80.0
      ## The percentage of the limit from which `auto` is warning, as the
      ## status line writes it (`shownPercent`).
    rows_caption*: string
      ## The attribution rows' caption; by default `{label} by source`.

  UsageRowProps* = object
    ## `mailUsageRow`, an attribution row of `mailUsageMeter`: what one
    ## source used, its value its content.
    label*: string
    emphasis*: bool

  StatementProps* = object
    ## `mailStatement` (layout-patterns.md §4.4): the amounts as
    ## key-value rows, as the author formats them.
    caption*: string      ## the rows' caption (required)
    period*: string       ## the period line, `1–30 November 2026`
    opening*: string      ## the opening balance; "" for none
    opening_label*: string = "Opening balance"
    closing*: string      ## the closing balance (required): the total row
    closing_label*: string = "Closing balance"
    note*: string         ## a line under the rows

  StatementLineProps* = object
    ## `mailStatementLine`, an item of `mailStatement`: a charge, a
    ## payment or a credit, its amount its content.
    label*: string
    detail*: string       ## a second line under the label (a date, a reference)
    emphasis*: bool

  MeterPart* = enum
    ## A segment of a usage meter's bar.
    mpUsed   ## the amount used, in the tone
    mpAhead  ## the projection beyond it: an outline in the tone
    mpRest   ## the rest of the allowance: the track

const
  shortValueChars* = 20
    ## A key-value value this short (an amount) does not wrap.
  statsMin* = 2
  statsMax* = 4
    ## The stats a `mailStatTiles` holds.
  statMinWidth* = "72px"
    ## A stat tile's 320px minimum (a short item, R-TBL-11).
  stepperMin* = 3
  stepperMax* = 5
    ## The steps a `mailStepper` holds (more is E-PATTERN-STEPPER-LONG).
  stepMarkerPx* = 28
    ## A step marker's diameter.
  stepConnectorPx* = 2
    ## A connector's thickness.
  timelineDotPx* = 16
  timelineLinePx* = 2
  timelineGapPx* = 12
    ## The timeline's track: a 16px dot of three cells (7, 2, 7) and the
    ## gap before the text.
  eventTilePx* = 64
    ## The event's date tile.
  doneGlyph* = "✓"
    ## A done step's marker.
  stepperNarrowPx* = 288.0
    ## A band's content width at 320px (the phone less its 16px
    ## gutters): the width a stepper's labels must fit.
  stepLabelPx = 14.0
    ## A step label's size (`type.small`).
  stepLabelSlackPx = 4.0
    ## Room a step keeps beside its longest word.
  stepTrackSidePx = 13
  stepConnectorRowPx = 16
    ## The vertical form: the track's halves beside the 2px connector,
    ## and the connector's row height between two steps.
  meterBarPx* = 8
    ## A usage meter's bar height.
  meterOutlinePx* = 2
    ## The projection's outline.
  meterLeastBp* = 100
    ## The narrowest segment a bar draws, in hundredths of a percent of
    ## its width (1%): a segment that exists is never narrower, so every
    ## client draws it.
  meterTrack* = "color.border.subtle"
    ## The bar's track: the allowance not used.
  meterTones* = ["auto", "primary", "neutral", "info", "success", "warning",
    "danger"]
    ## A usage meter's tones.

defineMailItem(mailKeyValueRow, "mailKeyValue", KeyValueRowProps)
defineMailItem(mailLineItem, "mailLineItems", LineItemProps)
defineMailItem(mailStat, "mailStatTiles", StatProps)
defineMailItem(mailTimelineEvent, "mailTimeline", TimelineEventProps)
defineMailItem(mailUsageRow, "mailUsageMeter", UsageRowProps)
defineMailItem(mailStatementLine, "mailStatement", StatementLineProps)

proc textOf(n: EmailNode): string =
  if n.kind == enText:
    return n.text
  for c in n.children:
    result.add(textOf(c))

proc quoted(s: string; limit = 32): string =
  var t = strutils.splitWhitespace(s).join(" ")
  if t.runeLen > limit:
    t = t.runeSubStr(0, limit) & "…"
  "\"" & t & "\""

proc noLines[P](n: EmailNode; p: P; view: BriefView): seq[string] = @[]

proc layoutTable(ctx: ExpandCtx; n: EmailNode;
    styles: openArray[(string, string)] = []): EmailNode =
  ## A presentation table (R-LAY-15), right to left where `n` is.
  result = el(ctx, n, "table", attrs = [("role", "presentation"),
    ("width", "100%"), ("border", "0"), ("cellpadding", "0"),
    ("cellspacing", "0"), ("dir", if isRtl(n): "rtl" else: "")],
    styles = @[("width", "100%")] & @styles)

proc spacerCell(ctx: ExpandCtx; n: EmailNode;
    attrs: openArray[(string, string)] = [];
    styles: openArray[(string, string)] = []): EmailNode =
  ## A cell that holds nothing visible: a no-break space at a
  ## (non-zero) zero font size, never empty (R-TBL-05, R-LAY-04).
  result = el(ctx, n, "td", attrs = @[("aria-hidden", "true")] & @attrs,
    styles = @[("padding", "0"), ("font-size", "0.01px"),
      ("line-height", "0"), ("mso-line-height-rule", "exactly")] & @styles,
    text = "\u00a0")

proc border(ctx: ExpandCtx; node: EmailNode; side = "";
    width = "1px"; token = "color.border.subtle") =
  ## A solid border in a theme colour, dark-paired under `designed`: a
  ## box's (the `border` shorthand the layout pass reads), or one side's
  ## of a cell.
  if side.len == 0:
    ctx.r.setStyle(node, "border", width & " solid " &
      ctx.theme.lightFor(token))
    if ctx.darkDesigned():
      ctx.r.setStyle(node, "@dark:border-color", "tok:" & token)
    return
  let pre = "border-" & side & "-"
  ctx.r.setStyle(node, pre & "width", width)
  ctx.r.setStyle(node, pre & "style", "solid")
  paint(ctx, node, pre & "color", token)

# --- mailKeyValue ---------------------------------------------------------------

proc keyValueTable(ctx: ExpandCtx; n: EmailNode; caption: string;
    rows: seq[tuple[label: string; value: seq[EmailNode];
      emphasis: bool]]; totalRow: bool;
    details: openArray[string] = []): EmailNode =
  ## The key-value data table: one row per entry, the label a row
  ## header, the value end-aligned. `details[i]`, when given, is row
  ## `i`'s second line under its label (`type.small`, regular).
  result = el(ctx, n, "mailTable", attrs = [("caption", caption.strip()),
    ("mobile", "keep")], styles = [("border", "none")])
  let table = el(ctx, n, "table")
  let body = el(ctx, n, "tbody")
  let start = startSide(n)
  let stop = endSide(n)
  for i, row in rows:
    let total = totalRow and i == rows.high
    let bold = row.emphasis or total
    let tr = el(ctx, n, "tr")
    let pad = if total: "12px" else: "6px"
    let th = el(ctx, n, "th", attrs = [("scope", "row"), ("align", start)],
      styles = [("padding", if start == "left": pad & " 16px 6px 0"
        else: pad & " 0 6px 16px"), ("text-align", start),
        ("font-weight", if bold: "700" else: "400")], text = row.label)
    if row.label.runeLen <= shortValueChars:
      # A short label keeps its line: a wide value (a nested table)
      # would otherwise squeeze it into a column of letters.
      ctx.r.setStyle(th, "white-space", "nowrap")
    if i < details.len and details[i].strip().len > 0:
      # The second line: after a break (Word keeps a `br` where it may
      # drop a span's `display`), free to wrap under a label that keeps
      # its line, smaller and regular in the label's colour.
      let d = el(ctx, n, "span", styles = [("font-weight", "400"),
        ("white-space", "normal")], text = details[i].strip())
      useType(ctx, d, "type.small")
      add(ctx, th, el(ctx, n, "br"), d)
    let td = el(ctx, n, "td", attrs = [("align", stop)],
      styles = [("padding", pad & " 0 6px"), ("text-align", stop),
        ("font-weight", if bold: "700" else: "400")])
    var valueText = ""
    for v in row.value:
      valueText.add(plainText(v))
    if valueText.strip().runeLen <= shortValueChars:
      # An amount never breaks ("$1,20 / 0.00").
      ctx.r.setStyle(td, "white-space", "nowrap")
    moveInto(ctx, td, row.value)
    if total:
      border(ctx, th, "top")
      border(ctx, td, "top")
    add(ctx, tr, th, td)
    add(ctx, body, tr)
  add(ctx, table, body)
  add(ctx, result, table)

proc keyValueLines(rows: seq[tuple[label: string; value: seq[EmailNode];
    emphasis: bool]]): seq[string] =
  for row in rows:
    var v = ""
    for x in row.value:
      let t = plainText(x)
      if t.len > 0:
        if v.len > 0:
          v.add(' ')
        v.add(t)
    result.add(row.label & ": " & v)

proc keyValueExpand(n: EmailNode; p: KeyValueProps;
    ctx: ExpandCtx): EmailNode =
  let items = slotOf(n, ["mailKeyValueRow"], "mailKeyValueRow items")
  if items.len == 0:
    raise newException(PatternError, "mailKeyValue needs at least one " &
      "mailKeyValueRow")
  var rows: seq[tuple[label: string; value: seq[EmailNode];
    emphasis: bool]] = @[]
  for it in items:
    let rp = readProps[KeyValueRowProps](it)
    let label = required(it, rp.label, "a label", "a row is a label and " &
      "its value")
    rows.add((label, slot(it), rp.emphasis))
  let lines = keyValueLines(rows)
  let table = keyValueTable(ctx, n, p.caption, rows, p.total_row)
  for it in items:
    ctx.r.removeChild(n, it)
  htmlAndText(ctx, n, table, [linesPara(ctx, n, lines)])

proc keyValueExpected(n: EmailNode; p: KeyValueProps;
    view: BriefView): seq[string] =
  var labels: seq[string] = @[]
  for c in slot(n):
    if c.kind == enElement:
      labels.add("\"" & c.attrs.getOrDefault("label", "") & "\"")
  var emphasised: seq[string] = @[]
  for c in slot(n):
    if c.kind == enElement and
        c.attrs.getOrDefault("emphasis", "").toLowerAscii() == "true":
      emphasised.add("\"" & c.attrs.getOrDefault("label", "") & "\"")
  @["Key-value list: " & $labels.len & " rows (" & labels.join(", ") &
    "), each label at the " & startSide(n) & " and its value on the same " &
    "line at the " & endSide(n) & " edge, never stacked" &
    (if emphasised.len > 0: "; the emphasised row" &
      (if emphasised.len > 1: "s " else: " ") & emphasised.join(", ") &
      " bold" else: "") &
    (if p.total_row: "; the last row bold, under a thin rule" else: "") &
    "."]

# --- mailLineItems ---------------------------------------------------------------

proc descriptionCell(ctx: ExpandCtx; n: EmailNode; ip: LineItemProps;
    thumbWidth: int; minWidth = 0): seq[EmailNode] =
  ## The description, its detail under it (and in brackets in the text
  ## part), beside the thumbnail when there is one.
  var parts: seq[EmailNode] = @[]
  parts.add(el(ctx, n, "p", styles = [("margin", "0")],
    text = ip.description.strip()))
  if ip.detail.strip().len > 0:
    let d = el(ctx, n, "p", styles = [("margin", "0")],
      text = ip.detail.strip())
    useType(ctx, d, "type.small")
    paint(ctx, d, "color", "color.text.secondary")
    parts.add(htmlAndText(ctx, n, d,
      [el(ctx, n, "span", text = "(" & ip.detail.strip() & ")")]))
  if ip.thumb.strip().len == 0:
    return parts
  let sb = el(ctx, n, "mailSidebar", attrs = [("side", "left"),
    ("fixed", $thumbWidth & "px"), ("valign", "top"),
    ("switch_below", "0")], styles = [("gap", "tok:space.3")])
  let alt = ip.thumb_alt.strip()
  let img = el(ctx, n, "mailImage", attrs = [("src", ip.thumb.strip()),
    ("decorative", if alt.len == 0: "true" else: "")],
    styles = [("width", $thumbWidth & "px")])
  ctx.r.setAttribute(img, "alt", alt)
  let text = el(ctx, n, "div")
  moveInto(ctx, text, parts)
  add(ctx, sb, img, text)
  if minWidth > 0:
    # The sidebar's fixed layout claims no width for its words: a box of
    # the measured minimum makes the description column claim them.
    let box = el(ctx, n, "div", styles = [("min-width", $minWidth & "px")])
    add(ctx, box, sb)
    return @[box]
  @[sb]

proc thumbMinWidth*(props: seq[LineItemProps]; thumbWidth: int;
    labels: openArray[string]; withQty: bool; stack: string): int =
  ## The px minimum of a thumbnail description, so that its longest word
  ## never breaks at 320px: the thumbnail, its gap and the word (16px,
  ## its detail's at 14px), when that fits a band's content width at
  ## 320px (288px) beside the quantity and amount columns (their widest
  ## text, bold for the header, and their padding) and the description
  ## cell's own padding; 0 when it does not (the word breaks: a declared
  ## degradation) or no item has a thumbnail.
  var thumbs = false
  var word = 0.0
  for ip in props:
    if ip.thumb.strip().len == 0:
      continue
    thumbs = true
    for w in strutils.splitWhitespace(ip.description):
      word = max(word, measureText(w, stack, 16.0).width)
    for w in strutils.splitWhitespace(ip.detail):
      word = max(word, measureText(w, stack, 14.0).width)
  if not thumbs:
    return 0
  var cols = 12.0 # the description cell's padding beside the next column
  var columns: seq[tuple[head: string; values: seq[string]; pad: float]] = @[]
  if withQty:
    var q: seq[string] = @[]
    for ip in props: q.add(ip.qty.strip())
    columns.add((labels[1], q, 24.0))
  var a: seq[string] = @[]
  for ip in props: a.add(ip.amount.strip())
  columns.add((labels[2], a, 12.0))
  for c in columns:
    var w = measureText(c.head, stack, 16.0, bold = true).width
    for v in c.values:
      w = max(w, measureText(v, stack, 16.0).width)
    cols += w + c.pad
  let need = float(thumbWidth) + 12.0 + word
  if need + cols > stepperNarrowPx:
    return 0
  int(ceil(need))

proc lineItemsExpand(n: EmailNode; p: LineItemsProps;
    ctx: ExpandCtx): EmailNode =
  let items = slotOf(n, ["mailLineItem"], "mailLineItem items")
  if items.len == 0:
    raise newException(PatternError, "mailLineItems needs at least one " &
      "mailLineItem")
  let mode = oneOf(n, p.mobile, "mobile", ["auto", "cards"])
  if p.thumb_width <= 0:
    raise newException(PatternError, "mailLineItems thumb_width = " &
      $p.thumb_width & " is not a positive px width")
  var props: seq[LineItemProps] = @[]
  for it in items:
    let ip = readProps[LineItemProps](it)
    discard required(it, ip.description, "a description",
      "a line item says what was bought")
    discard required(it, ip.amount, "an amount", "a line item says what " &
      "it costs")
    props.add(ip)
  for it in items:
    ctx.r.removeChild(n, it)
  let start = startSide(n)
  let stop = endSide(n)
  if mode == "cards":
    # Every client's rendering: one bordered card per item, each a
    # key-value list (no media query decides it).
    result = el(ctx, n, "mailStack", styles = [("gap", "tok:space.3")])
    for ip in props:
      let box = el(ctx, n, "mailBox", styles = [("padding", "8px 16px"),
        ("border-radius", "8px")])
      paint(ctx, box, "background-color", "color.surface.card")
      border(ctx, box)
      let kv = el(ctx, n, "mailKeyValue", attrs = [("caption",
        ip.description.strip())])
      let first = el(ctx, n, "mailKeyValueRow", attrs = [("label",
        p.item_label)])
      var bare = ip
      bare.thumb = ""
      for part in descriptionCell(ctx, n, bare, p.thumb_width):
        add(ctx, first, part)
      add(ctx, kv, first)
      if ip.qty.strip().len > 0:
        add(ctx, kv, el(ctx, n, "mailKeyValueRow", attrs = [("label",
          p.qty_label)], text = ip.qty.strip()))
      add(ctx, kv, el(ctx, n, "mailKeyValueRow", attrs = [("label",
        p.amount_label), ("emphasis", "true")], text = ip.amount.strip()))
      if ip.thumb.strip().len > 0:
        # The thumbnail beside the card's list, never in a value.
        let sb = el(ctx, n, "mailSidebar", attrs = [("side", "left"),
          ("fixed", $p.thumb_width & "px"), ("valign", "top"),
          ("switch_below", "0")], styles = [("gap", "tok:space.3")])
        let alt = ip.thumb_alt.strip()
        let img = el(ctx, n, "mailImage", attrs = [("src", ip.thumb.strip()),
          ("decorative", if alt.len == 0: "true" else: "")],
          styles = [("width", $p.thumb_width & "px")])
        ctx.r.setAttribute(img, "alt", alt)
        add(ctx, sb, img, kv)
        add(ctx, box, sb)
      else:
        add(ctx, box, kv)
      add(ctx, result, box)
    return
  result = el(ctx, n, "mailTable", attrs = [("caption", p.caption.strip()),
    ("mobile", "keep")])
  # No quantities, no quantity column.
  var withQty = false
  for ip in props:
    if ip.qty.strip().len > 0:
      withQty = true
  # The outer cells are flush with the text around the table (no
  # padding on the table's outer edges).
  let first = if start == "left": "8px 12px 8px 0" else: "8px 0 8px 12px"
  let last = if start == "left": "8px 0 8px 12px" else: "8px 12px 8px 0"
  let table = el(ctx, n, "table")
  let head = el(ctx, n, "thead")
  let hr = el(ctx, n, "tr")
  add(ctx, hr, el(ctx, n, "th", attrs = [("scope", "col"), ("align", start)],
    styles = [("text-align", start), ("padding", first)],
    text = p.item_label))
  var labels = @[p.amount_label]
  if withQty:
    labels.insert(p.qty_label, 0)
  for i, label in labels:
    add(ctx, hr, el(ctx, n, "th", attrs = [("scope", "col"),
      ("align", stop)], styles = [("text-align", stop),
        ("white-space", "nowrap"),
        ("padding", if i == labels.high: last else: "8px 12px")],
      text = label))
  add(ctx, head, hr)
  let body = el(ctx, n, "tbody")
  let minWidth = thumbMinWidth(props, p.thumb_width, [p.item_label,
    p.qty_label, p.amount_label], withQty, ctx.theme.lightFor("font.body"))
  for ip in props:
    let tr = el(ctx, n, "tr")
    let d = el(ctx, n, "td", styles = [("padding", first)])
    for part in descriptionCell(ctx, n, ip, p.thumb_width, minWidth):
      add(ctx, d, part)
    add(ctx, tr, d)
    var values = @[ip.amount.strip()]
    if withQty:
      values.insert(ip.qty.strip(), 0)
    for i, v in values:
      add(ctx, tr, el(ctx, n, "td", attrs = [("align", stop)],
        styles = [("text-align", stop), ("white-space", "nowrap"),
          ("padding", if i == values.high: last else: "8px 12px")],
        text = v))
    add(ctx, body, tr)
  add(ctx, table, head, body)
  add(ctx, result, table)

proc lineItemsExpected(n: EmailNode; p: LineItemsProps;
    view: BriefView): seq[string] =
  var names: seq[string] = @[]
  for c in slot(n):
    if c.kind == enElement:
      names.add(quoted(c.attrs.getOrDefault("description", "")))
  if p.mobile == "cards":
    return @["Line items as cards: " & $names.len & " bordered cards, one " &
      "under another (" & names.join(", ") & "), each listing Item, Qty " &
      "and Amount as label and value on one line, the amount bold."]
  var withQty, withDetail = false
  for c in slot(n):
    if c.kind == enElement:
      if c.attrs.getOrDefault("qty", "").strip().len > 0:
        withQty = true
      if c.attrs.getOrDefault("detail", "").strip().len > 0:
        withDetail = true
  let cols = if withQty: "3 columns (" & p.item_label & " | " & p.qty_label &
      " | " & p.amount_label & ")"
    else: "2 columns (" & p.item_label & " | " & p.amount_label & ")"
  @["Line items: a table of " & cols & " with a bold header row and " &
    $names.len & " rows (" & names.join(", ") & ")" &
    (if withDetail: ", a detail in smaller grey text under a description"
     else: "") & "; " & (if withQty: "quantities and amounts" else:
       "amounts") & " aligned to the " & endSide(n) & " edge, never " &
    "wrapped; the table's outer text flush with the text around it; " &
    "nothing cut off or past the message's edge at any width."]

# --- mailStatTiles ---------------------------------------------------------------

proc statColours*(tone: string): tuple[fg, bg: string] =
  ## The theme keys of a stat tile's number and background.
  case tone
  of "neutral": ("color.text.primary", "color.surface.subtle")
  of "primary": ("color.accent.primary", "color.surface.subtle")
  else: ("color.status." & tone, "color.status." & tone & ".bg")

proc statTilesExpand(n: EmailNode; p: StatTilesProps;
    ctx: ExpandCtx): EmailNode =
  let items = slotOf(n, ["mailStat"], "mailStat items")
  if items.len < statsMin or items.len > statsMax:
    raise newException(PatternError, "mailStatTiles holds " & $statsMin &
      " to " & $statsMax & " mailStat items (found " & $items.len & ")")
  var stats: seq[StatProps] = @[]
  for it in items:
    let sp = readProps[StatProps](it)
    discard required(it, sp.value, "a value", "a stat is a number")
    discard required(it, sp.label, "a label", "a number says what it counts")
    discard oneOf(it, sp.tone, "tone", ["neutral", "primary", "info",
      "success", "warning", "danger"])
    stats.add(sp)
  for it in items:
    ctx.r.removeChild(n, it)
  proc fill(holder: EmailNode; sp: StatProps) =
    let (fg, _) = statColours(sp.tone.strip().toLowerAscii())
    # The number and its unit are one text node (screen readers read
    # them together).
    # Three tiles share a phone's width: a smaller number.
    let three = stats.len == 3
    let v = el(ctx, n, "p", styles = [("margin", "0"),
      ("font-size", if three: "24px" else: "28px"),
      ("line-height", if three: "30px" else: "34px"), ("font-weight", "700"),
      ("text-align", "center")], text = sp.value.strip())
    paint(ctx, v, "color", fg)
    let l = el(ctx, n, "p", styles = [("margin", "0"),
      ("text-align", "center")], text = sp.label.strip())
    useType(ctx, l, "type.small")
    paint(ctx, l, "color", "color.text.secondary")
    add(ctx, holder, v, l)
  var html: EmailNode
  if stats.len <= 3:
    # The tile is its column's cell: the cells share a height.
    html = el(ctx, n, "mailColumns", attrs = [("strategy", "cells"),
      ("gutter", "12px"), ("valign", "middle")])
    for sp in stats:
      let (_, bg) = statColours(sp.tone.strip().toLowerAscii())
      let col = el(ctx, n, "mailColumn", attrs = [("vertical_align",
        "middle")], styles = [("padding", "16px 4px"),
          ("border-radius", "8px"), ("min_width", statMinWidth)])
      paint(ctx, col, "background-color", bg)
      fill(col, sp)
      add(ctx, html, col)
  else:
    html = el(ctx, n, "mailGrid", attrs = [("columns", "4"),
      ("mobile_columns", "2"), ("gutter", "12px"),
      ("min_item", statMinWidth)])
    for sp in stats:
      let (_, bg) = statColours(sp.tone.strip().toLowerAscii())
      let box = el(ctx, n, "mailBox", styles = [("padding", "16px 4px"),
        ("border-radius", "8px")])
      paint(ctx, box, "background-color", bg)
      fill(box, sp)
      add(ctx, html, box)
  var lines: seq[string] = @[]
  for sp in stats:
    lines.add(sp.label.strip() & ": " & sp.value.strip())
  htmlAndText(ctx, n, html, [linesPara(ctx, n, lines)])

proc statTilesExpected(n: EmailNode; p: StatTilesProps;
    view: BriefView): seq[string] =
  var parts: seq[string] = @[]
  for c in slot(n):
    if c.kind == enElement:
      parts.add("\"" & c.attrs.getOrDefault("value", "") & "\" over \"" &
        c.attrs.getOrDefault("label", "") & "\"")
  let count = parts.len
  let perRow = if count == 4 and not view.word and
      ((view.headCss and view.mediaQueries and view.narrow) or
       (not (view.headCss and view.mediaQueries))): 2 else: count
  @["Stat tiles: " & $count & " tinted tiles with rounded corners (" &
    parts.join(", ") & "), " & $perRow & " per row at this width" &
    (if count <= 3: ", side by side at every width and of equal height"
     else: "") & "; each a large bold number centred above its small " &
    "grey label."]

proc statTilesDegradations(n: EmailNode; p: StatTilesProps;
    view: BriefView): seq[string] =
  var count = 0
  for c in slot(n):
    if c.kind == enElement:
      inc count
  if view.word:
    result.add("Word draws the tiles' corners square (R-TBL-16)")
  if count == 4 and not view.word:
    result.add("the four tiles' heights follow their own labels: a label " &
      "that wraps makes its tile taller than its neighbours (R-TBL-10)")

# --- mailStepper -----------------------------------------------------------------

proc stepExpand(n: EmailNode; p: StepProps; ctx: ExpandCtx): EmailNode =
  ## A step becomes its label, where its stepper placed it.
  result = el(ctx, n, "span")
  let kids = n.children # Copy: appendChild detaches as it moves.
  moveInto(ctx, result, kids)

proc stepLabels*(n: EmailNode): seq[string] =
  ## The labels of a stepper's steps, in order, wherever they sit (its
  ## content, or its expansion's label row).
  proc walk(x: EmailNode; acc: var seq[string]) =
    if x.kind != enElement:
      return
    if x.tag == "mailStep":
      acc.add(plainText(x))
      return
    for c in x.children:
      walk(c, acc)
  for c in n.children:
    walk(c, result)

proc stepperLines*(labels: seq[string]; current: int):
    tuple[status, text: string] =
  ## The status line and the text-part line, "" when `current` names no
  ## step or its step has no label.
  let m = labels.len
  if current < 1 or current > m or labels[current - 1].len == 0:
    return ("", "")
  let label = labels[current - 1]
  result.status = "Current step: " & label & " (" & $current & " of " &
    $m & ")"
  result.text = "Step " & $current & " of " & $m & ": " & label & "."
  if current < m and labels[current].len > 0:
    result.text.add(" Next: " & labels[current] & ".")

proc connector(ctx: ExpandCtx; n: EmailNode; done: bool): EmailNode =
  ## Half a connector: a 2px line, a sized `bgcolor` cell in a table of
  ## its own (a cell in the marker's row would be the marker's height).
  result = el(ctx, n, "td", attrs = [("valign", "middle")],
    styles = [("padding", "0"), ("vertical-align", "middle")])
  let t = layoutTable(ctx, n)
  let tr = el(ctx, n, "tr")
  let line = spacerCell(ctx, n, [("height", $stepConnectorPx)],
    [("height", $stepConnectorPx & "px")])
  paint(ctx, line, "background-color",
    if done: "color.accent.primary" else: "color.border.subtle")
  add(ctx, tr, line)
  add(ctx, t, tr)
  add(ctx, result, t)

proc longestWordPx*(label, stack: string; bold = true): float =
  ## The widest word of `label` at a step label's size (bold, as the
  ## current step's), at the text metrics' worst case over `stack`.
  for w in strutils.splitWhitespace(label):
    result = max(result, measureText(w, stack, stepLabelPx,
      bold = bold).width)

proc stepWidths*(labels: seq[string]; stack: string;
    current = 0): seq[float] =
  ## The steps' column widths at a band's content width at 320px
  ## (`stepperNarrowPx`): equal, except that a step whose longest word
  ## does not fit its share is widened to it and the others share the
  ## rest. The current step's label (from 1) is measured bold, the others
  ## regular, as they are drawn. Empty when the words cannot all fit
  ## together: the stepper is then drawn vertically.
  let m = labels.len
  if m == 0:
    return @[]
  var need = newSeq[float](m)
  var total = 0.0
  for i, l in labels:
    need[i] = longestWordPx(l, stack, bold = i + 1 == current) +
      stepLabelSlackPx
    total += need[i]
  if total > stepperNarrowPx:
    return @[]
  var widened = newSeq[bool](m)
  while true:
    var rest = stepperNarrowPx
    var free = 0
    for i in 0 ..< m:
      if widened[i]: rest -= need[i] else: inc free
    let share = if free > 0: rest / float(free) else: 0.0
    var changed = false
    for i in 0 ..< m:
      if not widened[i] and need[i] > share:
        widened[i] = true
        changed = true
    if not changed:
      result = newSeq[float](m)
      for i in 0 ..< m:
        result[i] = if widened[i]: need[i] else: share
      return

proc percentText(x: float): string =
  formatFloat(x, ffDecimal, 2).strip(leading = false, chars = {'0'})
    .strip(leading = false, chars = {'.'}) & "%"

proc stepState(k, cur: int): string =
  if k < cur: "done" elif k == cur: "current" else: "next"

proc markerCell(ctx: ExpandCtx; n: EmailNode; k, cur: int): EmailNode =
  ## Step `k`'s marker: a 28px circle (a ring around a grey number once
  ## it is after the current step), its number or, done, a check.
  let state = stepState(k, cur)
  let size = if state == "next": stepMarkerPx - 2 * stepConnectorPx
    else: stepMarkerPx
  result = el(ctx, n, "td", attrs = [("width", $size),
    ("height", $size), ("align", "center"), ("valign", "middle")],
    styles = [("width", $size & "px"), ("height", $size & "px"),
      ("padding", "0"), ("border-radius", $(size div 2) & "px"),
      ("text-align", "center"), ("vertical-align", "middle"),
      ("font-size", "14px"), ("line-height", $size & "px"),
      ("font-weight", "700")],
    text = if state == "done": doneGlyph else: $k)
  if state == "next":
    paint(ctx, result, "background-color", "color.surface.card")
    paint(ctx, result, "color", "color.text.secondary")
    border(ctx, result, width = $stepConnectorPx & "px")
  else:
    paint(ctx, result, "background-color", "color.accent.primary")
    paint(ctx, result, "color", "color.accent.primaryText")

proc labelPara(ctx: ExpandCtx; n: EmailNode; step: EmailNode; k, cur: int;
    align: string): EmailNode =
  ## A step's label: `type.small`, bold when current, grey after it.
  result = el(ctx, n, "p", styles = [("margin", "0"),
    ("text-align", align),
    ("font-weight", if k == cur: "700" else: "400")])
  useType(ctx, result, "type.small")
  paint(ctx, result, "color", if k <= cur: "color.text.primary"
    else: "color.text.secondary")
  add(ctx, result, step)

proc horizontalStepper(ctx: ExpandCtx; n: EmailNode; steps: seq[EmailNode];
    cur: int; widths: seq[float]): EmailNode =
  ## Two rows: the markers between their connectors' halves, then the
  ## labels, one column per step (`widths` at 288px, as percentages).
  let m = steps.len
  var equal = true
  for w in widths:
    if abs(w - widths[0]) > 0.001:
      equal = false
  var shares: seq[string] = @[]
  for w in widths:
    shares.add(if equal: percentText(100.0 / float(m))
      else: percentText(w / stepperNarrowPx * 100.0))
  result = layoutTable(ctx, n, [("table-layout", "fixed")])
  # Row 1: the markers, each between its connectors' halves.
  let markers = el(ctx, n, "tr")
  for i in 0 ..< m:
    let k = i + 1
    let td = el(ctx, n, "td", attrs = [("width", shares[i]),
      ("align", "center"), ("valign", "middle"), ("aria-hidden", "true")],
      styles = [("width", shares[i]), ("padding", "0")])
    let inner = layoutTable(ctx, n, [("border-collapse",
      "separate !important")])
    let tr = el(ctx, n, "tr")
    if i > 0:
      add(ctx, tr, connector(ctx, n, k <= cur))
    else:
      add(ctx, tr, spacerCell(ctx, n))
    add(ctx, tr, markerCell(ctx, n, k, cur))
    if i < m - 1:
      add(ctx, tr, connector(ctx, n, k + 1 <= cur))
    else:
      add(ctx, tr, spacerCell(ctx, n))
    add(ctx, inner, tr)
    add(ctx, td, inner)
    add(ctx, markers, td)
  # Row 2: the labels, each centred under its marker.
  let names = el(ctx, n, "tr")
  for i, s in steps:
    let td = el(ctx, n, "td", attrs = [("width", shares[i]),
      ("align", "center"), ("valign", "top")], styles = [("width", shares[i]),
        ("padding", "8px 0 0"), ("text-align", "center"),
        ("vertical-align", "top")])
    add(ctx, td, labelPara(ctx, n, s, i + 1, cur, "center"))
    add(ctx, names, td)
  add(ctx, result, markers, names)

proc verticalStepper(ctx: ExpandCtx; n: EmailNode; steps: seq[EmailNode];
    cur: int): EmailNode =
  ## The vertical form: a row per step, its marker in a 28px track beside
  ## its label, and between two steps a 16px row whose track is the
  ## connector (13px, 2px, 13px).
  let rtl = isRtl(n)
  let m = steps.len
  result = layoutTable(ctx, n, [("table-layout", "fixed"),
    ("border-collapse", "separate !important")])
  for i, s in steps:
    let k = i + 1
    if i > 0:
      let link = el(ctx, n, "tr")
      let track = el(ctx, n, "td", attrs = [("width", $stepMarkerPx),
        ("aria-hidden", "true")], styles = [("width", $stepMarkerPx & "px"),
          ("padding", "0")])
      let t = layoutTable(ctx, n)
      let tr = el(ctx, n, "tr")
      add(ctx, tr, spacerCell(ctx, n, [("width", $stepTrackSidePx),
        ("height", $stepConnectorRowPx)], [("width", $stepTrackSidePx &
          "px"), ("height", $stepConnectorRowPx & "px")]))
      let line = spacerCell(ctx, n, [("width", $stepConnectorPx),
        ("height", $stepConnectorRowPx)], [("width", $stepConnectorPx &
          "px"), ("height", $stepConnectorRowPx & "px")])
      paint(ctx, line, "background-color",
        if k <= cur: "color.accent.primary" else: "color.border.subtle")
      add(ctx, tr, line)
      add(ctx, tr, spacerCell(ctx, n, [("width", $stepTrackSidePx),
        ("height", $stepConnectorRowPx)], [("width", $stepTrackSidePx &
          "px"), ("height", $stepConnectorRowPx & "px")]))
      add(ctx, t, tr)
      add(ctx, track, t)
      add(ctx, link, track, spacerCell(ctx, n, [("height",
        $stepConnectorRowPx)], [("height", $stepConnectorRowPx & "px")]))
      add(ctx, result, link)
    let row = el(ctx, n, "tr")
    # Top-aligned: a label that wraps grows its row downwards, so the
    # connector above meets the marker.
    let track = el(ctx, n, "td", attrs = [("width", $stepMarkerPx),
      ("align", "center"), ("valign", "top"), ("aria-hidden", "true")],
      styles = [("width", $stepMarkerPx & "px"), ("padding", "0"),
        ("vertical-align", "top")])
    let inner = layoutTable(ctx, n, [("border-collapse",
      "separate !important")])
    let tr = el(ctx, n, "tr")
    add(ctx, tr, markerCell(ctx, n, k, cur))
    add(ctx, inner, tr)
    add(ctx, track, inner)
    # The label's first line is centred on the marker (a 20px line
    # beside a 28px circle).
    let label = el(ctx, n, "td", attrs = [("valign", "top")],
      styles = [("padding", if rtl: "4px 12px 0 0" else: "4px 0 0 12px"),
        ("vertical-align", "top")])
    add(ctx, label, labelPara(ctx, n, s, k, cur, startSide(n)))
    add(ctx, row, track, label)
    add(ctx, result, row)
  discard m

proc stepperExpand(n: EmailNode; p: StepperProps;
    ctx: ExpandCtx): EmailNode =
  let steps = slotOf(n, ["mailStep"], "mailStep items")
  if steps.len < stepperMin:
    raise newException(PatternError, "mailStepper needs " & $stepperMin &
      " to " & $stepperMax & " steps (found " & $steps.len & ")")
  var labels: seq[string] = @[]
  for s in steps:
    labels.add(plainText(s))
  let cur = p.current
  let (status0, text0) = stepperLines(labels, cur)
  let status = if p.status.strip().len > 0: p.status.strip() else: status0
  let line = if p.text.strip().len > 0: p.text.strip() else: text0
  let widths = stepWidths(labels, ctx.theme.lightFor("font.body"), cur)
  let table =
    if widths.len > 0: horizontalStepper(ctx, n, steps, cur, widths)
    else: verticalStepper(ctx, n, steps, cur)
  let html = el(ctx, n, "div")
  if status.len > 0:
    add(ctx, html, visuallyHidden(ctx, n, status))
  add(ctx, html, table)
  htmlAndText(ctx, n, html, [el(ctx, n, "p", text = line)])

proc stepperVertical*(n: EmailNode; theme = defaultTheme()): bool =
  ## True when the stepper `n` is drawn in its vertical form: its labels'
  ## longest words cannot fit a phone's band together.
  var labels: seq[string] = @[]
  for c in slot(n):
    if c.kind == enElement:
      labels.add(plainText(c))
  var current = 0
  try:
    current = parseInt(n.attrs.getOrDefault("current", "0").strip())
  except ValueError:
    discard
  stepWidths(labels, theme.lightFor("font.body"), current).len == 0

proc stepperExpected(n: EmailNode; p: StepperProps;
    view: BriefView): seq[string] =
  var labels: seq[string] = @[]
  for c in slot(n):
    if c.kind == enElement:
      labels.add(quoted(textOf(c)))
  let states = "steps before step " & $p.current & " show a check " &
    "mark, step " & $p.current & " is filled and its label bold, later " &
    "steps are outlined circles with grey numbers; the line is coloured " &
    "up to the current step and grey after it. No label word is broken " &
    "inside a step, and nothing overflows at any width."
  if stepperVertical(n):
    return @["Stepper (vertical: its labels are too long for one row on " &
      "a phone): " & $labels.len & " numbered circles one under another " &
      "at the " & startSide(n) & ", joined by a thin vertical line from " &
      "circle to circle, each with its label (" & labels.join(", ") &
      ") beside it, vertically centred on the circle; " & states]
  @["Stepper: " & $labels.len & " numbered circles in one row, joined by " &
    "thin lines from circle to circle, with their labels (" &
    labels.join(", ") & ") centred under them, never stacked or wrapped " &
    "into two rows; " & states]

proc stepperDegradations(n: EmailNode; p: StepperProps;
    view: BriefView): seq[string] =
  if stepperVertical(n):
    result.add("in the vertical form a label that wraps onto a second " &
      "line makes its row taller than its circle, so the line below that " &
      "circle starts after the label's last line")
  if view.word:
    result.add("Word draws the step markers as squares, not circles " &
      "(border-radius, R-TBL-16)")

# --- mailTimeline ---------------------------------------------------------------

proc timelineExpand(n: EmailNode; p: TimelineProps;
    ctx: ExpandCtx): EmailNode =
  let events = slotOf(n, ["mailTimelineEvent"], "mailTimelineEvent items")
  if events.len == 0:
    raise newException(PatternError, "mailTimeline needs at least one " &
      "mailTimelineEvent")
  var times: seq[string] = @[]
  for ev in events:
    times.add(required(ev, readProps[TimelineEventProps](ev).time,
      "a time", "an event says when it happened"))
  let rtl = isRtl(n)
  let side = (timelineDotPx - timelineLinePx) div 2
  let r = $(timelineDotPx div 2) & "px"
  # Fixed layout, inline: where head CSS is stripped (and with it the
  # reset's), an auto-layout table would let an unbroken word in the
  # text cell widen the table past a phone and squeeze the track's
  # cells to nothing; fixed, the track keeps its widths and the word
  # breaks in its cell.
  let table = layoutTable(ctx, n, [("border-collapse",
    "separate !important"), ("table-layout", "fixed")])
  var lines: seq[string] = @[]
  for i, ev in events:
    let last = i == events.high
    let content = slot(ev)
    var said = ""
    for c in content:
      let t = plainText(c)
      if t.len > 0:
        if said.len > 0:
          said.add(' ')
        said.add(t)
    lines.add(times[i] & " — " & said)
    # The event's first row: the dot (three painted cells, the outer two
    # rounded) beside the time.
    let a = el(ctx, n, "tr")
    # The dot's outer cells are rounded on their outer side (the start
    # cell on the start side: mirrored right to left).
    for (w, round) in [(side, if rtl: "right" else: "left"),
        (timelineLinePx, ""), (side, if rtl: "left" else: "right")]:
      let dot = spacerCell(ctx, n, [("width", $w), ("height",
        $timelineDotPx)], [("width", $w & "px"),
          ("height", $timelineDotPx & "px")])
      if round.len > 0:
        ctx.r.setStyle(dot, "border-top-" & round & "-radius", r)
        ctx.r.setStyle(dot, "border-bottom-" & round & "-radius", r)
      paint(ctx, dot, "background-color", "color.accent.primary")
      add(ctx, a, dot)
    add(ctx, a, spacerCell(ctx, n, [("width", $timelineGapPx)],
      [("width", $timelineGapPx & "px")]))
    let time = el(ctx, n, "td", attrs = [("valign", "middle")],
      styles = [("padding", "0"), ("vertical-align", "middle"),
        ("font-size", "14px"), ("line-height", $timelineDotPx & "px"),
        ("font-weight", "700"), ("white-space", "nowrap")],
      text = times[i])
    paint(ctx, time, "color", "color.text.secondary")
    add(ctx, a, time)
    # Its second row: the line (none after the last event) beside the
    # text.
    let b = el(ctx, n, "tr")
    add(ctx, b, spacerCell(ctx, n, [("width", $side)],
      [("width", $side & "px")]))
    let lineCell = spacerCell(ctx, n, [("width", $timelineLinePx)],
      [("width", $timelineLinePx & "px")])
    if not last:
      paint(ctx, lineCell, "background-color", "color.border.subtle")
    add(ctx, b, lineCell)
    add(ctx, b, spacerCell(ctx, n, [("width", $side)],
      [("width", $side & "px")]))
    add(ctx, b, spacerCell(ctx, n, [("width", $timelineGapPx)],
      [("width", $timelineGapPx & "px")]))
    let text = el(ctx, n, "td", attrs = [("valign", "top")],
      styles = [("padding", if last: "4px 0 0" else: "4px 0 20px"),
        ("vertical-align", "top")])
    moveInto(ctx, text, content)
    add(ctx, b, text)
    add(ctx, table, a, b)
  for ev in events:
    ctx.r.removeChild(n, ev)
  htmlAndText(ctx, n, table, [linesPara(ctx, n, lines)])

proc timelineExpected(n: EmailNode; p: TimelineProps;
    view: BriefView): seq[string] =
  var times: seq[string] = @[]
  for c in slot(n):
    if c.kind == enElement:
      times.add("\"" & c.attrs.getOrDefault("time", "") & "\"")
  @["Timeline: " & $times.len & " events one under another (" &
    times.join(", ") & "), each a round dot at the " & startSide(n) &
    " beside its time in bold grey, its text under the time; a thin grey " &
    "line runs down from each dot to the next without a break, and none " &
    "below the last."]

proc timelineDegradations(n: EmailNode; p: TimelineProps;
    view: BriefView): seq[string] =
  if view.word:
    result.add("Word draws the timeline's dots square (border-radius, " &
      "R-TBL-16)")

# --- mailEvent ------------------------------------------------------------------

proc eventExpand(n: EmailNode; p: EventProps; ctx: ExpandCtx): EmailNode =
  let month = required(n, p.month, "a month", "the date tile's first row")
  let day = required(n, p.day, "a day", "the date tile's number")
  result = el(ctx, n, "mailSidebar", attrs = [("side", "left"),
    ("fixed", $eventTilePx & "px"), ("valign", "top"),
    ("switch_below", "0")], styles = [("gap", "tok:space.4")])
  # The tile is decoration: the date line says the date in full.
  let tile = el(ctx, n, "mailBox", styles = [("padding", "0"),
    ("border-radius", "8px")])
  paint(ctx, tile, "background-color", "color.surface.card")
  border(ctx, tile)
  let m = el(ctx, n, "p", attrs = [("aria-hidden", "true")],
    styles = [("margin", "0"), ("padding", "4px 0"), ("font-size", "12px"),
      ("line-height", "16px"), ("font-weight", "700"),
      ("text-align", "center"), ("letter-spacing", "1px"),
      ("border-top-left-radius", "7px"), ("border-top-right-radius", "7px")],
      text = unicode.toUpper(month))
  paint(ctx, m, "background-color", "color.accent.primary")
  paint(ctx, m, "color", "color.accent.primaryText")
  let d = el(ctx, n, "p", attrs = [("aria-hidden", "true")],
    styles = [("margin", "0"), ("padding", "2px 0 4px"),
      ("font-size", "28px"), ("line-height", "40px"),
      ("font-weight", "700"), ("text-align", "center")], text = day)
  add(ctx, tile, m, d)
  let tileHtml = el(ctx, n, "htmlOnly")
  add(ctx, tileHtml, tile)
  let stack = el(ctx, n, "mailStack", styles = [("gap", "tok:space.2")])
  let details = slot(n)
  if details.len > 0:
    let dv = el(ctx, n, "div")
    moveInto(ctx, dv, details)
    add(ctx, stack, dv)
  if p.date_text.strip().len > 0:
    add(ctx, stack, el(ctx, n, "p", styles = [("margin", "0"),
      ("font-weight", "700")], text = p.date_text.strip()))
  if p.location.strip().len > 0:
    add(ctx, stack, el(ctx, n, "p", styles = [("margin", "0")],
      text = p.location.strip()))
  var links: seq[EmailNode] = @[]
  for (href, label) in [(p.google, p.google_label),
      (p.outlook, p.outlook_label), (p.ics, p.ics_label)]:
    if href.strip().len > 0:
      links.add(el(ctx, n, "a", attrs = [("href", href.strip())],
        text = label.strip()))
  if links.len > 0:
    let row = el(ctx, n, "mailCluster", attrs = [("align", startSide(n))],
      styles = [("gap", "tok:space.4"), ("row-gap", "8px")])
    moveInto(ctx, row, links)
    add(ctx, stack, row)
  add(ctx, result, tileHtml, stack)

proc eventExpected(n: EmailNode; p: EventProps;
    view: BriefView): seq[string] =
  var links: seq[string] = @[]
  for (href, label) in [(p.google, p.google_label),
      (p.outlook, p.outlook_label), (p.ics, p.ics_label)]:
    if href.len > 0:
      links.add("\"" & label & "\"")
  @["Event: a 64px date tile at the " & startSide(n) & " (a coloured " &
    "band with \"" & unicode.toUpper(p.month.strip()) & "\" above a large " &
    "\"" & p.day.strip() & "\", rounded, bordered) beside the details" &
    (if slot(n).len > 0: " " & quoted(textOf(n)) else: "") &
    ", the date line \"" & p.date_text.strip() & "\" in bold" &
    (if p.location.len > 0: ", the location \"" & p.location.strip() & "\""
     else: "") &
    (if links.len > 0: ", and the links " & links.join(", ") & " in a row"
     else: "") & "; the tile and the details side by side at every width."]

proc eventDegradations(n: EmailNode; p: EventProps;
    view: BriefView): seq[string] =
  if view.word:
    result.add("Word draws the date tile's corners square (R-TBL-16)")

# --- mailUsageMeter -------------------------------------------------------------

proc boldRows(n: EmailNode): string =
  ## A brief's words for `n`'s items marked `emphasis` (their rows are
  ## bold), as `keyValueExpected` writes them; "" when none is.
  var labels: seq[string] = @[]
  for c in slot(n):
    if c.kind == enElement and
        c.attrs.getOrDefault("emphasis", "").toLowerAscii() == "true":
      labels.add(quoted(c.attrs.getOrDefault("label", "")))
  if labels.len > 0:
    result = "; the emphasised row" & (if labels.len > 1: "s " else: " ") &
      labels.join(", ") & " bold"

proc finite(x: float): bool =
  x.classify notin {fcNan, fcInf, fcNegInf}

const meterMostPercent = 1e9
  ## The largest percentage a line writes: past it (used and limit in
  ## different units) it writes this, never a number past what `int`
  ## holds on every backend (a float becomes a 32-bit integer on JS).

proc shownPercent*(x: float): float =
  ## The percentage a line writes (`wholePercent`), as a number: the
  ## nearest whole one, `100` only at the limit itself (`99` just below
  ## it, `101` just above), and below 1% the value itself. The tone
  ## compares this one, so a bar is never drawn in a tone its own status
  ## line contradicts (`80% used` is warning when `warn_at` is 80).
  if x <= 0.0: 0.0
  elif x < 1.0: x
  elif x >= 99.5 and x < 100.0: 99.0
  elif x > 100.0 and x < 100.5: 101.0
  else: min(round(x), meterMostPercent)

proc wholePercent*(x: float): string =
  ## A percentage for a line of text: a whole number, `<1` for a sliver
  ## above nothing, and `100` only at the limit itself (`shownPercent`).
  if x <= 0.0:
    return "0"
  if x < 1.0:
    return "<1"
  $int(shownPercent(x))

proc meterTone*(p: UsageMeterProps): string =
  ## The tone a meter is drawn in: its own, or under `auto` danger at
  ## the limit, warning from `warn_at` percent of it as the status line
  ## writes it (or when the projection passes the limit), primary below.
  let tone = p.tone.strip().toLowerAscii()
  if tone != "auto":
    return tone
  if p.used >= p.limit:
    "danger"
  elif shownPercent(p.used / p.limit * 100.0) >= p.warn_at or
      p.projected > p.limit:
    "warning"
  else:
    "primary"

proc meterColour*(tone: string): string =
  ## The theme key of a tone's bar.
  case tone
  of "primary": "color.accent.primary"
  of "neutral": "color.text.secondary"
  else: "color.status." & tone

proc meterParts*(used, limit, projected: float):
    seq[tuple[part: MeterPart; bp: int]] =
  ## The bar's segments from its start, in hundredths of a percent of
  ## its width, summing to 10000: the used part (up to the limit), the
  ## projection beyond it (up to the limit), the rest of the allowance.
  ## A segment that exists is at least `meterLeastBp` wide: the bar never
  ## hides a sliver of use, a projection just above it or the last of the
  ## allowance. The width comes from the wider of the projection and the
  ## rest that can spare it, and from the used part only when neither
  ## can, so the bar shows the use its status line states.
  let u = int(round(clamp(used / limit, 0.0, 1.0) * 10000.0))
  let ahead = projected > used
  let e = if ahead: int(round(clamp(projected / limit, 0.0, 1.0) * 10000.0))
    else: u
  var w = [u, e - u, 10000 - e]
  let exists = [used > 0.0, ahead and used < limit,
    max(used, projected) < limit]
  for i in 0 .. 2:
    if exists[i] and w[i] < meterLeastBp:
      let need = meterLeastBp - w[i]
      # A segment that does not exist is 0 wide, so it never gives.
      var donor = -1
      for j in [1, 2]:
        if j != i and w[j] - need >= meterLeastBp and
            (donor < 0 or w[j] > w[donor]):
          donor = j
      if donor < 0:
        # Only when the used part is wide: the three sum to 10000.
        donor = 0
      w[donor] -= need
      w[i] = meterLeastBp
  for i, part in [mpUsed, mpAhead, mpRest]:
    if w[i] > 0:
      result.add((part, w[i]))

proc bpPercent*(bp: int): string =
  ## Hundredths of a percent as a width: `8235` is `82.35%`, `8200`
  ## `82%`.
  result = $(bp div 100)
  let frac = bp mod 100
  if frac != 0:
    result.add('.')
    if frac mod 10 == 0:
      result.add($(frac div 10))
    else:
      if frac < 10:
        result.add('0')
      result.add($frac)
  result.add('%')

proc meterBar(ctx: ExpandCtx; n: EmailNode;
    parts: seq[tuple[part: MeterPart; bp: int]]; tone: string): EmailNode =
  ## The bar: one row of painted cells in a fixed table (R-TBL-01 admits
  ## a meter's), from the start side, hidden from screen readers (the
  ## lines beside it say what it shows). The used part is the tone's
  ## colour; the projection an outline in it, drawn with the cell's
  ## borders around the track (a border is what Word draws and what a
  ## client's own dark recolouring keeps visible); the rest the track.
  ## The ends are rounded where `border-radius` applies (square in
  ## Word, R-TBL-16).
  result = layoutTable(ctx, n, [("table-layout", "fixed"),
    ("border-collapse", "separate !important")])
  ctx.r.setAttribute(result, "aria-hidden", "true")
  let rtl = isRtl(n)
  let startCorner = if rtl: "right" else: "left"
  let endCorner = if rtl: "left" else: "right"
  let colour = meterColour(tone)
  let r = $(meterBarPx div 2) & "px"
  let tr = el(ctx, n, "tr")
  for i, (part, bp) in parts:
    let w = bpPercent(bp)
    let h = if part == mpAhead: meterBarPx - 2 * meterOutlinePx
      else: meterBarPx
    let cell = spacerCell(ctx, n, [("width", w), ("height", $h)],
      [("width", w), ("height", $h & "px")])
    case part
    of mpUsed:
      paint(ctx, cell, "background-color", colour)
    of mpRest:
      paint(ctx, cell, "background-color", meterTrack)
    of mpAhead:
      paint(ctx, cell, "background-color", meterTrack)
      var sides = @["top", "bottom", endCorner]
      if i == 0:
        sides.add(startCorner)
      for side in sides:
        border(ctx, cell, side, $meterOutlinePx & "px", colour)
    if i == 0:
      ctx.r.setStyle(cell, "border-top-" & startCorner & "-radius", r)
      ctx.r.setStyle(cell, "border-bottom-" & startCorner & "-radius", r)
    if i == parts.high:
      ctx.r.setStyle(cell, "border-top-" & endCorner & "-radius", r)
      ctx.r.setStyle(cell, "border-bottom-" & endCorner & "-radius", r)
    add(ctx, tr, cell)
  add(ctx, result, tr)

proc meterHead(ctx: ExpandCtx; n: EmailNode; label, value: string):
    EmailNode =
  ## The label (bold, at the start) and the value (at the end, on its
  ## line when short) above the bar: a two-cell table with an automatic
  ## layout (`table-layout:auto !important`: the reset's fixed layout
  ## would give each cell half the row), so the value takes its width
  ## and the label the rest. Without a value (P1's error) the label is
  ## alone.
  result = layoutTable(ctx, n, [("table-layout", "auto !important")])
  let tr = el(ctx, n, "tr")
  let start = startSide(n)
  let stop = endSide(n)
  let a = el(ctx, n, "td", attrs = [("align", start), ("valign", "bottom")],
    styles = [("padding", "0"), ("text-align", start),
      ("vertical-align", "bottom"), ("font-weight", "700")], text = label)
  add(ctx, tr, a)
  if value.len > 0:
    let b = el(ctx, n, "td", attrs = [("align", stop), ("valign", "bottom")],
      styles = [("padding", if start == "left": "0 0 0 16px"
        else: "0 16px 0 0"), ("text-align", stop),
        ("vertical-align", "bottom")], text = value)
    if value.runeLen <= shortValueChars:
      # The usage never breaks ("1,640 of 2,000 min"); a longer one
      # wraps rather than widen the row past a phone.
      ctx.r.setStyle(b, "white-space", "nowrap")
    add(ctx, tr, b)
  add(ctx, result, tr)

proc usageMeterExpand(n: EmailNode; p: UsageMeterProps;
    ctx: ExpandCtx): EmailNode =
  let label = required(n, p.label, "a label", "a meter says what it " &
    "measures")
  # The usage in words is the bar's text alternative: without it, P1's
  # `E-PATTERN-MISSING-TEXT` (`passes/validate.nim`).
  let value = p.value.strip()
  for (name, x) in [("used", p.used), ("limit", p.limit),
      ("projected", p.projected), ("warn_at", p.warn_at)]:
    if not finite(x):
      raise newException(PatternError, "mailUsageMeter " & name & " = " &
        $x & " is not a finite number")
  if p.limit <= 0.0:
    # A missing limit reads as 0.
    raise newException(PatternError, "mailUsageMeter needs a limit above " &
      "0, not " & $p.limit & ": a meter measures use against an allowance")
  if p.used < 0.0:
    raise newException(PatternError, "mailUsageMeter used = " & $p.used &
      " is below 0")
  if p.projected < 0.0 or (p.projected > 0.0 and p.projected < p.used):
    raise newException(PatternError, "mailUsageMeter projected = " &
      $p.projected & " is below used = " & $p.used & ": a projection " &
      "to the period's end is at least what is used")
  if p.warn_at <= 0.0 or p.warn_at > 100.0:
    raise newException(PatternError, "mailUsageMeter warn_at = " &
      $p.warn_at & " is not a percentage above 0, up to 100")
  discard oneOf(n, p.tone, "tone", meterTones)
  let items = slotOf(n, ["mailUsageRow"], "mailUsageRow items")
  var rows: seq[tuple[label: string; value: seq[EmailNode];
    emphasis: bool]] = @[]
  for it in items:
    let rp = readProps[UsageRowProps](it)
    let rl = required(it, rp.label, "a label", "a row says which source " &
      "used it")
    let v = slot(it)
    var spoken = ""
    for x in v:
      spoken.add(plainText(x))
    if spoken.strip().len == 0:
      raise newException(PatternError, "mailUsageRow \"" & rl & "\" needs " &
        "its value: a row says how much its source used")
    rows.add((rl, v, rp.emphasis))
  for it in items:
    ctx.r.removeChild(n, it)
  let pct = p.used / p.limit * 100.0
  let status = if p.status.strip().len > 0: p.status.strip()
    else: wholePercent(pct) & "% used"
  let projection =
    if p.projection.strip().len > 0: p.projection.strip()
    elif p.projected > 0.0: "Projected: " &
      wholePercent(p.projected / p.limit * 100.0) &
      "% by the end of the period"
    else: ""
  let tone = meterTone(p)
  let stack = el(ctx, n, "mailStack", styles = [("gap", "tok:space.2")])
  add(ctx, stack, meterHead(ctx, n, label, value))
  add(ctx, stack, meterBar(ctx, n, meterParts(p.used, p.limit,
    p.projected), tone))
  var said = @[status]
  if projection.len > 0:
    said.add(projection)
  # In the text's own colour, not the secondary grey: these lines carry
  # the figures, and that grey reads below 4.5:1 under the inversion
  # models (as the footer's text, layout-patterns.md §4.1).
  let lines = linesPara(ctx, n, said)
  ctx.r.setStyle(lines, "margin", "0")
  useType(ctx, lines, "type.small")
  add(ctx, stack, lines)
  var text = @[if value.len > 0: label & ": " & value else: label]
  for s in said:
    text.add(s)
  if rows.len > 0:
    let caption = if p.rows_caption.strip().len > 0: p.rows_caption.strip()
      else: label & " by source"
    for l in keyValueLines(rows):
      text.add(l)
    add(ctx, stack, keyValueTable(ctx, n, caption, rows, totalRow = false))
  htmlAndText(ctx, n, stack, [linesPara(ctx, n, text)])

proc usageMeterExpected(n: EmailNode; p: UsageMeterProps;
    view: BriefView): seq[string] =
  var rows: seq[string] = @[]
  for c in slot(n):
    if c.kind == enElement:
      rows.add(quoted(c.attrs.getOrDefault("label", "")))
  if p.limit <= 0.0 or not finite(p.limit) or not finite(p.used):
    return @["Usage meter " & quoted(p.label) & ": refused (no limit)."]
  let tone = meterTone(p)
  let colour = case tone
    of "primary": "the accent colour (blue)"
    of "neutral": "grey"
    of "info": "the info colour (blue)"
    of "success": "green"
    of "warning": "amber"
    else: "red"
  let pct = p.used / p.limit * 100.0
  let side = startSide(n)
  let ahead = p.projected > p.used and p.used < p.limit
  let reach = if p.projected >= p.limit: "the bar's end"
    else: wholePercent(p.projected / p.limit * 100.0) & "%"
  # The track is grey in both schemes (lighter or darker than the card);
  # at the limit the tone covers it.
  let bar =
    if pct >= 100.0:
      "a thin bar filled to its end in " & colour
    elif p.used <= 0.0:
      "a thin empty bar (its grey track)" &
        (if ahead: " but for an outline in " & colour & " from the " &
          side & " side to " & reach & " (the projection)" else: "")
    else:
      "a thin bar filled " & wholePercent(pct) & "% from the " & side &
        " side in " & colour & " on a grey track" &
        (if ahead: ", then an outline in the same colour from there to " &
          reach & " (the projection)" else: "")
  result.add("Usage meter " & quoted(p.label) & ": the label in bold at " &
    "the " & side & " and " & quoted(p.value) & " at the " & endSide(n) &
    " of one line, above " & bar & "; under it, in smaller text, the " &
    "status line" & (if p.projection.strip().len > 0 or p.projected > 0.0:
      " and the projection line" else: "") & ".")
  if rows.len > 0:
    result.add("Under the meter, " & $rows.len & " attribution rows (" &
      rows.join(", ") & "), each label at the " & side &
      " and its value on the same line at the " & endSide(n) & " edge" &
      boldRows(n) & ".")

proc usageMeterDegradations(n: EmailNode; p: UsageMeterProps;
    view: BriefView): seq[string] =
  if view.word:
    result.add("Word draws the bar's ends square (R-TBL-16)")

# --- mailStatement --------------------------------------------------------------

proc statementExpand(n: EmailNode; p: StatementProps;
    ctx: ExpandCtx): EmailNode =
  # The rows' caption: without one, the data table's own
  # `E-A11Y-TABLE-CAPTION` (R-A11Y-02), as `mailKeyValue`'s.
  let caption = p.caption.strip()
  let closing = required(n, p.closing, "a closing balance", "a statement " &
    "ends on what the account holds or owes")
  # The labels are never empty: an empty attribute keeps the default.
  let closingLabel = p.closing_label.strip()
  let items = slotOf(n, ["mailStatementLine"], "mailStatementLine items")
  var rows: seq[tuple[label: string; value: seq[EmailNode];
    emphasis: bool]] = @[]
  var details: seq[string] = @[]
  if p.opening.strip().len > 0:
    rows.add((p.opening_label.strip(),
      @[ctx.r.createTextNode(p.opening.strip())], false))
    details.add("")
  for it in items:
    let lp = readProps[StatementLineProps](it)
    let ll = required(it, lp.label, "a label", "a line says what was " &
      "charged, paid or credited")
    let v = slot(it)
    var spoken = ""
    for x in v:
      spoken.add(plainText(x))
    if spoken.strip().len == 0:
      raise newException(PatternError, "mailStatementLine \"" & ll &
        "\" needs its amount")
    rows.add((ll, v, lp.emphasis))
    details.add(lp.detail.strip())
  for it in items:
    ctx.r.removeChild(n, it)
  # The closing balance is the total row, under a rule; alone (no
  # opening balance, no lines) it has nothing to total, and is bold
  # without the rule.
  let alone = rows.len == 0
  rows.add((closingLabel, @[ctx.r.createTextNode(closing)], alone))
  details.add("")
  var text: seq[string] = @[]
  if p.period.strip().len > 0:
    text.add(p.period.strip())
  for i, row in rows:
    var v = ""
    for x in row.value:
      let t = plainText(x)
      if t.len > 0:
        if v.len > 0:
          v.add(' ')
        v.add(t)
    text.add(row.label & (if details[i].len > 0: " (" & details[i] & ")"
      else: "") & ": " & v)
  if p.note.strip().len > 0:
    text.add(p.note.strip())
  let table = keyValueTable(ctx, n, caption, rows, totalRow = not alone,
    details)
  proc small(s: string): EmailNode =
    # The text's own colour, as the meter's lines (`usageMeterExpand`).
    result = el(ctx, n, "p", styles = [("margin", "0")], text = s)
    useType(ctx, result, "type.small")
  var html = table
  if p.period.strip().len > 0 or p.note.strip().len > 0:
    html = el(ctx, n, "mailStack", styles = [("gap", "tok:space.2")])
    if p.period.strip().len > 0:
      add(ctx, html, small(p.period.strip()))
    add(ctx, html, table)
    if p.note.strip().len > 0:
      add(ctx, html, small(p.note.strip()))
  htmlAndText(ctx, n, html, [linesPara(ctx, n, text)])

proc statementExpected(n: EmailNode; p: StatementProps;
    view: BriefView): seq[string] =
  var labels: seq[string] = @[]
  var amounts: seq[string] = @[]
  if p.opening.strip().len > 0:
    labels.add(quoted(p.opening_label))
    amounts.add(p.opening.strip())
  var detailed = false
  for c in slot(n):
    if c.kind == enElement:
      labels.add(quoted(c.attrs.getOrDefault("label", "")))
      var amount = ""
      for x in slot(c):
        amount.add(plainText(x))
      amounts.add(amount.strip())
      if c.attrs.getOrDefault("detail", "").strip().len > 0:
        detailed = true
  let alone = labels.len == 0
  labels.add(quoted(p.closing_label))
  amounts.add(p.closing.strip())
  # As `keyValueTable` keeps them: an amount this short never wraps.
  var short = true
  for a in amounts:
    if a.runeLen > shortValueChars:
      short = false
  @["Statement: " &
    (if p.period.strip().len > 0: "the period " & quoted(p.period) &
      " in smaller text, then " else: "") &
    $labels.len & (if alone: " row (" else: " rows (") & labels.join(", ") &
    "), each label at the " & startSide(n) & " and its amount on the " &
    "same line at the " & endSide(n) & " edge, never stacked" &
    (if short: ", an amount never wrapped" else: "") &
    (if detailed: "; a line's detail in smaller text under its label"
     else: "") & boldRows(n) &
    (if alone: "; the row bold, no rule above it" else: "; the last row, " &
      quoted(p.closing_label) & " " & quoted(p.closing) &
      ", bold under a thin rule") &
    (if p.note.strip().len > 0: "; then the note " & quoted(p.note) &
      " in smaller text" else: "") & "."]

# --- Registration -------------------------------------------------------------------

defineMailPattern(mailKeyValue, KeyValueProps, keyValueExpand,
  keyValueExpected, noLines[KeyValueProps])
defineMailPattern(mailLineItems, LineItemsProps, lineItemsExpand,
  lineItemsExpected, noLines[LineItemsProps])
defineMailPattern(mailStatTiles, StatTilesProps, statTilesExpand,
  statTilesExpected, statTilesDegradations)
defineMailPattern(mailStepper, StepperProps, stepperExpand, stepperExpected,
  stepperDegradations)
defineMailPattern(mailStep, StepProps, stepExpand, noLines[StepProps],
  noLines[StepProps])
# An item: only a stepper holds a step (the vocabulary's parents, checked
# at compile time), and its stories are the stepper's (the registry's).
static:
  restrictPatternParents("mailStep", ["mailStepper"])
declareItemOf("mailStep", "mailStepper")
defineMailPattern(mailTimeline, TimelineProps, timelineExpand,
  timelineExpected, timelineDegradations)
defineMailPattern(mailEvent, EventProps, eventExpand, eventExpected,
  eventDegradations)
defineMailPattern(mailUsageMeter, UsageMeterProps, usageMeterExpand,
  usageMeterExpected, usageMeterDegradations)
defineMailPattern(mailStatement, StatementProps, statementExpand,
  statementExpected, noLines[StatementProps])
