# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/commands/selectors.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Platform text-editing command and macOS selector translation types."""

from rune_edit.caret_motion import (
    line_edge,
    next_word_in,
    paragraph_edge,
    prev_word_in,
)
from rune_edit.layout_motion import EditLayout, LayoutNavigator
from rune_edit.single_line import EditOutcome, Key, TextEdit
from rune_unicode.grapheme import next_grapheme_boundary, prev_grapheme_boundary
from rune_unicode.word import split_word_bound_indices


enum EditCmdKind(Copyable, Equatable, ImplicitlyCopyable):
    case MoveForward
    case MoveBackward
    case MoveLeft
    case MoveRight
    case MoveUp
    case MoveDown
    case MoveWordForward
    case MoveWordBackward
    case MoveWordLeft
    case MoveWordRight
    case MoveToBeginningOfLine
    case MoveToEndOfLine
    case MoveToLeftEndOfLine
    case MoveToRightEndOfLine
    case MoveToBeginningOfParagraph
    case MoveToEndOfParagraph
    case MoveParagraphForward
    case MoveParagraphBackward
    case MoveToBeginningOfDocument
    case MoveToEndOfDocument
    case PageUp
    case PageDown
    case DeleteBackward
    case DeleteForward
    case DeleteWordBackward
    case DeleteWordForward
    case DeleteToBeginningOfLine
    case DeleteToEndOfLine
    case DeleteToBeginningOfParagraph
    case DeleteToEndOfParagraph
    case Transpose
    case Yank
    case SelectAll
    case SelectLine
    case SelectParagraph
    case SelectWord
    case InsertNewline
    case InsertNewlineIgnoringFieldEditor
    case InsertLineBreak
    case InsertTab
    case InsertBacktab


@fieldwise_init
struct EditCmd(Copyable, Equatable, ImplicitlyCopyable):
    var kind: EditCmdKind
    var extend: Bool

    def is_read_only_safe(self) -> Bool:
        return (
            self.kind == EditCmdKind.MoveForward
            or self.kind == EditCmdKind.MoveBackward
            or self.kind == EditCmdKind.MoveLeft
            or self.kind == EditCmdKind.MoveRight
            or self.kind == EditCmdKind.MoveUp
            or self.kind == EditCmdKind.MoveDown
            or self.kind == EditCmdKind.MoveWordForward
            or self.kind == EditCmdKind.MoveWordBackward
            or self.kind == EditCmdKind.MoveWordLeft
            or self.kind == EditCmdKind.MoveWordRight
            or self.kind == EditCmdKind.MoveToBeginningOfLine
            or self.kind == EditCmdKind.MoveToEndOfLine
            or self.kind == EditCmdKind.MoveToLeftEndOfLine
            or self.kind == EditCmdKind.MoveToRightEndOfLine
            or self.kind == EditCmdKind.MoveToBeginningOfParagraph
            or self.kind == EditCmdKind.MoveToEndOfParagraph
            or self.kind == EditCmdKind.MoveParagraphForward
            or self.kind == EditCmdKind.MoveParagraphBackward
            or self.kind == EditCmdKind.MoveToBeginningOfDocument
            or self.kind == EditCmdKind.MoveToEndOfDocument
            or self.kind == EditCmdKind.PageUp
            or self.kind == EditCmdKind.PageDown
            or self.kind == EditCmdKind.SelectAll
            or self.kind == EditCmdKind.SelectLine
            or self.kind == EditCmdKind.SelectParagraph
            or self.kind == EditCmdKind.SelectWord
        )

    def preserves_column(self) -> Bool:
        return (
            self.kind == EditCmdKind.MoveUp
            or self.kind == EditCmdKind.MoveDown
            or self.kind == EditCmdKind.PageUp
            or self.kind == EditCmdKind.PageDown
        )

    def is_multi_caret_move(self) -> Bool:
        return (
            self.is_read_only_safe()
            and self.kind != EditCmdKind.MoveToBeginningOfDocument
            and self.kind != EditCmdKind.MoveToEndOfDocument
            and self.kind != EditCmdKind.SelectAll
            and self.kind != EditCmdKind.SelectLine
            and self.kind != EditCmdKind.SelectParagraph
            and self.kind != EditCmdKind.SelectWord
        )


