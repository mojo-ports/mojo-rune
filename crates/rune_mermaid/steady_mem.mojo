# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/steady_mem.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Serializable layout memory kept across streaming diagram frames.

Deviations: `Option<f32>` is a `has_` flag beside the value (`along_has`), `Option<[f32; 2]>` is
`origin_has` beside `origin`; `Vec` is `List`; `heap_bytes` keeps Rust's size formula with
Mojo's `size_of`, and the per-id `String` overhead is `size_of[String]()`.
"""
from std.sys import size_of


struct SteadyMemo(Copyable):
    """What one layout leaves for the next build: rank, centre along the rank, depth, names."""

    var rank: List[Int]
    var along: List[Float32]
    var along_has: List[Bool]
    var depth: List[Float32]
    var ids: List[String]

    def __init__(out self):
        self.rank = List[Int]()
        self.along = List[Float32]()
        self.along_has = List[Bool]()
        self.depth = List[Float32]()
        self.ids = List[String]()

    def heap_bytes(self) -> Int:
        var total = size_of[SteadyMemo]()
        total += len(self.rank) * size_of[Int]()
        total += len(self.along) * size_of[Optional[Float32]]()
        total += len(self.depth) * size_of[Float32]()
        for id in self.ids:
            total += size_of[String]() + len(id)
        return total


struct SteadyMemory(Copyable):
    """What a streaming build laid out: one memo per layout, whether it turned upright, the
    origin it was drawn from, and the size it was drawn at."""

    var layouts: List[SteadyMemo]
    var turned: Bool
    var origin_has: Bool
    var origin: SIMD[DType.float32, 2]
    var size: SIMD[DType.float32, 2]

    def __init__(out self):
        self.layouts = List[SteadyMemo]()
        self.turned = False
        self.origin_has = False
        self.origin = SIMD[DType.float32, 2](0.0, 0.0)
        self.size = SIMD[DType.float32, 2](0.0, 0.0)

    def heap_bytes(self) -> Int:
        var total = size_of[SteadyMemory]()
        for m in self.layouts:
            total += m.heap_bytes()
        return total
