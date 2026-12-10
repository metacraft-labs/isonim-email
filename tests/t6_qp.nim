# rule: R-MIME-05
# rule: R-MIME-07
## The quoted-printable encoder follows RFC 2045 §6.7 on the RFC
## examples plus URL/CSS edge cases: `=` in href query strings,
## trailing space, leading dot, 998+ char lines.
##
## Backend-independent (pure string encoding), so `just test` also runs
## it on JS.
import std/[base64, strutils, unittest]
import isonim_email

proc encodedLines(s: string): seq[string] =
  ## Output lines without their CRLF terminators.
  result = @[]
  for chunk in s.split("\r\n"):
    result.add(chunk)
  # A well-formed encoding ends with CRLF, leaving one empty tail.
  doAssert result.len > 0 and result[^1] == ""
  result.setLen(result.len - 1)

suite "quoted-printable encoder":
  test "test_qp_encoder_rfc2045_examples":
    # rule: R-MIME-05
    # rule: R-MIME-07

    # RFC 2045 §6.7 rule 1 examples: 12 (form feed) is `=0C`, 61 (`=`)
    # is `=3D`, with uppercase hex.
    check encodeQuotedPrintable("a=b\x0Cc") == "a=3Db=0Cc\r\n"
    check encodeQuotedPrintable("\xAB") == "=AB\r\n"

    # RFC 2045 §6.7 soft-break example input. The RFC shows one legal
    # wrapping ("This can be represented, in the Quoted-Printable
    # encoding, as"); the normative rules are ≤ 76 chars and `=` soft
    # breaks. The sentence is 64 chars, so it encodes unwrapped.
    let sentence = "Now's the time for all folk to come to the aid of " &
      "their country."
    check sentence.len == 64
    check encodeQuotedPrintable(sentence) == sentence & "\r\n"

    # A line over 76 chars soft-breaks with `=` at end of line; every
    # output line stays ≤ 76 (rule 5).
    let longLine = "word ".repeat(20).strip()
    let wrapped = encodeQuotedPrintable(longLine)
    let lines = encodedLines(wrapped)
    check lines.len > 1
    for ln in lines:
      check ln.len <= 76
    for ln in lines[0 ..< ^1]:
      check ln.endsWith('=')
    # Rejoining the soft breaks restores the input (mini-decode).
    check wrapped.replace("=\r\n", "").replace("\r\n", "") == longLine

    # URL edge: every `=` in an href query string is `=3D`, or a QP
    # decoder would read `=20`-style escapes out of the URL.
    # Falsifying mutation: leaving `=` unencoded fails this check.
    let href = "<a href=\"https://x.test/u?a=b&c=d\">x</a>"
    let hrefEnc = encodeQuotedPrintable(href)
    check hrefEnc == href.replace("=", "=3D") & "\r\n"
    check hrefEnc.count("=3D") == 3 # href= plus the two query pairs

    # CSS edge: `=` inside a style attribute is encoded the same way.
    check encodeQuotedPrintable("<div style=\"a=b\">t</div>") ==
      "<div style=3D\"a=3Db\">t</div>\r\n"

    # Trailing whitespace is encoded (rule 3): space and tab.
    check encodeQuotedPrintable("hello \nworld") ==
      "hello=20\r\nworld\r\n"
    check encodeQuotedPrintable("a\t\nb") == "a=09\r\nb\r\n"
    # Mid-line whitespace stays literal.
    check encodeQuotedPrintable("a b\tc") == "a b\tc\r\n"

    # Leading-dot guard (R-MIME-07): a line never starts with `.`.
    check encodeQuotedPrintable(".class{color:red}") ==
      "=2Eclass{color:red}\r\n"
    check encodeQuotedPrintable("a\n.b") == "a\r\n=2Eb\r\n"

    # 998+ char lines (RFC 5322 §2.1.1 MUST): the encoder must remove
    # the whole class, so every output line is ≤ 76.
    let huge = "x".repeat(1200)
    let hugeEnc = encodeQuotedPrintable(huge)
    check hugeEnc.len > 0
    for ln in encodedLines(hugeEnc):
      check ln.len <= 76
    check hugeEnc.replace("=\r\n", "").replace("\r\n", "") == huge

    # Non-ASCII bytes become uppercase `=XX` (rule 1).
    check encodeQuotedPrintable("caf\u00E9") == "caf=C3=A9\r\n"

    # Empty input encodes empty; blank lines become bare CRLFs.
    check encodeQuotedPrintable("") == ""
    check encodeQuotedPrintable("a\n\nb") == "a\r\n\r\nb\r\n"

    # Global invariants over every output above: CRLF endings, ≤ 76
    # chars, no leading dot, no trailing literal whitespace.
    for sample in [sentence, longLine, href, huge, "hello \nworld",
        ".class{color:red}", "caf\u00E9"]:
      let enc = encodeQuotedPrintable(sample)
      check enc.endsWith("\r\n")
      check "\n" notin enc.replace("\r\n", "")
      for ln in encodedLines(enc):
        check ln.len <= 76
        check not ln.startsWith('.')
        check not ln.endsWith(' ') and not ln.endsWith('\t')

