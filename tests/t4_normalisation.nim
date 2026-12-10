# rule: R-CSS-06
# rule: R-CSS-12
# rule: R-CSS-13
## Lengths normalise to px, colours to 6-digit hex, shorthands
## expand, and the packed `type.*`/`button.font` theme encodings parse.
## Margins parse with R-OL-04's shape but carry no
## rule claim: P5 owns the conversion and the warning.
##
## Backend-independent (pure string work), so `just test` also runs it
## on JS.
import std/[strutils, unittest]
import isonim_email

suite "lengths normalise to px":
  test "test_lengths_normalise_to_px":
    # rule: R-CSS-13
    check normaliseLength("padding", "16") == "16px"
    check normaliseLength("padding", "16px") == "16px"
    check normaliseLength("padding", "16PX") == "16px"
    check normaliseLength("padding", "  8px  ") == "8px"
    check normaliseLength("font-size", "1rem") == "16px"
    check normaliseLength("font-size", "1.5em") == "24px"
    check normaliseLength("font-size", "1.5em", fontSizePx = 20.0) == "30px"
    check normaliseLength("padding", "0") == "0"
    check normaliseLength("padding", "0px") == "0"
    check normaliseLength("padding", "12.50px") == "12.5px"
    # Unitless numbers from the Tailwind extractor get px restored
    # from the Tailwind extractor's unit record, threaded through `unit`.
    check toPx("2", unit = "rem") == 32.0
    check toPx("2") == 2.0
    # % survives on widths only.
    check normaliseLength("width", "50%") == "50%"
    check normaliseLength("max-width", "12.50%") == "12.5%"
    expect StyleError:
      discard normaliseLength("padding", "50%")
    expect StyleError:
      discard normaliseLength("padding", "1vw")
    expect StyleError:
      discard normaliseLength("padding", "wide")
    try:
      discard normaliseLength("padding", "50%")
    except StyleError as e:
      check "E-VOCAB-BAD-VALUE" in e.msg
      check "R-CSS-13" in e.msg
    # Unitless line-height becomes px against the font size; px and
    # `normal` pass through canonically.
    check normaliseLineHeight("1.5", 16.0) == "24px"
    check normaliseLineHeight("24px", 16.0) == "24px"
    check normaliseLineHeight("150%", 16.0) == "24px"
    check normaliseLineHeight("normal", 16.0) == "normal"
    check normaliseLineHeight("0", 16.0) == "0"

