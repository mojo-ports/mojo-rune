# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/display_map/edit/nav.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Visual-line caret navigation driven by layout-provided caret stops."""

from rune_edit.single_line import TextEdit
from rune_core.text import Affinity


struct CaretStop(Copyable, ImplicitlyCopyable):
    var offset: Int
    var x: Float32
    var affinity: Affinity

    def __init__(
        out self,
        offset: Int,
        x: Float32,
        affinity: Affinity = Affinity.Downstream,
    ):
        self.offset = offset
        self.x = x
        self.affinity = affinity


@fieldwise_init
struct SavedVisualCaret(Copyable, ImplicitlyCopyable):
    var anchor: Int
    var focus: Int
    var preferred_x: Optional[Float32]
    var affinity: Affinity


@fieldwise_init
struct _CaretGoal(Copyable, ImplicitlyCopyable):
    var anchor: Int
    var focus: Int
    var preferred_x: Optional[Float32]
    var affinity: Affinity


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
    var goals: List[_CaretGoal]

    def __init__(out self):
        self.preferred_x = None
        self.goals = List[_CaretGoal]()

    def reset(mut self):
        self.preferred_x = None
        self.goals = List[_CaretGoal]()

    def _goal_for(self, anchor: Int, focus: Int) -> Optional[_CaretGoal]:
        for goal in self.goals:
            if goal.anchor == anchor and goal.focus == focus:
                return Optional[_CaretGoal](goal)
        return None

    def _line_index(
        self, layout: EditLayout, offset: Int, affinity: Affinity
    ) -> Int:
        var candidate = -1
        for i in range(len(layout.lines)):
            ref line = layout.lines[i]
            if line.start <= offset and offset <= line.end:
                if candidate < 0:
                    candidate = i
                if offset == line.end and affinity == Affinity.Upstream:
                    return i
                if offset == line.start and affinity == Affinity.Downstream:
                    return i
        return candidate

    def _stop_for_offset(
        self, line: VisualLine, offset: Int, affinity: Affinity
    ) -> CaretStop:
        for i in range(len(line.stops)):
            if (
                line.stops[i].offset == offset
                and line.stops[i].affinity == affinity
            ):
                return line.stops[i]
        for i in range(len(line.stops)):
            if line.stops[i].offset == offset:
                return line.stops[i]
        if len(line.stops) == 0:
            return CaretStop(line.start, 0.0, affinity)
        var best = line.stops[0]
        var best_distance = abs(best.offset - offset)
        for i in range(1, len(line.stops)):
            var distance = abs(line.stops[i].offset - offset)
            if distance < best_distance:
                best = line.stops[i]
                best_distance = distance
        return best

    def _nearest_stop(
        self, line: VisualLine, x: Float32, affinity: Affinity
    ) -> CaretStop:
        if len(line.stops) == 0:
            return CaretStop(line.start, 0.0, affinity)
        var best = line.stops[0]
        var best_distance = abs(best.x - x)
        for i in range(1, len(line.stops)):
            var distance = abs(line.stops[i].x - x)
            if distance < best_distance or (
                distance == best_distance
                and line.stops[i].affinity == affinity
                and best.affinity != affinity
            ):
                best = line.stops[i]
                best_distance = distance
        return best

    def snapshot_carets(self, edit: TextEdit) -> List[SavedVisualCaret]:
        var saved = List[SavedVisualCaret]()
        for caret in edit.carets():
            var goal = self._goal_for(caret[0], caret[1])
            if goal:
                ref state = goal.value()
                saved.append(
                    SavedVisualCaret(
                        caret[0], caret[1], state.preferred_x, state.affinity
                    )
                )
            else:
                saved.append(
                    SavedVisualCaret(
                        caret[0], caret[1], None, Affinity.Downstream
                    )
                )
        return saved^

    def restore_carets(
        mut self, mut edit: TextEdit, saved: List[SavedVisualCaret]
    ):
        if len(saved) == 0:
            return
        var carets = List[Tuple[Int, Int]]()
        for state in saved:
            carets.append((state.anchor, state.focus))
        edit.set_carets(carets)
        var actual = edit.carets()
        self.goals = List[_CaretGoal]()
        self.preferred_x = None
        for caret in actual:
            for state in saved:
                if state.anchor == caret[0] and state.focus == caret[1]:
                    self.goals.append(
                        _CaretGoal(
                            caret[0],
                            caret[1],
                            state.preferred_x,
                            state.affinity,
                        )
                    )
                    if caret[0] == actual[0][0] and caret[1] == actual[0][1]:
                        self.preferred_x = state.preferred_x
                    break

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
        if len(layout.lines) == 0:
            var current_carets = edit.carets()
            var edge = edit.text.byte_length() if down else 0
            var next_carets = List[Tuple[Int, Int]]()
            for caret in current_carets:
                next_carets.append((caret[0] if extend else edge, edge))
            edit.set_carets(next_carets)
            self.reset()
            return
        var step = max(1, rows)
        var current_carets = edit.carets()
        var next_carets = List[Tuple[Int, Int]]()
        var next_goals = List[_CaretGoal]()
        for caret in current_carets:
            var saved = self._goal_for(caret[0], caret[1])
            var affinity = (
                saved.value().affinity if saved else Affinity.Downstream
            )
            var current = self._line_index(layout, caret[1], affinity)
            if current < 0:
                var edge = edit.text.byte_length() if down else 0
                var anchor = caret[0] if extend else edge
                next_carets.append((anchor, edge))
                continue
            var goal = saved.value().preferred_x if saved else None
            if not goal:
                goal = Optional[Float32](
                    self._stop_for_offset(
                        layout.lines[current], caret[1], affinity
                    ).x
                )
            if len(current_carets) == 1 and self.preferred_x and not saved:
                goal = self.preferred_x
            var target_line = min(
                len(layout.lines) - 1, current + step
            ) if down else max(0, current - step)
            var target = self._nearest_stop(
                layout.lines[target_line], goal.value(), affinity
            )
            var anchor = caret[0] if extend else target.offset
            next_carets.append((anchor, target.offset))
            next_goals.append(
                _CaretGoal(anchor, target.offset, goal, target.affinity)
            )

        edit.set_carets(next_carets)
        var actual = edit.carets()
        self.goals = List[_CaretGoal]()
        self.preferred_x = None
        for caret in actual:
            for goal in next_goals:
                if goal.anchor == caret[0] and goal.focus == caret[1]:
                    self.goals.append(goal)
                    if caret[0] == actual[0][0] and caret[1] == actual[0][1]:
                        self.preferred_x = goal.preferred_x
                    break

    def move_page(
        mut self,
        mut edit: TextEdit,
        layout: EditLayout,
        down: Bool,
        extend: Bool = False,
        page_lines: Int = 10,
    ):
        self.move_vertical(edit, layout, down, extend, max(1, page_lines))
