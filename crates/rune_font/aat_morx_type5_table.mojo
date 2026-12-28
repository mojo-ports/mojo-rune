# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded morx chain/table wrapper for the standalone type-5 insertion executor."""

from rune_font.aat_morx_header import parse_aat_morx_header
from rune_font.aat_morx_chain_header import parse_aat_morx_chain_header
from rune_font.aat_morx_chain_subtable import aat_morx_chain_subtable
from rune_font.aat_morx_coverage import aat_morx_coverage
from rune_font.aat_morx_subtable_eligible import aat_morx_subtable_eligible
from rune_font.aat_stx import aat_stx_valid
from rune_font.aat_morx_type5_apply import aat_morx_type5_apply
from rune_font.otl import GlyphInfo

comptime MORX5_TABLE_MAX_CHAINS = 64
comptime MORX5_TABLE_MAX_SUBTABLES = 256


@fieldwise_init
struct AatMorxType5TableResult(Copyable, ImplicitlyCopyable):
    var supported: Bool
    var budget_left: UInt32
    var expansion_limit_exceeded: Bool


def _morx5_table_u32(data: Span[UInt8, _], offset: Int) -> Optional[UInt32]:
    if offset < 0 or offset + 4 > len(data):
        return Optional[UInt32]()
    return (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16) | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])


def _morx5_table_body_valid(body: Span[UInt8, _]) -> Bool:
    if len(body) < 20 or not aat_stx_valid(body, 8):
        return False
    var actions_offset = _morx5_table_u32(body, 16)
    return Bool(actions_offset) and actions_offset.value() <= UInt32(len(body))


def aat_morx_type5_table_supported(data: Span[UInt8, _], is_rtl: Bool) -> Bool:
    """Accept one active, featureless, forward type-5 subtable across the whole table."""
    var header = parse_aat_morx_header(data)
    if not header or header.value().chain_count == 0 or header.value().chain_count > MORX5_TABLE_MAX_CHAINS:
        return False
    var chain_offset = UInt32(8)
    var active_count = 0
    for _ in range(Int(header.value().chain_count)):
        var chain_header = parse_aat_morx_chain_header(data, chain_offset)
        if not chain_header:
            return False
        var ch = chain_header.value()
        if ch.feature_count != 0 or ch.subtable_count > MORX5_TABLE_MAX_SUBTABLES:
            return False
        var chain_end = UInt64(chain_offset) + UInt64(ch.chain_length)
        if chain_end > UInt64(len(data)) or chain_end > UInt64(0xFFFFFFFF):
            return False
        var chain = data[Int(chain_offset):Int(chain_end)]
        for index in range(Int(ch.subtable_count)):
            var sub = aat_morx_chain_subtable(chain, UInt32(index))
            if not sub:
                return False
            if not aat_morx_subtable_eligible(sub.value().coverage, sub.value().flags, ch.default_flags, False):
                continue
            var coverage = aat_morx_coverage(sub.value().coverage, is_rtl)
            if coverage.skip_for_direction:
                continue
            if coverage.subtable_type != 5 or coverage.reverse_glyphs:
                return False
            var body_start = Int(sub.value().offset) + 12
            var body_end = Int(sub.value().offset + sub.value().length)
            if not _morx5_table_body_valid(chain[body_start:body_end]):
                return False
            active_count += 1
            if active_count > 1:
                return False
        chain_offset = UInt32(chain_end)
    return active_count == 1


def aat_morx_apply_type5_table(
    data: Span[UInt8, _], is_rtl: Bool, mut glyphs: List[GlyphInfo],
    max_len: UInt32, mut budget: UInt32,
) -> AatMorxType5TableResult:
    """Apply a supported single-subtable type-5 table without mutating unsupported tables."""
    if not aat_morx_type5_table_supported(data, is_rtl):
        return AatMorxType5TableResult(False, budget, False)
    var header = parse_aat_morx_header(data)
    if not header:
        return AatMorxType5TableResult(False, budget, False)
    var chain_offset = UInt32(8)
    for _ in range(Int(header.value().chain_count)):
        var chain_header = parse_aat_morx_chain_header(data, chain_offset)
        if not chain_header:
            return AatMorxType5TableResult(False, budget, False)
        var ch = chain_header.value()
        var chain_end = UInt64(chain_offset) + UInt64(ch.chain_length)
        var chain = data[Int(chain_offset):Int(chain_end)]
        for index in range(Int(ch.subtable_count)):
            var sub = aat_morx_chain_subtable(chain, UInt32(index))
            if not sub:
                return AatMorxType5TableResult(False, budget, False)
            if not aat_morx_subtable_eligible(sub.value().coverage, sub.value().flags, ch.default_flags, False):
                continue
            var coverage = aat_morx_coverage(sub.value().coverage, is_rtl)
            if coverage.skip_for_direction:
                continue
            var body_start = Int(sub.value().offset) + 12
            var body_end = Int(sub.value().offset + sub.value().length)
            var applied = aat_morx_type5_apply(chain[body_start:body_end], glyphs, max_len, budget)
            return AatMorxType5TableResult(True, applied.budget_left, applied.expansion_limit_exceeded)
        chain_offset = UInt32(chain_end)
    return AatMorxType5TableResult(False, budget, False)
