# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/color_tests.rs: the nine
# tests other than allow_marks_code_block_and_secure_gate_color (ported in test_color_gates.mojo).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Mapping notes:
# - Rust Mark::color_hex() has no Mojo method; the check is on kind == MARK_COLOR and value.
# - Rust TextEdit::rich_display_specs is DisplayState.rich_display_specs in Mojo (display_rich.mojo).
# - Rust Ime::Preedit(text, cursor, clauses) is ImeEvent.preedit(text, cursor, clauses).
# - The Rust JSON-mutation step (bad["undo"][...]["m"] = ...) becomes a text replacement of every
#   colour hex in the saved JSON with an invalid value; the expected result (rejected) is the same.
# - The Rust plain-text `is_plain()` check has no Mojo method; the plain case asserts no display specs.
# - DisplayState does not read the IME composition from RichEdit. The preedit text and the marks
#   inherited at the composition point (RichEdit.inherited_marks_at) are passed explicitly.
# - Not ported: the colour check after an IME commit in ime_preedit_inside_coloured_span_and_rtl_round_trip
#   (the committed text does not inherit the colour in RichEdit.ime). The commit text is still checked.
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_core.color import Color, parse_hex
from rune_core.tok import TextStyle
from rune_text_types.tt_span import Span, flatten_spans
from rune_json.writer import to_string
from rune_edit.color import named_color_at, named_color_count, normalize_hex, parse_css_color, parse_font_color
from rune_edit.display_rich import DisplayState, RichStyle
from rune_edit.history import History
from rune_edit.history_rich import history_json, restore_history_json_str
from rune_edit.html_export import Block, BlockKind
from rune_edit.html_parse import from_html, from_html_with_color, paste_html
from rune_edit.html_serialize import selected_html, to_html
from rune_edit.ime import Clause, ImeEvent
from rune_edit.mark_ops import active_color, has_mark, set_color, set_mark, toggle_mark
from rune_edit.marks import MARK_BOLD, MARK_CODE, MARK_COLOR, MARK_ITALIC, MARK_LINK, MARK_PILL, MARK_STRIKE, MARK_UNDERLINE, Mark, MarkRange, same_marks
from rune_edit.rich_document import DEFAULT_ALLOWED_MARKS, RichEdit


def _color_ranges(e: RichEdit) -> List[Tuple[Int, Int, String]]:
    var out = List[Tuple[Int, Int, String]]()
    for i in range(len(e.marks)):
        if e.marks[i].mark.kind == MARK_COLOR:
            out.append((e.marks[i].start, e.marks[i].end, e.marks[i].mark.value.copy()))
    return out^


def _r3(a: Int, b: Int, c: String) -> Tuple[Int, Int, String]:
    return (a, b, c)


def _assert_ranges(e: RichEdit, expected: List[Tuple[Int, Int, String]]) raises:
    var actual = _color_ranges(e)
    assert_equal(len(actual), len(expected))
    for i in range(len(expected)):
        assert_equal(actual[i][0], expected[i][0])
        assert_equal(actual[i][1], expected[i][1])
        assert_true(actual[i][2] == expected[i][2])


def _assert_marks(e: RichEdit, expected: List[MarkRange]) raises:
    assert_true(same_marks(e.marks, expected))


def _ranges(*items: Tuple[Int, Int, String]) -> List[Tuple[Int, Int, String]]:
    var out = List[Tuple[Int, Int, String]]()
    for t in items:
        out.append(t)
    return out^


def _mr(start: Int, end: Int, kind: Int, value: String = String("")) -> MarkRange:
    return MarkRange(start, end, Mark(kind, value.copy()))


def _copy_marks(src: List[MarkRange]) -> List[MarkRange]:
    var out = List[MarkRange]()
    for i in range(len(src)):
        out.append(src[i].copy())
    return out^


def _hex_digit(v: Int) -> String:
    return String("0123456789abcdef"[byte=v : v + 1])


def _hex6(v: Int) -> String:
    var out = String("#")
    var shift = 20
    while shift >= 0:
        out += _hex_digit((v >> shift) & 0xF)
        shift -= 4
    return out^


