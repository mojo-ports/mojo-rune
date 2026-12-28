# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded ordered dispatch for featureless morx chains with supported subtables."""

from rune_font.aat_morx_header import parse_aat_morx_header
from rune_font.aat_morx_chain_header import parse_aat_morx_chain_header
from rune_font.aat_morx_chain_subtable import aat_morx_chain_subtable
from rune_font.aat_morx_coverage import aat_morx_coverage
from rune_font.aat_morx_type0_table import aat_morx_type0_table_supported, aat_morx_apply_type0_table
from rune_font.aat_morx_type1_table import aat_morx_type1_table_supported, aat_morx_apply_type1_table
from rune_font.aat_morx_type2_table import aat_morx_type2_table_supported, aat_morx_apply_type2_table
from rune_font.aat_morx_type4_table import aat_morx_type4_table_supported, aat_morx_apply_type4_table
from rune_font.aat_morx_type5_table import aat_morx_type5_table_supported, aat_morx_apply_type5_table
from rune_font.aat_chain_flags import AatFeatureSelection
from rune_font.aat_morx_feature_decision import aat_morx_chain_feature_decision
from rune_font.aat_morx_order import (
    aat_morx_begin_subtable_order, aat_morx_restore_subtable_order,
)
from rune_font.aat_morx_cluster_plan import aat_morx_plan_clusters
from rune_font.shape_ranged import Feature
from rune_font.aat_morx_type0_table import aat_morx_type0_apply_subtable
from rune_font.aat_morx_type1_table import aat_morx_type1_apply_subtable
from rune_font.aat_morx_type2_table import aat_morx_type2_apply_subtable
from rune_font.aat_morx_type4_table import aat_morx_type4_apply_subtable
from rune_font.aat_morx_type5_apply import aat_morx_type5_apply
from rune_font.otl import GlyphInfo

comptime MORX_DISPATCH_MAX_CHAINS = 64
comptime MORX_DISPATCH_MAX_SUBTABLES = 256


def _morx_dispatch_u32(data: Span[UInt8, _], offset: Int) -> Optional[UInt32]:
    if offset < 0 or offset + 4 > len(data):
        return Optional[UInt32]()
    return (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16) | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])


def _morx_dispatch_put_u16(mut out: List[UInt8], value: UInt16):
    out.append(UInt8(value >> 8))
    out.append(UInt8(value & UInt16(0xFF)))


def _morx_dispatch_put_u32(mut out: List[UInt8], value: UInt32):
    out.append(UInt8(value >> 24))
    out.append(UInt8((value >> 16) & UInt32(0xFF)))
    out.append(UInt8((value >> 8) & UInt32(0xFF)))
    out.append(UInt8(value & UInt32(0xFF)))


def _morx_dispatch_singleton(
    version: UInt16, default_flags: UInt32, subtable: Span[UInt8, _],
    normalized_coverage: UInt32,
) -> List[UInt8]:
    var out = List[UInt8]()
    _morx_dispatch_put_u16(out, version)
    _morx_dispatch_put_u16(out, UInt16(0))
    _morx_dispatch_put_u32(out, UInt32(1))
    _morx_dispatch_put_u32(out, default_flags)
    _morx_dispatch_put_u32(out, UInt32(16 + len(subtable)))
    _morx_dispatch_put_u32(out, UInt32(0))
    _morx_dispatch_put_u32(out, UInt32(1))
    for byte in subtable:
        out.append(byte)
    # The caller reverses the glyph buffer for logical-order execution. Keep the
    # synthetic one-subtable table in logical order to avoid a second reversal.
    var coverage_at = len(out) - len(subtable) + 4
    out[coverage_at] = UInt8(normalized_coverage >> 24)
    out[coverage_at + 1] = UInt8((normalized_coverage >> 16) & UInt32(0xFF))
    out[coverage_at + 2] = UInt8((normalized_coverage >> 8) & UInt32(0xFF))
    out[coverage_at + 3] = UInt8(normalized_coverage & UInt32(0xFF))
    return out^


def _morx_dispatch_logical_coverage(coverage: UInt32) -> UInt32:
    # Logical-order coverage always computes reverse=false after the caller has
    # applied the original coverage's order around the body.
    return (coverage & ~UInt32(0x40000000)) | UInt32(0x10000000)


def _morx_dispatch_one_supported(data: Span[UInt8, _], is_rtl: Bool) -> Bool:
    var header = parse_aat_morx_header(data)
    if not header or header.value().chain_count != 1:
        return False
    var chain = parse_aat_morx_chain_header(data, UInt32(8))
    if not chain or chain.value().feature_count != 0 or chain.value().subtable_count != 1:
        return False
    var sub = aat_morx_chain_subtable(data[8:], UInt32(0))
    if not sub:
        return False
    var coverage = aat_morx_coverage(sub.value().coverage, is_rtl)
    if coverage.skip_for_direction:
        return False
    if coverage.subtable_type == 0:
        return aat_morx_type0_table_supported(data, is_rtl)
    if coverage.subtable_type == 1:
        return aat_morx_type1_table_supported(data, is_rtl)
    if coverage.subtable_type == 2:
        return aat_morx_type2_table_supported(data, is_rtl)
    if coverage.subtable_type == 4:
        return aat_morx_type4_table_supported(data)
    if coverage.subtable_type == 5:
        return aat_morx_type5_table_supported(data, is_rtl)
    return False