def from_macos_selector(selector: String) -> Optional[EditCmd]:
    """Map one AppKit editing selector. Empty, `noop:`, unknown and malformed selectors map to None.
    """
    if not selector.endswith(":"):
        return None
    var stem = String(selector[byte = 0 : selector.byte_length() - 1])
    var extend = False
    var suffix = "AndModifySelection"
    if stem.endswith(suffix):
        var stem_end = stem.byte_length() - suffix.byte_length()
        var stripped = String(stem[byte=0:stem_end])
        stem = stripped^
        extend = True

    if stem == "moveForward":
        return Optional[EditCmd](EditCmd(EditCmdKind.MoveForward, extend))
    if stem == "moveBackward":
        return Optional[EditCmd](EditCmd(EditCmdKind.MoveBackward, extend))
    if stem == "moveLeft":
        return Optional[EditCmd](EditCmd(EditCmdKind.MoveLeft, extend))
    if stem == "moveRight":
        return Optional[EditCmd](EditCmd(EditCmdKind.MoveRight, extend))
    if stem == "moveUp":
        return Optional[EditCmd](EditCmd(EditCmdKind.MoveUp, extend))
    if stem == "moveDown":
        return Optional[EditCmd](EditCmd(EditCmdKind.MoveDown, extend))
    if stem == "moveWordForward":
        return Optional[EditCmd](EditCmd(EditCmdKind.MoveWordForward, extend))
    if stem == "moveWordBackward":
        return Optional[EditCmd](EditCmd(EditCmdKind.MoveWordBackward, extend))
    if stem == "moveWordLeft":
        return Optional[EditCmd](EditCmd(EditCmdKind.MoveWordLeft, extend))
    if stem == "moveWordRight":
        return Optional[EditCmd](EditCmd(EditCmdKind.MoveWordRight, extend))
    if stem == "moveToBeginningOfLine":
        return Optional[EditCmd](
            EditCmd(EditCmdKind.MoveToBeginningOfLine, extend)
        )
    if stem == "moveToEndOfLine":
        return Optional[EditCmd](EditCmd(EditCmdKind.MoveToEndOfLine, extend))
    if stem == "moveToLeftEndOfLine":
        return Optional[EditCmd](
            EditCmd(EditCmdKind.MoveToLeftEndOfLine, extend)
        )
    if stem == "moveToRightEndOfLine":
        return Optional[EditCmd](
            EditCmd(EditCmdKind.MoveToRightEndOfLine, extend)
        )
    if stem == "moveToBeginningOfParagraph":
        return Optional[EditCmd](
            EditCmd(EditCmdKind.MoveToBeginningOfParagraph, extend)
        )
    if stem == "moveToEndOfParagraph":
        return Optional[EditCmd](
            EditCmd(EditCmdKind.MoveToEndOfParagraph, extend)
        )
    if stem == "moveToBeginningOfDocument":
        return Optional[EditCmd](
            EditCmd(EditCmdKind.MoveToBeginningOfDocument, extend)
        )
    if stem == "moveToEndOfDocument":
        return Optional[EditCmd](
            EditCmd(EditCmdKind.MoveToEndOfDocument, extend)
        )
    if stem == "pageUp":
        return Optional[EditCmd](EditCmd(EditCmdKind.PageUp, extend))
    if stem == "pageDown":
        return Optional[EditCmd](EditCmd(EditCmdKind.PageDown, extend))
    if stem == "moveParagraphForward" and extend:
        return Optional[EditCmd](
            EditCmd(EditCmdKind.MoveParagraphForward, True)
        )
    if stem == "moveParagraphBackward" and extend:
        return Optional[EditCmd](
            EditCmd(EditCmdKind.MoveParagraphBackward, True)
        )

    if extend:
        return None
    if (
        stem == "deleteBackward"
        or stem == "deleteBackwardByDecomposingPreviousCharacter"
    ):
        return Optional[EditCmd](EditCmd(EditCmdKind.DeleteBackward, False))
    if stem == "deleteForward":
        return Optional[EditCmd](EditCmd(EditCmdKind.DeleteForward, False))
    if stem == "deleteWordBackward":
        return Optional[EditCmd](EditCmd(EditCmdKind.DeleteWordBackward, False))
    if stem == "deleteWordForward":
        return Optional[EditCmd](EditCmd(EditCmdKind.DeleteWordForward, False))
    if stem == "deleteToBeginningOfLine":
        return Optional[EditCmd](
            EditCmd(EditCmdKind.DeleteToBeginningOfLine, False)
        )
    if stem == "deleteToEndOfLine":
        return Optional[EditCmd](EditCmd(EditCmdKind.DeleteToEndOfLine, False))
    if stem == "deleteToBeginningOfParagraph":
        return Optional[EditCmd](
            EditCmd(EditCmdKind.DeleteToBeginningOfParagraph, False)
        )
    if stem == "deleteToEndOfParagraph":
        return Optional[EditCmd](
            EditCmd(EditCmdKind.DeleteToEndOfParagraph, False)
        )
    if stem == "transpose":
        return Optional[EditCmd](EditCmd(EditCmdKind.Transpose, False))
    if stem == "yank":
        return Optional[EditCmd](EditCmd(EditCmdKind.Yank, False))
    if stem == "selectAll":
        return Optional[EditCmd](EditCmd(EditCmdKind.SelectAll, False))
    if stem == "selectLine":
        return Optional[EditCmd](EditCmd(EditCmdKind.SelectLine, False))
    if stem == "selectParagraph":
        return Optional[EditCmd](EditCmd(EditCmdKind.SelectParagraph, False))
    if stem == "selectWord":
        return Optional[EditCmd](EditCmd(EditCmdKind.SelectWord, False))
    if stem == "insertNewline" or stem == "insertParagraphSeparator":
        return Optional[EditCmd](EditCmd(EditCmdKind.InsertNewline, False))
    if stem == "insertNewlineIgnoringFieldEditor":
        return Optional[EditCmd](
            EditCmd(EditCmdKind.InsertNewlineIgnoringFieldEditor, False)
        )
    if stem == "insertLineBreak":
        return Optional[EditCmd](EditCmd(EditCmdKind.InsertLineBreak, False))
    if stem == "insertTab" or stem == "insertTabIgnoringFieldEditor":
        return Optional[EditCmd](EditCmd(EditCmdKind.InsertTab, False))
    if stem == "insertBacktab":
        return Optional[EditCmd](EditCmd(EditCmdKind.InsertBacktab, False))
    return None