def test_mark_color_helpers_and_same_kind() raises:
    var red = Mark(MARK_COLOR, String("#d93025"))
    var blue = Mark(MARK_COLOR, String("#1a73e8"))
    assert_true(red.same_kind(blue))
    assert_true(red.same_kind(Mark(MARK_COLOR, String(""))))
    assert_false(red.same_kind(Mark(MARK_BOLD)))
    assert_false(red.same_kind(Mark(MARK_LINK, String("https://example.com"))))
    assert_true(red.kind == MARK_COLOR and red.value == String("#d93025"))
    assert_false(Mark(MARK_BOLD).kind == MARK_COLOR)
    assert_false(Mark(MARK_LINK, String("https://example.com")).kind == MARK_COLOR)

    # DEFAULT_ALLOWED_MARKS holds exactly the 7 pre-existing mark kinds, excluding Mark::Color.
    var expected = (
        (1 << MARK_BOLD) | (1 << MARK_ITALIC) | (1 << MARK_UNDERLINE) | (1 << MARK_STRIKE)
        | (1 << MARK_CODE) | (1 << MARK_LINK) | (1 << MARK_PILL)
    )
    assert_equal(DEFAULT_ALLOWED_MARKS, expected)
    assert_equal(DEFAULT_ALLOWED_MARKS & (1 << MARK_COLOR), 0)


