# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/incremental/splice.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Lossless splice helpers for incremental shaped-paragraph windows."""

from std.collections import List
from std.memory import bitcast
from rune_text.engine.shaped.mod import (
    L1Class,
    L1_ENTRY_INDEX_MASK,
    L1_ENTRY_X9_BIT,
    Glyph,
    ShapedCluster,
    ShapedFace,
    ShapedParagraph,
    ShapedParagraphBuilder,
    ShapedRare,
    ShapedRun,
)
from rune_text.engine.unicode import Whitespace
from rune_text_types.engine_types import FontMetrics
from rune_text_types.tt_span import is_hidden_size


struct DirtyAdvances(Movable):
    var values: List[UInt32]

    def __init__(out self):
        self.values = List[UInt32]()

    def push(mut self, idx: UInt32):
        for item in self.values:
            if item == idx:
                return
        self.values.append(idx)


def win_cluster_byte_len(win: ShapedParagraphBuilder, ci: Int) -> Int:
    var raw = Int(win.clusters[ci].byte_len)
    if raw < 0xFFFF:
        return raw
    for item in win.large_cluster_byte_lens:
        if Int(item[0]) == ci:
            return Int(item[1])
    return raw


def win_cluster_glyph_len(win: ShapedParagraphBuilder, ci: Int) -> Int:
    var cluster = win.clusters[ci]
    if cluster.is_inline_glyph():
        return 1
    var raw = cluster.glyph_len()
    if raw < 0xFF:
        return raw
    for item in win.large_cluster_glyph_lens:
        if Int(item[0]) == ci:
            return Int(item[1])
    return raw


def win_run_coords(win: ShapedParagraphBuilder, ri: Int) -> List[Int16]:
    var out = List[Int16]()
    var run = win.runs[ri]
    var start = Int(run.coords_start)
    var length = Int(run.coords_len)
    if start < 0xFFFF:
        for i in range(start, start + length):
            out.append(win.normalized_coords[i])
        return out^
    for item in win.large_run_coords:
        if Int(item[0]) == ri:
            start = Int(item[1])
            length = Int(item[2])
            for i in range(start, start + length):
                out.append(win.normalized_coords[i])
            return out^
    return out^


def win_l1_class(win: ShapedParagraphBuilder, ci: Int) -> L1Class:
    var ws = win.clusters[ci].whitespace()
    if (
        ws == Whitespace.Space or ws == Whitespace.IdeographicSpace or ws == Whitespace.Tab
        or ws == Whitespace.Newline or ws == Whitespace.ControlWhitespace
    ):
        return L1Class.Resettable
    if ws == Whitespace.NoBreakSpace or len(win.l1_resettable_clusters) == 0:
        return L1Class.Other
    var target = UInt32(ci) & L1_ENTRY_INDEX_MASK
    for entry in win.l1_resettable_clusters:
        var index = entry & L1_ENTRY_INDEX_MASK
        if index == target:
            if (entry & L1_ENTRY_X9_BIT) != 0:
                return L1Class.X9Transparent
            return L1Class.Resettable
        if index > target:
            break
    return L1Class.Other


def lookup_ligature_advance(table: List[Tuple[UInt32, Float32]], ci: Int) -> Optional[Float32]:
    for item in table:
        if Int(item[0]) == ci:
            return Optional[Float32](item[1])
        if Int(item[0]) > ci:
            break
    return None


def _shift_u32(value: UInt32, delta: Int) -> Optional[UInt32]:
    var shifted = Int(value) + delta
    if shifted < 0 or shifted > 0xFFFFFFFF:
        return None
    return Optional[UInt32](UInt32(shifted))


def _cluster_glyph_len_raw(
    cluster: ShapedCluster, ci: Int, large_glyph_lens: List[Tuple[UInt32, UInt32]]
) -> Int:
    if cluster.is_inline_glyph():
        return 1
    var raw = cluster.glyph_len()
    if raw < 0xFF:
        return raw
    for item in large_glyph_lens:
        if Int(item[0]) == ci:
            return Int(item[1])
    return raw


