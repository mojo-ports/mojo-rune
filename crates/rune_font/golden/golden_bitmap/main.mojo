# Mojo side of the bitmap golden: reads the fixtures and cases written by the Rust oracle
# (main.rs) and prints the same lines. Usage: golden_bitmap <work-dir>
from std.sys import argv
from rune_font.be import Tag, invalid_table
from rune_font.sfnt import FontRef
from rune_font.view import View
from rune_font.bitmap_sbix import Sbix, SbixStrike, SbixGlyph, TAG_SBIX
from rune_font.bitmap_cbdt import (
    EmbeddedBitmaps, BitmapStrike, BitmapGlyph, TAG_CBLC, TAG_CBDT, TAG_EBLC, TAG_EBDT,
)
from rune_font.bitmap_strike_select import (
    SelectedBitmap, select_bitmap_glyph, DATA_BGRA, DATA_PNG, DATA_MASK, ORIGIN_TOP_LEFT,
)
from rune_font.bitmap_svg import Svg, SvgDocument, TAG_SVG


def fp(d: List[UInt8]) -> Int:
    var h = 7
    for b in d:
        h = (h * 131 + Int(b)) % 1000000007
    return h


def fmt_selected(s: SelectedBitmap) -> String:
    var mask = String("-")
    if s.kind == DATA_MASK:
        mask = String(Int(s.mask_bpp)) + "/" + String(Int(s.mask_is_packed))
    var adv = String("-")
    if s.has_advance:
        adv = String(Int(s.advance))
    return (
        "S kind=" + String(Int(s.kind)) + " len=" + String(len(s.data)) + " fp=" + String(fp(s.data))
        + " mask=" + mask
        + " bear=" + String(Int(s.bearing_x)) + "," + String(Int(s.bearing_y))
        + " inner=" + String(Int(s.inner_bearing_x)) + "," + String(Int(s.inner_bearing_y))
        + " ppem=" + String(Int(s.ppem_x)) + "," + String(Int(s.ppem_y))
        + " adv=" + adv
        + " w=" + String(Int(s.width)) + " h=" + String(Int(s.height))
        + " origin=" + String(Int(s.placement_origin))
    )


def fmt_glyph(g: BitmapGlyph) -> String:
    var v = String("none")
    if g.has_vert_metrics:
        var m = g.vert_metrics
        v = (
            String(Int(m.height)) + "," + String(Int(m.width)) + "," + String(Int(m.bearing_x))
            + "," + String(Int(m.bearing_y)) + "," + String(Int(m.advance))
        )
    var m = g.metrics
    return (
        "G fmt=" + String(Int(g.format)) + " img=" + String(Int(g.image_format))
        + " bd=" + String(Int(g.bit_depth))
        + " m=" + String(Int(m.height)) + "," + String(Int(m.width)) + "," + String(Int(m.bearing_x))
        + "," + String(Int(m.bearing_y)) + "," + String(Int(m.advance))
        + " v=" + v + " len=" + String(len(g.data)) + " fp=" + String(fp(g.data))
    )


def fmt_sbix_glyph(g: SbixGlyph) -> String:
    return (
        "SG ox=" + String(Int(g.origin_offset_x)) + " oy=" + String(Int(g.origin_offset_y))
        + " type=" + String(Int(g.graphic_type.to_u32())) + " len=" + String(len(g.data))
        + " fp=" + String(fp(g.data))
    )


def read_file(path: String) raises -> List[UInt8]:
    with open(path, "r") as f:
        return f.read_bytes()


def font_path(dir: String, name: String) -> String:
    if name == "emoji":
        return "/System/Library/Fonts/Apple Color Emoji.ttc"
    return dir + "/" + name + ".bin"


def table_present(font: FontRef, a: Tag, b: Tag) -> Bool:
    return font.has_table(a) and font.has_table(b)


def sub_name_of(parts: List[String], i: Int) -> String:
    return String(parts[i])


