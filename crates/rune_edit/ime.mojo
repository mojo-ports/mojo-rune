# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/ime.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Layout-free IME composition state and event transitions."""
from rune_unicode.utf8 import ceil_boundary, cp_at, floor_boundary, is_boundary, utf8_len
from rune_unicode.word import split_word_bound_indices


@fieldwise_init
struct Clause(Copyable, ImplicitlyCopyable, Equatable):
    var start: Int
    var end: Int
    var is_target: Bool

    @staticmethod
    def new(start: Int, end: Int, target: Bool = False) -> Clause:
        return Clause(start, end, target)


enum ImeEventKind(Copyable, ImplicitlyCopyable, Equatable):
    case Preedit
    case Commit
    case Select
    case Enabled
    case Disabled
    case Finish
    case Cancel


@fieldwise_init
struct ImeEvent(Movable):
    var kind: ImeEventKind
    var text: String
    var cursor: Optional[Tuple[Int, Int]]
    var clauses: List[Clause]
    var start: Int
    var end: Int

    @staticmethod
    def preedit(text: String, cursor: Optional[Tuple[Int, Int]], clauses: List[Clause]) -> ImeEvent:
        return ImeEvent(ImeEventKind.Preedit, text.copy(), cursor, clauses.copy(), 0, 0)

    @staticmethod
    def commit(text: String) -> ImeEvent:
        return ImeEvent(ImeEventKind.Commit, text.copy(), None, List[Clause](), 0, 0)

    @staticmethod
    def select(start: Int, end: Int) -> ImeEvent:
        return ImeEvent(ImeEventKind.Select, String(), None, List[Clause](), start, end)

    @staticmethod
    def information(kind: ImeEventKind) -> ImeEvent:
        return ImeEvent(kind, String(), None, List[Clause](), 0, 0)


enum ImeEffectKind(Copyable, ImplicitlyCopyable, Equatable):
    case Ignore
    case Commit
    case Select


@fieldwise_init
struct ImeEffect(Movable):
    var kind: ImeEffectKind
    var text: String
    var start: Int
    var end: Int

    @staticmethod
    def ignore() -> ImeEffect:
        return ImeEffect(ImeEffectKind.Ignore, String(), 0, 0)

    @staticmethod
    def commit(text: String) -> ImeEffect:
        return ImeEffect(ImeEffectKind.Commit, text.copy(), 0, 0)

    @staticmethod
    def select(start: Int, end: Int) -> ImeEffect:
        return ImeEffect(ImeEffectKind.Select, String(), start, end)


@fieldwise_init
struct CompositionState(Movable):
    var text: String
    var cursor: Optional[Tuple[Int, Int]]
    var clauses: List[Clause]


struct ImeSession(Movable):
    var state: Optional[CompositionState]

    def __init__(out self):
        self.state = None

    def is_composing(self) -> Bool:
        return Bool(self.state)

    def preedit(self) -> Optional[String]:
        if self.state:
            return Optional[String](self.state.value().text.copy())
        return None

    def cursor(self) -> Optional[Tuple[Int, Int]]:
        if self.state:
            return self.state.value().cursor
        return None

    def target(self) -> Optional[Tuple[Int, Int]]:
        if not self.state:
            return None
        ref state = self.state.value()
        for clause in state.clauses:
            if clause.is_target and clause.start < clause.end:
                return Optional[Tuple[Int, Int]]((clause.start, clause.end))
        if state.cursor and state.cursor.value()[0] < state.cursor.value()[1]:
            return state.cursor
        return None

    def clauses(self) -> List[Clause]:
        var out = List[Clause]()
        if not self.state:
            return out^
        ref state = self.state.value()
        if len(state.clauses) != 0:
            return state.clauses.copy()
        var target = self.target()
        if not target:
            out.append(Clause.new(0, state.text.byte_length()))
            return out^
        var start = target.value()[0]
        var end = target.value()[1]
        if start > 0:
            out.append(Clause.new(0, start))
        out.append(Clause.new(start, end, True))
        if end < state.text.byte_length():
            out.append(Clause.new(end, state.text.byte_length()))
        return out^

    def step(mut self, event: ImeEvent) -> ImeEffect:
        if event.kind == ImeEventKind.Preedit:
            self.state = None
            if event.text.byte_length() == 0:
                return ImeEffect.ignore()
            var normalized_cursor: Optional[Tuple[Int, Int]] = None
            if event.cursor:
                var bytes = event.text.as_bytes()
                var a = floor_boundary(bytes, min(max(0, event.cursor.value()[0]), len(bytes)))
                var b = floor_boundary(bytes, min(max(0, event.cursor.value()[1]), len(bytes)))
                normalized_cursor = Optional[Tuple[Int, Int]]((min(a, b), max(a, b)))
            var valid_clauses = True
            var normalized_clauses = List[Clause]()
            for clause in event.clauses:
                if (
                    clause.start >= clause.end
                    or clause.end > event.text.byte_length()
                    or floor_boundary(event.text.as_bytes(), clause.start) != clause.start
                    or floor_boundary(event.text.as_bytes(), clause.end) != clause.end
                ):
                    valid_clauses = False
                    break
                normalized_clauses.append(clause)
            if not valid_clauses:
                normalized_clauses = List[Clause]()
            self.state = Optional[CompositionState](
                CompositionState(event.text.copy(), normalized_cursor, normalized_clauses^)
            )
            return ImeEffect.ignore()
        if event.kind == ImeEventKind.Commit:
            self.state = None
            return ImeEffect.commit(event.text.copy())
        if event.kind == ImeEventKind.Select:
            return ImeEffect.select(event.start, event.end)
        if event.kind == ImeEventKind.Finish:
            if not self.state:
                return ImeEffect.ignore()
            var text = self.state.value().text.copy()
            self.state = None
            return ImeEffect.commit(text)
        if event.kind == ImeEventKind.Cancel:
            self.state = None
        return ImeEffect.ignore()


