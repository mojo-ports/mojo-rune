# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/gsub.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""GSUB lookup execution (types 1-8). Digest/LUT fast paths are omitted: they only skip no-op work."""
from rune_font.be import *
from rune_font.view import View
from rune_font.otl import *
from rune_font.context import *

comptime MAX_NESTING_DEPTH: Int = 64
comptime MAX_LOOKUP_OPS: Int = 65536
comptime MAX_GSUB_EXPANSION_FACTOR: Int = 64
comptime MAX_GSUB_EXPANSION_BASE: Int = 4096

comptime GSUB_SINGLE: UInt16 = 1
comptime GSUB_MULTIPLE: UInt16 = 2
comptime GSUB_ALTERNATE: UInt16 = 3
comptime GSUB_LIGATURE: UInt16 = 4
comptime GSUB_CONTEXT: UInt16 = 5
comptime GSUB_CHAIN_CONTEXT: UInt16 = 6
comptime GSUB_EXTENSION: UInt16 = 7
comptime GSUB_REVERSE_CHAIN: UInt16 = 8

comptime INDIC_POS_PRE_C: UInt8 = 3
comptime INDIC_POS_BASE_C: UInt8 = 4


def merge_cluster_range(mut glyphs: List[GlyphInfo], start0: Int, end0: Int):
    """Merges clusters across `start..end`, extending both boundaries over same-cluster neighbours."""
    var start = start0
    var end = min(end0, len(glyphs))
    if end - start < 2:
        return
    var min_c = glyphs[start].cluster
    for i in range(start + 1, end):
        min_c = min(min_c, glyphs[i].cluster)
    if min_c != glyphs[end - 1].cluster:
        while end < len(glyphs) and glyphs[end - 1].cluster == glyphs[end].cluster:
            end += 1
    if min_c != glyphs[start].cluster:
        while start > 0 and glyphs[start - 1].cluster == glyphs[start].cluster:
            start -= 1
    for i in range(start, end):
        glyphs[i].cluster = min_c


struct SubEnv(Copyable):
    """Mutable run state shared by GSUB lookups (the upstream `SubEnv` plus the glyph buffer)."""
    var alt_value: UInt32
    var outer: OuterContext
    var glyphs: List[GlyphInfo]
    var next_lig_id: UInt16
    var edits: List[BufEdit]
    var max_len: Int
    var budget: Int
    var mutated: Bool

    def __init__(out self, var glyphs: List[GlyphInfo], max_len: Int, budget: Int = MAX_LOOKUP_OPS):
        self.alt_value = 0
        self.outer = OuterContext()
        self.glyphs = glyphs^
        self.next_lig_id = 1
        self.edits = List[BufEdit]()
        self.max_len = max_len
        self.budget = budget
        self.mutated = False


def resolve_lookup_kind(d: List[UInt8], header: LookupHeader) -> Optional[UInt16]:
    for s in range(min(Int(header.subtable_count), 64)):
        var r = header.subtable(d, s, GSUB_EXTENSION)
        if r:
            return Optional[UInt16](r.value()[0])
    return None


def skip_slot(g: GlyphInfo, only_rtlm: Bool, mask: UInt32, feat_mask: UInt64, gdef: Optional[Gdef], h: LookupHeader) -> Bool:
    return (
        (only_rtlm and not g.allow_rtlm)
        or (mask != 0 and (g.mask & mask) == 0)
        or (feat_mask != 0 and (g.feat_mask & feat_mask) == 0)
        or h.should_skip(gdef, g.gid)
    )


def format1_set(d: List[UInt8], sub: View, gid: UInt16) -> Optional[View]:
    var f = sub.u16(d, 0)
    if not f or f.value() != 1:
        return None
    var co = sub.u16(d, 2)
    if not co:
        return None
    var cov = sub.tail(Int(co.value()))
    if not cov:
        return None
    var idx = coverage_index(d, cov.value(), gid)
    if not idx:
        return None
    var n = sub.u16(d, 4)
    if not n or idx.value() >= Int(n.value()):
        return None
    var so = sub.u16(d, 6 + idx.value() * 2)
    if not so:
        return None
    return sub.tail(Int(so.value()))


