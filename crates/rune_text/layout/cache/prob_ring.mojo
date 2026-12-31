# Ported from Rune (https://github.com/anomalyco/rune),
# crates/rune-text/src/layout/cache/prob_ring.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded generation buckets for single-hit probationary cache entries."""

from std.collections import List
from std.sys import size_of


comptime PROB_RING_BUCKETS: Int = 4
comptime PROB_RING_MASK: Int = PROB_RING_BUCKETS - 1
comptime PROB_RING_BUCKET_CAP: Int = 4096
comptime PROB_RING_RETAIN_CAP: Int = 512
comptime PROB_MAX_AGE_COMMITS: UInt32 = 1


def _generation_delta(newer: UInt32, older: UInt32) -> UInt32:
    if newer >= older:
        return newer - older
    return UInt32(UInt64(newer) + UInt64(0x100000000) - UInt64(older))


struct ProbRing(Movable):
    """Four bounded buckets; stale keys are checked against the cache before removal."""

    var generations: List[UInt32]
    var buckets: List[List[UInt64]]

    def __init__(out self):
        self.generations = List[UInt32](length=PROB_RING_BUCKETS, fill=0)
        self.buckets = List[List[UInt64]]()
        for _ in range(PROB_RING_BUCKETS):
            self.buckets.append(List[UInt64]())

    def push(mut self, key: UInt64, generation: UInt32) -> Bool:
        var index = Int(generation & UInt32(PROB_RING_MASK))
        ref bucket = self.buckets[index]
        if len(bucket) == 0:
            self.generations[index] = generation
        elif self.generations[index] != generation:
            return False
        if len(bucket) >= PROB_RING_BUCKET_CAP:
            return False
        bucket.append(key)
        return True

    def has_expired(self, generation: UInt32) -> Bool:
        for i in range(PROB_RING_BUCKETS):
            if len(self.buckets[i]) != 0 and _generation_delta(
                generation, self.generations[i]
            ) > PROB_MAX_AGE_COMMITS:
                return True
        return False

    def take_expired(
        mut self, generation: UInt32
    ) -> List[Tuple[UInt64, UInt32]]:
        var expired = List[Tuple[UInt64, UInt32]]()
        for i in range(PROB_RING_BUCKETS):
            ref bucket = self.buckets[i]
            if len(bucket) == 0 or _generation_delta(
                generation, self.generations[i]
            ) <= PROB_MAX_AGE_COMMITS:
                continue
            var used = self.generations[i]
            for key in bucket:
                expired.append((key, used))
            bucket.clear()
            if bucket.capacity() > PROB_RING_RETAIN_CAP:
                self.buckets[i] = List[UInt64]()
            self.generations[i] = 0
        return expired^

    def clear(mut self):
        for i in range(PROB_RING_BUCKETS):
            self.buckets[i].clear()
            if self.buckets[i].capacity() > PROB_RING_RETAIN_CAP:
                self.buckets[i] = List[UInt64]()
            self.generations[i] = 0

    def len(self) -> Int:
        var total = 0
        for i in range(PROB_RING_BUCKETS):
            total += len(self.buckets[i])
        return total

    def heap_bytes(self) -> UInt:
        var total = UInt(PROB_RING_BUCKETS) * UInt(size_of[UInt32]())
        total += UInt(PROB_RING_BUCKETS) * UInt(size_of[List[UInt64]]())
        for i in range(PROB_RING_BUCKETS):
            total += UInt(self.buckets[i].capacity()) * UInt(size_of[UInt64]())
        return total