@fieldwise_init
struct ImeText(Movable):
    """Bounded text and selection window exposed to an input method."""

    var text: String
    var start: Int
    var selection_start: Int
    var selection_end: Int

    def selection(self) -> Tuple[Int, Int]:
        return (self.selection_start, self.selection_end)

    def copy(self) -> ImeText:
        return ImeText(self.text.copy(), self.start, self.selection_start, self.selection_end)

    def word_at(self, at: Int) -> Tuple[Int, Int]:
        """Return the UAX #29 word containing `at`, or an empty range there."""
        for segment in split_word_bound_indices(self.text):
            var end = segment.start + segment.text.byte_length()
            if segment.start <= at and at < end and not _ime_whitespace_only(segment.text):
                return (segment.start, end)
        return (at, at)


def _ime_is_whitespace(cp: UInt32) -> Bool:
    return (
        0x09 <= cp <= 0x0D
        or cp == 0x20
        or cp == 0x85
        or cp == 0xA0
        or cp == 0x1680
        or 0x2000 <= cp <= 0x200A
        or cp == 0x2028
        or cp == 0x2029
        or cp == 0x202F
        or cp == 0x205F
        or cp == 0x3000
    )


def _ime_whitespace_only(text: String) -> Bool:
    var bytes = text.as_bytes()
    var at = 0
    while at < len(bytes):
        var cp = cp_at(bytes, at)
        if not _ime_is_whitespace(cp):
            return False
        at += utf8_len(bytes[at])
    return True


def _ime_range(text: String, anchor: Int, focus: Int) -> Tuple[Int, Int]:
    var bytes = text.as_bytes()
    var start = floor_boundary(bytes, max(0, min(anchor, focus)))
    var end = floor_boundary(bytes, max(0, max(anchor, focus)))
    return (start, end)


def _ime_text_slice(text: String, start: Int, end: Int, a: Int, b: Int) -> ImeText:
    return ImeText(String(text[byte=start:end]), start, a - start, b - start)


def ime_text(
    text: String, anchor: Int, focus: Int, secure: Bool = False, composing: Bool = False
) -> Optional[ImeText]:
    """Return up to 1 KiB of same-paragraph context on each side of the selection.

    Callers pass the editor's secure and composition state so private or marked text is never
    exposed to a platform input method.
    """
    if secure or composing:
        return None
    var bounds = _ime_range(text, anchor, focus)
    var a = bounds[0]
    var b = bounds[1]
    var bytes = text.as_bytes()
    var lo = ceil_boundary(bytes, max(0, a - 1024))
    var start = lo
    for i in range(lo, a):
        if bytes[i] == 10:
            start = i + 1
    var hi = floor_boundary(bytes, min(b + 1024, len(bytes)))
    var end = hi
    for i in range(b, hi):
        if bytes[i] == 10:
            end = i
            break
    return Optional[ImeText](_ime_text_slice(text, start, end, a, b))


def _splits_crlf(text: String, index: Int) -> Bool:
    var bytes = text.as_bytes()
    return index > 0 and index < len(bytes) and bytes[index - 1] == 13 and bytes[index] == 10


def _snap_window_start(text: String, raw: Int, a: Int, b: Int, max_bytes: Int) -> Int:
    var bytes = text.as_bytes()
    var start = ceil_boundary(bytes, min(raw, a))
    if _splits_crlf(text, start):
        if start < a:
            start += 1
        elif b - (start - 1) <= max_bytes:
            start -= 1
    return start


def _snap_window_end(text: String, raw: Int, b: Int, start: Int, max_bytes: Int) -> Int:
    var bytes = text.as_bytes()
    var end = floor_boundary(bytes, min(raw, len(bytes)))
    end = max(end, b)
    if _splits_crlf(text, end):
        if end > b:
            end -= 1
        elif end < len(bytes) and (end + 1) - start <= max_bytes:
            end += 1
    return end


def ime_text_window(
    text: String,
    anchor: Int,
    focus: Int,
    prev_start: Optional[Int] = None,
    max_bytes: Int = 4096,
    secure: Bool = False,
    composing: Bool = False,
) -> Optional[ImeText]:
    """Return a bounded multi-paragraph input-method window, keeping a stable prior origin."""
    if secure or composing:
        return None
    var bounds = _ime_range(text, anchor, focus)
    var a = bounds[0]
    var b = bounds[1]
    var bytes = text.as_bytes()
    var selection_len = b - a
    if selection_len > max_bytes:
        return None
    var slack = max_bytes - selection_len
    var margin = min(max_bytes // 8, slack // 4)

    if prev_start:
        var previous = prev_start.value()
        if (
            previous <= a
            and b - previous <= max_bytes
            and previous <= len(bytes)
            and is_boundary(bytes, previous)
            and not _splits_crlf(text, previous)
        ):
            var kept_end = _snap_window_end(text, previous + max_bytes, b, previous, max_bytes)
            var left_ok = previous == 0 or a - previous >= margin
            var right_ok = kept_end == len(bytes) or kept_end - b >= margin
            if left_ok and right_ok:
                return Optional[ImeText](_ime_text_slice(text, previous, kept_end, a, b))

    if len(bytes) <= max_bytes:
        return Optional[ImeText](_ime_text_slice(text, 0, len(bytes), a, b))

    var half = slack // 2
    var start = _snap_window_start(text, max(0, a - half), a, b, max_bytes)
    var end = _snap_window_end(text, start + max_bytes, b, start, max_bytes)
    return Optional[ImeText](_ime_text_slice(text, start, end, a, b))
