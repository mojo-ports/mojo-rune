# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Outline glyph draw records, compact hinting keys, and glyph extraction (`outline.rs`).

Deviations (correctness-only rule):
- The thread-local hinting-instance cache (`HINTERS`) and the extraction scratch buffers
  (`EXTRACT_SCRATCH`) are not ported: each extraction builds its own hinting instance and
  buffers. Results are identical; only speed differs.
- `coords` is the raw F2Dot14 list (`List[Int16]`), and the font blob id and face index of
  upstream's `GlyphScratch::with_font_id` are not needed (no cache keyed by them).
- Upstream's `wasm32` browser hinting policy is not selected (native macOS build only).
"""
from std.memory import bitcast
from std.math import pi, tan
from rune_font.be import GLYF, LOCA
from rune_font.sfnt import FontRef
from rune_font.glyf import GlyphScratch
from rune_font.cff import CffScratch
from rune_font.outline import OutlineSink
from rune_font.outline_glyph import outline_glyph
from rune_font.hint.mode import HM_VERTICAL, HM_MONO, HM_SMOOTH_LCD, HM_AUTO_LIGHT
from rune_font.hint.mod import has_hinting, new_hint_instance, outline_glyph_hinted
from rune_font.hint.scratch import HintScratch
from rune_svg.geom import Command, Point, CMD_MOVE_TO, CMD_LINE_TO, CMD_QUAD_TO, CMD_CURVE_TO, CMD_CLOSE
from rune_text_raster.outline.build.mod import Built, build_into

comptime V2 = SIMD[DType.float32, 2]
comptime V4 = SIMD[DType.float32, 4]

comptime TEXT_WEIGHT: Float64 = 0.93
comptime HINT_REACH: Float32 = 1.5
comptime EXTRACT_COMMANDS_MAX_BYTES: Int = 32 * 1024
comptime EXTRACT_TEXELS_MAX_BYTES: Int = 32 * 1024
comptime EXTRACT_BUILD_MAX_BYTES: Int = 64 * 1024


@fieldwise_init
struct Outline(Copyable, ImplicitlyCopyable):
    """What the uber shader needs to draw a glyph from its outline."""
    var pen: V2
    var scale: Float32
    var zoom: Float32
    var record: UInt32
    var hint: UInt32
    var radius: Float32
    var coverage: UInt32

    def rect(self, bbox: V4) -> V4:
        """Device-pixel rect `[x, y, width, height]` holding the hinted and dilated glyph."""
        var reach = HINT_REACH if self.hint != 0 else Float32(0.0)
        var x0 = bbox[0] * self.scale - self.radius - 1.0
        var x1 = bbox[2] * self.scale + self.radius + 1.0
        var y0 = bbox[1] * self.scale - reach - 1.0
        var y1 = bbox[3] * self.scale + 2.0 * self.radius + reach + 1.0
        return V4(
            self.pen[0] + x0 * self.zoom,
            self.pen[1] - y1 * self.zoom,
            (x1 - x0) * self.zoom,
            (y1 - y0) * self.zoom,
        )


union Hinting(Copyable, ImplicitlyCopyable):
    """How an outline is fitted to the pixel grid before storage."""
    case None_()
    case TrueType(Float32)
    case Auto(Float32)
    case Vertical(Float32)
    case Mono(Float32)

    def key(self) -> UInt64:
        """Encodes the hint kind in the upper half and the ppem's f32 bits below."""
        match self:
            case Hinting.None_():
                return UInt64(0)
            case Hinting.TrueType(ppem):
                return UInt64(bitcast[DType.uint32](ppem))
            case Hinting.Auto(ppem):
                return (UInt64(1) << 32) | UInt64(bitcast[DType.uint32](ppem))
            case Hinting.Vertical(ppem):
                return (UInt64(2) << 32) | UInt64(bitcast[DType.uint32](ppem))
            case Hinting.Mono(ppem):
                return (UInt64(3) << 32) | UInt64(bitcast[DType.uint32](ppem))

    @staticmethod
    def from_key(bits: UInt64) -> Hinting:
        """Reconstructs a hinting mode from `key()`, mapping unknown tags to `None`."""
        if bits == 0:
            return Hinting.None_()
        var ppem_bits = UInt32(bits & UInt64(0xFFFFFFFF))
        var ppem = bitcast[DType.float32](ppem_bits)
        match bits >> 32:
            case 0:
                return Hinting.TrueType(ppem)
            case 1:
                return Hinting.Auto(ppem)
            case 2:
                return Hinting.Vertical(ppem)
            case 3:
                return Hinting.Mono(ppem)
            case _:
                return Hinting.None_()