@fieldwise_init
struct KeyCommands(Movable):
    var cmds: List[EditCmd]
    var from_selector: Bool

    @staticmethod
    def from_macos_selectors(selectors: List[String]) -> KeyCommands:
        var out = List[EditCmd]()
        var from_selector = False
        for selector in selectors:
            if selector.byte_length() == 0 or selector == "noop:":
                continue
            from_selector = True
            var cmd = from_macos_selector(selector)
            if cmd:
                out.append(cmd.value())
        return KeyCommands(out^, from_selector)


def _move_to(mut edit: TextEdit, target: Int, extend: Bool):
    edit.set_selection(edit.anchor if extend else target, target)


def _delete_range(
    mut edit: TextEdit,
    start: Int,
    end: Int,
    mut kill_buffer: String,
    secure: Bool,
):
    var bounds = edit.range()
    var delete_start = start
    var delete_end = end
    if bounds[0] != bounds[1]:
        delete_start = bounds[0]
        delete_end = bounds[1]
    delete_start = max(0, min(delete_start, edit.text.byte_length()))
    delete_end = max(0, min(delete_end, edit.text.byte_length()))
    if delete_end < delete_start:
        var swap = delete_start
        delete_start = delete_end
        delete_end = swap
    if delete_start >= delete_end:
        return
    if not secure:
        var killed = String(edit.text[byte=delete_start:delete_end])
        kill_buffer = killed^
    edit.set_selection(delete_start, delete_end)
    edit.insert_user("")