def _prefix_glyph_end(
    runs: List[ShapedRun],
    clusters: List[ShapedCluster],
    large_glyph_lens: List[Tuple[UInt32, UInt32]],
    total_glyphs: Int,
    cluster_end: Int,
) -> Int:
    if cluster_end <= 0:
        return 0
    if cluster_end >= len(clusters):
        return total_glyphs
    var ri = 0
    while ri < len(runs) and Int(runs[ri].cluster_end) < cluster_end:
        ri += 1
    if ri >= len(runs):
        return total_glyphs
    var run = runs[ri]
    if Int(run.cluster_end) == cluster_end:
        return Int(run.glyph_end)
    var ci = cluster_end
    while ci > Int(run.cluster_start):
        ci -= 1
        var cluster = clusters[ci]
        if not cluster.is_inline_glyph():
            var glyph_len = _cluster_glyph_len_raw(cluster, ci, large_glyph_lens)
            if glyph_len > 0:
                return Int(cluster.glyph_data) + glyph_len
    return Int(run.glyph_start)


def _suffix_glyph_start(
    runs: List[ShapedRun],
    clusters: List[ShapedCluster],
    large_glyph_lens: List[Tuple[UInt32, UInt32]],
    total_glyphs: Int,
    cluster_start: Int,
) -> Int:
    if cluster_start <= 0:
        return 0
    if cluster_start >= len(clusters):
        return total_glyphs
    var ri = 0
    while ri < len(runs) and Int(runs[ri].cluster_end) <= cluster_start:
        ri += 1
    if ri >= len(runs):
        return total_glyphs
    var run = runs[ri]
    if Int(run.cluster_start) == cluster_start:
        return Int(run.glyph_start)
    for ci in range(cluster_start, Int(run.cluster_end)):
        var cluster = clusters[ci]
        if not cluster.is_inline_glyph():
            var glyph_len = _cluster_glyph_len_raw(cluster, ci, large_glyph_lens)
            if glyph_len > 0:
                return Int(cluster.glyph_data)
    return Int(run.glyph_end)


def _sum_cluster_advances(
    clusters: List[ShapedCluster], ligs: List[Tuple[UInt32, Float32]], start: Int, end: Int
) -> Float32:
    var total = Float32(0.0)
    var ci = start
    while ci < end:
        var atom_end = ci + 1
        while atom_end < end and clusters[atom_end].is_ligature_cont():
            atom_end += 1
        if atom_end - ci == 1:
            total += clusters[ci].advance
        else:
            var ligature = lookup_ligature_advance(ligs, ci)
            if ligature:
                total += ligature.value()
            else:
                for i in range(ci, atom_end):
                    total += clusters[i].advance
        ci = atom_end
    return total


def _face_matches(a: ShapedFace, b: ShapedFace) -> Bool:
    if a.blob.id() != b.blob.id() or a.index != b.index:
        return False
    return (
        a.synthesis.var0.tag == b.synthesis.var0.tag
        and a.synthesis.var0.value == b.synthesis.var0.value
        and a.synthesis.var1.tag == b.synthesis.var1.tag
        and a.synthesis.var1.value == b.synthesis.var1.value
        and a.synthesis.var2.tag == b.synthesis.var2.tag
        and a.synthesis.var2.value == b.synthesis.var2.value
        and a.synthesis.len == b.synthesis.len
        and a.synthesis._embolden == b.synthesis._embolden
        and a.synthesis._skew == b.synthesis._skew
    )


def _metrics_match(a: FontMetrics, b: FontMetrics) -> Bool:
    return (
        a.ascent == b.ascent and a.descent == b.descent and a.leading == b.leading
        and a.underline_offset == b.underline_offset and a.underline_size == b.underline_size
        and a.strikethrough_offset == b.strikethrough_offset
        and a.strikethrough_size == b.strikethrough_size and a.cap_height == b.cap_height
        and a.x_height == b.x_height
    )