def apply_single(d: List[UInt8], sub: View, mut glyphs: List[GlyphInfo], pos: Int) -> Optional[Int]:
    var format = sub.u16(d, 0)
    var co = sub.u16(d, 2)
    if not format or not co:
        return None
    var cov = sub.tail(Int(co.value()))
    if not cov:
        return None
    var cov_idx = coverage_index(d, cov.value(), glyphs[pos].gid)
    if not cov_idx:
        return None
    var replacement: UInt16
    if format.value() == 1:
        var delta = sub.i16(d, 4)
        if not delta:
            return None
        replacement = UInt16((Int(glyphs[pos].gid) + Int(delta.value())) & 0xFFFF)
    elif format.value() == 2:
        var count = sub.u16(d, 4)
        if not count or cov_idx.value() >= Int(count.value()):
            return None
        var r = sub.u16(d, 6 + cov_idx.value() * 2)
        if not r:
            return None
        replacement = r.value()
    else:
        return None
    glyphs[pos].gid = replacement
    glyphs[pos].substituted = True
    return Optional[Int](pos + 1)


def apply_multiple(
    d: List[UInt8], sub: View, mut env: SubEnv, pos: Int, track: Bool
) raises -> Optional[Int]:
    var seq_o = format1_set(d, sub, env.glyphs[pos].gid)
    if not seq_o:
        return None
    var seq = seq_o.value()
    var cnt = seq.u16(d, 0)
    if not cnt:
        return None
    var count = Int(cnt.value())
    var gids_bytes = seq.slice(2, count * 2)
    if not gids_bytes:
        return None
    if count == 0:
        var cluster = env.glyphs[pos].cluster
        var survives = (pos > 0 and env.glyphs[pos - 1].cluster == cluster) or (
            pos + 1 < len(env.glyphs) and env.glyphs[pos + 1].cluster == cluster
        )
        if not survives:
            if pos > 0:
                merge_cluster_range(env.glyphs, pos - 1, pos + 1)
            elif pos + 1 < len(env.glyphs):
                merge_cluster_range(env.glyphs, pos, pos + 2)
        if track:
            env.edits.append(BufEdit.Remove(UInt32(pos)))
        _ = env.glyphs.pop(pos)
        return Optional[Int](pos)
    var extra = count - 1
    var new_len = len(env.glyphs) + extra
    if new_len > env.max_len:
        raise Error(ERR_EXPANSION)
    var template = env.glyphs[pos]
    if extra > 0:
        if track:
            env.edits.append(BufEdit.Insert(UInt32(pos + 1), UInt32(extra)))
        for _ in range(extra):
            env.glyphs.insert(pos + 1, template)
    var g = gids_bytes.value()
    for i in range(count):
        var raw = g.u16(d, i * 2)
        if raw:
            env.glyphs[pos + i].gid = raw.value()
            env.glyphs[pos + i].cluster = template.cluster
            env.glyphs[pos + i].substituted = True
            if extra > 0 and template.lig_id == 0:
                env.glyphs[pos + i].lig_comp = UInt8(min(i, 255))
    return Optional[Int](pos + count)