suite "colours normalise to six-digit hex":
  test "test_colours_normalise_to_six_digit_hex":
    # rule: R-CSS-12
    check normaliseColor("#fff") == "#ffffff"
    check normaliseColor("#FFF") == "#ffffff"
    check normaliseColor("#1f6feb") == "#1f6feb"
    check normaliseColor("red") == "#ff0000"
    check normaliseColor("Red") == "#ff0000"
    check normaliseColor("rebeccapurple") == "#663399"
    check normaliseColor("rgb(255,0,0)") == "#ff0000"
    check normaliseColor("rgb(255, 0, 0)") == "#ff0000"
    check normaliseColor("rgb(100%,0%,0%)") == "#ff0000"
    check normaliseColor("rgba(255,0,0,1)") == "#ff0000"
    check normaliseColor("hsl(0,100%,50%)") == "#ff0000"
    check normaliseColor("hsl(120,100%,25%)") == "#008000"
    check normaliseColor("oklch(0 0 0)") == "#000000"
    check normaliseColor("oklch(1 0 0)") == "#ffffff"
    check normaliseColor("oklch(100% 0 0)") == "#ffffff"
    # oklch(62.796% 0.25768 29.23) is sRGB red; allow ±3 per channel
    # for float noise across backends.
    let red = parseColor("oklch(0.62796 0.25768 29.23)")
    check abs(red.r - 255) <= 3
    check red.g <= 3
    check red.b <= 3
    expect StyleError:
      discard normaliseColor("not-a-colour")
    expect StyleError:
      discard normaliseColor("#ff")
    expect StyleError:
      discard normaliseColor("var(--x)")

  test "test_whitespace_colour_syntax_rejected":
    # rule: R-CSS-06
    for bad in ["rgb(0 0 0)", "rgb(0 0 0 / 50%)", "rgba(0 0 0 / 50%)",
        "hsl(0 100% 50%)"]:
      try:
        discard parseColor(bad)
        fail()
      except StyleError as e:
        check "E-VOCAB-BAD-VALUE" in e.msg
        check "R-CSS-06" in e.msg
    # The comma form — the rule's named alternative — parses (its
    # alpha makes normaliseColor point at R-CSS-14 instead).
    check parseColor("rgba(0,0,0,.5)").toRgba() == "rgba(0,0,0,.5)"

  test "test_named_colour_table_well_formed":
    # rule: R-CSS-12
    var seen: seq[string] = @[]
    for (name, hex) in cssNamedColors:
      check name == name.toLowerAscii()
      check hex.len == 7
      check hex[0] == '#'
      for c in hex[1 .. ^1]:
        check c in {'0' .. '9', 'a' .. 'f'}
      check name notin seen
      seen.add(name)
    # Spot values, including the grey/gray aliases.
    check normaliseColor("white") == "#ffffff"
    check normaliseColor("black") == "#000000"
    check normaliseColor("gray") == normaliseColor("grey")
    check normaliseColor("darkslategray") == normaliseColor("darkslategrey")

suite "translucent colours emit blend then rgba":
  test "test_translucent_colours_emit_blend_then_rgba":
    # No rule claim: R-CSS-14 is pending on the content leaves (see rules_pending.txt).
    # The pair computation is tested here; emission is unowned — P5
    # inline carries the blend alone (one declaration per property).
    # The catalogue's exact example: rgba(0,0,0,.5) over white blends
    # to #7f7f7f (truncated, not rounded).
    check emitColorDecls("color", "rgba(0,0,0,.5)", "#ffffff") ==
      @[("color", "#7f7f7f"), ("color", "rgba(0,0,0,.5)")]
    # Opaque colours emit one hex declaration; the background is
    # parsed but unused.
    check emitColorDecls("color", "red", "#ffffff") ==
      @[("color", "#ff0000")]
    # 8-digit hex and `transparent` carry alpha too.
    check emitColorDecls("background-color", "#00000080", "#ffffff") ==
      @[("background-color", "#7f7f7f"),
        ("background-color", "rgba(0,0,0,.5)")]
    check emitColorDecls("color", "transparent", "#1f6feb") ==
      @[("color", "#1f6feb"), ("color", "rgba(0,0,0,0)")]
    # Blending over a translucent background has no meaning.
    expect StyleError:
      discard emitColorDecls("color", "rgba(0,0,0,.5)", "rgba(0,0,0,.5)")
    # normaliseColor refuses translucency loudly, pointing at R-CSS-14.
    try:
      discard normaliseColor("rgba(0,0,0,.5)")
      fail()
    except StyleError as e:
      check "R-CSS-14" in e.msg

