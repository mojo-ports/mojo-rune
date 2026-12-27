# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot (GSUB/GPOS golden dump harness)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Runs collect_lookups + GSUB + GPOS over the glyph sequences from the Rust dump and prints the same text.

Usage: `mojo run -I font font/golden_ot.mojo <font-path> <face-index> <rust-dump-path>`.
"""
from std.sys import argv
from std.memory import bitcast
from rune_font.be import *
from rune_font.sfnt import *
from rune_font.otl import *
from rune_font.gsub import *
from rune_font.gpos import *
from rune_font.value import resolve_attachments
from rune_font.context import OuterContext

comptime FNV_PRIME: UInt64 = 0x100000001B3


def fnv(mut h: UInt64, v: UInt64):
    h ^= v
    h = h * FNV_PRIME


def hex_n(v: UInt64, n: Int) -> String:
    var digits = "0123456789abcdef"
    var s = String("")
    for i in range(n):
        var nib = Int((v >> UInt64(4 * (n - 1 - i))) & 0xF)
        s += digits[byte=nib]
    return s


def bits(f: Float32) -> String:
    return hex_n(UInt64(bitcast[DType.uint32](f)), 8)


def is_rtl_script(t: Tag) -> Bool:
    var s = t.to_string()
    return s == "arab" or s == "hebr" or s == "syrc" or s == "thaa" or s == "nko " or s == "adlm" or s == "mand" or s == "samr"


def script_tags(lt: LayoutTable, mut out: List[Tag]):
    var sl = lt.script_list
    var n = Int(sl.u16(lt.data, 0).or_else(0))
    for i in range(min(n, 64)):
        var t = sl.u32(lt.data, 2 + i * 6)
        if t:
            var tag = Tag(t.value())
            var found = False
            for x in out:
                if x == tag:
                    found = True
            if not found:
                out.append(tag)


def feature_tags(lt: LayoutTable, mut out: List[Tag]):
    var fl = lt.feature_list
    var n = Int(fl.u16(lt.data, 0).or_else(0))
    for i in range(n):
        var t = fl.u32(lt.data, 2 + i * 6)
        if t:
            var tag = Tag(t.value())
            var found = False
            for x in out:
                if x == tag:
                    found = True
            if not found:
                out.append(tag)


def pri(t: Tag) -> Int:
    var s = t.to_string()
    if s == "latn":
        return 0
    if s == "DFLT":
        return 1
    if s == "arab":
        return 2
    if s == "deva" or s == "dev2":
        return 3
    return 9


def read_text(path: String) raises -> String:
    with open(path, "r") as f:
        return f.read()


@fieldwise_init
struct Cfg(Copyable, ImplicitlyCopyable):
    var script: Tag
    var rtl: Bool
    var mode: UInt32
    var cset: Int


def main() raises:
    var args = argv()
    var path = String(args[1])
    var idx = UInt32(Int(args[2]))
    var seq_path = String(args[3])
    var data: List[UInt8]
    with open(path, "r") as f:
        data = f.read_bytes()
    var font: FontRef
    try:
        font = FontRef(data^, idx)
    except e:
        print("ERR " + String(e))
        return
    var gsub_t = font.table_data(GSUB)
    var gpos_t = font.table_data(GPOS)
    if not gsub_t and not gpos_t:
        print("NOLAYOUT")
        return
    var has_gsub = False
    var has_gpos = False
    var gsub_p = Optional[Gsub]()
    var gpos_p = Optional[Gpos]()
    if gsub_t:
        gsub_p = Optional[Gsub](Gsub(gsub_t.take()))
        has_gsub = True
    if gpos_t:
        gpos_p = Optional[Gpos](Gpos(gpos_t.take()))
        has_gpos = True
    var gdef = font.gdef()
    var ivs = Optional[ItemVariationStore]()
    if gdef:
        ivs = gdef.value().item_var_store.copy()

    var o = String("")
    # sequences from the Rust dump
    var seqs = List[List[UInt16]]()
    var text = read_text(seq_path)
    for line in text.split("\n"):
        if line.startswith("S "):
            var parts = line.split(" ")
            var v = List[UInt16]()
            for k in range(2, len(parts)):
                v.append(UInt16(Int(parts[k])))
            seqs.append(v^)
            o += String(line) + "\n"

    var scripts = List[Tag]()
    if has_gsub:
        script_tags(gsub_p.value().layout, scripts)
    if has_gpos:
        script_tags(gpos_p.value().layout, scripts)
    var sorted_scripts = List[Tag]()
    for p in [0, 1, 2, 3, 9]:
        for t in scripts:
            if pri(t) == p:
                sorted_scripts.append(t)
    while len(sorted_scripts) > 4:
        _ = sorted_scripts.pop()
    var ftags = List[Tag]()
    if has_gsub:
        feature_tags(gsub_p.value().layout, ftags)
    if has_gpos:
        feature_tags(gpos_p.value().layout, ftags)
    var naxes = 0
    var fv = font.fvar()
    if fv:
        naxes = len(fv.value().axes())
    var coordsets = List[List[Int16]]()
    coordsets.append(List[Int16]())
    if naxes > 0:
        coordsets.append(List[Int16](length=naxes, fill=0x2000))
        coordsets.append(List[Int16](length=naxes, fill=0x4000))
    var cfgs = List[Cfg]()
    for si in range(len(sorted_scripts)):
        var sc = sorted_scripts[si]
        var rtl = is_rtl_script(sc)
        for mode in range(1, 3):
            cfgs.append(Cfg(sc, rtl, UInt32(mode), 0))
        if si == 0:
            cfgs.append(Cfg(sc, not rtl, 1, 0))
    if len(sorted_scripts) == 0:
        cfgs.append(Cfg(DFLT, False, 1, 0))
    if len(coordsets) > 1:
        for ci in range(1, len(coordsets)):
            var s0 = DFLT
            if len(sorted_scripts) > 0:
                s0 = sorted_scripts[0]
            cfgs.append(Cfg(s0, False, 1, ci))

    var no_langs = List[Tag]()
    for ci in range(len(cfgs)):
        var cfg = cfgs[ci]
        ref coords = coordsets[cfg.cset]
        var feats = List[FeatureSetting]()
        for t in ftags:
            feats.append(FeatureSetting(t, cfg.mode))
        var gl = List[LookupEntry]()
        var pl = List[LookupEntry]()
        var h: UInt64 = 0xCBF29CE484222325
        var kg = False
        var kp = False
        if has_gsub:
            kg = gsub_p.value().layout.collect_lookups(cfg.script, no_langs, cfg.rtl, feats, False, None, coords, gl)
            for i in range(len(gl)):
                fnv(h, UInt64(gl[i].index))
                fnv(h, UInt64(gl[i].value))
                fnv(h, UInt64(1 if gl[i].only_rtlm else 0))
                fnv(h, gl[i].feat_mask)
        var gh = h
        if has_gpos:
            kp = gpos_p.value().layout.collect_lookups(cfg.script, no_langs, cfg.rtl, feats, False, None, coords, pl)
            for i in range(len(pl)):
                fnv(h, UInt64(pl[i].index))
                fnv(h, UInt64(pl[i].value))
                fnv(h, UInt64(1 if pl[i].only_rtlm else 0))
                fnv(h, pl[i].feat_mask)
        o += (
            "C " + String(ci) + " " + cfg.script.to_string() + " " + String(1 if cfg.rtl else 0) + " "
            + String(cfg.mode) + " " + String(cfg.cset) + " " + String(len(gl)) + " " + hex_n(gh, 16) + " "
            + hex_n(h, 16) + " " + String(len(pl)) + " " + String((2 if kg else 0) + (1 if kp else 0)) + "\n"
        )
        for si in range(len(seqs)):
            var glyphs = List[GlyphInfo]()
            for i in range(len(seqs[si])):
                var g = GlyphInfo(seqs[si][i], UInt32(i))
                g.allow_rtlm = True
                glyphs.append(g)
            var gerr = String("")
            var n = len(seqs[si])
            if has_gsub:
                var env = SubEnv(glyphs^, n * MAX_GSUB_EXPANSION_FACTOR + MAX_GSUB_EXPANSION_BASE)
                try:
                    gsub_p.value().run_stage(gl, 0, 255, gdef, env)
                except:
                    gerr = "E"
                glyphs = env.glyphs.copy()
            o += "R " + String(ci) + " " + String(si) + " G" + gerr
            for k in range(len(glyphs)):
                var g = glyphs[k]
                o += (
                    " " + String(g.gid) + "." + String(g.cluster) + "." + String(g.lig_id) + "." + String(g.lig_comp)
                    + "." + String(g.lig_num_comps)
                )
            o += "\n"
            if has_gpos:
                for k in range(len(glyphs)):
                    glyphs[k].x_advance = Float32(((Int(glyphs[k].gid) % 7) + 5) * 100)
                var budget = MAX_LOOKUP_OPS
                var dir = Direction.Rtl if cfg.rtl else Direction.Ltr
                gpos_p.value().run_lookups(pl, dir, gdef, OuterContext(), ivs, coords, glyphs, budget)
                resolve_attachments(glyphs, cfg.rtl)
                o += "P " + String(ci) + " " + String(si)
                for k in range(len(glyphs)):
                    var g = glyphs[k]
                    o += (
                        " " + String(g.gid) + ":" + bits(g.x_advance) + "," + bits(g.y_advance) + "," + bits(g.x_offset)
                        + "," + bits(g.y_offset)
                    )
                o += "\n"
    print(o, end="")
