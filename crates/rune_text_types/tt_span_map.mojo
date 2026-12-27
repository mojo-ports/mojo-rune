# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/span/map.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Byte intervals with later-entry-wins precedence and a cursor for monotonic queries."""


@fieldwise_init
struct SpanMapEntry[T: Copyable & Deinitable](Copyable):
    var start: UInt
    var end: UInt
    var value: Self.T


@fieldwise_init
struct _Bound(Copyable, ImplicitlyCopyable):
    var offset: UInt
    # The original entry index for a start bound, or -1 for an end bound.
    var entry: Int


def _sort_bounds(mut bounds: List[_Bound]):
    var count = len(bounds)
    var scratch = List[_Bound](length=count, fill=_Bound(0, -1))
    var width = 1
    while width < count:
        for start in range(0, count, 2 * width):
            var mid = min(start + width, count)
            var end = min(mid + width, count)
            var left = start
            var right = mid
            for at in range(start, end):
                if right == end or (left < mid and bounds[left].offset <= bounds[right].offset):
                    scratch[at] = bounds[left]
                    left += 1
                else:
                    scratch[at] = bounds[right]
                    right += 1
        for at in range(count):
            bounds[at] = scratch[at]
        width *= 2


def _heap_push(mut heap: List[Int], index: Int):
    var at = len(heap)
    heap.append(index)
    while at > 0:
        var parent = (at - 1) // 2
        if heap[parent] >= index:
            break
        heap[at] = heap[parent]
        at = parent
    heap[at] = index


def _heap_pop(mut heap: List[Int]):
    var last = heap.pop()
    if len(heap) == 0:
        return
    var at = 0
    while 2 * at + 1 < len(heap):
        var child = 2 * at + 1
        if child + 1 < len(heap) and heap[child + 1] > heap[child]:
            child += 1
        if last >= heap[child]:
            break
        heap[at] = heap[child]
        at = child
    heap[at] = last


def flatten_into[T: Copyable & Deinitable](input: List[SpanMapEntry[T]], mut out: List[SpanMapEntry[T]]):
    """Appends intervals where the last covering entry wins. Takes O(n log n) time."""
    var bounds = List[_Bound](capacity=2 * len(input))
    for index in range(len(input)):
        bounds.append(_Bound(input[index].start, index))
        bounds.append(_Bound(input[index].end, -1))
    _sort_bounds(bounds)

    var active = List[Int]()
    var next_bound = 0
    var previous_winner = -1
    while next_bound < len(bounds):
        var start = bounds[next_bound].offset
        while next_bound < len(bounds) and bounds[next_bound].offset == start:
            var entry = bounds[next_bound].entry
            if entry >= 0:
                _heap_push(active, entry)
            next_bound += 1
        if next_bound == len(bounds):
            break
        while len(active) > 0 and input[active[0]].end <= start:
            _heap_pop(active)
        if len(active) == 0:
            previous_winner = -1
            continue

        var winner = active[0]
        var end = bounds[next_bound].offset
        if winner == previous_winner:
            out[len(out) - 1].end = end
        else:
            out.append(SpanMapEntry[T](start, end, input[winner].value.copy()))
            previous_winner = winner


struct SpanMap[T: Copyable & Deinitable](Movable):
    var _entries: List[SpanMapEntry[Self.T]]
    var _cursor: Int

    def __init__(out self):
        self._entries = List[SpanMapEntry[Self.T]]()
        self._cursor = 0

    @staticmethod
    def empty() -> Self:
        return Self()

    @staticmethod
    def new(input: List[SpanMapEntry[Self.T]]) -> Self:
        var map = Self.empty()
        var raw = List[SpanMapEntry[Self.T]](capacity=len(input))
        var disjoint = True
        var last_end = UInt(0)
        for entry in input:
            if entry.start >= entry.end:
                continue
            if entry.start < last_end:
                disjoint = False
            last_end = max(last_end, entry.end)
            raw.append(entry.copy())
        if disjoint:
            map._entries = raw^
        else:
            flatten_into(raw, map._entries)
        return map^

    def is_empty(self) -> Bool:
        return len(self._entries) == 0

    def _seek(mut self, at: UInt) -> Int:
        """Find the first interval with an end strictly after the query byte."""
        var index = self._cursor
        if index == 0 or self._entries[index - 1].end <= at:
            while index < len(self._entries) and self._entries[index].end <= at:
                index += 1
        else:
            var end = index
            index = 0
            while index < end:
                var mid = index + (end - index) // 2
                if self._entries[mid].end <= at:
                    index = mid + 1
                else:
                    end = mid
        self._cursor = index
        return index

    def get(mut self, at: UInt) -> Optional[Self.T]:
        var index = self._seek(at)
        if index < len(self._entries) and self._entries[index].start <= at:
            return self._entries[index].value.copy()
        return None

    def overlaps(mut self, start: UInt, end: UInt) -> Bool:
        if start >= end:
            return False
        var index = self._seek(start)
        return index < len(self._entries) and self._entries[index].start < end

    def for_each_in[S: AnyType](
        mut self,
        start: UInt,
        end: UInt,
        mut state: S,
        visit: def(mut S, UInt, UInt, Optional[Self.T]) thin -> None,
    ):
        """Visits covered intervals and uncovered gaps clipped to the query range."""
        if start >= end:
            return
        var index = self._seek(start)
        var pos = start
        while index < len(self._entries):
            ref entry = self._entries[index]
            if entry.start >= end:
                break
            if pos < entry.start:
                visit(state, pos, entry.start, None)
            var piece_end = min(entry.end, end)
            visit(state, max(pos, entry.start), piece_end, entry.value.copy())
            pos = piece_end
            if entry.end >= end:
                break
            index += 1
        self._cursor = index
        if pos < end:
            visit(state, pos, end, None)