def _word_range(text: String, at: Int) -> Tuple[Int, Int]:
    var previous_start = 0
    var previous_end = 0
    var has_previous = False
    for segment in split_word_bound_indices(text):
        var start = segment.start
        var end = start + segment.text.byte_length()
        if start <= at and at < end:
            if at == start and has_previous and previous_end == start:
                var prev_nonspace = False
                for byte in text[byte=previous_start:previous_end].as_bytes():
                    if byte != 32 and byte != 9 and byte != 10 and byte != 13:
                        prev_nonspace = True
                if prev_nonspace:
                    return (previous_start, previous_end)
            return (start, end)
        previous_start = start
        previous_end = end
        has_previous = True
    if has_previous:
        return (previous_start, previous_end)
    return (at, at)


def _crosses_line_break(text: String, start: Int, end: Int) -> Bool:
    for byte in text.as_bytes()[start:end]:
        if byte == 10 or byte == 13:
            return True
    return False


def _visual_line_edge(
    layout: EditLayout, offset: Int, end: Bool, fallback: Int
) -> Int:
    """Return the visual line boundary for an offset, using hard-line logic only
    when the supplied layout does not contain that offset.

    At a wrapped boundary the same byte offset is the end of one row and start
    of the next. Beginning commands choose the row that starts there; ending
    commands choose the row that ends there.
    """
    if end:
        for i in range(len(layout.lines)):
            ref line = layout.lines[i]
            if line.end == offset:
                return line.end
    else:
        for i in range(len(layout.lines)):
            ref line = layout.lines[i]
            if line.start == offset:
                return line.start
    for i in range(len(layout.lines)):
        ref line = layout.lines[i]
        if line.start <= offset and offset <= line.end:
            return line.end if end else line.start
    return fallback