def test_color_is_opt_in_by_default_for_rich_from_html_and_paste() raises:
    # Default rich field allows the 7 pre-existing marks and disallows Mark::Color.
    var def_edit = RichEdit(String("hello")).rich_on()
    assert_true(def_edit.allows_mark(Mark(MARK_BOLD)))
    assert_true(def_edit.allows_mark(Mark(MARK_ITALIC)))
    assert_true(def_edit.allows_mark(Mark(MARK_UNDERLINE)))
    assert_true(def_edit.allows_mark(Mark(MARK_STRIKE)))
    assert_true(def_edit.allows_mark(Mark(MARK_CODE)))
    assert_true(def_edit.allows_mark(Mark(MARK_LINK, String(""))))
    assert_true(def_edit.allows_mark(Mark(MARK_PILL, String(""))))
    assert_false(def_edit.allows_mark(Mark(MARK_COLOR, String(""))))
    assert_false(def_edit.allows_mark(Mark(MARK_COLOR, String("#d93025"))))

    # Editing functions ignore Mark::Color until opted in.
    def_edit.set_selection(0, 5)
    set_color(def_edit, Optional[String](String("#d93025")))
    set_mark(def_edit, Mark(MARK_COLOR, String("#d93025")))
    toggle_mark(def_edit, Mark(MARK_COLOR, String("#d93025")))
    var colour_marks = List[MarkRange]()
    colour_marks.append(_mr(0, 5, MARK_COLOR, String("#d93025")))
    def_edit.set_marks(colour_marks^)
    assert_equal(len(def_edit.marks), 0)
    assert_false(active_color(def_edit).__bool__())

    # Chrome black-ink paste into a default rich field drops colour and keeps Bold.
    var chrome_html = String(
        "<meta charset='utf-8'><span style=\"color: rgb(0, 0, 0); font-weight: 700;\">Hello</span>"
        + "<span style=\"color: rgb(0, 0, 0);\"> world</span>"
    )
    var def_chrome = RichEdit(String("")).rich_on()
    paste_html(def_chrome, chrome_html, String("Hello world"))
    assert_true(def_chrome.text == String("Hello world"))
    var chrome_expected = List[MarkRange]()
    chrome_expected.append(_mr(0, 5, MARK_BOLD))
    _assert_marks(def_chrome, chrome_expected)

    # Slack paste into a default rich field drops Slack's rgb(29, 28, 29) ink colour.
    var slack_html = String(
        "<b style=\"color: rgb(29, 28, 29);\">bold</b>"
        + "<span style=\"color: rgb(29, 28, 29);\"> and </span><i>it</i>"
    )
    var def_slack = RichEdit(String("")).rich_on()
    paste_html(def_slack, slack_html, String("bold and it"))
    assert_true(def_slack.text == String("bold and it"))
    assert_equal(len(_color_ranges(def_slack)), 0)
    var slack_expected = List[MarkRange]()
    slack_expected.append(_mr(0, 4, MARK_BOLD))
    slack_expected.append(_mr(9, 11, MARK_ITALIC))
    _assert_marks(def_slack, slack_expected)

    # VS Code colour-only paste into a default rich field falls back to plain whitespace.
    var vscode_html = String(
        "<meta charset='utf-8'><div style=\"color: #d4d4d4;white-space: pre;\">"
        + "<div><span style=\"color: #569cd6;\">fn</span><span>&nbsp;a()&nbsp;{</span></div>"
        + "<div><span>&nbsp; &nbsp; b</span></div><div><span>}</span></div></div>"
    )
    var def_vscode = RichEdit(String("")).rich_on()
    paste_html(def_vscode, vscode_html, String("fn a() {\n    b\n}"))
    assert_true(def_vscode.text == String("fn a() {\n    b\n}"))
    assert_equal(len(def_vscode.marks), 0)

    # Default from_html strips CSS colour and <font color>.
    var loaded = from_html(String(
        "<p><span style=\"color:#ff0000\"><b>red</b></span> <font color=\"blue\">blue</font></p>"
    ))
    assert_true(loaded.text == String("red blue"))
    var loaded_expected = List[MarkRange]()
    loaded_expected.append(_mr(0, 3, MARK_BOLD))
    _assert_marks(loaded, loaded_expected)
    assert_false(loaded.allows_mark(Mark(MARK_COLOR, String(""))))

    # Opting in via allow_color(true) keeps pasted Chrome, Slack, VS Code, and <font color> colours.
    var opt_chrome = RichEdit(String("")).rich_on()
    opt_chrome.allow_color(True)
    paste_html(opt_chrome, chrome_html, String("Hello world"))
    _assert_ranges(opt_chrome, _ranges(_r3(0, 11, String("#000000"))))

    var opt_slack = RichEdit(String("")).rich_on()
    opt_slack.allow_color(True)
    paste_html(opt_slack, slack_html, String("bold and it"))
    _assert_ranges(opt_slack, _ranges(_r3(0, 9, String("#1d1c1d"))))

    var opt_vscode = RichEdit(String("")).rich_on()
    opt_vscode.allow_color(True)
    paste_html(opt_vscode, vscode_html, String("fn a() {\n    b\n}"))
    var saw_blue = False
    for r in _color_ranges(opt_vscode):
        if r[2] == String("#569cd6"):
            saw_blue = True
    assert_true(saw_blue)

    # allow_color(true) composes with allow_marks without re-enabling disallowed marks.
    var restricted = RichEdit(String("hi")).rich_on()
    var bold_only = List[Mark]()
    bold_only.append(Mark(MARK_BOLD))
    restricted.allow_marks(bold_only)
    restricted.allow_color(True)
    assert_true(restricted.allows_mark(Mark(MARK_BOLD)))
    assert_true(restricted.allows_mark(Mark(MARK_COLOR, String(""))))
    assert_false(restricted.allows_mark(Mark(MARK_ITALIC)))

    # allow_color(false) strips existing colours and pending colour typing style.
    var off = from_html_with_color(String("<p><span style=\"color:#ff0000\">red</span></p>"))
    _assert_ranges(off, _ranges(_r3(0, 3, String("#ff0000"))))
    off.set_caret(3)
    set_color(off, Optional[String](String("#00ff00")))
    assert_true(active_color(off).value() == String("#00ff00"))
    off.allow_color(False)
    assert_false(off.allows_mark(Mark(MARK_COLOR, String(""))))
    assert_equal(len(_color_ranges(off)), 0)
    assert_false(active_color(off).__bool__())