def main() raises:
    var args = argv()
    var dir = String(args[1])
    var src = open(dir + "/cases.txt", "r").read()
    var cache_name = String("")
    var cache = Optional[FontRef]()
    for raw in src.split("\n"):
        var line = String(raw)
        if line.byte_length() == 0:
            continue
        var parts = List[String]()
        for p in line.split(" "):
            parts.append(String(p))
        var op = parts[0]
        if op == "F":
            var name = parts[1]
            var data = read_file(font_path(dir, name))
            try:
                _ = FontRef(data^)
                print("F " + name + " (loaded)")
            except e:
                print("F " + name + " " + String(e))
            continue
        var name = parts[1]
        if name != cache_name or not cache:
            cache_name = name
            var data = read_file(font_path(dir, name))
            cache = Optional[FontRef](FontRef(data^))
        var font = cache.value().copy()
        if op == "sel":
            var kind = Int(atol(parts[2]))
            var has = parts[3] != "-"
            var ppem = Float32(0)
            if has:
                ppem = Float32(atol(parts[3]))
            var gid = UInt16(atol(parts[4]))
            var res = select_bitmap_glyph(font, UInt8(kind), has, ppem, gid)
            if res:
                print(fmt_selected(res.value()))
            else:
                print("N")
        elif op == "sbixs":
            var sbix = _sbix(font)
            var idx = UInt32(atol(parts[2]))
            if not sbix:
                print("N")
                continue
            try:
                var s = sbix.value().strike(idx)
                if s:
                    var st = s.value().copy()
                    print("ST ppem=" + String(Int(st.ppem)) + " res=" + String(Int(st.resolution)))
                else:
                    print("N")
            except e:
                print("E " + String(e))
        elif op == "sbixg":
            var sbix = _sbix(font)
            var s = sbix.value().strike(UInt32(atol(parts[2]))).value().copy()
            try:
                var g = s.glyph(UInt16(atol(parts[3])))
                if g:
                    print(fmt_sbix_glyph(g.value()))
                else:
                    print("N")
            except e:
                print("E " + String(e))
        elif op == "sbixhas":
            var sbix = _sbix(font)
            var g = UInt16(atol(parts[2]))
            print(String(Int(sbix.value().has_non_png_glyph(g))))
        elif op == "sbixbest":
            var sbix = _sbix(font)
            var best = sbix.value().best_strike(UInt16(atol(parts[2])))
            if best:
                print("BS ppem=" + String(Int(best.value().ppem)) + " res=" + String(Int(best.value().resolution)))
            else:
                print("N")
        elif op == "bms":
            var t = _embedded(font, parts[2])
            var idx = UInt32(atol(parts[3]))
            if not t:
                print("N")
                continue
            try:
                var s = t.value().strike(idx)
                if s:
                    var st = s.value().copy()
                    print(
                        "BT ppemx=" + String(Int(st.ppem_x)) + " ppemy=" + String(Int(st.ppem_y))
                        + " bd=" + String(Int(st.bit_depth)) + " flags=" + String(Int(st.flags))
                        + " start=" + String(Int(st.start_glyph_id)) + " end=" + String(Int(st.end_glyph_id))
                    )
                else:
                    print("N")
            except e:
                print("E " + String(e))
        elif op == "bmg":
            var t = _embedded(font, parts[2])
            var s = t.value().strike(UInt32(atol(parts[3]))).value().copy()
            try:
                var g = s.glyph(UInt16(atol(parts[4])))
                if g:
                    print(fmt_glyph(g.value()))
                else:
                    print("N")
            except e:
                print("E " + String(e))
        elif op == "bmbest":
            var t = _embedded(font, parts[2])
            var best = t.value().best_strike(UInt16(atol(parts[3])))
            if best:
                print(
                    "BB ppemx=" + String(Int(best.value().ppem_x)) + " ppemy="
                    + String(Int(best.value().ppem_y)) + " bd=" + String(Int(best.value().bit_depth))
                )
            else:
                print("N")
        elif op == "bmnone":
            var which = parts[2]
            var loc_tag = TAG_CBLC if which == "C" else TAG_EBLC
            var data_tag = TAG_CBDT if which == "C" else TAG_EBDT
            if not table_present(font, loc_tag, data_tag):
                print("N")
                continue
            try:
                var loc = font.expect_table(loc_tag)
                var dat = font.expect_table(data_tag)
                if which == "C":
                    _ = EmbeddedBitmaps.parse_color(loc^, dat^)
                else:
                    _ = EmbeddedBitmaps.parse_embedded(loc^, dat^)
                print("N")
            except e:
                print("E " + String(e))
        elif op == "svgcount":
            var tbl = font.table_data(TAG_SVG)
            if not tbl:
                print("N")
                continue
            try:
                var svg = Svg.parse(tbl.value().copy())
                print("SV n=" + String(Int(svg.document_count())))
            except e:
                print("E " + String(e))
        elif op == "svgdoc":
            var svg = _svg(font)
            var d = svg.document(UInt16(atol(parts[2])))
            if d:
                print(
                    "SD start=" + String(Int(d.value().start_glyph_id)) + " end="
                    + String(Int(d.value().end_glyph_id)) + " len=" + String(len(d.value().data))
                    + " fp=" + String(fp(d.value().data)) + " gz=" + String(Int(d.value().is_gzip))
                )
            else:
                print("N")
        elif op == "svgglyph":
            var svg = _svg(font)
            var d = svg.glyph(UInt16(atol(parts[2])))
            if d:
                print(
                    "SGL start=" + String(Int(d.value().start_glyph_id)) + " end="
                    + String(Int(d.value().end_glyph_id)) + " len=" + String(len(d.value().data))
                    + " fp=" + String(fp(d.value().data))
                )
            else:
                print("N")
        else:
            print("?? unknown case " + line)


def _sbix(font: FontRef) -> Optional[Sbix]:
    if not font.has_table(TAG_SBIX):
        return None
    try:
        var maxp = font.maxp()
        var data = font.table_data(TAG_SBIX)
        if not data:
            return None
        return Optional[Sbix](Sbix.parse(data.value().copy(), maxp.num_glyphs))
    except:
        return None


def _embedded(font: FontRef, which: String) raises -> Optional[EmbeddedBitmaps]:
    var loc_tag = TAG_CBLC if which == "C" else TAG_EBLC
    var data_tag = TAG_CBDT if which == "C" else TAG_EBDT
    if not table_present(font, loc_tag, data_tag):
        return None
    var loc = font.expect_table(loc_tag)
    var dat = font.expect_table(data_tag)
    if which == "C":
        return Optional[EmbeddedBitmaps](EmbeddedBitmaps.parse_color(loc^, dat^))
    return Optional[EmbeddedBitmaps](EmbeddedBitmaps.parse_embedded(loc^, dat^))


def _svg(font: FontRef) raises -> Svg:
    return Svg.parse(font.table_data(TAG_SVG).value().copy())