def apply_alternate(
    d: List[UInt8], sub: View, mut glyphs: List[GlyphInfo], pos: Int, alt_value: UInt32
) -> Optional[Int]:
    var f = sub.u16(d, 0)
    if not f or f.value() != 1 or alt_value == 0:
        return None
    var co = sub.u16(d, 2)
    if not co:
        return None
    var cov = sub.tail(Int(co.value()))
    if not cov:
        return None
    var cov_idx = coverage_index(d, cov.value(), glyphs[pos].gid)
    if not cov_idx:
        return None
    var sc = sub.u16(d, 4)
    if not sc or cov_idx.value() >= Int(sc.value()):
        return None
    var ao = sub.u16(d, 6 + cov_idx.value() * 2)
    if not ao:
        return None
    var alt_set = sub.tail(Int(ao.value()))
    if not alt_set:
        return None
    var c = alt_set.value().u16(d, 0)
    if not c:
        return None
    var pick = Int(alt_value) - 1
    if pick >= Int(c.value()):
        return None
    var r = alt_set.value().u16(d, 2 + pick * 2)
    if not r:
        return None
    glyphs[pos].gid = r.value()
    glyphs[pos].substituted = True
    return Optional[Int](pos + 1)


def remap_lig_mark(mut g: GlyphInfo, consumed_ids: List[UInt16], consumed_off: List[Int], n: Int, lig_id: UInt16) -> Bool:
    var found = -1
    for k in range(n):
        if consumed_ids[k] == g.lig_id:
            found = k
            break
    if found < 0:
        return False
    var off = consumed_off[found]
    g.lig_id = lig_id
    if g.lig_comp > 0:
        g.lig_comp = UInt8(min(off + Int(g.lig_comp), 255))
    return True


def apply_ligature(
    d: List[UInt8],
    sub: View,
    mut env: SubEnv,
    pos: Int,
    limit: Int,
    filter: ContextFilter,
    gdef: Optional[Gdef],
    header: LookupHeader,
    track: Bool,
) raises -> Optional[Int]:
    var set_o = format1_set(d, sub, env.glyphs[pos].gid)
    if not set_o:
        return None
    var set = set_o.value()
    var lc = set.u16(d, 0)
    if not lc:
        return None
    var lig_count = Int(lc.value())
    if lig_count == 0:
        return None
    var fnx = next_glyph(env.glyphs, pos, limit, gdef, header)
    if fnx:
        if not filter.matches(env.glyphs[fnx.value()]):
            fnx = None
    if not fnx:
        env.budget = max(env.budget - lig_count, 0)
        return None
    var first_next = fnx.value()
    var first_next_gid = env.glyphs[first_next].gid

    for i in range(lig_count):
        if env.budget == 0:
            return None
        env.budget = max(env.budget - 1, 0)
        var lo = set.u16(d, 2 + i * 2)
        if not lo:
            continue
        var lig_v = set.tail(Int(lo.value()))
        if not lig_v:
            continue
        var lig = lig_v.value()
        var lg = lig.u16(d, 0)
        var cc = lig.u16(d, 2)
        if not lg or not cc:
            continue
        var lig_gid = lg.value()
        var comp_count = Int(cc.value())
        if comp_count < 2 or comp_count > MAX_CONTEXT_LENGTH:
            continue
        var comps_o = lig.slice(4, (comp_count - 1) * 2)
        if not comps_o:
            continue
        var comps = comps_o.value()
        var c0 = comps.u16(d, 0)
        if not c0 or c0.value() != first_next_gid:
            continue
        var matched = List[Int](length=MAX_CONTEXT_LENGTH, fill=0)
        matched[0] = pos
        matched[1] = first_next
        var cur = first_next
        var ok = True
        for c in range(2, comp_count):
            var nx = next_glyph(env.glyphs, cur, limit, gdef, header)
            if not nx:
                ok = False
                break
            var ex = comps.u16(d, (c - 1) * 2)
            if not ex or ex.value() != env.glyphs[nx.value()].gid or not filter.matches(env.glyphs[nx.value()]):
                ok = False
                break
            matched[c] = nx.value()
            cur = nx.value()
        if not ok:
            continue

        var lig_id = env.next_lig_id
        env.next_lig_id = UInt16(max(Int((Int(env.next_lig_id) + 1) & 0xFFFF), 1))
        var span_last = matched[comp_count - 1]
        merge_cluster_range(env.glyphs, pos, span_last + 1)
        var min_cluster = env.glyphs[pos].cluster
        var comp_ends = List[Int](length=64, fill=0)
        var consumed_ids = List[UInt16](length=64, fill=0)
        var consumed_off = List[Int](length=64, fill=0)
        var num_consumed = 0
        var total_comps = 0
        for c in range(comp_count):
            var g = env.glyphs[matched[c]]
            var is_lig = g.lig_id != 0 and g.lig_comp == 0
            if is_lig:
                consumed_ids[num_consumed] = g.lig_id
                consumed_off[num_consumed] = total_comps
                num_consumed += 1
            var count = max(Int(g.lig_num_comps), 1) if is_lig else 1
            total_comps += count
            comp_ends[c] = total_comps
        for c in range(comp_count - 1):
            var comp_tag = UInt8(min(comp_ends[c], 255))
            for gi in range(matched[c] + 1, matched[c + 1]):
                if not remap_lig_mark(env.glyphs[gi], consumed_ids, consumed_off, num_consumed, lig_id) and env.glyphs[gi].lig_id == 0:
                    env.glyphs[gi].lig_id = lig_id
                    env.glyphs[gi].lig_comp = comp_tag
                env.glyphs[gi].cluster = min_cluster
        if num_consumed > 0:
            for gi in range(span_last + 1, len(env.glyphs)):
                if not remap_lig_mark(env.glyphs[gi], consumed_ids, consumed_off, num_consumed, lig_id):
                    var stop = True
                    if gdef:
                        stop = not gdef.value().is_mark(env.glyphs[gi].gid)
                    if stop:
                        break
        if env.glyphs[pos].indic_pos == INDIC_POS_PRE_C:
            for k in range(1, comp_count):
                if env.glyphs[matched[k]].indic_pos == INDIC_POS_BASE_C:
                    env.glyphs[pos].indic_pos = INDIC_POS_BASE_C
                    env.glyphs[pos].indic_cat = env.glyphs[matched[k]].indic_cat
                    break
        env.glyphs[pos].gid = lig_gid
        env.glyphs[pos].cluster = min_cluster
        env.glyphs[pos].lig_id = lig_id
        env.glyphs[pos].lig_comp = 0
        env.glyphs[pos].lig_num_comps = UInt8(min(total_comps, 255))
        env.glyphs[pos].substituted = True

        if track:
            var k = comp_count
            while k > 1:
                k -= 1
                env.edits.append(BufEdit.Remove(UInt32(matched[k])))
        var k = comp_count
        while k > 1:
            k -= 1
            _ = env.glyphs.pop(matched[k])
        return Optional[Int](pos + 1)
    return None


