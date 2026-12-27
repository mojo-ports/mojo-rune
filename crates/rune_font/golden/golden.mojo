# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font (golden dump harness)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same stable text dump as the scratch Rust crate so the two can be diffed.

Usage: `mojo run -I font font/golden.mojo <font-path> <face-index>`.
"""
from std.sys import argv
from rune_font.be import *
from rune_font.sfnt import *
from rune_font.metrics import *
from rune_font.name import *
from rune_font.cmap import *
from rune_font.outline import *
from rune_font.glyf import *
from rune_font.outline_glyph import *
from rune_font.cff import CffScratch
from rune_font.fvar import *


def opt_str[T: Writable & Copyable](o: Optional[T]) -> String:
    if o:
        return String(o.value())
    return "-"


def f3(v: Float32) -> String:
    return String(Float64(v))


def opt_f3(o: Optional[Float32]) -> String:
    if o:
        return f3(o.value())
    return "-"


def deco(o: Optional[Decoration]) -> String:
    if o:
        return f3(o.value().offset) + "/" + f3(o.value().thickness)
    return "-"


def hex8(v: UInt32) -> String:
    var digits = "0123456789abcdef"
    var s = String("")
    for i in range(8):
        var nib = Int((v >> UInt32(28 - 4 * i)) & 0xF)
        s += digits[byte=nib]
    return s


def hexs(v: UInt32) -> String:
    if v == 0:
        return "0"
    var digits = "0123456789abcdef"
    var s = String("")
    var x = v
    while x != 0:
        var t = String(digits[byte=Int(x & 0xF)])
        t += s
        s = t
        x >>= 4
    return s


def dump_outlines(font: FontRef, gids: List[Int], n: Int, coords: List[Int16], prefix: String):
    var scratch = GlyphScratch()
    var cs = CffScratch()
    for g in gids:
        if g >= n:
            continue
        var sink = PathSink()
        try:
            var mt = outline_glyph(font, UInt16(g), coords, scratch, cs, sink)
            var o = prefix + "GLYPH " + String(g) + " " + f3(mt.advance_width) + " " + f3(mt.lsb) + " "
            if mt.bbox:
                var b = mt.bbox.value()
                o += f3(b.x_min) + " " + f3(b.y_min) + " " + f3(b.x_max) + " " + f3(b.y_max)
            else:
                o += "-"
            o += "\n"
            var ci = 0
            for k in range(len(sink.cmds)):
                var c = sink.cmds[k]
                if c == CMD_MOVE:
                    o += "M " + f3(sink.coords[ci]) + " " + f3(sink.coords[ci + 1]) + "\n"
                    ci += 2
                elif c == CMD_LINE:
                    o += "L " + f3(sink.coords[ci]) + " " + f3(sink.coords[ci + 1]) + "\n"
                    ci += 2
                elif c == CMD_QUAD:
                    o += "Q " + f3(sink.coords[ci]) + " " + f3(sink.coords[ci + 1]) + " " + f3(sink.coords[ci + 2]) + " " + f3(sink.coords[ci + 3]) + "\n"
                    ci += 4
                elif c == CMD_CURVE:
                    o += "C " + f3(sink.coords[ci]) + " " + f3(sink.coords[ci + 1]) + " " + f3(sink.coords[ci + 2]) + " " + f3(sink.coords[ci + 3]) + " " + f3(sink.coords[ci + 4]) + " " + f3(sink.coords[ci + 5]) + "\n"
                    ci += 6
                else:
                    o += "Z\n"
            print(o + "END")
        except e:
            print(prefix + "GLYPH " + String(g) + " ERR " + String(e))


def main() raises:
    var args = argv()
    var path = String(args[1])
    var idx = UInt32(Int(args[2]))
    var data: List[UInt8]
    with open(path, "r") as f:
        data = f.read_bytes()
    var o = String("")
    var fc: Int = -1
    try:
        fc = Int(face_count(data))
    except:
        pass
    o += "FACES " + String(fc) + "\n"
    var font: FontRef
    try:
        font = FontRef(data^, idx)
    except e:
        print("ERR " + String(e))
        return
    o += "SFNT " + hex8(font.sfnt_version) + " " + String(font.num_tables) + "\n"
    for r in font.table_records():
        o += "TABLE " + r.tag.to_string() + " " + hex8(r.checksum) + " " + String(r.offset) + " " + String(r.length) + "\n"
    try:
        var h = font.head()
        o += "HEAD " + String(h.flags) + " " + String(h.units_per_em) + " " + String(h.x_min) + " " + String(h.y_min) + " " + String(h.x_max) + " " + String(h.y_max) + " " + String(h.mac_style) + " " + String(h.lowest_rec_ppem) + " " + String(h.index_to_loc_format) + "\n"
    except e:
        o += "HEAD ERR " + String(e) + "\n"
    try:
        var h = font.hhea()
        o += "HHEA " + String(h.ascender) + " " + String(h.descender) + " " + String(h.line_gap) + " " + String(h.advance_width_max) + " " + String(h.min_left_side_bearing) + " " + String(h.min_right_side_bearing) + " " + String(h.x_max_extent) + " " + String(h.caret_slope_rise) + " " + String(h.caret_slope_run) + " " + String(h.caret_offset) + " " + String(h.number_of_h_metrics) + "\n"
    except e:
        o += "HHEA ERR " + String(e) + "\n"
    var n = 0
    try:
        var m = font.maxp()
        o += "MAXP " + String(m.version) + " " + String(m.num_glyphs) + " " + opt_str(m.max_points) + " " + opt_str(m.max_contours) + " " + opt_str(m.max_composite_points) + " " + opt_str(m.max_composite_contours) + "\n"
        n = Int(m.num_glyphs)
    except e:
        o += "MAXP ERR " + String(e) + "\n"
    try:
        var x = font.os2()
        o += "OS2 " + String(x.version) + " " + String(x.x_avg_char_width) + " " + String(x.weight_class) + " " + String(x.width_class) + " " + String(x.fs_type) + " " + String(x.strikeout_size) + " " + String(x.strikeout_position) + " " + String(x.family_class) + " [" + String(x.unicode_ranges[0]) + ", " + String(x.unicode_ranges[1]) + ", " + String(x.unicode_ranges[2]) + ", " + String(x.unicode_ranges[3]) + "] " + String(x.fs_selection) + " " + String(x.first_char_index) + " " + String(x.last_char_index) + " " + String(x.s_typo_ascender) + " " + String(x.s_typo_descender) + " " + String(x.s_typo_line_gap) + " " + String(x.us_win_ascent) + " " + String(x.us_win_descent) + " " + opt_str(x.sx_height) + " " + opt_str(x.s_cap_height) + " " + opt_str(x.default_char) + " " + opt_str(x.break_char) + " " + opt_str(x.max_context) + " " + opt_str(x.lower_optical_point_size) + "\n"
    except e:
        o += "OS2 ERR " + String(e) + "\n"
    try:
        var p = font.post()
        o += "POST " + String(p.version) + " " + String(p.italic_angle_raw) + " " + String(p.underline_position) + " " + String(p.underline_thickness) + " " + ("true" if p.is_fixed_pitch else "false") + "\n"
    except e:
        o += "POST ERR " + String(e) + "\n"
    var m = font.scaled_metrics(None)
    o += "SM " + String(m.units_per_em) + " " + String(m.glyph_count) + " " + ("true" if m.is_monospace else "false") + " " + f3(m.italic_angle) + " " + f3(m.ascent) + " " + f3(m.descent) + " " + f3(m.leading) + " " + opt_f3(m.cap_height) + " " + opt_f3(m.x_height) + " " + opt_f3(m.average_width) + " " + opt_f3(m.max_width) + "\n"
    var m2 = font.scaled_metrics(Optional[Float32](16.0))
    o += "SM16 " + f3(m2.ascent) + " " + f3(m2.descent) + " " + f3(m2.leading) + " " + deco(m2.underline) + " " + deco(m2.strikeout) + "\n"
    if m2.bounds:
        var b = m2.bounds.value()
        o += "SMB " + f3(b.x_min) + " " + f3(b.y_min) + " " + f3(b.x_max) + " " + f3(b.y_max) + "\n"
    try:
        var nm = font.name()
        o += "NAME " + String(nm.version) + " " + String(nm.count) + "\n"
        var ids: List[UInt16] = [0, 1, 2, 3, 4, 5, 6, 16, 17, 21, 22]
        for id in ids:
            var s = nm.get(id)
            o += "NAMEID " + String(id) + " " + (s.value().replace("\n", "\\n") if s else String("-")) + "\n"
        var recs = nm.records()
        for i in range(min(40, len(recs))):
            var r = recs[i]
            var s = nm.decode_record(r)
            o += "NREC " + String(r.platform_id) + " " + String(r.encoding_id) + " " + String(r.language_id) + " " + String(r.name_id) + " " + String(r.length) + " " + String(r.offset) + " " + (s.value().replace("\n", "\\n") if s else String("-")) + "\n"
    except e:
        o += "NAME ERR " + String(e) + "\n"
    var cps = List[UInt32]()
    for c in range(0x20, 0x7F):
        cps.append(UInt32(c))
    for c in range(0xA0, 0x180):
        cps.append(UInt32(c))
    for c in range(0x370, 0x400):
        cps.append(UInt32(c))
    for c in range(0x400, 0x460):
        cps.append(UInt32(c))
    for c in range(0x2000, 0x2070):
        cps.append(UInt32(c))
    for c in range(0x3040, 0x30A0):
        cps.append(UInt32(c))
    for c in range(0x4E00, 0x4E60):
        cps.append(UInt32(c))
    for c in range(0xAC00, 0xAC10):
        cps.append(UInt32(c))
    for c in range(0x600, 0x640):
        cps.append(UInt32(c))
    for c in range(0xF020, 0xF030):
        cps.append(UInt32(c))
    for c in range(0x1F600, 0x1F610):
        cps.append(UInt32(c))
    for c in range(0, 0x30000, 97):
        cps.append(UInt32(c))
    try:
        var cm = font.cmap()
        for r in cm.records():
            o += "CREC " + String(r.platform_id) + " " + String(r.encoding_id) + " " + String(r.offset) + "\n"
        for cp in cps:
            o += "CMAP " + hexs(cp) + " " + opt_str(cm.map_codepoint(cp)) + "\n"
        var vcp: List[UInt32] = [0x41, 0x2205, 0x4E00, 0x8FBB, 0x845B, 0x6B63, 0x3402, 0x00A9, 0x1F600, 0x2764, 0x2764, 0x2190]
        var vvs: List[UInt32] = [0xFE00, 0xFE00, 0xE0100, 0xE0101, 0xE0100, 0xFE00, 0xFE0F, 0xFE0F, 0xFE0F, 0xFE0F, 0xFE0E, 0xFE00]
        for i in range(len(vcp)):
            var r = cm.map_variant(vcp[i], vvs[i])
            var rs = String("-")
            if r:
                rs = String("default") if r.value().use_default else "g" + String(r.value().gid)
            o += "CVAR " + hexs(vcp[i]) + " " + hexs(vvs[i]) + " " + rs + "\n"
    except e:
        o += "CMAP ERR " + String(e) + "\n"
    var gids = List[Int]()
    for g in range(min(n, 60)):
        gids.append(g)
    var step = max(n // 300, 1)
    for g in range(60, n, step):
        gids.append(g)
    if n > 0:
        gids.append(n - 1)
        gids.append(n)
        gids.append(n + 5)
    for g in gids:
        var gid = UInt16(g)
        o += "ADV " + String(g) + " " + opt_str(font.advance_width(gid)) + " " + opt_str(font.lsb(gid)) + " " + opt_f3(font.advance_width(gid, Optional[Float32](16.0))) + " " + opt_f3(font.advance_width(gid, Optional[Float32](13.37))) + "\n"
    print(o, end="")
    dump_outlines(font, gids, n, List[Int16](), "")
    dump_layout(font, n)
    dump_variations(font, n)


def dump_layout(font: FontRef, n: Int) raises:
    var letters = "AVWTYLPKXjovyeoar.,:;fs 17"
    var gl = List[UInt16]()
    try:
        var cm = font.cmap()
        for i in range(letters.byte_length()):
            var g = cm.map_codepoint(UInt32(ord(letters[byte=i])))
            gl.append(g.or_else(0))
    except:
        pass
    var o = String("")
    try:
        var k = font.kern()
        if k:
            var kk = k.take()
            o += "KERN " + ("true" if kk.is_aat else "false") + " " + String(kk.n_tables) + "\n"
            for a in range(len(gl)):
                for b in range(len(gl)):
                    o += "KP " + String(gl[a]) + " " + String(gl[b]) + " " + String(kk.pair_value(gl[a], gl[b])) + "\n"
        else:
            o += "KERN none\n"
    except e:
        o += "KERN ERR " + String(e) + "\n"
    try:
        var k = font.gpos_kern()
        if k:
            var kk = k.take()
            o += "GKERN " + ("true" if kk.has_lookups() else "false") + "\n"
            for a in range(len(gl)):
                for b in range(len(gl)):
                    o += "GKP " + String(gl[a]) + " " + String(gl[b]) + " " + String(kk.pair_value(gl[a], gl[b])) + "\n"
        else:
            o += "GKERN none\n"
    except e:
        o += "GKERN ERR " + String(e) + "\n"
    try:
        var gd = font.gdef()
        if gd:
            var g = gd.take()
            o += "GDEF\n"
            var ids = List[Int]()
            for i in range(min(n, 400)):
                ids.append(i)
            for i in range(400, n, 7):
                ids.append(i)
            for i in ids:
                var id = UInt16(i)
                o += "GD " + String(i) + " " + String(g.glyph_class(id)) + " " + ("true" if g.is_mark(id) else "false") + " " + String(g.mark_attach_class(id)) + " " + ("true" if g.mark_glyph_set_contains(0, id) else "false") + " " + ("true" if g.mark_glyph_set_contains(1, id) else "false") + "\n"
        else:
            o += "GDEF none\n"
    except e:
        o += "GDEF ERR " + String(e) + "\n"
    print(o, end="")


def dump_variations(font: FontRef, n: Int) raises:
    var fvo = font.fvar()
    if not fvo:
        return
    var fv = fvo.take()
    var o = String("")
    o += "FVAR " + String(fv.axis_count) + " " + String(fv.instance_count) + "\n"
    var axes = fv.axes()
    for i in range(len(axes)):
        var a = axes[i]
        o += "AXIS " + String(i) + " " + a.tag.to_string() + " " + String(a.min_value) + " " + String(a.default_value) + " " + String(a.max_value) + " " + String(a.flags) + " " + String(a.axis_name_id) + "\n"
    for i in range(min(30, Int(fv.instance_count))):
        var inst_o = fv.instance(UInt16(i))
        var inst = inst_o.take()
        var cs = String("")
        for k in range(len(inst.coords)):
            if k > 0:
                cs += " "
            cs += String(inst.coords[k])
        o += "INST " + String(i) + " " + String(inst.subfamily_name_id) + " " + String(inst.flags) + " " + opt_str(inst.postscript_name_id) + " " + cs + "\n"
    var sets = List[List[AxisSetting]]()
    var s0 = List[AxisSetting]()
    var s1 = List[AxisSetting]()
    var s2 = List[AxisSetting]()
    for i in range(len(axes)):
        s0.append(AxisSetting(axes[i].tag, fixed_to_f32(axes[i].min_value)))
        s1.append(AxisSetting(axes[i].tag, fixed_to_f32(axes[i].max_value)))
        s2.append(AxisSetting(axes[i].tag, (fixed_to_f32(axes[i].min_value) + fixed_to_f32(axes[i].max_value)) * 0.5))
    sets.append(s0^)
    sets.append(s1^)
    sets.append(s2^)
    for k in range(min(len(axes), 3)):
        var sk = List[AxisSetting]()
        for i in range(len(axes)):
            sk.append(AxisSetting(axes[i].tag, fixed_to_f32(axes[i].max_value if i == k else axes[i].default_value)))
        sets.append(sk^)
    var vg = List[Int]()
    for g in range(min(n, 40)):
        vg.append(g)
    for g in range(40, n, max(n // 40, 1)):
        vg.append(g)
    print(o, end="")
    for si in range(len(sets)):
        var coords: List[Int16]
        try:
            coords = font.normalize_coords(sets[si])
        except e:
            print("VSET " + String(si) + " ERR " + String(e))
            continue
        var cs = String("")
        for k in range(len(coords)):
            if k > 0:
                cs += " "
            cs += String(coords[k])
        print("VSET " + String(si) + " " + cs)
        var ob = String("")
        for gi in range(len(vg)):
            var gid = UInt16(vg[gi])
            ob += "VADV " + String(vg[gi]) + " " + opt_str(font.advance_width_at(gid, None, coords)) + " " + opt_str(font.lsb_at(gid, None, coords)) + " " + opt_f3(font.advance_width_at(gid, Optional[Float32](16.0), coords)) + " " + opt_f3(font.lsb_at(gid, Optional[Float32](16.0), coords)) + "\n"
        print(ob, end="")
        dump_outlines(font, vg, n, coords, "V")