def aat_morx_dispatch_supported(data: Span[UInt8, _], is_rtl: Bool) -> Bool:
    """Accept featureless chains whose active subtables have supported execution bodies."""
    var selectors = List[AatFeatureSelection]()
    return aat_morx_dispatch_supported_with_selectors(data, is_rtl, Span(selectors))


def aat_morx_dispatch_supported_with_selectors(
    data: Span[UInt8, _], is_rtl: Bool, selectors: Span[AatFeatureSelection, _],
) -> Bool:
    """Preflight supported feature-selected chains; ranged selectors are not accepted here."""
    var header = parse_aat_morx_header(data)
    if not header or header.value().chain_count == 0 or header.value().chain_count > MORX_DISPATCH_MAX_CHAINS:
        return False
    var chain_offset = UInt32(8)
    var saw_active = False
    for _ in range(Int(header.value().chain_count)):
        var chain_header = parse_aat_morx_chain_header(data, chain_offset)
        if not chain_header:
            return False
        var ch = chain_header.value()
        if ch.subtable_count > MORX_DISPATCH_MAX_SUBTABLES:
            return False
        var chain_end = UInt64(chain_offset) + UInt64(ch.chain_length)
        if chain_end > UInt64(len(data)):
            return False
        var chain = data[Int(chain_offset):Int(chain_end)]
        for index in range(Int(ch.subtable_count)):
            var sub = aat_morx_chain_subtable(chain, UInt32(index))
            if not sub:
                return False
            var decision = aat_morx_chain_feature_decision(
                chain, selectors, sub.value().coverage, sub.value().flags, False, is_rtl,
            )
            if not decision:
                return False
            if not decision.value().subtable_eligible:
                continue
            var sub_start = Int(sub.value().offset)
            var sub_end = Int(sub.value().offset + sub.value().length)
            var singleton = _morx_dispatch_singleton(
                header.value().version, decision.value().active_flags, chain[sub_start:sub_end],
                _morx_dispatch_logical_coverage(sub.value().coverage),
            )
            if not _morx_dispatch_one_supported(Span(singleton), is_rtl):
                return False
            saw_active = True
        chain_offset = UInt32(chain_end)
    return saw_active


def aat_morx_apply_dispatch(
    data: Span[UInt8, _], is_rtl: Bool, mut glyphs: List[GlyphInfo], mut budget: UInt32,
) raises -> Bool:
    """Apply each eligible supported subtable in original chain order, atomically gated first."""
    var selectors = List[AatFeatureSelection]()
    return aat_morx_apply_dispatch_with_selectors(
        data, is_rtl, Span(selectors), glyphs, budget,
    )


def aat_morx_apply_dispatch_with_selectors(
    data: Span[UInt8, _], is_rtl: Bool, selectors: Span[AatFeatureSelection, _],
    mut glyphs: List[GlyphInfo], mut budget: UInt32,
) raises -> Bool:
    """Apply active global-feature subtables in original chain order after complete preflight."""
    if len(glyphs) == 0 or budget == 0 or not aat_morx_dispatch_supported_with_selectors(data, is_rtl, selectors):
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
            var decision = aat_morx_chain_feature_decision(
                chain, selectors, sub.value().coverage, sub.value().flags, False, is_rtl,
            )
            if not decision:
                return False
            if not decision.value().subtable_eligible:
                continue
            var coverage = aat_morx_coverage(sub.value().coverage, is_rtl)
            var sub_start = Int(sub.value().offset)
            var sub_end = Int(sub.value().offset + sub.value().length)
            var singleton = _morx_dispatch_singleton(
                header.value().version, decision.value().active_flags, chain[sub_start:sub_end],
                _morx_dispatch_logical_coverage(sub.value().coverage),
            )
            var order = aat_morx_begin_subtable_order(glyphs, sub.value().coverage, is_rtl)
            if not order.direction_eligible:
                continue
            var expansion_limit_exceeded = False
            if coverage.subtable_type == 0:
                _ = aat_morx_apply_type0_table(Span(singleton), is_rtl, glyphs, budget)
            elif coverage.subtable_type == 1:
                _ = aat_morx_apply_type1_table(Span(singleton), is_rtl, glyphs, budget)
            elif coverage.subtable_type == 2:
                _ = aat_morx_apply_type2_table(Span(singleton), is_rtl, glyphs, budget)
            elif coverage.subtable_type == 4:
                _ = aat_morx_apply_type4_table(Span(singleton), glyphs, budget)
            elif coverage.subtable_type == 5:
                var max_len = UInt32(len(glyphs) * 64 + 4096)
                var applied = aat_morx_apply_type5_table(
                    Span(singleton), is_rtl, glyphs, max_len, budget,
                )
                budget = applied.budget_left
                expansion_limit_exceeded = applied.expansion_limit_exceeded
            aat_morx_restore_subtable_order(glyphs, order)
            if expansion_limit_exceeded:
                raise Error("AAT morx insertion expansion limit exceeded")
        chain_offset = UInt32(chain_end)
    return True


