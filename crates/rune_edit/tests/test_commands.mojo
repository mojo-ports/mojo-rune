# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/commands_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_edit.commands import (
    EditCmd,
    EditCmdKind,
    KeyCommands,
    apply_command,
    apply_command_with_layout,
    apply_commands,
    apply_commands_with_layout,
    from_macos_selector,
)
from rune_edit.layout_motion import CaretStop, EditLayout, LayoutNavigator
from rune_edit.single_line import Key, TextEdit


def _expect(selector: String, kind: EditCmdKind, extend: Bool) raises:
    var parsed = from_macos_selector(selector)
    assert_true(Bool(parsed), "selector should be recognized: " + selector)
    assert_true(parsed.value().kind == kind)
    assert_equal(parsed.value().extend, extend)


def test_maps_standard_appkit_selectors_and_extend_variants() raises:
    _expect("moveForward:", EditCmdKind.MoveForward, False)
    _expect("moveForwardAndModifySelection:", EditCmdKind.MoveForward, True)
    _expect("moveBackward:", EditCmdKind.MoveBackward, False)
    _expect("moveLeft:", EditCmdKind.MoveLeft, False)
    _expect("moveRightAndModifySelection:", EditCmdKind.MoveRight, True)
    _expect("moveUp:", EditCmdKind.MoveUp, False)
    _expect("moveDownAndModifySelection:", EditCmdKind.MoveDown, True)
    _expect("moveWordForward:", EditCmdKind.MoveWordForward, False)
    _expect(
        "moveWordBackwardAndModifySelection:",
        EditCmdKind.MoveWordBackward,
        True,
    )
    _expect("moveWordLeft:", EditCmdKind.MoveWordLeft, False)
    _expect("moveWordRightAndModifySelection:", EditCmdKind.MoveWordRight, True)
    _expect("moveToBeginningOfLine:", EditCmdKind.MoveToBeginningOfLine, False)
    _expect(
        "moveToEndOfLineAndModifySelection:", EditCmdKind.MoveToEndOfLine, True
    )
    _expect("moveToLeftEndOfLine:", EditCmdKind.MoveToLeftEndOfLine, False)
    _expect(
        "moveToRightEndOfLineAndModifySelection:",
        EditCmdKind.MoveToRightEndOfLine,
        True,
    )
    _expect(
        "moveToBeginningOfParagraph:",
        EditCmdKind.MoveToBeginningOfParagraph,
        False,
    )
    _expect(
        "moveToEndOfParagraphAndModifySelection:",
        EditCmdKind.MoveToEndOfParagraph,
        True,
    )
    _expect(
        "moveParagraphForwardAndModifySelection:",
        EditCmdKind.MoveParagraphForward,
        True,
    )
    _expect(
        "moveParagraphBackwardAndModifySelection:",
        EditCmdKind.MoveParagraphBackward,
        True,
    )
    _expect(
        "moveToBeginningOfDocument:",
        EditCmdKind.MoveToBeginningOfDocument,
        False,
    )
    _expect(
        "moveToEndOfDocumentAndModifySelection:",
        EditCmdKind.MoveToEndOfDocument,
        True,
    )
    _expect("pageUp:", EditCmdKind.PageUp, False)
    _expect("pageDownAndModifySelection:", EditCmdKind.PageDown, True)
    _expect("deleteBackward:", EditCmdKind.DeleteBackward, False)
    _expect(
        "deleteBackwardByDecomposingPreviousCharacter:",
        EditCmdKind.DeleteBackward,
        False,
    )
    _expect("deleteForward:", EditCmdKind.DeleteForward, False)
    _expect("deleteWordBackward:", EditCmdKind.DeleteWordBackward, False)
    _expect("deleteWordForward:", EditCmdKind.DeleteWordForward, False)
    _expect(
        "deleteToBeginningOfLine:", EditCmdKind.DeleteToBeginningOfLine, False
    )
    _expect("deleteToEndOfLine:", EditCmdKind.DeleteToEndOfLine, False)
    _expect(
        "deleteToBeginningOfParagraph:",
        EditCmdKind.DeleteToBeginningOfParagraph,
        False,
    )
    _expect(
        "deleteToEndOfParagraph:", EditCmdKind.DeleteToEndOfParagraph, False
    )
    _expect("transpose:", EditCmdKind.Transpose, False)
    _expect("yank:", EditCmdKind.Yank, False)
    _expect("selectAll:", EditCmdKind.SelectAll, False)
    _expect("selectLine:", EditCmdKind.SelectLine, False)
    _expect("selectParagraph:", EditCmdKind.SelectParagraph, False)
    _expect("selectWord:", EditCmdKind.SelectWord, False)
    _expect("insertNewline:", EditCmdKind.InsertNewline, False)
    _expect("insertParagraphSeparator:", EditCmdKind.InsertNewline, False)
    _expect(
        "insertNewlineIgnoringFieldEditor:",
        EditCmdKind.InsertNewlineIgnoringFieldEditor,
        False,
    )
    _expect("insertLineBreak:", EditCmdKind.InsertLineBreak, False)
    _expect("insertTab:", EditCmdKind.InsertTab, False)
    _expect("insertTabIgnoringFieldEditor:", EditCmdKind.InsertTab, False)
    _expect("insertBacktab:", EditCmdKind.InsertBacktab, False)