proc qpDecode(enc: string): string =
  ## RFC 2045 §6.7 decoding, written independently of the encoder:
  ## `=` CRLF is a soft break, `=XX` one byte, CRLF a line break (kept
  ## as LF here, so the result compares with LF input).
  var i = 0
  while i < enc.len:
    if enc[i] == '=' and i + 2 < enc.len and enc[i + 1] == '\r' and
        enc[i + 2] == '\n':
      i += 3
    elif enc[i] == '=':
      result.add(char(parseHexInt(enc[i + 1 .. i + 2])))
      i += 3
    elif enc[i] == '\r' and i + 1 < enc.len and enc[i + 1] == '\n':
      result.add('\n')
      i += 2
    else:
      result.add(enc[i])
      inc i

suite "quoted-printable line rules":
  test "LF, CRLF and a lone CR are the same line break":
    # rule: R-MIME-05
    let lf = encodeQuotedPrintable("one\ntwo\nthree")
    check lf == "one\r\ntwo\r\nthree\r\n"
    check encodeQuotedPrintable("one\r\ntwo\r\nthree") == lf
    check encodeQuotedPrintable("one\rtwo\rthree") == lf
    check encodeQuotedPrintable("one\r\ntwo\rthree\n") == lf & "\r\n"
    check encodeQuotedPrintable("a\r\n\r\nb") == "a\r\n\r\nb\r\n"

  test "a line of 76 literal characters needs no soft break":
    # rule: R-MIME-05
    # Rule 5 allows 76 characters on an encoded line; only a longer
    # line is broken.
    for n in 70 .. 76:
      let line = "x".repeat(n)
      check encodeQuotedPrintable(line) == line & "\r\n"
    let over = encodeQuotedPrintable("x".repeat(77))
    check encodedLines(over).len == 2
    check encodedLines(over)[0].len <= 76
    check encodedLines(over)[0].endsWith('=')
    # A 76-character line ending in an escaped byte does not fit, so
    # it breaks before the escape rather than running to 78.
    let escapedEnd = encodeQuotedPrintable("x".repeat(75) & "=")
    for ln in encodedLines(escapedEnd):
      check ln.len <= 76
    check qpDecode(escapedEnd) == "x".repeat(75) & "=\n"

  test "a dot that lands at a soft break is still escaped":
    # rule: R-MIME-07
    # The soft break after 75 characters puts the `.` first on the
    # continuation line, where SMTP would read a lone dot as the end
    # of the message.
    for dots in [".", ".y", "..", ". x"]:
      let src = "x".repeat(75) & dots
      let enc = encodeQuotedPrintable(src)
      for ln in encodedLines(enc):
        check not ln.startsWith('.')
        check ln.len <= 76
      check qpDecode(enc) == src & "\n"
    check encodeQuotedPrintable("x".repeat(75) & ".y") ==
      "x".repeat(75) & "=\r\n=2Ey\r\n"

  test "long runs of escaped bytes encode and decode intact":
    # rule: R-MIME-05
    # Every byte of these lines needs `=XX`, so the output is more
    # than three times the input, soft breaks included.
    var allHigh = ""
    for k in 0 ..< 2000:
      allHigh.add(char(0x80 + k mod 0x80))
    var mixed = ""
    for k in 0 ..< 1500:
      mixed.add(if k mod 7 == 0: "a" else: "=")
    for src in [allHigh, mixed, "\xFF".repeat(73), "=".repeat(4000),
        allHigh & "\n" & mixed]:
      let enc = encodeQuotedPrintable(src)
      for ln in encodedLines(enc):
        check ln.len <= 76
      check qpDecode(enc) == src & "\n"

suite "base64 transfer encoding":
  test "base64 lines are at most 76 characters":
    # rule: R-MIME-09
    var data = ""
    for k in 0 ..< 1000:
      data.add(char(k mod 256))
    let enc = encodeBase64(data)
    let lines = encodedLines(enc)
    check lines.len == (((data.len + 2) div 3 * 4) + 75) div 76
    for ln in lines[0 ..< ^1]:
      check ln.len == 76
    check lines[^1].len in 1 .. 76
    check base64.decode(enc.replace("\r\n", "")) == data
    check encodeBase64("") == ""
    check encodeBase64("abc") == "YWJj\r\n"