def apply_reverse_chain(
    d: List[UInt8],
    sub: View,
    mut glyphs: List[GlyphInfo],
    outer: OuterContext,
    pos: Int,
    gdef: Optional[Gdef],
    header: LookupHeader,
) -> Optional[Int]:
    var f = sub.u16(d, 0)
    if not f or f.value() != 1:
        return None
    var co = sub.u16(d, 2)
    if not co or co.value() == 0:
        return None
    var cov = sub.tail(Int(co.value()))
    if not cov:
        return None
    var cov_idx = coverage_index(d, cov.value(), glyphs[pos].gid)
    if not cov_idx:
        return None
    var bc = sub.u16(d, 4)
    if not bc:
        return None
    var back_count = Int(bc.value())
    if back_count > MAX_CONTEXT_LENGTH:
        return None
    var back_offs = sub.slice(6, back_count * 2)
    if not back_offs:
        return None
    var look_pos = 6 + back_count * 2
    var lcn = sub.u16(d, look_pos)
    if not lcn:
        return None
    var look_count = Int(lcn.value())
    if look_count > MAX_CONTEXT_LENGTH:
        return None
    var look_offs = sub.slice(look_pos + 2, look_count * 2)
    if not look_offs:
        return None
    var subst_pos = look_pos + 2 + look_count * 2
    var sc = sub.u16(d, subst_pos)
    if not sc:
        return None
    if cov_idx.value() >= Int(sc.value()):
        return None
    var rep = sub.u16(d, subst_pos + 2 + cov_idx.value() * 2)
    if not rep:
        return None
    if not match_cov_backward(d, sub, back_offs.value(), back_count, glyphs, outer, pos, gdef, header):
        return None
    if not match_cov_lookahead(d, sub, look_offs.value(), look_count, glyphs, outer, pos, gdef, header):
        return None
    glyphs[pos].gid = rep.value()
    glyphs[pos].substituted = True
    return Optional[Int](pos)