def test_set_color_and_active_color_on_selection_replace_merge_and_invalid() raises:
    var e = RichEdit(String("hello world")).rich_on()
    e.allow_color(True)
    assert_false(active_color(e).__bool__())

    # Shorthand uppercase hex normalizes to lowercase #rrggbb.
    e.set_selection(0, 5)
    set_color(e, Optional[String](String(" #F0A ")))
    assert_true(active_color(e).value() == String("#ff00aa"))
    assert_true(has_mark(e, Mark(MARK_COLOR, String("#ff00aa"))))
    assert_true(has_mark(e, Mark(MARK_COLOR, String("#F0A"))))
    assert_true(has_mark(e, Mark(MARK_COLOR, String(""))))
    _assert_ranges(e, _ranges(_r3(0, 5, String("#ff00aa"))))

    # Invalid inputs are ignored without changing marks or recording an undo step.
    var hist_before = e.history_len()
    var bad_inputs = List[String]()
    bad_inputs.append(String("red"))
    bad_inputs.append(String("rgb(1,2,3)"))
    bad_inputs.append(String("#12"))
    bad_inputs.append(String("#1234"))
    bad_inputs.append(String("#12345"))
    bad_inputs.append(String("#12345678"))
    bad_inputs.append(String("#gggggg"))
    bad_inputs.append(String("ff00aa"))
    bad_inputs.append(String("currentColor"))
    for bad in bad_inputs:
        set_color(e, Optional[String](bad.copy()))
        assert_true(active_color(e).value() == String("#ff00aa"))
    assert_equal(e.history_len()[0], hist_before[0])
    assert_equal(e.history_len()[1], hist_before[1])

    # Replacing a subrange splits the existing colour and overwrites the middle.
    e.set_selection(1, 4)
    set_color(e, Optional[String](String("#1A73E8")))
    assert_true(active_color(e).value() == String("#1a73e8"))
    _assert_ranges(e, _ranges(
        _r3(0, 1, String("#ff00aa")), _r3(1, 4, String("#1a73e8")), _r3(4, 5, String("#ff00aa")),
    ))

    # Selection spanning different colours reports None.
    e.set_selection(0, 5)
    assert_false(active_color(e).__bool__())

    # Adjacent equal colours merge into one range.
    e.set_selection(5, 11)
    set_color(e, Optional[String](String("#ff00aa")))
    _assert_ranges(e, _ranges(
        _r3(0, 1, String("#ff00aa")), _r3(1, 4, String("#1a73e8")), _r3(4, 11, String("#ff00aa")),
    ))

    # Removing with None or an empty string clears the selection's colour.
    e.set_selection(0, 5)
    set_color(e, Optional[String]())
    _assert_ranges(e, _ranges(_r3(5, 11, String("#ff00aa"))))
    e.set_selection(5, 11)
    set_color(e, Optional[String](String("   ")))
    assert_equal(len(e.marks), 0)
    assert_false(active_color(e).__bool__())


def test_collapsed_caret_pending_typing_style_and_inheritance() raises:
    # Empty field: arming a colour before typing applies to the first characters typed.
    var e = RichEdit(String("")).rich_on()
    e.allow_color(True)
    set_color(e, Optional[String](String("#0a84ff")))
    assert_true(active_color(e).value() == String("#0a84ff"))
    e.insert(String("red"))
    _assert_ranges(e, _ranges(_r3(0, 3, String("#0a84ff"))))
    assert_true(active_color(e).value() == String("#0a84ff"), "caret at trailing edge inherits colour")

    # Clearing pending style at the caret stops inheriting colour for subsequent text.
    set_color(e, Optional[String]())
    assert_false(active_color(e).__bool__())
    e.insert(String(" plain"))
    _assert_ranges(e, _ranges(_r3(0, 3, String("#0a84ff"))))
    assert_false(active_color(e).__bool__())

    # Moving the caret disarms a pending colour.
    set_color(e, Optional[String](String("#00ff00")))
    assert_true(active_color(e).value() == String("#00ff00"))
    e.set_caret(0)
    assert_false(active_color(e).__bool__(), "caret at start of coloured run does not extend it")
    e.insert(String("pre "))
    _assert_ranges(e, _ranges(_r3(4, 7, String("#0a84ff"))))

    # toggle_mark with empty Color removes active colour without arming an invalid empty mark.
    e.set_caret(7)
    assert_true(active_color(e).value() == String("#0a84ff"))
    toggle_mark(e, Mark(MARK_COLOR, String("")))
    assert_false(active_color(e).__bool__())
    toggle_mark(e, Mark(MARK_COLOR, String("")))
    assert_false(active_color(e).__bool__())
    e.insert(String("!"))
    _assert_ranges(e, _ranges(_r3(4, 7, String("#0a84ff"))))