def apply_command(
    mut edit: TextEdit,
    command: EditCmd,
    mut kill_buffer: String,
    read_only: Bool = False,
    secure: Bool = False,
    macos: Bool = False,
    composition_active: Bool = False,
) -> EditOutcome:
    """Apply one editing command. Set `macos` for AppKit's word-forward landing.
    """
    if read_only and not command.is_read_only_safe():
        return EditOutcome(False, False)
    var kind = command.kind
    var extend = command.extend
    var n = edit.text.byte_length()
    var target: Int

    if kind == EditCmdKind.MoveForward or kind == EditCmdKind.MoveRight:
        return edit.key(Key.Right, extend)
    if kind == EditCmdKind.MoveBackward or kind == EditCmdKind.MoveLeft:
        return edit.key(Key.Left, extend)
    if kind == EditCmdKind.MoveWordForward or kind == EditCmdKind.MoveWordRight:
        var bounds = edit.range()
        if not extend and bounds[0] != bounds[1]:
            edit.set_caret(bounds[1])
            return EditOutcome(False, False)
        else:
            target = n if secure else next_word_in(edit.text, edit.focus, macos)
        _move_to(edit, target, extend)
        return EditOutcome(False, False)
    if kind == EditCmdKind.MoveWordBackward or kind == EditCmdKind.MoveWordLeft:
        var bounds = edit.range()
        if not extend and bounds[0] != bounds[1]:
            edit.set_caret(bounds[0])
            return EditOutcome(False, False)
        else:
            target = 0 if secure else prev_word_in(edit.text, edit.focus)
        _move_to(edit, target, extend)
        return EditOutcome(False, False)
    if (
        kind == EditCmdKind.MoveToBeginningOfLine
        or kind == EditCmdKind.MoveToLeftEndOfLine
    ):
        _move_to(
            edit,
            0 if secure else line_edge(edit.text, edit.focus, False),
            extend,
        )
        return EditOutcome(False, False)
    if (
        kind == EditCmdKind.MoveToEndOfLine
        or kind == EditCmdKind.MoveToRightEndOfLine
    ):
        _move_to(
            edit,
            n if secure else line_edge(edit.text, edit.focus, True),
            extend,
        )
        return EditOutcome(False, False)
    if kind == EditCmdKind.MoveToBeginningOfParagraph:
        _move_to(
            edit,
            0 if secure else paragraph_edge(edit.text, edit.focus, False),
            extend,
        )
        return EditOutcome(False, False)
    if kind == EditCmdKind.MoveToEndOfParagraph:
        _move_to(
            edit,
            n if secure else paragraph_edge(edit.text, edit.focus, True),
            extend,
        )
        return EditOutcome(False, False)
    if kind == EditCmdKind.MoveParagraphBackward:
        target = 0 if secure else paragraph_edge(edit.text, edit.focus, False)
        if target == edit.focus and target > 0:
            target = paragraph_edge(edit.text, target - 1, False)
        _move_to(edit, target, extend)
        return EditOutcome(False, False)
    if kind == EditCmdKind.MoveParagraphForward:
        target = n if secure else paragraph_edge(edit.text, edit.focus, True)
        if target == edit.focus and target < n:
            var bytes = edit.text.as_bytes()
            target += (
                2 if bytes[target] == 13
                and target + 1 < n
                and bytes[target + 1] == 10 else 1
            )
            target = line_edge(edit.text, target, True)
        _move_to(edit, target, extend)
        return EditOutcome(False, False)
    if (
        kind == EditCmdKind.MoveToBeginningOfDocument
        or kind == EditCmdKind.MoveUp
        or kind == EditCmdKind.PageUp
    ):
        _move_to(edit, 0, extend)
        return EditOutcome(False, False)
    if (
        kind == EditCmdKind.MoveToEndOfDocument
        or kind == EditCmdKind.MoveDown
        or kind == EditCmdKind.PageDown
    ):
        _move_to(edit, n, extend)
        return EditOutcome(False, False)

    if kind == EditCmdKind.DeleteBackward:
        return edit.key(Key.Backspace)
    if kind == EditCmdKind.DeleteForward:
        return edit.key(Key.Delete)
    if kind == EditCmdKind.DeleteWordBackward:
        var bounds = edit.range()
        var start = bounds[0] if bounds[0] != bounds[1] else (
            0 if secure else prev_word_in(edit.text, bounds[0])
        )
        _delete_range(edit, start, bounds[1], kill_buffer, secure)
        return EditOutcome(False, False)
    if kind == EditCmdKind.DeleteWordForward:
        var bounds = edit.range()
        var end = bounds[1] if bounds[0] != bounds[1] else (
            n if secure else next_word_in(edit.text, bounds[1], macos)
        )
        _delete_range(edit, bounds[0], end, kill_buffer, secure)
        return EditOutcome(False, False)
    if kind == EditCmdKind.DeleteToBeginningOfLine:
        var bounds = edit.range()
        _delete_range(
            edit,
            0 if secure else line_edge(edit.text, bounds[0], False),
            bounds[1],
            kill_buffer,
            secure,
        )
        return EditOutcome(False, False)
    if kind == EditCmdKind.DeleteToBeginningOfParagraph:
        var bounds = edit.range()
        _delete_range(
            edit,
            0 if secure else paragraph_edge(edit.text, bounds[0], False),
            bounds[1],
            kill_buffer,
            secure,
        )
        return EditOutcome(False, False)
    if (
        kind == EditCmdKind.DeleteToEndOfLine
        or kind == EditCmdKind.DeleteToEndOfParagraph
    ):
        var bounds = edit.range()
        var end = n if secure else (
            line_edge(edit.text, bounds[1], True) if kind
            == EditCmdKind.DeleteToEndOfLine else paragraph_edge(
                edit.text, bounds[1], True
            )
        )
        var bytes = edit.text.as_bytes()
        if bounds[0] == bounds[1] and end == bounds[1] and end < n:
            if bytes[end] == 13 and end + 1 < n and bytes[end + 1] == 10:
                end += 2
            elif bytes[end] == 10:
                end += 1
        _delete_range(edit, bounds[0], end, kill_buffer, secure)
        return EditOutcome(False, False)
    if kind == EditCmdKind.Yank:
        if kill_buffer.byte_length() != 0:
            edit.paste(kill_buffer.copy())
        return EditOutcome(False, False)
    if kind == EditCmdKind.SelectAll:
        edit.set_selection(0, n)
        return EditOutcome(False, False)
    if kind == EditCmdKind.SelectLine or kind == EditCmdKind.SelectParagraph:
        var start = 0 if secure else (
            line_edge(edit.text, edit.focus, False) if kind
            == EditCmdKind.SelectLine else paragraph_edge(
                edit.text, edit.focus, False
            )
        )
        var end = n if secure else (
            line_edge(edit.text, edit.focus, True) if kind
            == EditCmdKind.SelectLine else paragraph_edge(
                edit.text, edit.focus, True
            )
        )
        edit.set_selection(start, end)
        return EditOutcome(False, False)
    if kind == EditCmdKind.SelectWord:
        var selected = (0, n) if secure else _word_range(edit.text, edit.focus)
        edit.set_selection(selected[0], selected[1])
        return EditOutcome(False, False)
    if kind == EditCmdKind.Transpose:
        if edit.anchor != edit.focus or edit.focus == 0 or secure:
            return EditOutcome(False, False)
        var pos = edit.focus
        var bytes = edit.text.as_bytes()
        if pos < n and bytes[pos] != 10 and bytes[pos] != 13:
            var start = prev_grapheme_boundary(edit.text, pos)
            var end = next_grapheme_boundary(edit.text, pos)
            if _crosses_line_break(edit.text, start, end):
                return EditOutcome(False, False)
            var swapped = String(edit.text[byte=pos:end]) + String(
                edit.text[byte=start:pos]
            )
            edit.set_selection(start, end)
            edit.insert_user(swapped)
            edit.set_caret(start + swapped.byte_length())
        else:
            var middle = prev_grapheme_boundary(edit.text, pos)
            if middle == 0:
                return EditOutcome(False, False)
            var start = prev_grapheme_boundary(edit.text, middle)
            if _crosses_line_break(edit.text, start, pos):
                return EditOutcome(False, False)
            var swapped = String(edit.text[byte=middle:pos]) + String(
                edit.text[byte=start:middle]
            )
            edit.set_selection(start, pos)
            edit.insert_user(swapped)
            edit.set_caret(pos)
        return EditOutcome(False, False)
    if kind == EditCmdKind.InsertNewline:
        return EditOutcome(not composition_active, False)
    if (
        kind == EditCmdKind.InsertNewlineIgnoringFieldEditor
        or kind == EditCmdKind.InsertLineBreak
    ):
        return EditOutcome(False, False)
    if kind == EditCmdKind.InsertTab:
        return edit.key(Key.Tab)
    if kind == EditCmdKind.InsertBacktab:
        return edit.key(Key.Tab, True)
    return EditOutcome(False, False)


