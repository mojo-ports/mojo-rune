# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cpu-boot/src/raster/glyph.rs and crates/rune-paint/src/atlas.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import isnan, pow
from std.memory import bitcast

comptime ATLAS_SIZE = 2048
comptime POW_TABLES = 16
# Raw (r, g, b) subpixel byte sums run 0..=765; OUTLINE_SUBPIXEL_STRIDE is 3.
comptime LCD_MEAN_ENTRIES = 255 * 3 + 1
comptime LCD_MEAN_EPSILON: Float32 = 1.0e-5


@fieldwise_init
struct PowEntry(Movable):
    var bits: UInt32
    var channel: List[Float32]
    # Empty until a subpixel glyph with this exponent is drawn (`ensure_lcd`).
    var lcd_mean: List[Float32]


struct Pow(Movable):
    var tables: List[PowEntry]
    var next_slot: Int

    def __init__(out self):
        self.tables = List[PowEntry]()
        self.next_slot = 0

    def index(mut self, e: Float32) -> Int:
        var bits = bitcast[DType.uint32](e)
        for at in range(len(self.tables)):
            if self.tables[at].bits == bits:
                return at
        var channel = List[Float32](length=256, fill=0.0)
        for c in range(256):
            var cov = Float32(c) / 255.0
            channel[c] = cov if e == 1.0 else pow(cov, e)
        var at = self.next_slot
        var entry = PowEntry(bits, channel^, List[Float32]())
        if at == len(self.tables):
            self.tables.append(entry^)
        else:
            self.tables[at] = entry^
        self.next_slot = (at + 1) % POW_TABLES
        return at

    def ensure_lcd(mut self, table: Int, e: Float32):
        """`pow((r + g + b) / 3 / 255, e)` for each raw triplet sum, built once per table
        (glyph.rs `Pow::ensure_lcd_mean` with `lcd_mean_exact`)."""
        if len(self.tables[table].lcd_mean) == LCD_MEAN_ENTRIES:
            return
        var lut = List[Float32](length=LCD_MEAN_ENTRIES, fill=0.0)
        for s in range(LCD_MEAN_ENTRIES):
            lut[s] = pow(Float32(s) / 3.0 / 255.0, e)
        self.tables[table].lcd_mean = lut^


def atlas_coord(v: Float32) -> Int:
    """Rust's saturating f32 to i32 cast, widened for offset arithmetic."""
    if isnan(v):
        return 0
    if v >= 2147483648.0:
        return 2147483647
    return Int(max(v, Float32(-2147483648.0)))