suite "shorthands expand":
  test "test_box_expands_to_four_px_sides":
    check expandBox("16px") == ["16px", "16px", "16px", "16px"]
    check expandBox("24px 0") == ["24px", "0", "24px", "0"]
    check expandBox("1px 2px 3px") == ["1px", "2px", "3px", "2px"]
    check expandBox("1px 2px 3px 4px") == ["1px", "2px", "3px", "4px"]
    check expandBox("1rem 2") == ["16px", "2px", "16px", "2px"]
    expect StyleError:
      discard expandBox("1px 2px 3px 4px 5px")
    expect StyleError:
      discard expandBox("10%")
    expect StyleError:
      discard expandBox("")

  test "test_border_parses_and_expands":
    let b = parseBorder("1px solid #e5e7eb")
    check b.widthPx == 1.0
    check b.style == "solid"
    check b.color.toHex() == "#e5e7eb"
    check expandBorder(b) == [("border-width", "1px"),
      ("border-style", "solid"), ("border-color", "#e5e7eb")]
    # Tokens in any order, style case-insensitive.
    let b2 = parseBorder("red DASHED 2px")
    check (b2.widthPx, b2.style, b2.color.toHex()) ==
      (2.0, "dashed", "#ff0000")
    for bad in ["1px groove red", "solid red", "1px solid",
        "1px 2px solid red", "1px solid red blue", "1px solid 2px",
        "-1px solid red", "1px solid var(--x)"]:
      expect StyleError:
        discard parseBorder(bad)

  test "test_background_splits_colour_from_image_path":
    check splitBackground("#fff") == ("#ffffff", "")
    check splitBackground("red") == ("#ff0000", "")
    check splitBackground("url(a.png) no-repeat center") ==
      ("", "url(a.png) no-repeat center")
    check splitBackground("#fff url(a.png) center/cover") ==
      ("#ffffff", "url(a.png) center/cover")

  test "test_margin_parses_with_word_shape":
    check parseMargin("16px 0") == ["16px", "0", "16px", "0"]
    check isBlockTextElement("p")
    check isBlockTextElement("h1")
    check isBlockTextElement("h6")
    check isBlockTextElement("ul")
    check isBlockTextElement("ol")
    check not isBlockTextElement("span")
    check not isBlockTextElement("body")
    check not isBlockTextElement("td")
    check not isBlockTextElement("div")
    for bad in ["-1px", "0 -2px", "auto", "0 auto"]:
      try:
        discard parseMargin(bad)
        fail()
      except StyleError as e:
        check "R-OL-04" in e.msg

suite "normalisation consumes token literals":
  test "test_default_theme_literals_parse":
    # Every defaultTheme literal parses through the normalisation
    # layer that owns its kind — the seam P5 renders through.
    let theme = defaultTheme()
    for key, pair in theme.pairs():
      if key.startsWith("color."):
        check normaliseColor(pair.light).startsWith("#")
        check normaliseColor(pair.dark).startsWith("#")
      elif key.startsWith("type.") or key == "button.font":
        check expandTypeSpec(pair.light).len >= 2
      elif key in ["space.section", "space.gutter", "button.padding"]:
        check expandBox(pair.light).len == 4
      elif key.startsWith("space.") or key.startsWith("radius."):
        check toPx(pair.light) > 0.0
      elif key.startsWith("layout."):
        check parseInt(pair.light) > 0
      elif key.startsWith("font."):
        # Stacks carry no rule here (R-TXT-05 is tokens').
        check "," in pair.light
      else:
        fail()
    # The Metacraft theme's literals parse the same way.
    for key, pair in metacraftTheme().pairs():
      if key.startsWith("color."):
        check normaliseColor(pair.light).startsWith("#")
        check normaliseColor(pair.dark).startsWith("#")

