# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-patch/src/diff.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Control-record Writer and the match Translator of bidiff 1.0.0.

Deviation: Rust's Translator calls an `on_control` closure for each record. Mojo closures cannot
capture a writer here, so the Translator owns its Writer and close() returns the output bytes.
"""
from rune_patch.apply import MAGIC, VERSION
from rune_patch.diff import Match
from rune_patch.error import MSG_INVALID_MATCH, MSG_SEEK_OUT_OF_BOUNDS
from rune_patch.varint import encode_i64, encode_u64

comptime TR_INITIAL = 0
comptime TR_PENDING = 1
comptime TR_EMPTY = 2


@fieldwise_init
struct Control(Movable):
    """One wire-level bidiff/bipatch control record."""

    var add: List[UInt8]
    var copy: List[UInt8]
    var seek: Int64


struct Writer(Movable):
    """Writes the 8-byte header on creation, then one control record per write()."""

    var out: List[UInt8]

    def __init__(out self):
        self.out = List[UInt8]()
        for b in [UInt8(MAGIC & 0xFF), UInt8((MAGIC >> 8) & 0xFF), UInt8((MAGIC >> 16) & 0xFF), UInt8((MAGIC >> 24) & 0xFF)]:
            self.out.append(b)
        for b in [UInt8(VERSION & 0xFF), UInt8((VERSION >> 8) & 0xFF), UInt8((VERSION >> 16) & 0xFF), UInt8((VERSION >> 24) & 0xFF)]:
            self.out.append(b)

    def write(mut self, control: Control):
        _ = encode_u64(UInt64(len(control.add)), self.out)
        for b in control.add:
            self.out.append(b)
        _ = encode_u64(UInt64(len(control.copy)), self.out)
        for b in control.copy:
            self.out.append(b)
        _ = encode_i64(control.seek, self.out)

    def into_inner(self) -> List[UInt8]:
        return self.out.copy()


def _checked_seek(from_pos: Int, to_pos: Int) raises -> Int64:
    if to_pos >= from_pos:
        return Int64(to_pos - from_pos)
    return -Int64(from_pos - to_pos)


def _validate(m: Match, old_len: Int, new_len: Int) raises:
    if m.add_old_start > old_len or m.add_length > old_len - m.add_old_start:
        raise Error(MSG_INVALID_MATCH)
    if m.add_new_start > new_len or m.add_length > new_len - m.add_new_start:
        raise Error(MSG_INVALID_MATCH)
    var copy_start = m.add_new_start + m.add_length
    if copy_start > m.copy_end or m.copy_end > new_len:
        raise Error(MSG_INVALID_MATCH)


struct Translator(Movable):
    """Turns contiguous matches into control records with relative seeks."""

    var old: List[UInt8]
    var new: List[UInt8]
    var buf: List[UInt8]
    var state: Int
    var pm: Match
    var writer: Writer

    def __init__(out self, var old: List[UInt8], var new: List[UInt8], var writer: Writer):
        self.old = old^
        self.new = new^
        self.buf = List[UInt8]()
        self.state = TR_INITIAL
        self.pm = Match(0, 0, 0, 0)
        self.writer = writer^

    def _emit(mut self, pm: Match, has_next: Bool, next_old_start: Int) raises:
        var seek = Int64(0)
        if has_next:
            seek = _checked_seek(pm.add_old_start + pm.add_length, next_old_start)
        var add = List[UInt8]()
        for i in range(pm.add_length):
            add.append(self.buf[i])
        var copy = List[UInt8]()
        for i in range(pm.copy_start(), pm.copy_end):
            copy.append(self.new[i])
        self.writer.write(Control(add^, copy^, seek))

    def translate(mut self, m: Match) raises:
        _validate(m, len(self.old), len(self.new))
        if self.state == TR_INITIAL:
            if m.add_old_start > 0:
                var seek = _checked_seek(0, m.add_old_start)
                self.state = TR_EMPTY
                self.writer.write(Control(List[UInt8](), List[UInt8](), seek))
        elif self.state == TR_PENDING:
            self.state = TR_EMPTY
            var prev = self.pm
            self._emit(prev, True, m.add_old_start)
        if m.add_length > 0:
            while len(self.buf) < m.add_length:
                self.buf.append(0)
            for i in range(m.add_length):
                self.buf[i] = UInt8((Int(self.new[m.add_new_start + i]) - Int(self.old[m.add_old_start + i]) + 256) % 256)
        self.pm = m
        self.state = TR_PENDING

    def close(var self) raises -> List[UInt8]:
        if self.state == TR_PENDING:
            self.state = TR_EMPTY
            var last = self.pm
            self._emit(last, False, 0)
        return self.writer.into_inner()
