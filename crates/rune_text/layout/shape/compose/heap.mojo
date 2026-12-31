# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/shape/compose_heap.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Small max-heaps keyed by the last property insertion index."""

from std.collections import List


def _push_max_heap(mut heap: List[Tuple[Int, Int]], item: Tuple[Int, Int]):
    heap.append(item)
    var child = len(heap) - 1
    while child > 0:
        var parent = (child - 1) // 2
        if heap[parent][0] >= heap[child][0]:
            break
        var swap = heap[parent]
        heap[parent] = heap[child]
        heap[child] = swap
        child = parent


def _latest_active(mut heap: List[Tuple[Int, Int]], at: Int) -> Optional[Int]:
    while len(heap) > 0 and heap[0][1] <= at:
        var last = heap.pop()
        if len(heap) > 0:
            heap[0] = last
            var parent = 0
            while True:
                var left = parent * 2 + 1
                if left >= len(heap):
                    break
                var right = left + 1
                var child = left
                if right < len(heap) and heap[right][0] > heap[left][0]:
                    child = right
                if heap[parent][0] >= heap[child][0]:
                    break
                var swap = heap[parent]
                heap[parent] = heap[child]
                heap[child] = swap
                parent = child
    if len(heap) == 0:
        return None
    return Optional[Int](heap[0][0])


struct PropHeaps(Movable):
    """One lazy-expiry max-heap per property kind."""

    var values: List[List[Tuple[Int, Int]]]

    def __init__(out self):
        self.values = List[List[Tuple[Int, Int]]]()
        for _ in range(16):
            self.values.append(List[Tuple[Int, Int]]())

    def push(mut self, kind: Int, item: Tuple[Int, Int]):
        _push_max_heap(self.values[kind], item)

    def latest_active(mut self, kind: Int, at: Int) -> Optional[Int]:
        return _latest_active(self.values[kind], at)
