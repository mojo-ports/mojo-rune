# Golden driver for the TrueType hinting port (crates/rune_font/hint/).
# Prints the same lines as upstream oracle crates/rune_font/golden/hint_oracle (Rust):
# hinted outlines for Inter-Regular and IBMPlexMono-Regular, sizes 9..=48 px, modes V, M, S, A,
# and the code points 0x20..=0x7E and 0xA0..=0xFF. Floats are IEEE-754 bit patterns (hex).
# Run from the repository root:
#   pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_font/golden/golden_hint.mojo
from std.memory import bitcast
from rune_font.sfnt import FontRef
from rune_font.glyf import GlyphScratch
from rune_font.outline import OutlineSink, GlyphMetrics
from rune_font.hint.mod import new_hint_instance, outline_glyph_hinted
from rune_font.hint.scratch import HintScratch
from rune_font.hint.instance import HintInstance
from rune_font.hint.mode import HM_VERTICAL, HM_MONO, HM_SMOOTH_LCD, HM_AUTO_LIGHT


comptime HEX = "0123456789abcdef"


def hex_fixed(v: UInt32, width: Int) -> String:
    var out = String()
    for k in range(width):
        var shift = (width - 1 - k) * 4
        var nib = Int((v >> UInt32(shift)) & 0xF)
        out += String(HEX[byte=nib])
    return out


def bits(x: Float32) -> String:
    return hex_fixed(bitcast[DType.uint32](x), 8)


struct TextSink(OutlineSink, Copyable):
    var out: String

    def __init__(out self):
        self.out = String()

    def move_to(mut self, x: Float32, y: Float32):
        self.out += " M " + bits(x) + " " + bits(y)

    def line_to(mut self, x: Float32, y: Float32):
        self.out += " L " + bits(x) + " " + bits(y)

    def quad_to(mut self, cx: Float32, cy: Float32, x: Float32, y: Float32):
        self.out += " Q " + bits(cx) + " " + bits(cy) + " " + bits(x) + " " + bits(y)

    def curve_to(mut self, a: Float32, b: Float32, c: Float32, d: Float32, x: Float32, y: Float32):
        self.out += (
            " C " + bits(a) + " " + bits(b) + " " + bits(c) + " " + bits(d) + " " + bits(x) + " " + bits(y)
        )

    def close(mut self):
        self.out += " Z"


def codepoints() -> List[UInt32]:
    var out = List[UInt32]()
    for cp in range(0x20, 0x7F):
        out.append(UInt32(cp))
    for cp in range(0xA0, 0x100):
        out.append(UInt32(cp))
    return out^


def run_font(name: String, path: String) raises:
    var data: List[UInt8]
    with open(path, "r") as f:
        data = f.read_bytes()
    var font = FontRef(data^)
    var cmap = font.cmap()
    var cps = codepoints()
    var modes = List[Int]()
    modes.append(HM_VERTICAL)
    modes.append(HM_MONO)
    modes.append(HM_SMOOTH_LCD)
    modes.append(HM_AUTO_LIGHT)
    var mode_names = List[String]()
    mode_names.append("V")
    mode_names.append("M")
    mode_names.append("S")
    mode_names.append("A")
    var coords = List[Int16]()
    for mi in range(len(modes)):
        for ppem in range(9, 49):
            var inst: HintInstance
            try:
                inst = new_hint_instance(font, Float32(ppem), coords, modes[mi])
            except e:
                print("I", name, mode_names[mi], ppem, "err", String(e))
                continue
            var glyf = GlyphScratch()
            var hint = HintScratch()
            for c in range(len(cps)):
                var cp = cps[c]
                var gid = cmap.map_codepoint(cp)
                if not gid:
                    continue
                var g = gid.value()
                var sink = TextSink()
                try:
                    var gm = outline_glyph_hinted(font, inst, g, glyf, hint, sink)
                    var bbox = String("-")
                    if gm.bbox:
                        var r = gm.bbox.value()
                        bbox = bits(r.x_min) + " " + bits(r.y_min) + " " + bits(r.x_max) + " " + bits(r.y_max)
                    print(
                        "G", name, mode_names[mi], ppem, hex_fixed(cp, 4), g, "ok adv", bits(gm.advance_width),
                        "lsb", bits(gm.lsb), "bbox", bbox + sink.out,
                    )
                except e:
                    print("G", name, mode_names[mi], ppem, hex_fixed(cp, 4), g, "err", String(e))


def main() raises:
    run_font("Inter-Regular", "upstream/src/crates/rune-text-fonts/assets/Inter-Regular.ttf")
    run_font("IBMPlexMono-Regular", "upstream/src/crates/rune-text-fonts/assets/IBMPlexMono-Regular.ttf")