struct Gsub(Copyable):
    """GSUB (glyph substitution) table reader supporting lookup types 1 through 8."""
    var layout: LayoutTable

    def __init__(out self, var data: List[UInt8]) raises:
        self.layout = LayoutTable(data^, GSUB)

    def lookup_count(self) -> UInt16:
        return self.layout.lookup_count

    def run_stage(
        self,
        lookups: List[LookupEntry],
        stage_lo: UInt8,
        stage_hi: UInt8,
        gdef: Optional[Gdef],
        mut env: SubEnv,
    ) raises:
        """Runs all lookups whose stage is within `stage_lo..=stage_hi` (no fraction-mask skipping)."""
        for i in range(len(lookups)):
            var e = lookups[i]
            if e.stage < stage_lo or e.stage > stage_hi:
                continue
            if len(env.glyphs) == 0 or env.budget == 0:
                break
            _ = self.apply_lookup(e.index, e.value, e.only_rtlm, e.mask, e.feat_mask, gdef, env)

    def apply_lookup(
        self,
        lookup_idx: UInt16,
        alt_value: UInt32,
        only_rtlm: Bool,
        lookup_mask: UInt32,
        feat_mask: UInt64,
        gdef: Optional[Gdef],
        mut env: SubEnv,
    ) raises -> Bool:
        """Applies one lookup over the whole buffer. Returns `True` when the buffer was mutated."""
        env.alt_value = alt_value
        env.mutated = False
        var hdr = self.layout.lookup(lookup_idx)
        if not hdr:
            return False
        var header = hdr.value()
        if header.subtable_count == 0 or len(env.glyphs) == 0 or env.budget == 0:
            return False
        var kind_o = resolve_lookup_kind(self.layout.data, header)
        if not kind_o:
            return False
        var lookup_kind = kind_o.value()
        if lookup_kind == GSUB_REVERSE_CHAIN:
            var pos = len(env.glyphs)
            while pos > 0 and env.budget > 0:
                pos -= 1
                if skip_slot(env.glyphs[pos], only_rtlm, lookup_mask, feat_mask, gdef, header):
                    continue
                var filter = ContextFilter(lookup_mask, feat_mask, env.glyphs[pos].syllable)
                var limit = len(env.glyphs)
                _ = self.apply_at(header, lookup_kind, filter, pos, limit, 0, gdef, env)
            return env.mutated

        var pos = 0
        while pos < len(env.glyphs) and env.budget > 0:
            if skip_slot(env.glyphs[pos], only_rtlm, lookup_mask, feat_mask, gdef, header):
                pos += 1
                continue
            var filter = ContextFilter(lookup_mask, feat_mask, env.glyphs[pos].syllable)
            var prev_len = len(env.glyphs)
            var r = self.apply_at(header, lookup_kind, filter, pos, prev_len, 0, gdef, env)
            var nxt = pos + 1
            if r:
                nxt = r.value()
            if len(env.glyphs) >= prev_len:
                pos = max(nxt, pos + 1)
            else:
                pos = nxt
        return env.mutated

    def apply_at(
        self,
        header: LookupHeader,
        lookup_kind: UInt16,
        filter0: ContextFilter,
        pos: Int,
        limit: Int,
        depth: Int,
        gdef: Optional[Gdef],
        mut env: SubEnv,
    ) raises -> Optional[Int]:
        var filter = filter0
        if depth >= MAX_NESTING_DEPTH or pos >= len(env.glyphs) or pos >= limit or env.budget == 0:
            return None
        if filter.syllable == 0:
            filter.syllable = env.glyphs[pos].syllable
        if not filter.matches(env.glyphs[pos]):
            return None
        ref d = self.layout.data
        for s in range(Int(header.subtable_count)):
            if env.budget == 0:
                return None
            env.budget = max(env.budget - 1, 0)
            var st = header.subtable(d, s, GSUB_EXTENSION)
            if not st:
                continue
            var kind = st.value()[0]
            var sub = st.value()[1]
            if kind != lookup_kind:
                continue
            var track = depth > 0
            var result = Optional[Int]()
            if kind == GSUB_SINGLE:
                result = apply_single(d, sub, env.glyphs, pos)
            elif kind == GSUB_MULTIPLE:
                result = apply_multiple(d, sub, env, pos, track)
            elif kind == GSUB_ALTERNATE:
                result = apply_alternate(d, sub, env.glyphs, pos, env.alt_value)
            elif kind == GSUB_LIGATURE:
                result = apply_ligature(d, sub, env, pos, limit, filter, gdef, header, track)
            elif kind == GSUB_CONTEXT or kind == GSUB_CHAIN_CONTEXT:
                var matched: Optional[ContextMatch]
                if kind == GSUB_CONTEXT:
                    matched = match_context_budgeted(d, sub, env.glyphs, pos, limit, filter, gdef, header, env.budget)
                else:
                    matched = match_chain_context_budgeted(
                        d, sub, env.glyphs, env.outer, pos, limit, filter, gdef, header, env.budget
                    )
                if matched:
                    result = Optional[Int](self.apply_context_records(matched.take(), filter, depth, gdef, env))
            elif kind == GSUB_REVERSE_CHAIN and depth == 0:
                result = apply_reverse_chain(d, sub, env.glyphs, env.outer, pos, gdef, header)
            if result:
                if kind != GSUB_CONTEXT and kind != GSUB_CHAIN_CONTEXT:
                    env.mutated = True
                return result
        return None

    def apply_context_records(
        self,
        var matched: ContextMatch,
        filter: ContextFilter,
        depth: Int,
        gdef: Optional[Gdef],
        mut env: SubEnv,
    ) raises -> Int:
        if depth == 0:
            env.edits.clear()
        ref d = self.layout.data
        var span_end = matched.match_end
        for i in range(matched.count):
            if env.budget == 0:
                break
            env.budget -= 1
            var si = matched.records.u16(d, i * 4)
            var li = matched.records.u16(d, i * 4 + 2)
            if not si or not li:
                break
            var seq_idx = Int(si.value())
            if seq_idx >= matched.match_count:
                continue
            var target = Int(matched.positions[seq_idx])
            if target >= len(env.glyphs) or target >= span_end:
                continue
            var inner_o = self.layout.lookup(li.value())
            if not inner_o:
                continue
            var inner = inner_o.value()
            if (not filter.matches(env.glyphs[target])) or inner.should_skip(gdef, env.glyphs[target].gid):
                continue
            var ik = resolve_lookup_kind(d, inner)
            if not ik:
                continue
            var edit_mark = len(env.edits)
            var applied = self.apply_at(inner, ik.value(), filter, target, span_end, depth + 1, gdef, env)
            if not applied:
                continue
            var overflowed = False
            for ei in range(edit_mark, len(env.edits)):
                var edit = env.edits[ei]
                if overflowed:
                    adjust_span_end(span_end, edit)
                elif not matched.apply_edit(span_end, edit):
                    overflowed = True
            if overflowed:
                break
        if depth == 0:
            env.edits.clear()
        return min(span_end, len(env.glyphs))
