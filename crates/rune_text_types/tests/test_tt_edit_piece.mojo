from std.testing import TestSuite, assert_equal
from rune_text_types.tt_direction import Flow
from rune_text_types.tt_edit_piece import EditPiece, IsolateRange


def test_whole_piece_preserves_coordinates() raises:
    var piece = EditPiece.whole(Flow.Ltr)
    assert_equal(piece.shaped(17), UInt(17))
    assert_equal(piece.content(29), UInt(29))


def test_window_clamps_content_before_shaping_and_maps_isolates() raises:
    var isolates: List[IsolateRange] = [(UInt32(2), UInt32(5))]
    var piece = EditPiece.window(100, 110, Flow.Rtl, isolates^)
    assert_equal(piece.shaped(99), UInt(0))
    assert_equal(piece.shaped(102), UInt(2))
    assert_equal(piece.shaped(105), UInt(11))
    assert_equal(piece.shaped(110), UInt(16))
    assert_equal(piece.shaped(111), UInt(16))
    assert_equal(piece.content(7), UInt(104))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
