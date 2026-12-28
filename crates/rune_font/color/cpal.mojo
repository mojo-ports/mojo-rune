# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/color/mod.rs (Cpal, Rgba8, PaletteIter)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CPAL (colour palette) table reader: v0 header, v1 identical for the parts read here.

Deviations: Rust `PaletteIter` is replaced by `Cpal.palette`, which returns the whole palette as a
`List[Rgba8]` (`Optional`, `None` when out of bounds). Rust borrows the record bytes; Mojo copies
them.
"""
from rune_font.be import (
    ERR_UNSUPPORTED,
    Tag,
    invalid_table,
    slice_at,
    u8_at,
    u16_at,
    u32_at,
)


comptime CPAL_TAG = Tag(0x4350414C)


@fieldwise_init
struct Rgba8(Copyable, ImplicitlyCopyable, Equatable):
    """Unpremultiplied 8-bit sRGBA color decoded from a `CPAL` BGRA record."""
    var r: UInt8
    var g: UInt8
    var b: UInt8
    var a: UInt8

    def __eq__(self, o: Rgba8) -> Bool:
        return self.r == o.r and self.g == o.g and self.b == o.b and self.a == o.a


@fieldwise_init
struct Cpal(Copyable):
    """Zero-copy (here: owned-bytes) `CPAL` table reader."""
    var ver: UInt16
    var n_entries: UInt16
    var n_palettes: UInt16
    var n_records: UInt16
    var color_records: List[UInt8]
    var palette_indices: List[UInt8]

    @staticmethod
    def parse(data: List[UInt8]) raises -> Cpal:
        """Parses a `CPAL` table (version 0 or 1) from its raw bytes."""
        if len(data) < 12:
            raise invalid_table(CPAL_TAG)
        var version_opt = u16_at(data, 0)
        if not version_opt:
            raise invalid_table(CPAL_TAG)
        var version = version_opt.value()
        if version > 1:
            raise Error(ERR_UNSUPPORTED)
        var num_palette_entries = u16_at(data, 2)
        var num_palettes = u16_at(data, 4)
        var num_color_records = u16_at(data, 6)
        var records_off_opt = u32_at(data, 8)
        if not num_palette_entries or not num_palettes or not num_color_records or not records_off_opt:
            raise invalid_table(CPAL_TAG)
        var records_off = Int(records_off_opt.value())
        var indices_len = Int(num_palettes.value()) * 2
        var palette_indices_opt = slice_at(data, 12, indices_len)
        if not palette_indices_opt:
            raise invalid_table(CPAL_TAG)
        var records_len = Int(num_color_records.value()) * 4
        var color_records_opt = slice_at(data, records_off, records_len)
        if not color_records_opt:
            raise invalid_table(CPAL_TAG)
        return Cpal(
            version,
            num_palette_entries.value(),
            num_palettes.value(),
            num_color_records.value(),
            color_records_opt.value().copy(),
            palette_indices_opt.value().copy(),
        )

    def version(self) -> UInt16:
        return self.ver

    def num_palette_entries(self) -> UInt16:
        return self.n_entries

    def num_palettes(self) -> UInt16:
        return self.n_palettes

    def color(self, palette_index: UInt16, entry_index: UInt16) -> Optional[Rgba8]:
        """Returns the RGBA color at `(palette_index, entry_index)` converted from BGRA."""
        if palette_index >= self.n_palettes or entry_index >= self.n_entries:
            return None
        var first_opt = u16_at(self.palette_indices, Int(palette_index) * 2)
        if not first_opt:
            return None
        var idx = Int(first_opt.value()) + Int(entry_index)
        if idx >= Int(self.n_records):
            return None
        var base = idx * 4
        var rb = u8_at(self.color_records, base + 2)
        var gb = u8_at(self.color_records, base + 1)
        var bb = u8_at(self.color_records, base)
        var ab = u8_at(self.color_records, base + 3)
        if not rb or not gb or not bb or not ab:
            return None
        return Rgba8(rb.value(), gb.value(), bb.value(), ab.value())

    def palette_slice(self, palette_index: UInt16) -> Optional[List[UInt8]]:
        """Returns the raw `CPAL` `ColorRecord` bytes (`num_palette_entries * 4`, BGRA order) for
        `palette_index`, or `None` if out of bounds."""
        if palette_index >= self.n_palettes:
            return None
        var first_opt = u16_at(self.palette_indices, Int(palette_index) * 2)
        if not first_opt:
            return None
        var first = Int(first_opt.value())
        var count = Int(self.n_entries)
        if first + count > Int(self.n_records):
            return None
        return slice_at(self.color_records, first * 4, count * 4)

    def palette(self, palette_index: UInt16) raises -> Optional[List[Rgba8]]:
        """Returns all RGBA entries in `palette_index` (upstream `PaletteIter`, materialized)."""
        var records_opt = self.palette_slice(palette_index)
        if not records_opt:
            return None
        var records = records_opt.value().copy()
        var out = List[Rgba8]()
        var count = Int(self.n_entries)
        for i in range(count):
            var base = i * 4
            var b = u8_at(records, base)
            var g = u8_at(records, base + 1)
            var r = u8_at(records, base + 2)
            var a = u8_at(records, base + 3)
            if not b or not g or not r or not a:
                return None
            out.append(Rgba8(r.value(), g.value(), b.value(), a.value()))
        return out^