def apply_command_with_layout(
    mut edit: TextEdit,
    command: EditCmd,
    mut kill_buffer: String,
    layout: EditLayout,
    mut navigation: LayoutNavigator,
    read_only: Bool = False,
    secure: Bool = False,
    macos: Bool = False,
    page_lines: Int = 10,
    composition_active: Bool = False,
) -> EditOutcome:
    """Apply commands using visual rows for movement, selection and deletion."""
    if secure:
        navigation.reset()
        return apply_command(
            edit,
            command,
            kill_buffer,
            read_only,
            secure,
            macos,
            composition_active,
        )
    if read_only and not command.is_read_only_safe():
        return EditOutcome(False, False)

    var kind = command.kind
    var n = edit.text.byte_length()
    if (
        kind == EditCmdKind.MoveToBeginningOfLine
        or kind == EditCmdKind.MoveToLeftEndOfLine
    ):
        navigation.reset()
        var target = _visual_line_edge(
            layout, edit.focus, False, line_edge(edit.text, edit.focus, False)
        )
        edit.set_selection(edit.anchor if command.extend else target, target)
        return EditOutcome(False, False)
    if (
        kind == EditCmdKind.MoveToEndOfLine
        or kind == EditCmdKind.MoveToRightEndOfLine
    ):
        navigation.reset()
        var target = _visual_line_edge(
            layout, edit.focus, True, line_edge(edit.text, edit.focus, True)
        )
        edit.set_selection(edit.anchor if command.extend else target, target)
        return EditOutcome(False, False)
    if kind == EditCmdKind.DeleteToBeginningOfLine:
        navigation.reset()
        var bounds = edit.range()
        var start = _visual_line_edge(
            layout, bounds[0], False, line_edge(edit.text, bounds[0], False)
        )
        _delete_range(edit, start, bounds[1], kill_buffer, False)
        return EditOutcome(False, False)
    if kind == EditCmdKind.DeleteToEndOfLine:
        navigation.reset()
        var bounds = edit.range()
        var end = _visual_line_edge(
            layout, bounds[1], True, line_edge(edit.text, bounds[1], True)
        )
        var bytes = edit.text.as_bytes()
        if bounds[0] == bounds[1] and end == bounds[1] and end < n:
            if bytes[end] == 13 and end + 1 < n and bytes[end + 1] == 10:
                end += 2
            elif bytes[end] == 10:
                end += 1
        _delete_range(edit, bounds[0], end, kill_buffer, False)
        return EditOutcome(False, False)
    if kind == EditCmdKind.SelectLine:
        navigation.reset()
        var start = _visual_line_edge(
            layout, edit.focus, False, line_edge(edit.text, edit.focus, False)
        )
        var end = _visual_line_edge(
            layout, edit.focus, True, line_edge(edit.text, edit.focus, True)
        )
        # With no stored wrap affinity, select the first visual row containing
        # the caret when it lies on a shared soft-wrap boundary.
        for i in range(len(layout.lines)):
            ref line = layout.lines[i]
            if line.start <= edit.focus and edit.focus <= line.end:
                start = line.start
                end = line.end
                break
        edit.set_selection(start, end)
        return EditOutcome(False, False)

    if command.kind == EditCmdKind.MoveUp:
        navigation.move_vertical(edit, layout, False, command.extend)
        return EditOutcome(False, False)
    if command.kind == EditCmdKind.MoveDown:
        navigation.move_vertical(edit, layout, True, command.extend)
        return EditOutcome(False, False)
    if command.kind == EditCmdKind.PageUp:
        navigation.move_page(edit, layout, False, command.extend, page_lines)
        return EditOutcome(False, False)
    if command.kind == EditCmdKind.PageDown:
        navigation.move_page(edit, layout, True, command.extend, page_lines)
        return EditOutcome(False, False)
    navigation.reset()
    return apply_command(
        edit, command, kill_buffer, read_only, secure, macos, composition_active
    )