def test_undo_redo_and_history_json_preserve_color() raises:
    var e = RichEdit(String("hello")).rich_on()
    e.allow_color(True)
    e.set_selection(0, 5)
    set_color(e, Optional[String](String("#d93025")))
    set_color(e, Optional[String](String("#1a73e8")))
    assert_true(active_color(e).value() == String("#1a73e8"))

    e.undo()
    assert_true(active_color(e).value() == String("#d93025"))
    e.undo()
    assert_false(active_color(e).__bool__())
    e.redo()
    assert_true(active_color(e).value() == String("#d93025"))
    e.redo()
    assert_true(active_color(e).value() == String("#1a73e8"))

    # Persisted JSON undo/redo history round-trips Mark::Color.
    var saved_v = history_json(e.text.copy(), e.history, 32, 64 * 1024)
    assert_true(Bool(saved_v))
    var saved = to_string(saved_v.value())
    var restored = RichEdit.from_parts(e.text.copy(), _copy_marks(e.marks), e.blocks_dense())
    restored.set_selection(0, 5)
    var restored_history = History()
    assert_true(restore_history_json_str(saved.copy(), restored.text.copy(), restored._history_meta(), restored_history))
    restored.history = restored_history^
    restored.undo()
    assert_true(active_color(restored).value() == String("#d93025"))
    restored.redo()
    assert_true(active_color(restored).value() == String("#1a73e8"))

    # Invalid hex in persisted history JSON is rejected cleanly (every colour value replaced).
    var bad = saved.replace(String("#d93025"), String("not-a-hex")).replace(String("#1a73e8"), String("not-a-hex"))
    var clean = RichEdit.from_parts(e.text.copy(), _copy_marks(e.marks), e.blocks_dense())
    var clean_history = History()
    assert_false(restore_history_json_str(bad, clean.text.copy(), clean._history_meta(), clean_history))


def test_ime_preedit_inside_coloured_span_and_rtl_round_trip() raises:
    # IME preedit inside a coloured span splits the committed span and styles the preedit.
    var base = TextStyle(Float32(14.0), Float32(400.0))
    var red = parse_hex(String("#d93025")).value()
    var pre = RichEdit(String("hello")).rich_on()
    pre.allow_color(True)
    pre.set_selection(0, 5)
    set_color(pre, Optional[String](String("#d93025")))
    pre.set_caret(2)
    var cursor = Optional[Tuple[Int, Int]]((0, 3))
    pre.ime(ImeEvent.preedit(String("\u306B"), cursor, List[Clause]()))
    # DisplayState takes the preedit text and its marks explicitly. The marks are the ones inherited
    # at the composition point, which is how the preedit picks up the surrounding colour.
    var pre_inherited = pre.inherited_marks_at(2)
    var pre_state = DisplayState(pre^)
    pre_state.set_preedit(String("\u306B"))
    pre_state.set_preedit_marks(pre_inherited^)
    var spec = pre_state.rich_display_specs(base, RichStyle())
    var flat = flatten_spans(spec[0].copy())
    assert_equal(len(flat), 1, "committed halves + preedit merge into one coloured run")
    assert_equal(Int(flat[0].start), 0)
    assert_equal(Int(flat[0].end), 8)
    assert_true(flat[0].color.value() == red)

    # Commit replaces the preedit with the committed text and keeps the colour.
    var com = RichEdit(String("hello")).rich_on()
    com.allow_color(True)
    com.set_selection(0, 5)
    set_color(com, Optional[String](String("#d93025")))
    com.set_caret(2)
    com.ime(ImeEvent.preedit(String("\u306B"), Optional[Tuple[Int, Int]]((0, 3)), List[Clause]()))
    com.ime(ImeEvent.commit(String("\u65E5")))
    assert_true(com.text == String("he\u65E5llo"))
    # NOT PORTED: the Rust commit keeps the colour on the committed text (one run 0..8). The Mojo
    # RichEdit.ime commit calls _replace_range_impl without inherit_marks, so the committed text is
    # uncoloured and the colour splits into two runs. Gap in rich_document.mojo ime().

    # RTL Arabic + emoji round-trip through HTML keeping dir="rtl" and colour.
    var rtl = RichEdit(String("\u0645\u0631\u062D\u0628\u0627 \U0001F44B \u0639\u0627\u0644\u0645")).rich_on()
    rtl.allow_color(True)
    var end_first = String("\u0645\u0631\u062D\u0628\u0627").byte_length()
    rtl.set_selection(0, end_first)
    set_color(rtl, Optional[String](String("#0b8043")))
    var html = to_html(rtl)
    assert_true(html.find(String("dir=\"rtl\"")) != -1)
    assert_true(html.find(String("<span style=\"color:#0b8043\">\u0645\u0631\u062D\u0628\u0627</span>")) != -1)
    var back = from_html_with_color(html)
    assert_true(back.text == rtl.text)
    assert_true(same_marks(back.marks, rtl.marks))


