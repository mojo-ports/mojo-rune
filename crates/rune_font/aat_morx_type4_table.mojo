# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded morx table dispatch for complete type-4-only chains."""

from rune_font.aat_morx_header import parse_aat_morx_header
from rune_font.aat_morx_chain_header import parse_aat_morx_chain_header
from rune_font.aat_morx_chain_subtable import aat_morx_chain_subtable
from rune_font.aat_morx_coverage import aat_morx_coverage
from rune_font.aat_morx_subtable_eligible import aat_morx_subtable_eligible
from rune_font.aat_non_contextual import aat_apply_non_contextual_glyphinfo
from rune_font.otl import GlyphInfo

comptime MORX_MAX_CHAINS = 64
comptime MORX_MAX_SUBTABLES = 256


def aat_morx_type4_apply_subtable(
    body: Span[UInt8, _], mut glyphs: List[GlyphInfo], mut budget: UInt32,
):
    var result = aat_apply_non_contextual_glyphinfo(glyphs, body, budget)
    budget = result.budget_left
    var kept = List[GlyphInfo]()
    for glyph in glyphs:
        if glyph.gid != 0xFFFF:
            kept.append(glyph)
    glyphs = kept^


def aat_morx_type4_table_supported(data: Span[UInt8, _]) -> Bool:
    """True when every active subtable can be executed by the implemented type-4 pass."""
    var header = parse_aat_morx_header(data)
    if not header or header.value().chain_count == 0 or header.value().chain_count > MORX_MAX_CHAINS:
        return False
    var chain_offset = UInt32(8)
    var saw_active = False
    for _ in range(Int(header.value().chain_count)):
        var chain_header = parse_aat_morx_chain_header(data, chain_offset)
        if not chain_header:
            return False
        var ch = chain_header.value()
        if ch.feature_count != 0 or ch.subtable_count > MORX_MAX_SUBTABLES:
            return False
        var chain_end = UInt64(chain_offset) + UInt64(ch.chain_length)
        if chain_end > UInt64(len(data)) or chain_end > UInt64(0xFFFFFFFF):
            return False
        var chain = data[Int(chain_offset):Int(chain_end)]
        for index in range(Int(ch.subtable_count)):
            var sub = aat_morx_chain_subtable(chain, UInt32(index))
            if not sub:
                return False
            var coverage = aat_morx_coverage(sub.value().coverage, False)
            if not aat_morx_subtable_eligible(
                sub.value().coverage, sub.value().flags, ch.default_flags, False,
            ):
                continue
            if coverage.skip_for_direction:
                continue
            if coverage.subtable_type != 4:
                return False
            saw_active = True
        chain_offset = UInt32(chain_end)
    return saw_active


def aat_morx_apply_type4_table(
    data: Span[UInt8, _], mut glyphs: List[GlyphInfo], mut budget: UInt32,
) -> Bool:
    """Apply the supported type-4-only morx subset; return false without mutation if unsupported."""
    if len(glyphs) == 0 or budget == 0 or not aat_morx_type4_table_supported(data):
        return False
    var header = parse_aat_morx_header(data)
    if not header:
        return False
    var chain_offset = UInt32(8)
    for _ in range(Int(header.value().chain_count)):
        var chain_header = parse_aat_morx_chain_header(data, chain_offset)
        if not chain_header:
            return False
        var ch = chain_header.value()
        var chain_end = UInt64(chain_offset) + UInt64(ch.chain_length)
        var chain = data[Int(chain_offset):Int(chain_end)]
        for index in range(Int(ch.subtable_count)):
            var sub = aat_morx_chain_subtable(chain, UInt32(index))
            if not sub:
                return False
            if not aat_morx_subtable_eligible(
                sub.value().coverage, sub.value().flags, ch.default_flags, False,
            ):
                continue
            var coverage = aat_morx_coverage(sub.value().coverage, False)
            if coverage.skip_for_direction:
                continue
            var body_start = Int(sub.value().offset) + 12
            var body_end = Int(sub.value().offset + sub.value().length)
            var body = chain[body_start:body_end]
            var result = aat_apply_non_contextual_glyphinfo(glyphs, Span(body), budget)
            budget = result.budget_left
        chain_offset = UInt32(chain_end)
    var kept = List[GlyphInfo]()
    for glyph in glyphs:
        if glyph.gid != 0xFFFF:
            kept.append(glyph)
    glyphs = kept^
    return True
