# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/theme.rs (tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.color import parse_hex, Color
from rune_motion.oklab import srgb_decode
from rune_core.theme import *


def test_srgb_overlay_matches_browser_pixel() raises:
    var bg = parse_hex("#161616").value()
    var c = srgb_equivalent(parse_hex("#ffffff0f").value(), bg)
    # Browser: a*255 + (1 - a)*22 in sRGB bytes, a = 15/255.
    var a: Float32 = 15.0 / 255.0
    var want = srgb_decode((a * 255.0 + (1.0 - a) * 22.0) / 255.0)
    var got = c.a * c.r + (1.0 - c.a) * bg.r
    assert_true(abs(got - want) < 1e-4)


def test_for_blend_is_identity_when_blending_srgb() raises:
    var bg = parse_hex("#161616").value()
    var c = parse_hex("#ffffff0f").value()
    assert_true(for_blend(c, bg, True) == c)
    assert_true(for_blend(c, bg, False) == srgb_equivalent(c, bg))
    # opaque and fully transparent colours never change
    assert_true(srgb_equivalent(Color.WHITE(), bg) == Color.WHITE())
    assert_true(srgb_equivalent(Color.TRANSPARENT(), bg) == Color.TRANSPARENT())


def S(k: String, v: String) -> StrEntry:
    return StrEntry(k, Optional[String](v))


def SN(k: String) -> StrEntry:
    return StrEntry(k, Optional[String]())


def N(k: String, v: Float64) -> NumEntry:
    return NumEntry(k, Optional[Float64](v))


def NN(k: String) -> NumEntry:
    return NumEntry(k, Optional[Float64]())


def test_build_theme_resolves_palette_and_tokens() raises:
    # { "name": "Demo", "blend": {"mode":"srgb","over":"bg"}, "palette": {ink: #111111, ink: #222222, bad: "nope"},
    #   "dark": {bg: "ink", fg: "#ffffff", ignored: 12}, "numbers": {radius: 8} }
    var palette = List[StrEntry]()
    palette.append(S("ink", "#111111"))
    palette.append(S("ink", "#222222"))
    palette.append(S("bad", "nope"))
    var tokens = List[StrEntry]()
    tokens.append(S("bg", "ink"))
    tokens.append(S("fg", "#ffffff"))
    tokens.append(SN("ignored"))
    var numbers = List[NumEntry]()
    numbers.append(N("radius", 8.0))
    var t = build_theme(
        Optional[String]("Demo"), Optional[String]("srgb"), Optional[String]("bg"),
        Optional[List[StrEntry]](palette^), tokens, Optional[List[NumEntry]](numbers^), True,
    )
    assert_equal(t.name, "Demo")
    assert_true(t.authored("bg").value() == parse_hex("#222222").value())
    assert_true(t.authored("fg").value() == parse_hex("#ffffff").value())
    assert_equal(t.num("radius"), 8.0)
    assert_true(not t.authored("bad"))
    assert_true(not t.authored("ignored"))
    # blend.over = bg, so a translucent token re-solves only in linear-light blending
    _ = parse_hex("#ffffff0f").value()
    assert_true(t.alpha(Color.WHITE(), 15.0 / 255.0, False).a != 15.0 / 255.0)


def test_duplicate_keys_keep_last_entry_before_validation() raises:
    var palette = List[StrEntry]()
    palette.append(S("base", "#111111"))
    palette.append(S("kept", "#333333"))
    palette.append(SN("kept"))  # "kept": 0 removes the earlier duplicate
    var tokens = List[StrEntry]()
    tokens.append(S("bg", "missing"))
    tokens.append(S("bg", "#ffffff"))
    tokens.append(S("base", "#222222"))
    tokens.append(SN("base"))  # "base": 12
    tokens.append(S("overridden", "missing"))
    tokens.append(SN("overridden"))  # 99
    tokens.append(S("cleared", "#444444"))
    tokens.append(SN("cleared"))  # null
    var numbers = List[NumEntry]()
    numbers.append(NN("radius"))  # "bad"
    numbers.append(N("radius", 12.0))
    numbers.append(N("dropped", 4.0))
    numbers.append(NN("dropped"))  # "nope"
    var t = build_theme(
        None, None, None, Optional[List[StrEntry]](palette^), tokens, Optional[List[NumEntry]](numbers^), True
    )
    assert_true(t.authored("bg").value() == parse_hex("#ffffff").value())
    assert_true(t.authored("base").value() == parse_hex("#111111").value())
    assert_true(not t.authored("kept"))
    assert_true(not t.authored("overridden"))
    assert_true(not t.authored("cleared"))
    assert_equal(t.num("radius"), 12.0)
    assert_true(not t.numbers.get("dropped"))
    assert_equal(t.name, "theme")


def test_errors_name_the_token() raises:
    var tokens = List[StrEntry]()
    tokens.append(S("bg", "nowhere"))
    var failed = False
    try:
        _ = build_theme(None, None, None, None, tokens, None, False)
    except e:
        failed = True
        assert_equal(String(e), 'theme: unknown colour "nowhere" (token bg)')
    assert_true(failed)
    var ok = List[StrEntry]()
    ok.append(S("surface-bg", "#000000"))
    ok.append(S("surface-fg", "#ffffff"))
    var t = build_theme(None, None, None, None, ok, None, False)
    var msg = String("")
    try:
        _ = t.color("text-bg")
    except e:
        msg = String(e)
    assert_equal(msg, 'theme theme has no colour text-bg; similar: [surface-bg]')
    msg = String("")
    try:
        _ = t.num("missing")
    except e:
        msg = String(e)
    assert_equal(msg, "theme theme has no number missing")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