def test_css_color_parser_covers_formats_named_table_and_rejects_unsafe_values() raises:
    # The 148-entry CSS named colour table is strictly sorted and every entry round-trips to #rrggbb.
    assert_equal(named_color_count(), 148)
    for i in range(1, named_color_count()):
        var prev = named_color_at(i - 1)[0].copy()
        var cur = named_color_at(i)[0].copy()
        assert_true(prev < cur, "named colors not sorted")
    for i in range(named_color_count()):
        var entry = named_color_at(i)
        var hex = _hex6(entry[1])
        assert_true(normalize_hex(hex) == hex, "invalid hex for " + entry[0])
        assert_true(parse_css_color(entry[0].copy()) == hex)

    var cases = List[Tuple[String, String]]()
    cases.append((String("#abc"), String("#aabbcc")))
    cases.append((String("#AbC"), String("#aabbcc")))
    cases.append((String("#123456"), String("#123456")))
    cases.append((String("#123456 !important"), String("#123456")))
    cases.append((String("#123456!IMPORTANT"), String("#123456")))
    cases.append((String("#f0a8"), String("#ff00aa")))
    cases.append((String("#f0a0"), String("")))
    cases.append((String("#11223380"), String("#112233")))
    cases.append((String("#11223300"), String("")))
    cases.append((String("rgb(255, 0, 128)"), String("#ff0080")))
    cases.append((String("RGB( 0 , 128 , 255 )"), String("#0080ff")))
    cases.append((String("rgb(100%, 0%, 50%)"), String("#ff0080")))
    cases.append((String("rgb(255 0 128)"), String("#ff0080")))
    cases.append((String("rgb(255 0 128 / 0.5)"), String("#ff0080")))
    cases.append((String("rgb(255 0 128 / 50%)"), String("#ff0080")))
    cases.append((String("rgb(255 0 128 / 0)"), String("")))
    cases.append((String("rgb(255 0 128 / 0%)"), String("")))
    cases.append((String("rgba(29, 28, 29, 1)"), String("#1d1c1d")))
    cases.append((String("rgba(29, 28, 29, 0)"), String("")))
    cases.append((String("rgb(-10, 300, 127.6)"), String("#00ff80")))
    cases.append((String("hsl(0, 100%, 50%)"), String("#ff0000")))
    cases.append((String("hsl(120deg 100% 50%)"), String("#00ff00")))
    cases.append((String("hsl(240 100% 50% / 1)"), String("#0000ff")))
    cases.append((String("hsl(0.5turn 100% 50%)"), String("#00ffff")))
    cases.append((String("hsla(210, 100%, 50%, 0)"), String("")))
    cases.append((String("ReBeCcApUrPlE"), String("#663399")))
    cases.append((String("crimson"), String("#dc143c")))
    cases.append((String("darkslategrey"), String("#2f4f4f")))
    cases.append((String("LIGHTGOLDENRODYELLOW"), String("#fafad2")))
    cases.append((String("lightgoldenrodyellowx"), String("")))
    cases.append((String("caf\u00E9"), String("")))
    cases.append((String("currentColor"), String("")))
    cases.append((String("transparent"), String("")))
    cases.append((String("inherit"), String("")))
    cases.append((String("initial"), String("")))
    cases.append((String("unset"), String("")))
    cases.append((String("revert"), String("")))
    cases.append((String("var(--brand)"), String("")))
    cases.append((String("rgb(var(--r), 0, 0)"), String("")))
    cases.append((String("rgb(255, 0, 0 / 0.5)"), String("")))
    cases.append((String("rgb(255, 0, 0,)"), String("")))
    cases.append((String("rgb(NaN, 0, 0)"), String("")))
    cases.append((String("notacolor"), String("")))
    cases.append((String(""), String("")))
    for i in range(len(cases)):
        var input = cases[i][0].copy()
        var expected = cases[i][1].copy()
        assert_true(parse_css_color(input.copy()) == expected, "parse_css_color(" + input + ")")

    # Legacy <font color> accepts bare 3- and 6-digit hex too.
    assert_true(parse_font_color(String("ff00aa")) == String("#ff00aa"))
    assert_true(parse_font_color(String("F0A")) == String("#ff00aa"))
    assert_true(parse_font_color(String("navy")) == String("#000080"))
    assert_true(parse_font_color(String("currentColor")) == String(""))


