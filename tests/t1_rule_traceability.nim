## Rule traceability: every rule ID in `docs/rendering-rules.md` is named
## by at least one test's `# rule: R-…` comment, or is listed in
## `tests/rules_pending.txt` (which may only shrink).
##
## Shrink-only is enforced without git history through a committed
## high-water list, `tests/rules_tested.txt`, of every rule a test has
## ever named. The list must record every rule tested now, every rule
## on it must still be tested, and none may be pending. Moving a tested
## rule back to pending therefore fails twice over (it stops being
## tested, and it is pending while on the high-water list) unless the
## high-water list is edited too, which is a visible, reviewable
## removal from a file whose header says grow-only.
##
## The catalogue ships in this repo, so this test reads it directly and
## fails loudly when it is absent — there are no skip paths.
##
## C backend only: reads the docs and tests directories off disk.
import std/[algorithm, os, sequtils, sets, strutils, unittest]

const testsDir = parentDir(currentSourcePath())
const cataloguePath = parentDir(testsDir) / "docs" / "rendering-rules.md"

proc isRuleId(s: string): bool =
  ## `R-<GROUP>-<NN>`, where GROUP may contain digits (`R-A11Y-01`).
  if not s.startsWith("R-"):
    return false
  let rest = s[2 .. ^1]
  let dash = rest.rfind('-')
  if dash <= 0 or dash == rest.len - 1:
    return false
  for c in rest[0 ..< dash]:
    if c notin {'A' .. 'Z', '0' .. '9'}:
      return false
  for c in rest[dash + 1 .. ^1]:
    if c notin {'0' .. '9'}:
      return false
  true

proc catalogueRuleIds(path: string): HashSet[string] =
  ## Rule IDs are the first cells of the catalogue's rule-table rows
  ## (`| R-XX-NN | …`). Withdrawn rows (❌) are excluded.
  result = initHashSet[string]()
  for line in lines(path):
    let stripped = line.strip()
    if not stripped.startsWith("| R-"):
      continue
    let cells = stripped.split('|')
    if cells.len < 2:
      continue
    let id = cells[1].strip()
    if not isRuleId(id):
      continue
    if "withdrawn" in line:
      continue
    result.incl(id)

const ruleMarker = "# rule:"

proc ruleCommentIds(comment: string): seq[string] =
  ## The rule IDs a stripped full-line `# rule:` comment names, in order
  ## (comma- or space-separated). Such a line holds rule IDs only: an
  ## explanation goes on a comment line of its own below it. Any other
  ## token raises `ValueError`, so prose after the IDs fails loudly
  ## instead of being read as a claim or silently dropped.
  doAssert comment.startsWith(ruleMarker)
  for tok in comment[len(ruleMarker) .. ^1].split({' ', '\t', ','}):
    let id = tok.strip()
    if id.len == 0:
      continue
    if not isRuleId(id):
      raise newException(ValueError, "malformed rule ID '" & id & "'")
    result.add(id)

proc testedRuleIds(dir: string): HashSet[string] =
  ## Rule IDs named in full-line `# rule:` comments under `tests/`.
  ## Only lines whose stripped form *starts* with the marker count, so
  ## prose or code mentioning the marker mid-line is never mistaken for a
  ## rule claim.
  result = initHashSet[string]()
  for path in walkDirRec(dir):
    if not path.endsWith(".nim"):
      continue
    var lineNo = 0
    for line in lines(path):
      inc lineNo
      let stripped = line.strip()
      if not stripped.startsWith(ruleMarker):
        continue
      try:
        for id in ruleCommentIds(stripped):
          result.incl(id)
      except ValueError as e:
        raiseAssert(path & "(" & $lineNo & "): " & e.msg)

proc ruleIdsFromFile(path: string): HashSet[string] =
  result = initHashSet[string]()
  var lineNo = 0
  for line in lines(path):
    inc lineNo
    let id = line.strip()
    if id.len == 0 or id.startsWith("#"):
      continue
    doAssert isRuleId(id),
      path & "(" & $lineNo & "): malformed rule ID '" & id & "'"
    result.incl(id)

suite "rule traceability":
  test "a rule comment names rule IDs and nothing else":
    check ruleCommentIds("# rule: R-TXT-13") == @["R-TXT-13"]
    check ruleCommentIds("# rule: R-OL-01, R-LAY-05 R-A11Y-01") ==
      @["R-OL-01", "R-LAY-05", "R-A11Y-01"]
    # Prose after the IDs is not a list of more IDs: it is refused, not
    # skipped, so a claim cannot hide in an explanation.
    expect ValueError:
      discard ruleCommentIds("# rule: R-TXT-13 — the parser keeps the title")
    expect ValueError:
      discard ruleCommentIds("# rule: R-TXT-13, see below")

  test "every catalogue rule is tested or pending":
    # The catalogue ships in this repo: a missing file is a packaging
    # bug and fails loudly here — it is never skipped.
    doAssert fileExists(cataloguePath),
      "rendering-rules catalogue missing at " & cataloguePath
    let catalogue = catalogueRuleIds(cataloguePath)
    check catalogue.len > 0
    let tested = testedRuleIds(testsDir)
    let pending = ruleIdsFromFile(testsDir / "rules_pending.txt")
    echo "catalogue: ", catalogue.len, " tested: ", tested.len,
      " pending: ", pending.len
    # No stale exemptions: everything pending must be a real catalogue ID.
    let stalePending = sorted(toSeq(pending - catalogue))
    check stalePending.len == 0
    # No stale rule claims either: everything tested must be real.
    let bogusTested = sorted(toSeq(tested - catalogue))
    check bogusTested.len == 0
    # A tested rule must leave the pending list (the list only shrinks).
    let overlap = sorted(toSeq(tested * pending))
    check overlap.len == 0
    # And everything untested must be listed.
    let missing = sorted(toSeq(catalogue - tested - pending))
    check missing.len == 0

  test "the pending list only shrinks (high-water list of tested rules)":
    let catalogue = catalogueRuleIds(cataloguePath)
    let tested = testedRuleIds(testsDir)
    let pending = ruleIdsFromFile(testsDir / "rules_pending.txt")
    let highWater = ruleIdsFromFile(testsDir / "rules_tested.txt")
    # Every rule tested now is recorded: a new test's rule joins the
    # high-water list in the same change.
    let unrecorded = sorted(toSeq(tested - highWater))
    check unrecorded.len == 0
    # A rule once tested stays tested: dropping its last `# rule:`
    # claim fails here.
    let untested = sorted(toSeq(highWater - tested))
    check untested.len == 0
    # And it never returns to pending.
    let reverted = sorted(toSeq(highWater * pending))
    check reverted.len == 0
    # The high-water list names real catalogue rules only.
    let bogus = sorted(toSeq(highWater - catalogue))
    check bogus.len == 0