def apply_commands_with_layout(
    mut edit: TextEdit,
    commands: List[EditCmd],
    mut kill_buffer: String,
    layout: EditLayout,
    mut navigation: LayoutNavigator,
    read_only: Bool = False,
    secure: Bool = False,
    macos: Bool = False,
    page_lines: Int = 10,
    composition_active: Bool = False,
) -> EditOutcome:
    """Apply a selector batch while retaining the visual column across vertical moves.
    """
    var combined = EditOutcome(False, False)
    for command in commands:
        var result = apply_command_with_layout(
            edit,
            command,
            kill_buffer,
            layout,
            navigation,
            read_only,
            secure,
            macos,
            page_lines,
            composition_active,
        )
        combined.submit = combined.submit or result.submit
        combined.blur = combined.blur or result.blur
    return combined


def apply_commands(
    mut edit: TextEdit,
    commands: List[EditCmd],
    mut kill_buffer: String,
    read_only: Bool = False,
    secure: Bool = False,
    macos: Bool = False,
    composition_active: Bool = False,
) -> EditOutcome:
    """Apply a selector batch in order, combining submit and blur results."""
    var combined = EditOutcome(False, False)
    for command in commands:
        var result = apply_command(
            edit,
            command,
            kill_buffer,
            read_only,
            secure,
            macos,
            composition_active,
        )
        combined.submit = combined.submit or result.submit
        combined.blur = combined.blur or result.blur
    return combined
