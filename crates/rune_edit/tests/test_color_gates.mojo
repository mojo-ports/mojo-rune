# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/color_tests.rs
# (allow_marks_code_block_and_secure_gate_color). The colour gates for disallowed marks, code
# blocks and secure fields are checked through the public mark, paste and active_color helpers.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_edit.html_export import Block, BlockKind
from rune_edit.html_parse import from_html_with_color, paste_html
from rune_edit.mark_ops import active_color, set_color, set_mark, toggle_mark
from rune_edit.marks import MARK_BOLD, MARK_COLOR, MARK_LINK, Mark, MarkRange
from rune_edit.rich_document import RichEdit


def _color_ranges(e: RichEdit) -> List[Tuple[Int, Int, String]]:
    var out = List[Tuple[Int, Int, String]]()
    for i in range(len(e.marks)):
        if e.marks[i].mark.kind == MARK_COLOR:
            out.append((e.marks[i].start, e.marks[i].end, e.marks[i].mark.value.copy()))
    return out^


def test_allow_marks_code_block_and_secure_gate_color() raises:
    # Disallowing Mark::Color strips existing colours, blocks set_color/set_mark/toggle_mark/paste.
    var e = from_html_with_color(String('<p><span style="color:#ff0000"><b>red</b></span></p>'))
    var first = _color_ranges(e)
    assert_equal(len(first), 1)
    assert_equal(first[0][0], 0)
    assert_equal(first[0][1], 3)
    assert_true(first[0][2] == String("#ff0000"))

    var keep = List[Mark]()
    keep.append(Mark(MARK_BOLD, String("")))
    keep.append(Mark(MARK_LINK, String("")))
    e.allow_marks(keep)
    assert_false(e.allows_mark(Mark(MARK_COLOR, String(""))))
    assert_false(e.allows_mark(Mark(MARK_COLOR, String("#ff0000"))))
    assert_equal(len(_color_ranges(e)), 0)
    assert_equal(len(e.marks), 1)
    assert_equal(e.marks[0].start, 0)
    assert_equal(e.marks[0].end, 3)
    assert_true(e.marks[0].mark.kind == MARK_BOLD)

    e.set_selection(0, 3)
    set_color(e, Optional[String](String("#00ff00")))
    set_mark(e, Mark(MARK_COLOR, String("#00ff00")))
    toggle_mark(e, Mark(MARK_COLOR, String("#00ff00")))
    var colour_marks = List[MarkRange]()
    colour_marks.append(MarkRange(0, 3, Mark(MARK_COLOR, String("#00ff00"))))
    e.set_marks(colour_marks^)
    assert_equal(len(_color_ranges(e)), 0)

    e.set_caret(3)
    paste_html(e, String('<span style="color:#1a73e8"> blue</span>'), String(" blue"))
    assert_true(e.text == String("red blue"))
    assert_equal(len(_color_ranges(e)), 0)

    # Allowing Mark::Color("") permits any colour.
    var any_colour = List[Mark]()
    any_colour.append(Mark(MARK_COLOR, String("")))
    var allowed = RichEdit(String("hi")).rich_on()
    allowed.allow_marks(any_colour)
    assert_true(allowed.allows_mark(Mark(MARK_COLOR, String("#123456"))))
    allowed.set_selection(0, 2)
    set_color(allowed, Optional[String](String("#123456")))
    assert_true(active_color(allowed).value() == String("#123456"))

    # Code blocks strip colour and report no active_color.
    var code = RichEdit(String("let x = 1;")).rich_on()
    code.allow_color(True)
    code.set_selection(0, 3)
    set_color(code, Optional[String](String("#ff0000")))
    var code_blocks = List[Block]()
    code_blocks.append(Block(BlockKind.Code, 0))
    code.set_blocks(code_blocks)
    assert_equal(len(_color_ranges(code)), 0)
    code.set_caret(3)
    set_color(code, Optional[String](String("#00ff00")))
    assert_false(active_color(code).__bool__())

    # Secure fields ignore colour.
    var sec = RichEdit(String("secret")).rich_on()
    sec.set_secure(True)
    sec.allow_color(True)
    sec.set_selection(0, 6)
    set_color(sec, Optional[String](String("#ff0000")))
    assert_equal(len(sec.marks), 0)
    assert_false(active_color(sec).__bool__())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