def test_unknown_selectors_and_batches_preserve_platform_dispatch_state() raises:
    assert_false(Bool(from_macos_selector("")))
    assert_false(Bool(from_macos_selector("noop:")))
    assert_false(Bool(from_macos_selector("cancelOperation:")))
    assert_false(Bool(from_macos_selector("scrollPageUp:")))
    assert_false(Bool(from_macos_selector("scrollToEndOfDocument:")))
    assert_false(Bool(from_macos_selector("moveForward")))
    assert_false(Bool(from_macos_selector("moveParagraphForward:")))
    assert_false(Bool(from_macos_selector("selectWordAndModifySelection:")))
    assert_false(Bool(from_macos_selector("unknownCustomSelector:")))

    var empty = KeyCommands.from_macos_selectors(List[String](["noop:", ""]))
    assert_false(empty.from_selector)
    assert_equal(len(empty.cmds), 0)

    var unknown = KeyCommands.from_macos_selectors(
        List[String](["centerSelectionInVisibleArea:"])
    )
    assert_true(unknown.from_selector)
    assert_equal(len(unknown.cmds), 0)

    var batch = KeyCommands.from_macos_selectors(
        List[String](["moveToBeginningOfLine:", "noop:", "deleteToEndOfLine:"])
    )
    assert_true(batch.from_selector)
    assert_equal(len(batch.cmds), 2)
    assert_true(batch.cmds[0].kind == EditCmdKind.MoveToBeginningOfLine)
    assert_true(batch.cmds[1].kind == EditCmdKind.DeleteToEndOfLine)


def test_word_commands_kill_and_yank_deleted_text() raises:
    var edit = TextEdit("alpha beta gamma")
    var killed = String()
    edit.set_caret(0)
    _ = apply_command(edit, EditCmd(EditCmdKind.MoveWordForward, False), killed)
    assert_equal(edit.focus, 6)
    _ = apply_command(edit, EditCmd(EditCmdKind.MoveWordForward, True), killed)
    assert_equal((edit.anchor, edit.focus), (6, 11))
    _ = apply_command(
        edit, EditCmd(EditCmdKind.MoveWordBackward, False), killed
    )
    assert_equal((edit.anchor, edit.focus), (6, 6))

    _ = apply_command(
        edit, EditCmd(EditCmdKind.DeleteWordForward, False), killed
    )
    assert_equal(edit.text, "alpha gamma")
    assert_equal(killed, "beta ")
    _ = apply_command(edit, EditCmd(EditCmdKind.Yank, False), killed)
    assert_equal(edit.text, "alpha beta gamma")

    edit.set_caret(edit.text.byte_length())
    _ = apply_command(
        edit, EditCmd(EditCmdKind.DeleteWordBackward, False), killed
    )
    assert_equal(edit.text, "alpha beta ")
    assert_equal(killed, "gamma")


def test_line_commands_selection_transpose_and_read_only_guard() raises:
    var edit = TextEdit("first line\nsecond line\nthird")
    var killed = String()
    edit.set_caret(14)
    _ = apply_command(
        edit, EditCmd(EditCmdKind.DeleteToEndOfParagraph, False), killed
    )
    assert_equal(edit.text, "first line\nsec\nthird")
    assert_equal(killed, "ond line")

    _ = apply_command(
        edit, EditCmd(EditCmdKind.DeleteToEndOfParagraph, False), killed
    )
    assert_equal(edit.text, "first line\nsecthird")
    assert_equal(killed, "\n")

    _ = apply_command(
        edit, EditCmd(EditCmdKind.DeleteToBeginningOfLine, False), killed
    )
    assert_equal(edit.text, "first line\nthird")
    assert_equal(killed, "sec")

    edit.set_caret(edit.text.byte_length())
    var read_only = apply_command(
        edit, EditCmd(EditCmdKind.DeleteBackward, False), killed, True
    )
    assert_false(read_only.submit)
    assert_equal(edit.text, "first line\nthird")

    var transposed = TextEdit("abc\nde")
    transposed.set_caret(1)
    _ = apply_command(transposed, EditCmd(EditCmdKind.Transpose, False), killed)
    assert_equal(transposed.text, "bac\nde")
    transposed.set_caret(3)
    _ = apply_command(transposed, EditCmd(EditCmdKind.Transpose, False), killed)
    assert_equal(transposed.text, "bca\nde")