def aat_morx_ranged_dispatch_supported(data: Span[UInt8, _], is_rtl: Bool) -> Bool:
    """Preflight every direction-active subtable for per-cluster ranged execution."""
    var header = parse_aat_morx_header(data)
    if not header or header.value().chain_count == 0 or header.value().chain_count > MORX_DISPATCH_MAX_CHAINS:
        return False
    var chain_offset = UInt32(8)
    var saw_active = False
    for _ in range(Int(header.value().chain_count)):
        var chain_header = parse_aat_morx_chain_header(data, chain_offset)
        if not chain_header:
            return False
        var ch = chain_header.value()
        if ch.subtable_count > MORX_DISPATCH_MAX_SUBTABLES:
            return False
        var chain_end = UInt64(chain_offset) + UInt64(ch.chain_length)
        if chain_end > UInt64(len(data)):
            return False
        var chain = data[Int(chain_offset):Int(chain_end)]
        for index in range(Int(ch.subtable_count)):
            var sub = aat_morx_chain_subtable(chain, UInt32(index))
            if not sub:
                return False
            var coverage = aat_morx_coverage(sub.value().coverage, is_rtl)
            if coverage.skip_for_direction:
                continue
            var singleton = _morx_dispatch_singleton(
                header.value().version, sub.value().flags, chain[Int(sub.value().offset):Int(sub.value().offset + sub.value().length)],
                _morx_dispatch_logical_coverage(sub.value().coverage),
            )
            if not _morx_dispatch_one_supported(Span(singleton), is_rtl):
                return False
            saw_active = True
        chain_offset = UInt32(chain_end)
    return saw_active


def aat_morx_apply_dispatch_ranged(
    data: Span[UInt8, _], is_rtl: Bool, features: Span[Feature, _],
    feat_data: Span[UInt8, _], mut glyphs: List[GlyphInfo], mut budget: UInt32,
) raises -> Bool:
    """Apply supported subtables to per-cluster eligible runs in chain order."""
    if (
        len(glyphs) == 0 or budget == 0
        or not aat_morx_ranged_dispatch_supported(data, is_rtl)
    ):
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
        for sub_index in range(Int(ch.subtable_count)):
            var sub = aat_morx_chain_subtable(chain, UInt32(sub_index))
            if not sub:
                return False
            var order = aat_morx_begin_subtable_order(glyphs, sub.value().coverage, is_rtl)
            if not order.direction_eligible:
                continue
            var clusters = List[UInt32]()
            for glyph in glyphs:
                clusters.append(glyph.cluster)
            var plan = aat_morx_plan_clusters(
                chain, features, feat_data, Span(clusters), is_rtl,
            )
            if not plan:
                aat_morx_restore_subtable_order(glyphs, order)
                return False
            var sub_start = Int(sub.value().offset)
            var sub_end = Int(sub.value().offset + sub.value().length)
            var body = chain[sub_start + 12:sub_end]
            var updated = List[GlyphInfo]()
            for group_index in range(len(plan.value().groups)):
                var start = Int(plan.value().groups[group_index].glyph_start)
                var end = Int(plan.value().groups[group_index].glyph_end)
                if end > len(glyphs) or start > end:
                    aat_morx_restore_subtable_order(glyphs, order)
                    return False
                if plan.value().groups[group_index].subtables[sub_index].eligible:
                    var run = List[GlyphInfo]()
                    for i in range(start, end):
                        run.append(glyphs[i])
                    var coverage = aat_morx_coverage(sub.value().coverage, is_rtl)
                    var emit_eot = end == len(glyphs)
                    if coverage.subtable_type == 0:
                        aat_morx_type0_apply_subtable(body, run, budget, emit_eot)
                    elif coverage.subtable_type == 1:
                        aat_morx_type1_apply_subtable(body, run, budget, emit_eot)
                    elif coverage.subtable_type == 2:
                        aat_morx_type2_apply_subtable(body, run, budget, emit_eot)
                    elif coverage.subtable_type == 4:
                        aat_morx_type4_apply_subtable(body, run, budget)
                    elif coverage.subtable_type == 5:
                        var max_len = UInt32(len(glyphs) * 64 + 4096)
                        var outside_len = len(updated) + len(glyphs) - end
                        max_len = max_len - UInt32(outside_len)
                        var applied = aat_morx_type5_apply(
                            body, run, max_len, budget, emit_eot,
                        )
                        budget = applied.budget_left
                        if applied.expansion_limit_exceeded:
                            aat_morx_restore_subtable_order(glyphs, order)
                            raise Error("AAT morx insertion expansion limit exceeded")
                    for glyph in run:
                        updated.append(glyph)
                else:
                    for i in range(start, end):
                        updated.append(glyphs[i])
            glyphs = updated^
            aat_morx_restore_subtable_order(glyphs, order)
        chain_offset = UInt32(chain_end)
    return True