suite "packed type specs parse":
  test "test_type_spec_parses":
    check parseTypeSpec("16px/24px") ==
      TypeSpec(fontSize: "16px", lineHeight: "24px", weight: "")
    check parseTypeSpec("28px/36px/700") ==
      TypeSpec(fontSize: "28px", lineHeight: "36px", weight: "700")
    check parseTypeSpec("16px/20px/600") ==
      TypeSpec(fontSize: "16px", lineHeight: "20px", weight: "600")
    # Unitless size means px; a unitless line is a multiplier of the
    # size (CSS semantics), so "16/24" is 24 * 16px.
    check parseTypeSpec("16/24") ==
      TypeSpec(fontSize: "16px", lineHeight: "384px", weight: "")
    check parseTypeSpec("16/1.5") ==
      TypeSpec(fontSize: "16px", lineHeight: "24px", weight: "")
    check parseTypeSpec("16px/1.5") ==
      TypeSpec(fontSize: "16px", lineHeight: "24px", weight: "")
    check parseTypeSpec("18px/26px/bold") ==
      TypeSpec(fontSize: "18px", lineHeight: "26px", weight: "bold")
    check expandTypeSpec("28px/36px/700") == @[
      ("font-size", "28px"), ("line-height", "36px"),
      ("font-weight", "700")]
    check expandTypeSpec("16px/24px") == @[
      ("font-size", "16px"), ("line-height", "24px")]
    check parseTypeSpec("16px/150%") ==
      TypeSpec(fontSize: "16px", lineHeight: "24px", weight: "")
    for bad in ["16px", "16px/24px/700/x", "big/24px", "16px/tall",
        "16px/24px/heavy", "16px/24px/50", "16px/24px/1000"]:
      expect StyleError:
        discard parseTypeSpec(bad)