def test_selector_batches_keep_order_and_combine_outcomes() raises:
    var edit = TextEdit("alpha beta")
    var killed = String()
    var commands = KeyCommands.from_macos_selectors(
        List[String](
            [
                "moveToBeginningOfLine:",
                "moveWordForward:",
                "moveWordForwardAndModifySelection:",
            ]
        )
    )
    var outcome = apply_commands(edit, commands.cmds, killed)
    assert_false(outcome.blur)
    assert_false(outcome.submit)
    assert_equal((edit.anchor, edit.focus), (6, 10))

    var enter = apply_command(
        edit, EditCmd(EditCmdKind.InsertNewline, False), killed
    )
    assert_true(enter.submit)


def test_absolute_line_movement_and_paragraph_jumps() raises:
    var edit = TextEdit("one\r\ntwo\nthree")
    var killed = String()
    edit.set_selection(9, 6)
    _ = apply_command(
        edit, EditCmd(EditCmdKind.MoveToBeginningOfLine, False), killed
    )
    assert_equal((edit.anchor, edit.focus), (5, 5))

    edit.set_selection(5, 7)
    _ = apply_command(edit, EditCmd(EditCmdKind.MoveToEndOfLine, False), killed)
    assert_equal((edit.anchor, edit.focus), (8, 8))

    edit.set_caret(5)
    _ = apply_command(
        edit, EditCmd(EditCmdKind.MoveParagraphForward, True), killed
    )
    assert_equal((edit.anchor, edit.focus), (5, 8))
    edit.set_caret(8)
    _ = apply_command(
        edit, EditCmd(EditCmdKind.MoveParagraphForward, False), killed
    )
    assert_equal(edit.focus, 14)


def test_transpose_keeps_grapheme_clusters_intact() raises:
    var edit = TextEdit("a👨‍👩‍👧‍👦b")
    var killed = String()
    edit.set_caret(1)
    _ = apply_command(edit, EditCmd(EditCmdKind.Transpose, False), killed)
    assert_equal(edit.text, "👨‍👩‍👧‍👦ab")

    var line_start = TextEdit("abc\nde")
    line_start.set_caret(4)
    _ = apply_command(line_start, EditCmd(EditCmdKind.Transpose, False), killed)
    assert_equal(line_start.text, "abc\nde")


def test_newline_command_waits_for_active_composition() raises:
    var edit = TextEdit("text")
    var killed = String()
    var outcome = apply_command(
        edit,
        EditCmd(EditCmdKind.InsertNewline, False),
        killed,
        composition_active=True,
    )
    assert_false(outcome.submit)
    assert_equal(edit.text, "text")


def test_platform_word_landing_and_secure_kill_buffer() raises:
    var edit = TextEdit("alpha beta")
    var killed = String("kept")
    edit.set_caret(0)
    _ = apply_command(
        edit, EditCmd(EditCmdKind.MoveWordForward, False), killed, macos=True
    )
    assert_equal(edit.focus, 5)
    _ = apply_command(
        edit, EditCmd(EditCmdKind.MoveWordForward, True), killed, macos=True
    )
    assert_equal((edit.anchor, edit.focus), (5, 6))

    var secure_edit = TextEdit("secret phrase")
    secure_edit.set_caret(0)
    _ = apply_command(
        secure_edit,
        EditCmd(EditCmdKind.MoveWordForward, False),
        killed,
        secure=True,
    )
    assert_equal(secure_edit.focus, secure_edit.text.byte_length())
    secure_edit.set_caret(0)
    _ = apply_command(
        secure_edit, EditCmd(EditCmdKind.SelectWord, False), killed, secure=True
    )
    assert_equal(secure_edit.selected(), "secret phrase")
    secure_edit.set_caret(0)
    _ = apply_command(
        secure_edit,
        EditCmd(EditCmdKind.DeleteWordForward, False),
        killed,
        secure=True,
    )
    assert_equal(secure_edit.text, "")
    assert_equal(killed, "kept")


