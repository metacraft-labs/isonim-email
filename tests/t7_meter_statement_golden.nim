## The usage meter's and the statement's goldens: two templates, each a
## heading and the pattern in a card on the canvas, rendered with
## `outlookWord` on and `darkMode = dmAccommodate`, byte-exact against
## `tests/golden/usage-meter.html` and `tests/golden/statement.html`,
## and with `darkMode = dmDesigned` against `usage-meter-designed.html`
## and `statement-designed.html`: the accommodate golden plus block 3
## and the dark classes, which the designed test checks by removing
## both. The meter template holds a meter with a projection and three
## attribution rows (a bar of three cells: the used part, the
## projection's outline, the track) and one past its limit (one cell in
## the danger tone), their numbers written bare (`used = 51.5`); the
## statement template an opening balance, a line
## with a detail, a payment and the closing balance, with its period
## and note. Every render is lint-clean in both schemes: no diagnostic
## at all, so the designed dark scheme is clean too (R-DRK-04).
##
## Goldens recorded 2026-12-13 from the renders below, when the two
## patterns were added; changed only on purpose, with the reason
## recorded here.
##
## Backend-independent (tree building + pure passes; the goldens load
## via `staticRead`), so `just test` also runs it on JS. No test doubles.
# rule: R-TBL-01
# rule: R-TBL-05
# rule: R-DRK-02
# rule: R-DRK-04
import std/[os, strutils, unittest]
import isonim_email

const
  goldenDir = parentDir(currentSourcePath()) / "golden"
  meterGolden = staticRead(goldenDir / "usage-meter.html")
  meterDesignedGolden = staticRead(goldenDir / "usage-meter-designed.html")
  statementGolden = staticRead(goldenDir / "statement.html")
  statementDesignedGolden = staticRead(goldenDir / "statement-designed.html")

type Account = object
  name: string

proc usageMeters*(r: EmailRenderer; d: Account): EmailNode =
  ui(r):
    mailDocument(lang = "en", title = "Your usage",
                 preheader = "82% of your build minutes used.",
                 background_color = tok"color.surface.canvas"):
      mailSection(background_color = tok"color.surface.card"):
        mailColumn:
          h1: text "Your usage, " & d.name
          mailUsageMeter(label = "Build minutes", used = 1640.0,
                         limit = 2000.0, projected = 1900.0,
                         value = "1,640 of 2,000 min"):
            mailUsageRow(label = "api-server"): text "920 min"
            mailUsageRow(label = "web-frontend"): text "540 min"
            mailUsageRow(label = "docs-site"): text "180 min"
          mailUsageMeter(label = "Storage", used = 51.5, limit = 50.0,
                         value = "51.5 of 50 GB")

proc statement*(r: EmailRenderer; d: Account): EmailNode =
  ui(r):
    mailDocument(lang = "en", title = "Your statement",
                 preheader = "Your balance is $12.40.",
                 background_color = tok"color.surface.canvas"):
      mailSection(background_color = tok"color.surface.card"):
        mailColumn:
          h1: text "Your statement, " & d.name
          mailStatement(caption = "Statement for November 2026",
                        period = "1–30 November 2026", opening = "$0.00",
                        closing = "$12.40",
                        note = "Charged to the card ending 4242 on " &
                          "1 December."):
            mailStatementLine(label = "Pro plan",
                              detail = "1 November 2026"): text "$49.00"
            mailStatementLine(label = "Payment received",
                              detail = "Card ending 4242"): text "−$49.00"
            mailStatementLine(label = "Build minutes over the plan"):
              text "$12.40"

const account = Account(name: "Ada")

proc designedTarget(): EmailTarget =
  result = defaultTarget()
  result.darkMode = dmDesigned

proc withoutDarkCss(html: string): string =
  ## `html` less block 3 (the `<style>` element holding the dark rules)
  ## and every generated class attribute.
  result = html
  let q = result.find("(prefers-color-scheme: dark)")
  if q >= 0:
    let a = result.rfind("<style>", last = q)
    let b = result.find("</style>", q) + "</style>".len
    result = result[0 ..< a] & result[b .. ^1]
  while true:
    let i = result.find(" class=\"e-")
    if i < 0:
      break
    let j = result.find('"', i + " class=\"".len)
    result = result[0 ..< i] & result[j + 1 .. ^1]

suite "the usage meter's golden":
  test "test_usage_meter_golden":
    let res = renderEmail(usageMeters, account)
    for d in res.diagnostics:
      checkpoint(d.code & " " & d.message)
    check res.diagnostics.len == 0
    check res.html == meterGolden
    # What the golden pins: the bar's three cells (82%, 13% and 5%, the
    # middle one the projection's outline) and the full one, painted as
    # background and `bgcolor`; the rows a data table under the bar.
    check "width=\"82%\" height=\"8\" bgcolor=\"#9a6700\"" in res.html
    check "width=\"13%\" height=\"4\" bgcolor=\"#e5e7eb\"" in res.html
    check "width=\"5%\" height=\"8\" bgcolor=\"#e5e7eb\"" in res.html
    check "width=\"100%\" height=\"8\" bgcolor=\"#cf222e\"" in res.html
    check res.html.count("<th scope=\"row\"") == 3
    check ">Build minutes by source</caption>" in res.html
    # No responsive block: nothing here changes with the width.
    check "@media" notin res.html

  test "test_usage_meter_designed_golden":
    let res = renderEmail(usageMeters, account, target = designedTarget())
    for d in res.diagnostics:
      checkpoint(d.code & " " & d.message)
    check res.diagnostics.len == 0
    check res.html == meterDesignedGolden
    # The dark scheme: block 3 holds the tones' and the track's dark
    # values; less it, the accommodate golden byte for byte.
    let block3 = res.html.split("(prefers-color-scheme: dark)")[1].split(
      "</style>")[0]
    check "#d29922" in block3 and "#f85149" in block3
    check "#2f343d" in block3
    check withoutDarkCss(res.html) == meterGolden

suite "the statement's golden":
  test "test_statement_golden":
    let res = renderEmail(statement, account)
    for d in res.diagnostics:
      checkpoint(d.code & " " & d.message)
    check res.diagnostics.len == 0
    check res.html == statementGolden
    # What the golden pins: one data table of five rows, the closing
    # balance the total row; the detail a second line under its label.
    check res.html.count("role=\"table\"") == 1
    check res.html.count("<th scope=\"row\"") == 5
    check ">Statement for November 2026</caption>" in res.html
    check "Pro plan<br><span " in res.html
    check "@media" notin res.html

  test "test_statement_designed_golden":
    let res = renderEmail(statement, account, target = designedTarget())
    for d in res.diagnostics:
      checkpoint(d.code & " " & d.message)
    check res.diagnostics.len == 0
    check res.html == statementDesignedGolden
    check "(prefers-color-scheme: dark)" in res.html
    check withoutDarkCss(res.html) == statementGolden