struct CmdSink(OutlineSink, Copyable):
    """Collects `rune_font`'s outline into a command list (`Pen` in outline.rs)."""
    var cmds: List[Command]

    def __init__(out self):
        self.cmds = List[Command]()

    def move_to(mut self, x: Float32, y: Float32):
        self.cmds.append(Command(CMD_MOVE_TO, Point(x, y), Point(0.0, 0.0), Point(0.0, 0.0)))

    def line_to(mut self, x: Float32, y: Float32):
        self.cmds.append(Command(CMD_LINE_TO, Point(x, y), Point(0.0, 0.0), Point(0.0, 0.0)))

    def quad_to(mut self, cx: Float32, cy: Float32, x: Float32, y: Float32):
        self.cmds.append(Command(CMD_QUAD_TO, Point(cx, cy), Point(x, y), Point(0.0, 0.0)))

    def curve_to(mut self, c1x: Float32, c1y: Float32, c2x: Float32, c2y: Float32, x: Float32, y: Float32):
        self.cmds.append(Command(CMD_CURVE_TO, Point(c1x, c1y), Point(c2x, c2y), Point(x, y)))

    def close(mut self):
        self.cmds.append(Command(CMD_CLOSE, Point(0.0, 0.0), Point(0.0, 0.0), Point(0.0, 0.0)))


def hinting_mode(kind: Int, font: FontRef, has_glyf: Bool) -> Int:
    """`hinting_options` (native): the TrueType target for hinted or CFF faces, light autohint
    for unhinted TrueType, and the vertical or mono targets as asked."""
    if kind == 1 or kind == 3:
        if not has_glyf or font.has_cff() or has_hinting(font):
            return HM_MONO if kind == 3 else HM_SMOOTH_LCD
        return HM_AUTO_LIGHT
    if kind == 2:
        return HM_VERTICAL
    return HM_AUTO_LIGHT


def hinting_kind(hinting: Hinting) -> Int:
    """0 None, 1 TrueType, 2 Vertical, 3 Mono, 4 Auto (the `HintKind` tags above)."""
    match hinting:
        case Hinting.None_():
            return 0
        case Hinting.TrueType(_):
            return 1
        case Hinting.Auto(_):
            return 4
        case Hinting.Vertical(_):
            return 2
        case Hinting.Mono(_):
            return 3


def hinting_ppem(hinting: Hinting) -> Float32:
    match hinting:
        case Hinting.TrueType(ppem):
            return ppem
        case Hinting.Auto(ppem):
            return ppem
        case Hinting.Vertical(ppem):
            return ppem
        case Hinting.Mono(ppem):
            return ppem
        case _:
            return 0.0


@fieldwise_init
struct ExtractedCommands(Movable):
    """A glyph's commands and the font units each command unit spans."""
    var unit: Float64
    var cmds: List[Command]


def extract_commands(
    font: FontRef,
    coords: List[Int16],
    glyph: UInt16,
    upem: UInt16,
    hinting: Hinting,
    mut glyf: GlyphScratch,
) -> Optional[ExtractedCommands]:
    """`extract_commands_into`: the glyph's outline as commands (y up) and the font units each
    command unit spans (1 for the design outline, `upem / ppem` when hinted)."""
    var sink = CmdSink()
    var kind = hinting_kind(hinting)
    try:
        if kind == 0:
            var cff = CffScratch()
            _ = outline_glyph(font, glyph, coords, glyf, cff, sink)
            return ExtractedCommands(1.0, sink.cmds.copy())
        var ppem = hinting_ppem(hinting)
        var has_glyf = font.has_table(GLYF) and font.has_table(LOCA)
        if (not has_glyf and not font.has_cff()) or glyph >= font.maxp().num_glyphs:
            return None
        var mode = hinting_mode(kind, font, has_glyf)
        var inst = new_hint_instance(font, ppem, coords, mode)
        var hint = HintScratch()
        _ = outline_glyph_hinted(font, inst, glyph, glyf, hint, sink)
        return ExtractedCommands(Float64(upem) / Float64(ppem), sink.cmds.copy())
    except:
        return None


def extract(
    font: FontRef,
    coords: List[Int16],
    glyph: UInt16,
    skew: UInt8,
    hinting: Hinting,
) -> Optional[Built]:
    """`extract`: `glyph`'s outline built into a record, leaning by `skew` degrees."""
    try:
        var upem = font.head().units_per_em
        var lean: Float64 = 0.0
        if skew != 0:
            lean = tan(Float64(skew) * (pi / 180.0))
        var glyf = GlyphScratch()
        var got = extract_commands(font, coords, glyph, upem, hinting, glyf)
        if not got:
            return None
        var ec = got.take()
        var built = build_into(ec.cmds, ec.unit, lean)
        if not built:
            return None
        var out = built.take()
        out.upem = Float32(upem)
        return out^
    except:
        return None