def test_layout_commands_keep_goal_and_reset_on_horizontal_motion() raises:
    var layout = EditLayout()
    layout.add_line(
        0,
        2,
        List[CaretStop]([CaretStop(0, 0), CaretStop(1, 1), CaretStop(2, 2)]),
    )
    layout.add_line(
        2,
        4,
        List[CaretStop]([CaretStop(2, 0), CaretStop(3, 1), CaretStop(4, 2)]),
    )
    layout.add_line(
        4,
        6,
        List[CaretStop]([CaretStop(4, 0), CaretStop(5, 1), CaretStop(6, 2)]),
    )
    var edit = TextEdit("abcdef")
    var killed = String()
    var navigation = LayoutNavigator()
    edit.set_caret(1)
    _ = apply_command_with_layout(
        edit,
        EditCmd(EditCmdKind.MoveDown, False),
        killed,
        layout,
        navigation,
    )
    assert_equal(edit.focus, 3)
    _ = apply_command_with_layout(
        edit,
        EditCmd(EditCmdKind.MoveDown, False),
        killed,
        layout,
        navigation,
    )
    assert_equal(edit.focus, 5)
    _ = apply_command_with_layout(
        edit,
        EditCmd(EditCmdKind.MoveLeft, False),
        killed,
        layout,
        navigation,
    )
    assert_equal(edit.focus, 4)
    assert_false(Bool(navigation.preferred_x))


def test_layout_selector_batch_keeps_goal_column_between_commands() raises:
    var layout = EditLayout()
    layout.add_line(
        0,
        2,
        List[CaretStop]([CaretStop(0, 0), CaretStop(1, 1), CaretStop(2, 2)]),
    )
    layout.add_line(
        2,
        4,
        List[CaretStop]([CaretStop(2, 0), CaretStop(3, 1), CaretStop(4, 2)]),
    )
    layout.add_line(
        4,
        6,
        List[CaretStop]([CaretStop(4, 0), CaretStop(5, 1), CaretStop(6, 2)]),
    )
    var edit = TextEdit("abcdef")
    var killed = String()
    var navigation = LayoutNavigator()
    edit.set_caret(1)
    _ = apply_commands_with_layout(
        edit,
        List[EditCmd](
            [
                EditCmd(EditCmdKind.MoveDown, False),
                EditCmd(EditCmdKind.MoveDown, False),
            ]
        ),
        killed,
        layout,
        navigation,
    )
    assert_equal(edit.focus, 5)


def test_line_commands_use_visual_wrap_boundaries() raises:
    var layout = EditLayout()
    layout.add_line(
        0,
        5,
        List[CaretStop](
            [
                CaretStop(0, 0),
                CaretStop(1, 1),
                CaretStop(2, 2),
                CaretStop(3, 3),
                CaretStop(4, 4),
                CaretStop(5, 5),
            ]
        ),
    )
    layout.add_line(
        5,
        10,
        List[CaretStop](
            [
                CaretStop(5, 0),
                CaretStop(6, 1),
                CaretStop(7, 2),
                CaretStop(8, 3),
                CaretStop(9, 4),
                CaretStop(10, 5),
            ]
        ),
    )
    var killed = String()
    var navigation = LayoutNavigator()
    var edit = TextEdit("abcdefghij")

    edit.set_caret(7)
    _ = apply_command_with_layout(
        edit,
        EditCmd(EditCmdKind.MoveToBeginningOfLine, False),
        killed,
        layout,
        navigation,
    )
    assert_equal(edit.focus, 5)
    edit.set_caret(7)
    _ = apply_command_with_layout(
        edit,
        EditCmd(EditCmdKind.MoveToEndOfLine, False),
        killed,
        layout,
        navigation,
    )
    assert_equal(edit.focus, 10)

    edit.set_caret(7)
    _ = apply_command_with_layout(
        edit,
        EditCmd(EditCmdKind.SelectLine, False),
        killed,
        layout,
        navigation,
    )
    assert_equal(edit.range(), (5, 10))

    edit.set_caret(5)
    _ = apply_command_with_layout(
        edit,
        EditCmd(EditCmdKind.SelectLine, False),
        killed,
        layout,
        navigation,
    )
    assert_equal(edit.range(), (0, 5))

    edit.set_caret(7)
    _ = apply_command_with_layout(
        edit,
        EditCmd(EditCmdKind.DeleteToBeginningOfLine, False),
        killed,
        layout,
        navigation,
    )
    assert_equal(edit.text, "abcdehij")
    assert_equal(killed, "fg")

    var tail = TextEdit("abcdefghij")
    tail.set_caret(7)
    _ = apply_command_with_layout(
        tail,
        EditCmd(EditCmdKind.DeleteToEndOfLine, False),
        killed,
        layout,
        navigation,
    )
    assert_equal(tail.text, "abcdefg")
    assert_equal(killed, "hij")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