struct RunEmitter(Movable):
    var runs: List[ShapedRun]
    var run_style_indices: List[UInt32]
    var faces: List[ShapedFace]
    var font_metrics: List[FontMetrics]
    var normalized_coords: List[Int16]
    var large_run_coords: List[Tuple[UInt32, UInt32, UInt32]]

    def __init__(out self, old: ShapedParagraph):
        self.runs = List[ShapedRun]()
        self.run_style_indices = List[UInt32]()
        self.faces = List[ShapedFace]()
        self.font_metrics = List[FontMetrics]()
        self.normalized_coords = List[Int16]()
        self.large_run_coords = List[Tuple[UInt32, UInt32, UInt32]]()
        for face_idx in range(len(old.faces)):
            self.faces.append(
                ShapedFace(
                    old.faces[face_idx].blob.copy(),
                    old.faces[face_idx].index,
                    old.faces[face_idx].synthesis,
                    old.faces[face_idx].family,
                )
            )
        for metrics in old.font_metrics:
            self.font_metrics.append(metrics)

    def intern_face(mut self, face: ShapedFace) -> UInt32:
        for i in range(len(self.faces)):
            if _face_matches(self.faces[i], face):
                return UInt32(i)
        var face_id = UInt32(len(self.faces))
        self.faces.append(ShapedFace(face.blob.copy(), face.index, face.synthesis, face.family))
        return face_id

    def intern_metrics(mut self, metrics: FontMetrics) -> UInt32:
        for i in range(len(self.font_metrics)):
            if _metrics_match(self.font_metrics[i], metrics):
                return UInt32(i)
        var idx = UInt32(len(self.font_metrics))
        self.font_metrics.append(metrics)
        return idx

    def _last_coords(self) -> List[Int16]:
        var out = List[Int16]()
        if len(self.runs) == 0:
            return out^
        var last_idx = len(self.runs) - 1
        var run = self.runs[last_idx]
        var start = Int(run.coords_start)
        var length = Int(run.coords_len)
        if start >= 0xFFFF:
            for item in self.large_run_coords:
                if Int(item[0]) == last_idx:
                    start = Int(item[1])
                    length = Int(item[2])
                    break
        for i in range(start, start + length):
            out.append(self.normalized_coords[i])
        return out^

    def push_verbatim(mut self, run: ShapedRun, style_idx: UInt32, coords: List[Int16]):
        if run.cluster_start >= run.cluster_end:
            return
        var run_idx = UInt32(len(self.runs))
        var start = len(self.normalized_coords)
        var length = len(coords)
        for coord in coords:
            self.normalized_coords.append(coord)
        var out_run = run
        if start < 0xFFFF and length <= 0xFFFF:
            out_run.coords_start = UInt16(start)
            out_run.coords_len = UInt16(length)
        else:
            self.large_run_coords.append((run_idx, UInt32(start), UInt32(length)))
            out_run.coords_start = UInt16(0xFFFF)
            out_run.coords_len = 0
        self.run_style_indices.append(style_idx)
        self.runs.append(out_run)

    def push_or_coalesce(
        mut self, run: ShapedRun, style_idx: UInt32, coords: List[Int16]
    ) -> Optional[Tuple[Int, Bool]]:
        if run.cluster_start >= run.cluster_end:
            return None
        var can_coalesce = False
        if len(self.runs) > 0:
            var prev_idx = len(self.runs) - 1
            var prev = self.runs[prev_idx]
            var prev_style = UInt32(0)
            if prev_idx < len(self.run_style_indices):
                prev_style = self.run_style_indices[prev_idx]
            var last_coords = self._last_coords()
            can_coalesce = (
                prev_style == style_idx and prev.face_id == run.face_id
                and prev.span_id == run.span_id and bitcast[DType.uint32](prev.font_size) == bitcast[DType.uint32](run.font_size)
                and bitcast[DType.uint32](prev.mono_shift_px) == bitcast[DType.uint32](run.mono_shift_px)
                and prev.metrics_index == run.metrics_index and prev.bidi_level == run.bidi_level
                and prev.synth_bold == run.synth_bold and prev.flags == run.flags
                and prev.byte_end == run.byte_start and prev.cluster_end == run.cluster_start
                and prev.glyph_end == run.glyph_start and len(last_coords) == len(coords)
            )
            if can_coalesce:
                for i in range(len(coords)):
                    if last_coords[i] != coords[i]:
                        can_coalesce = False
                        break
        if can_coalesce:
            var idx = len(self.runs) - 1
            self.runs[idx].byte_end = run.byte_end
            self.runs[idx].cluster_end = run.cluster_end
            self.runs[idx].glyph_end = run.glyph_end
            return Optional[Tuple[Int, Bool]]((idx, True))
        self.push_verbatim(run, style_idx, coords)
        return Optional[Tuple[Int, Bool]]((len(self.runs) - 1, False))