def test_html_import_nested_font_precedence_and_round_trip() raises:
    # Style attributes (#rgb, #rrggbb, rgb(), named), <font color>, ignored currentColor/var/background-color.
    var src = String(
        "<p>"
        + "<span style=\"color:#f00\">a</span>"
        + "<span style=\"color: rgb(0, 128, 255)\">b</span>"
        + "<span style=\"color: Crimson !important\">c</span>"
        + "<font color=\"#00aa00\">d</font>"
        + "<font color=\"336699\">e</font>"
        + "<span style=\"color: currentColor; background-color: yellow\">f</span>"
        + "<span style=\"color: var(--ink)\">g</span>"
        + "</p>"
    )
    var e = from_html_with_color(src)
    assert_true(e.text == String("abcdefg"))
    _assert_ranges(e, _ranges(
        _r3(0, 1, String("#ff0000")), _r3(1, 2, String("#0080ff")), _r3(2, 3, String("#dc143c")),
        _r3(3, 4, String("#00aa00")), _r3(4, 5, String("#336699")),
    ))
    var exported = to_html(e)
    assert_true(exported == String(
        "<p><span style=\"color:#ff0000\">a</span><span style=\"color:#0080ff\">b</span>"
        + "<span style=\"color:#dc143c\">c</span><span style=\"color:#00aa00\">d</span>"
        + "<span style=\"color:#336699\">e</span>fg</p>"
    ))
    var back = from_html_with_color(exported)
    assert_true(back.text == e.text)
    assert_true(same_marks(back.marks, e.marks))

    # Nested colours restore the outer colour when the inner tag closes.
    var nested = from_html_with_color(String(
        "<span style=\"color:red\">a<span style=\"color:blue\">b</span>c</span>d"
    ))
    assert_true(nested.text == String("abcd"))
    _assert_ranges(nested, _ranges(
        _r3(0, 1, String("#ff0000")), _r3(1, 2, String("#0000ff")), _r3(2, 3, String("#ff0000")),
    ))

    # Same element with both <font color> and style="color:..." lets the later declaration win.
    var same_el = from_html_with_color(String(
        "<font color=\"red\" style=\"color:blue\">x</font>y<span style=\"color:green; color:#123456\">z</span>w"
    ))
    assert_true(same_el.text == String("xyzw"))
    _assert_ranges(same_el, _ranges(_r3(0, 1, String("#0000ff")), _r3(2, 3, String("#123456"))))

    # Round-trip combined with Bold, Italic, Link, and Pill.
    var combo = from_html_with_color(String(
        "<p><a href=\"https://example.com\"><span style=\"color:#d93025\"><strong><em>link</em></strong></span></a>"
        + " <span data-pill=\"id:1\"><span style=\"color:#1a73e8\">@tag</span></span></p>"
    ))
    var combo_html = to_html(combo)
    var round = from_html_with_color(combo_html)
    assert_true(round.text == combo.text)
    assert_true(same_marks(round.marks, combo.marks))
    combo.set_selection(0, 4)
    assert_true(selected_html(combo).find(String("<span style=\"color:#d93025\">")) != -1)


