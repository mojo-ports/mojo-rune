# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/edit/hints.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Copyable streaming seed-zero XXH64 state for edit/preedit text."""
from rune_text_types.tt_edit_text_hash import _P1, _P2, _P5, _round, _merge_lanes, _finalize_tail


@fieldwise_init
struct TextHasher(Copyable, ImplicitlyCopyable):
    var total_len: UInt64
    var v1: UInt64
    var v2: UInt64
    var v3: UInt64
    var v4: UInt64
    var mem0: UInt64
    var mem1: UInt64
    var mem2: UInt64
    var mem3: UInt64
    var mem_len: Int
    var large: Bool

    @staticmethod
    def new() -> TextHasher:
        return TextHasher(
            0, _P1 + _P2, _P2, 0, UInt64(0) - _P1,
            0, 0, 0, 0, 0, False,
        )

    def _get_mem_byte(self, index: Int) -> UInt8:
        var word: UInt64
        if index < 8:
            word = self.mem0
        elif index < 16:
            word = self.mem1
        elif index < 24:
            word = self.mem2
        else:
            word = self.mem3
        var offset = index % 8
        return UInt8((word >> UInt64(offset * 8)) & UInt64(255))

    def _set_mem_byte(mut self, index: Int, value: UInt8):
        var shift = UInt64((index % 8) * 8)
        var mask = UInt64(255) << shift
        if index < 8:
            self.mem0 = (self.mem0 & ~mask) | (UInt64(value) << shift)
        elif index < 16:
            self.mem1 = (self.mem1 & ~mask) | (UInt64(value) << shift)
        elif index < 24:
            self.mem2 = (self.mem2 & ~mask) | (UInt64(value) << shift)
        else:
            self.mem3 = (self.mem3 & ~mask) | (UInt64(value) << shift)

    def _round_mem(mut self):
        self.v1 = _round(self.v1, self.mem0)
        self.v2 = _round(self.v2, self.mem1)
        self.v3 = _round(self.v3, self.mem2)
        self.v4 = _round(self.v4, self.mem3)
        self.large = True

    def update(mut self, data: Span[UInt8, _]):
        self.total_len += UInt64(len(data))
        var at = 0
        var fill = 32 - self.mem_len
        if len(data) < fill:
            for i in range(len(data)):
                self._set_mem_byte(self.mem_len + i, data[i])
            self.mem_len += len(data)
            return
        if self.mem_len > 0:
            for i in range(fill):
                self._set_mem_byte(self.mem_len + i, data[i])
            self._round_mem()
            self.mem_len = 0
            at = fill
        while len(data) - at >= 32:
            self.v1 = _round(self.v1, _read_stream_u64(data, at))
            self.v2 = _round(self.v2, _read_stream_u64(data, at + 8))
            self.v3 = _round(self.v3, _read_stream_u64(data, at + 16))
            self.v4 = _round(self.v4, _read_stream_u64(data, at + 24))
            self.large = True
            at += 32
        self.mem0 = 0
        self.mem1 = 0
        self.mem2 = 0
        self.mem3 = 0
        self.mem_len = 0
        while at < len(data):
            self._set_mem_byte(self.mem_len, data[at])
            self.mem_len += 1
            at += 1

    def update_text(mut self, text: String):
        self.update(text.as_bytes())

    def finish(self) -> UInt64:
        var base = _merge_lanes(self.v1, self.v2, self.v3, self.v4) if self.large else _P5
        var tail = List[UInt8]()
        for i in range(self.mem_len):
            tail.append(self._get_mem_byte(i))
        var final_hash = base + self.total_len
        return _finalize_tail(final_hash, Span(tail), 0)


def _read_stream_u64(bytes: Span[UInt8, _], at: Int) -> UInt64:
    var value: UInt64 = 0
    for i in range(8):
        value |= UInt64(bytes[at + i]) << UInt64(i * 8)
    return value