def _old_large_cluster_byte_lens(old: ShapedParagraph) -> List[Tuple[UInt32, UInt32]]:
    var out = List[Tuple[UInt32, UInt32]]()
    if old.rare:
        for item in old.rare.value().large_cluster_byte_lens:
            out.append(item.copy())
    return out^


def _old_large_cluster_glyph_lens(old: ShapedParagraph) -> List[Tuple[UInt32, UInt32]]:
    var out = List[Tuple[UInt32, UInt32]]()
    if old.rare:
        for item in old.rare.value().large_cluster_glyph_lens:
            out.append(item.copy())
    return out^


def _old_ligature_advances(old: ShapedParagraph) -> List[Tuple[UInt32, Float32]]:
    var out = List[Tuple[UInt32, Float32]]()
    if old.rare:
        for item in old.rare.value().ligature_advances:
            out.append(item.copy())
    return out^


def _old_large_run_coords(old: ShapedParagraph) -> List[Tuple[UInt32, UInt32, UInt32]]:
    var out = List[Tuple[UInt32, UInt32, UInt32]]()
    if old.rare:
        for item in old.rare.value().large_run_coords:
            out.append(item.copy())
    return out^


def _old_cluster_style_indices(old: ShapedParagraph) -> List[UInt32]:
    var out = List[UInt32]()
    if old.rare:
        for item in old.rare.value().cluster_style_indices:
            out.append(item.copy())
    return out^


def _old_l1_table(old: ShapedParagraph) -> List[UInt32]:
    var out = List[UInt32]()
    for item in old.l1_resettable_clusters:
        out.append(item.copy())
    return out^


def _old_run_coords(old: ShapedParagraph, ri: Int) -> List[Int16]:
    var out = List[Int16]()
    var run = old.runs[ri]
    var start = Int(run.coords_start)
    var length = Int(run.coords_len)
    if start == 0xFFFF:
        for item in _old_large_run_coords(old):
            if Int(item[0]) == ri:
                start = Int(item[1])
                length = Int(item[2])
                break
    for i in range(start, start + length):
        out.append(old.normalized_coords[i])
    return out^


def _splice_pair_table[T: Copyable & Deinitable](
    old: List[Tuple[UInt32, T]],
    win: List[Tuple[UInt32, T]],
    left_seam: UInt32,
    old_right_seam: UInt32,
    win_left_seam: UInt32,
    win_right_seam: UInt32,
    mid_delta: Int,
    suffix_delta: Int,
) -> Optional[List[Tuple[UInt32, T]]]:
    var out = List[Tuple[UInt32, T]]()
    for item in old:
        if item[0] < left_seam:
            out.append(item.copy())
    for item in win:
        if item[0] >= win_left_seam and item[0] < win_right_seam:
            var shifted = _shift_u32(item[0], mid_delta)
            if not shifted:
                return None
            out.append((shifted.value(), item[1].copy()))
    for item in old:
        if item[0] >= old_right_seam:
            var shifted = _shift_u32(item[0], suffix_delta)
            if not shifted:
                return None
            out.append((shifted.value(), item[1].copy()))
    return Optional[List[Tuple[UInt32, T]]](out^)