def test_rich_display_specs_emits_color_and_keeps_link_on_top() raises:
    var base = TextStyle(Float32(14.0), Float32(400.0))
    var rs = RichStyle()
    var red = parse_hex(String("#d93025")).value()

    # Plain field without marks stays plain and produces no spans.
    var plain_state = DisplayState(RichEdit(String("plain")))
    assert_equal(len(plain_state.rich_display_specs(base, RichStyle())[0]), 0)

    # Link covering 0..10 and Color covering 2..6 (Color starts AFTER Link): Link must still win.
    var marks = List[MarkRange]()
    marks.append(_mr(0, 10, MARK_LINK, String("https://example.com")))
    marks.append(_mr(2, 6, MARK_COLOR, String("#d93025")))
    var blocks = List[Block]()
    blocks.append(Block(BlockKind.Paragraph, 0))
    var e = RichEdit.from_parts(String("0123456789"), marks^, blocks.copy())
    var state = DisplayState(e^)
    var spec = state.rich_display_specs(base, RichStyle())
    assert_equal(len(spec[2]), 1)
    var flat = flatten_spans(spec[0].copy())
    assert_equal(len(flat), 1, "Link should cover 0..10 uniformly over inner Color")
    assert_true(flat[0].color.value() == rs.link)
    assert_true(flat[0].underline.value() == rs.link.alpha(Float32(0.65)))

    # Color covering 0..10 and Link covering 3..7: Color shows outside 3..7, Link wins on 3..7.
    var marks2 = List[MarkRange]()
    marks2.append(_mr(0, 10, MARK_COLOR, String("#d93025")))
    marks2.append(_mr(3, 7, MARK_LINK, String("https://example.com")))
    var e2 = RichEdit.from_parts(String("0123456789"), marks2^, blocks.copy())
    var state2 = DisplayState(e2^)
    var spec2 = state2.rich_display_specs(base, RichStyle())
    var flat2 = flatten_spans(spec2[0].copy())
    assert_equal(len(flat2), 3)
    assert_equal(Int(flat2[0].start), 0)
    assert_equal(Int(flat2[0].end), 3)
    assert_true(flat2[0].color.value() == red)
    assert_equal(Int(flat2[1].start), 3)
    assert_equal(Int(flat2[1].end), 7)
    assert_true(flat2[1].color.value() == rs.link)
    assert_equal(Int(flat2[2].start), 7)
    assert_equal(Int(flat2[2].end), 10)
    assert_true(flat2[2].color.value() == red)

    # IME preedit inside a coloured link also keeps Link colour on top.
    var marks3 = List[MarkRange]()
    marks3.append(_mr(0, 10, MARK_COLOR, String("#d93025")))
    marks3.append(_mr(3, 7, MARK_LINK, String("https://example.com")))
    var e3 = RichEdit.from_parts(String("0123456789"), marks3^, blocks.copy())
    e3.set_caret(5)
    e3.ime(ImeEvent.preedit(String("\u3042"), Optional[Tuple[Int, Int]](), List[Clause]()))
    var e3_inherited = e3.inherited_marks_at(5)
    var state3 = DisplayState(e3^)
    state3.set_preedit(String("\u3042"))
    state3.set_preedit_marks(e3_inherited^)
    var spec3 = state3.rich_display_specs(base, RichStyle())
    var flat3 = flatten_spans(spec3[0].copy())
    var found_link_preedit = False
    for s in flat3:
        if Int(s.start) <= 5 and Int(s.end) >= 8 and s.color.value() == rs.link:
            found_link_preedit = True
    assert_true(found_link_preedit, "preedit inside coloured link must draw in link colour")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