suite "colour syntax edges":
  # Each check below pins one accepted form or one refusal of the
  # colour grammar documented on `parseColor`; the conversions are
  # checked against the CSS Color 4 definitions they implement.
  test "hex short forms expand each digit, alpha included":
    # rule: R-CSS-12
    # `#rgba`'s alpha digit doubles like the others: `f` is fully
    # opaque, so `#000f` is plain black and `#0008` is 0x88/255.
    check normaliseColor("#000f") == "#000000"
    check emitColorDecls("color", "#0008", "#ffffff") ==
      @[("color", "#777777"), ("color", "rgba(0,0,0,.53)")]
    check emitColorDecls("color", "#00000088", "#ffffff") ==
      emitColorDecls("color", "#0008", "#ffffff")

  test "rgb() channels round, and stay within range":
    # rule: R-CSS-12
    check normaliseColor("rgb(127.6,0,0)") == "#800000"
    check normaliseColor("rgb(0,0,127.4)") == "#00007f"
    check normaliseColor("rgb(255,255,255)") == "#ffffff"
    check normaliseColor("rgb(100%,50%,0%)") == "#ff8000"
    for bad in ["rgb(256,0,0)", "rgb(255.6,0,0)", "rgb(-1,0,0)",
        "rgb(101%,0,0)", "rgb(0,100.5%,0)", "rgb(0,0,-1%)"]:
      expect StyleError:
        discard parseColor(bad)

  test "an alpha is a fraction or a percentage within 0..1":
    # rule: R-CSS-12
    check parseColor("rgba(0,0,0,50%)").toRgba() == "rgba(0,0,0,.5)"
    check parseColor("rgba(0,0,0,100%)").a == 1.0
    check normaliseColor("rgba(0,0,0,100%)") == "#000000"
    for bad in ["rgba(0,0,0,1.5)", "rgba(0,0,0,150%)", "rgba(0,0,0,-.1)",
        "hsla(0,100%,50%,2)"]:
      expect StyleError:
        discard parseColor(bad)

  test "a function needs its closing parenthesis":
    # rule: R-CSS-12
    for bad in ["rgb(10,20,30", "rgba(0,0,0,.5", "hsl(0,100%,50%"]:
      expect StyleError:
        discard parseColor(bad)

  test "hsl() hue wraps, saturation and lightness are bounded percentages":
    # rule: R-CSS-12
    check normaliseColor("hsl(480,100%,50%)") == normaliseColor(
      "hsl(120,100%,50%)")
    check normaliseColor("hsl(480,100%,50%)") == "#00ff00"
    check normaliseColor("hsl(-120,100%,50%)") == "#0000ff"
    check normaliseColor("hsl(360,100%,50%)") == "#ff0000"
    check normaliseColor("hsl(180,100%,50%)") == "#00ffff"
    check normaliseColor("hsl(0,0%,100%)") == "#ffffff"
    # hsl() takes exactly three components, hsla() exactly four, and
    # saturation and lightness are percentages in 0..100%.
    for bad in ["hsl(0,100%,50%,1)", "hsla(0,100%,50%)", "hsl(0,100,50)",
        "hsl(0,100%,50)", "hsl(0,150%,50%)", "hsl(0,100%,101%)",
        "hsl(0,-1%,50%)"]:
      expect StyleError:
        discard parseColor(bad)

  test "oklch() takes a bounded lightness, degrees and an alpha":
    # rule: R-CSS-12
    check normaliseColor("oklch(0.7 0.1 120deg)") ==
      normaliseColor("oklch(0.7 0.1 120)")
    check normaliseColor("oklch(70% 0.1 120)") ==
      normaliseColor("oklch(0.7 0.1 120)")
    # The alpha after `/` makes the colour translucent.
    let half = parseColor("oklch(0 0 0 / 0.5)")
    check half.a == 0.5
    check emitColorDecls("color", "oklch(0 0 0 / 50%)", "#ffffff") ==
      @[("color", "#7f7f7f"), ("color", "rgba(0,0,0,.5)")]
    for bad in ["oklch(1.5 0 0)", "oklch(101% 0 0)", "oklch(-0.1 0 0)",
        "oklch(0.5 -0.1 0)", "oklch(0.5 0.1)"]:
      expect StyleError:
        discard parseColor(bad)
    # oklch() has no comma form: the error says how to write it.
    try:
      discard parseColor("oklch(0.5, 0.1, 20)")
      fail()
    except StyleError as e:
      check "space-separated" in e.msg

  test "rgbToOklch inverts the oklch() parser":
    # rule: R-CSS-12
    # Every colour on a 17-step grid, and every grey, comes back to the
    # same hex through its OKLCH coordinates.
    var checked = 0
    var mismatched: seq[string] = @[]
    proc roundTrip(c: Rgba) =
      let (l, ch, h) = rgbToOklch(c)
      let back = parseColor("oklch(" & $l & " " & $ch & " " & $h & ")")
      inc checked
      if back.toHex() != c.toHex():
        mismatched.add(c.toHex() & " -> " & back.toHex())
    for r in countup(0, 255, 17):
      for g in countup(0, 255, 17):
        for b in countup(0, 255, 17):
          roundTrip(Rgba(r: r, g: g, b: b, a: 1.0))
    for v in 0 .. 255:
      roundTrip(Rgba(r: v, g: v, b: v, a: 1.0))
    check checked == 16 * 16 * 16 + 256
    check mismatched.len == 0
    if mismatched.len > 0:
      checkpoint mismatched[0 ..< min(5, mismatched.len)].join(", ")
    # The CSS Color 4 coordinates of sRGB blue: hue in 0..360 degrees.
    let blue = rgbToOklch(parseColor("#0000ff"))
    check abs(blue.l - 0.452) < 0.001
    check abs(blue.c - 0.313) < 0.001
    check abs(blue.h - 264.052) < 0.01

  test "darkerStep lowers OKLCH lightness by one step":
    # rule: R-TBL-09
    for colour in ["#ffffff", "#336699", "#1f6feb", "#e0e0e0"]:
      let before = rgbToOklch(parseColor(colour)).l
      let after = rgbToOklch(parseColor(darkerStep(colour))).l
      check abs((before - after) - colourStep) < 0.01
    check colourStep == 0.1

  test "invertLightness answers each colour for itself":
    # rule: R-DRK-04
    # Colours that differ only in one channel invert differently, in
    # any order, however often they are asked.
    let black = invertLightness(parseColor("#000000"))
    let blue = invertLightness(parseColor("#0000ff"))
    let green = invertLightness(parseColor("#00ff00"))
    check black.toHex() == "#ffffff"
    check blue.toHex() != black.toHex()
    check green.toHex() != black.toHex()
    check green.toHex() != blue.toHex()
    check invertLightness(parseColor("#0000ff")) == blue
    check invertLightness(parseColor("#000000")) == black