def _splice_l1_table(
    old: List[UInt32],
    win: List[UInt32],
    left_seam: UInt32,
    old_right_seam: UInt32,
    win_left_seam: UInt32,
    win_right_seam: UInt32,
    mid_delta: Int,
    suffix_delta: Int,
) -> Optional[List[UInt32]]:
    var out = List[UInt32]()
    for entry in old:
        if (entry & L1_ENTRY_INDEX_MASK) < left_seam:
            out.append(entry)
    for entry in win:
        var index = entry & L1_ENTRY_INDEX_MASK
        if index >= win_left_seam and index < win_right_seam:
            var shifted = _shift_u32(index, mid_delta)
            if not shifted or shifted.value() > L1_ENTRY_INDEX_MASK:
                return None
            out.append(shifted.value() | (entry & L1_ENTRY_X9_BIT))
    for entry in old:
        var index = entry & L1_ENTRY_INDEX_MASK
        if index >= old_right_seam:
            var shifted = _shift_u32(index, suffix_delta)
            if not shifted or shifted.value() > L1_ENTRY_INDEX_MASK:
                return None
            out.append(shifted.value() | (entry & L1_ENTRY_X9_BIT))
    return Optional[List[UInt32]](out^)


def splice_shaped_paragraph(
    old: ShapedParagraph,
    win: ShapedParagraphBuilder,
    left_seam: Int,
    old_right_seam: Int,
    win_left_seam: Int,
    win_right_seam: Int,
    new_text_len: Int,
    byte_delta: Int,
    default_style_idx: UInt32,
) -> Optional[Tuple[ShapedParagraph, Int, Int, Bool]]:
    if new_text_len < 0 or new_text_len > 0xFFFFFFFF:
        return None
    if left_seam < 0 or old_right_seam < left_seam or old_right_seam > len(old.clusters):
        return None
    if win_left_seam < 0 or win_right_seam < win_left_seam or win_right_seam > len(win.clusters):
        return None
    var mid_clusters_len = win_right_seam - win_left_seam
    var suffix_clusters_len = len(old.clusters) - old_right_seam
    var total_clusters = left_seam + mid_clusters_len + suffix_clusters_len
    if total_clusters > 0xFFFFFFFF:
        return None
    var mid_cluster_delta = left_seam - win_left_seam
    var cluster_delta = total_clusters - len(old.clusters)

    var old_large_glyph_lens = _old_large_cluster_glyph_lens(old)
    var old_prefix_glyph_end = _prefix_glyph_end(
        old.runs, old.clusters, old_large_glyph_lens, len(old.glyphs), left_seam
    )
    var old_suffix_glyph_start = _suffix_glyph_start(
        old.runs, old.clusters, old_large_glyph_lens, len(old.glyphs), old_right_seam
    )
    var win_mid_glyph_start = 0
    var win_mid_glyph_end = 0
    if win_left_seam < win_right_seam:
        win_mid_glyph_start = _suffix_glyph_start(
            win.runs, win.clusters, win.large_cluster_glyph_lens, len(win.glyphs), win_left_seam
        )
        win_mid_glyph_end = _prefix_glyph_end(
            win.runs, win.clusters, win.large_cluster_glyph_lens, len(win.glyphs), win_right_seam
        )
    var mid_glyphs_len = win_mid_glyph_end - win_mid_glyph_start
    var suffix_glyphs_len = len(old.glyphs) - old_suffix_glyph_start
    var total_glyphs = old_prefix_glyph_end + mid_glyphs_len + suffix_glyphs_len
    if mid_glyphs_len < 0 or suffix_glyphs_len < 0 or total_glyphs > 0xFFFFFFFF:
        return None
    var mid_glyph_delta = old_prefix_glyph_end - win_mid_glyph_start
    var suffix_glyph_delta = old_prefix_glyph_end + mid_glyphs_len - old_suffix_glyph_start

    var clusters = List[ShapedCluster]()
    for ci in range(left_seam):
        clusters.append(old.clusters[ci])
    for ci in range(win_left_seam, win_right_seam):
        var cluster = win.clusters[ci]
        if not cluster.is_inline_glyph():
            var shifted = _shift_u32(cluster.glyph_data, mid_glyph_delta)
            if not shifted:
                return None
            cluster.glyph_data = shifted.value()
        clusters.append(cluster)
    for ci in range(old_right_seam, len(old.clusters)):
        var cluster = old.clusters[ci]
        var byte_start = _shift_u32(cluster.byte_start, byte_delta)
        if not byte_start:
            return None
        cluster.byte_start = byte_start.value()
        if not cluster.is_inline_glyph():
            var glyph_data = _shift_u32(cluster.glyph_data, suffix_glyph_delta)
            if not glyph_data:
                return None
            cluster.glyph_data = glyph_data.value()
        clusters.append(cluster)

    var window_has_notdef = False
    if win.has_notdef:
        for run in win.runs:
            var rs = max(Int(run.cluster_start), win_left_seam)
            var re = min(Int(run.cluster_end), win_right_seam)
            if rs >= re or is_hidden_size(run.font_size):
                continue
            for ci in range(rs, re):
                var cluster = win.clusters[ci]
                if cluster.is_inline_glyph():
                    if cluster.glyph_data == 0:
                        window_has_notdef = True
                        break
                else:
                    var glyph_len = win_cluster_glyph_len(win, ci)
                    var gs = Int(cluster.glyph_data)
                    for gi in range(gs, gs + glyph_len):
                        if win.glyphs[gi].id == 0:
                            window_has_notdef = True
                            break
                if window_has_notdef:
                    break
            if window_has_notdef:
                break

    var emitter = RunEmitter(old)
    var dirty_advances = DirtyAdvances()
    var split_left = False
    var start_ri = 0
    while start_ri < len(old.runs) and Int(old.runs[start_ri].cluster_end) <= old_right_seam:
        start_ri += 1

    for ri in range(len(old.runs)):
        var run = old.runs[ri]
        var rs = Int(run.cluster_start)
        var re = min(Int(run.cluster_end), left_seam)
        if rs >= left_seam:
            break
        var style_idx = UInt32(0)
        if ri < len(old.run_style_indices):
            style_idx = old.run_style_indices[ri]
        var coords = _old_run_coords(old, ri)
        if re == Int(run.cluster_end):
            emitter.push_verbatim(run, style_idx, coords)
        else:
            split_left = True
            var split = run
            var byte_range = old.cluster_byte_range(re - 1)
            split.byte_end = byte_range[1]
            split.cluster_end = UInt32(re)
            split.glyph_end = UInt32(old_prefix_glyph_end)
            var idx = UInt32(len(emitter.runs))
            emitter.push_verbatim(split, style_idx, coords)
            dirty_advances.push(idx)
            break

    var first_mid = True
    for ri in range(len(win.runs)):
        var run = win.runs[ri]
        var rs = max(Int(run.cluster_start), win_left_seam)
        var re = min(Int(run.cluster_end), win_right_seam)
        if rs >= re:
            continue
        if Int(run.face_id) >= len(win.faces) or Int(run.metrics_index) >= len(win.font_metrics):
            return None
        var face_id = emitter.intern_face(win.faces[Int(run.face_id)])
        var metrics_index = emitter.intern_metrics(win.font_metrics[Int(run.metrics_index)])
        var coords = win_run_coords(win, ri)
        var byte_start = win.clusters[rs].byte_start
        var byte_end = UInt32(Int(win.clusters[re - 1].byte_start) + win_cluster_byte_len(win, re - 1))
        var cluster_start = _shift_u32(UInt32(rs), mid_cluster_delta)
        var cluster_end = _shift_u32(UInt32(re), mid_cluster_delta)
        if not cluster_start or not cluster_end:
            return None
        var glyph_start = Int(run.glyph_start)
        if rs != Int(run.cluster_start):
            glyph_start = _suffix_glyph_start(
                win.runs, win.clusters, win.large_cluster_glyph_lens, len(win.glyphs), rs
            )
        var glyph_end = Int(run.glyph_end)
        if re != Int(run.cluster_end):
            glyph_end = _prefix_glyph_end(
                win.runs, win.clusters, win.large_cluster_glyph_lens, len(win.glyphs), re
            )
        var shifted_glyph_start = _shift_u32(UInt32(glyph_start), mid_glyph_delta)
        var shifted_glyph_end = _shift_u32(UInt32(glyph_end), mid_glyph_delta)
        if not shifted_glyph_start or not shifted_glyph_end:
            return None
        var out_run = run
        out_run.byte_start = byte_start
        out_run.byte_end = byte_end
        out_run.cluster_start = cluster_start.value()
        out_run.cluster_end = cluster_end.value()
        out_run.glyph_start = shifted_glyph_start.value()
        out_run.glyph_end = shifted_glyph_end.value()
        out_run.face_id = face_id
        out_run.metrics_index = metrics_index
        var is_split = rs != Int(run.cluster_start) or re != Int(run.cluster_end)
        if first_mid and split_left:
            var emitted = emitter.push_or_coalesce(out_run, default_style_idx, coords)
            if emitted:
                var entry = emitted.value()
                if entry[1] or is_split:
                    dirty_advances.push(UInt32(entry[0]))
        else:
            var idx = UInt32(len(emitter.runs))
            emitter.push_verbatim(out_run, default_style_idx, coords)
            if is_split:
                dirty_advances.push(idx)
        first_mid = False

    var first_suffix_seen = False
    var old_first_suffix_ri = 0
    var new_first_suffix_ri = 0
    for ri in range(start_ri, len(old.runs)):
        var run = old.runs[ri]
        var rs = max(Int(run.cluster_start), old_right_seam)
        var re = Int(run.cluster_end)
        if rs >= re:
            continue
        var coords = _old_run_coords(old, ri)
        var style_idx = UInt32(0)
        if ri < len(old.run_style_indices):
            style_idx = old.run_style_indices[ri]
        var out_run = run
        var cluster_start = _shift_u32(UInt32(rs), cluster_delta)
        var cluster_end = _shift_u32(UInt32(re), cluster_delta)
        if not cluster_start or not cluster_end:
            return None
        out_run.cluster_start = cluster_start.value()
        out_run.cluster_end = cluster_end.value()
        if rs == Int(run.cluster_start):
            var byte_start = _shift_u32(run.byte_start, byte_delta)
            var byte_end = _shift_u32(run.byte_end, byte_delta)
            var glyph_start = _shift_u32(run.glyph_start, suffix_glyph_delta)
            var glyph_end = _shift_u32(run.glyph_end, suffix_glyph_delta)
            if not byte_start or not byte_end or not glyph_start or not glyph_end:
                return None
            out_run.byte_start = byte_start.value()
            out_run.byte_end = byte_end.value()
            out_run.glyph_start = glyph_start.value()
            out_run.glyph_end = glyph_end.value()
            emitter.push_verbatim(out_run, style_idx, coords)
        else:
            var byte_start = _shift_u32(old.clusters[rs].byte_start, byte_delta)
            var byte_end = _shift_u32(run.byte_end, byte_delta)
            var glyph_start = _shift_u32(UInt32(old_suffix_glyph_start), suffix_glyph_delta)
            var glyph_end = _shift_u32(run.glyph_end, suffix_glyph_delta)
            if not byte_start or not byte_end or not glyph_start or not glyph_end:
                return None
            out_run.byte_start = byte_start.value()
            out_run.byte_end = byte_end.value()
            out_run.glyph_start = glyph_start.value()
            out_run.glyph_end = glyph_end.value()
            var emitted = emitter.push_or_coalesce(out_run, style_idx, coords)
            if emitted:
                dirty_advances.push(UInt32(emitted.value()[0]))
        if not first_suffix_seen:
            old_first_suffix_ri = ri
            new_first_suffix_ri = len(emitter.runs) - 1
            first_suffix_seen = True

    var run_delta = len(emitter.runs) - len(old.runs)
    if first_suffix_seen and new_first_suffix_ri - old_first_suffix_ri != run_delta:
        return None

    var old_csi = _old_cluster_style_indices(old)
    var cluster_style_indices = List[UInt32]()
    if len(old_csi) != 0:
        for ci in range(left_seam):
            cluster_style_indices.append(old_csi[ci])
        for _ in range(mid_clusters_len):
            cluster_style_indices.append(default_style_idx)
        for ci in range(old_right_seam, len(old_csi)):
            cluster_style_indices.append(old_csi[ci])

    var old_ligs = _old_ligature_advances(old)
    var ligs = _splice_pair_table[Float32](
        old_ligs, win.ligature_advances, UInt32(left_seam), UInt32(old_right_seam),
        UInt32(win_left_seam), UInt32(win_right_seam), mid_cluster_delta, cluster_delta
    )
    var large_bytes = _splice_pair_table[UInt32](
        _old_large_cluster_byte_lens(old), win.large_cluster_byte_lens, UInt32(left_seam),
        UInt32(old_right_seam), UInt32(win_left_seam), UInt32(win_right_seam),
        mid_cluster_delta, cluster_delta
    )
    var large_glyphs = _splice_pair_table[UInt32](
        old_large_glyph_lens, win.large_cluster_glyph_lens, UInt32(left_seam),
        UInt32(old_right_seam), UInt32(win_left_seam), UInt32(win_right_seam),
        mid_cluster_delta, cluster_delta
    )
    var l1 = _splice_l1_table(
        _old_l1_table(old), win.l1_resettable_clusters, UInt32(left_seam),
        UInt32(old_right_seam), UInt32(win_left_seam), UInt32(win_right_seam),
        mid_cluster_delta, cluster_delta
    )
    if not ligs or not large_bytes or not large_glyphs or not l1:
        return None

    for idx in dirty_advances.values:
        if Int(idx) < len(emitter.runs):
            var run = emitter.runs[Int(idx)]
            run.advance = _sum_cluster_advances(
                clusters, ligs.value(), Int(run.cluster_start), Int(run.cluster_end)
            )
            emitter.runs[Int(idx)] = run

    var shaped = ShapedParagraph(UInt32(new_text_len), old.base_level, old.quantize)
    shaped.has_notdef = old.has_notdef or win.has_notdef
    # Copy these fields out of the movable emitter instead of moving individual
    # members: Mojo cannot destroy the remaining emitter after a partial move.
    for run in emitter.runs:
        shaped.runs.append(run)
    for style_idx in emitter.run_style_indices:
        shaped.run_style_indices.append(style_idx)
    shaped.clusters = clusters^
    shaped.glyphs = List[Glyph]()
    for gi in range(old_prefix_glyph_end):
        shaped.glyphs.append(old.glyphs[gi])
    for gi in range(win_mid_glyph_start, win_mid_glyph_end):
        shaped.glyphs.append(win.glyphs[gi])
    for gi in range(old_suffix_glyph_start, len(old.glyphs)):
        shaped.glyphs.append(old.glyphs[gi])
    for face_idx in range(len(emitter.faces)):
        shaped.faces.append(
            ShapedFace(
                emitter.faces[face_idx].blob.copy(),
                emitter.faces[face_idx].index,
                emitter.faces[face_idx].synthesis,
                emitter.faces[face_idx].family,
            )
        )
    for metrics in emitter.font_metrics:
        shaped.font_metrics.append(metrics)
    for coord in emitter.normalized_coords:
        shaped.normalized_coords.append(coord)
    for item in old.span_metrics:
        shaped.span_metrics.append(item)
    for item in old.span_flags:
        shaped.span_flags.append(item)
    for item in old.style_span_ids:
        shaped.style_span_ids.append(item)
    var l1_data = l1.value().copy()
    shaped.l1_resettable_clusters = l1_data^
    var rare = ShapedRare()
    rare.cluster_style_indices = cluster_style_indices^
    var ligature_data = ligs.value().copy()
    var large_byte_data = large_bytes.value().copy()
    var large_glyph_data = large_glyphs.value().copy()
    rare.ligature_advances = ligature_data^
    rare.large_cluster_byte_lens = large_byte_data^
    rare.large_cluster_glyph_lens = large_glyph_data^
    for item in emitter.large_run_coords:
        rare.large_run_coords.append(item.copy())
    if not rare.is_empty():
        shaped.rare = Optional[ShapedRare](rare^)
    return Optional[Tuple[ShapedParagraph, Int, Int, Bool]](
        (shaped^, run_delta, cluster_delta, window_has_notdef)
    )
