# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/display_map/edit/nav.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Visual-line caret navigation driven by layout-provided caret stops."""

from rune_edit.single_line import TextEdit


@fieldwise_init
struct CaretStop(Copyable, ImplicitlyCopyable):
    var offset: Int
    var x: Float32


@fieldwise_init
struct VisualLine(Movable):
    var start: Int
    var end: Int
    var stops: List[CaretStop]


struct EditLayout(Movable):
    var lines: List[VisualLine]

    def __init__(out self):
        self.lines = List[VisualLine]()

    def add_line(mut self, start: Int, end: Int, stops: List[CaretStop]):
        self.lines.append(VisualLine(start, end, stops.copy()))


struct LayoutNavigator(Movable):
    var preferred_x: Optional[Float32]

    def __init__(out self):
        self.preferred_x = None

    def reset(mut self):
        self.preferred_x = None

    def _line_index(self, layout: EditLayout, offset: Int) -> Int:
        for i in range(len(layout.lines)):
            ref line = layout.lines[i]
            if line.start <= offset and offset <= line.end:
                return i
        return -1

    def _x_for_offset(self, line: VisualLine, offset: Int) -> Float32:
        for i in range(len(line.stops)):
            if line.stops[i].offset == offset:
                return line.stops[i].x
        if len(line.stops) == 0:
            return 0.0
        var best = line.stops[0]
        var best_distance = abs(best.offset - offset)
        for i in range(1, len(line.stops)):
            var distance = abs(line.stops[i].offset - offset)
            if distance < best_distance:
                best = line.stops[i]
                best_distance = distance
        return best.x

    def _nearest_offset(self, line: VisualLine, x: Float32) -> Int:
        if len(line.stops) == 0:
            return line.start
        var best = line.stops[0]
        var best_distance = abs(best.x - x)
        for i in range(1, len(line.stops)):
            var distance = abs(line.stops[i].x - x)
            if distance < best_distance:
                best = line.stops[i]
                best_distance = distance
        return best.offset

    def move_vertical(
        mut self,
        mut edit: TextEdit,
        layout: EditLayout,
        down: Bool,
        extend: Bool = False,
        rows: Int = 1,
    ):
        """Move by visual rows while retaining the initial horizontal goal across short lines.
        """
        var current = self._line_index(layout, edit.focus)
        if current < 0 or len(layout.lines) == 0:
            var target = edit.text.byte_length() if down else 0
            edit.set_selection(edit.anchor if extend else target, target)
            self.preferred_x = None
            return
        var goal = self.preferred_x.value() if self.preferred_x else (
            self._x_for_offset(layout.lines[current], edit.focus)
        )
        var step = max(1, rows)
        var target_line = min(
            len(layout.lines) - 1, current + step
        ) if down else max(0, current - step)
        var target = self._nearest_offset(layout.lines[target_line], goal)
        edit.set_selection(edit.anchor if extend else target, target)
        self.preferred_x = Optional[Float32](goal)

    def move_page(
        mut self,
        mut edit: TextEdit,
        layout: EditLayout,
        down: Bool,
        extend: Bool = False,
        page_lines: Int = 10,
    ):
        self.move_vertical(edit, layout, down, extend, max(1, page_lines))
