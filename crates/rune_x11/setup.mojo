# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/setup.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""X11 connection setup (`xcb_get_setup`) parser. Parsed structs own their Lists.

Deviations from Rust: `ImageOrder` / `VisualClass` are `comptime` UInt8 values (Rust newtype
consts); `Vec<T>` is `List[T]`; `Setup.parse` raises (see errors.mojo) instead of `Result`."""

from rune_x11.errors import PARSE_INSUFFICIENT_DATA, parse_error
from rune_x11.wire import check_capacity, rd_u16, rd_u32

comptime IMAGE_ORDER_LSB_FIRST: UInt8 = 0
comptime IMAGE_ORDER_MSB_FIRST: UInt8 = 1

comptime VISUAL_CLASS_STATIC_GRAY: UInt8 = 0
comptime VISUAL_CLASS_GRAY_SCALE: UInt8 = 1
comptime VISUAL_CLASS_STATIC_COLOR: UInt8 = 2
comptime VISUAL_CLASS_PSEUDO_COLOR: UInt8 = 3
comptime VISUAL_CLASS_TRUE_COLOR: UInt8 = 4
comptime VISUAL_CLASS_DIRECT_COLOR: UInt8 = 5


@fieldwise_init
struct Format(Copyable, ImplicitlyCopyable):
    var depth: UInt8
    var bits_per_pixel: UInt8
    var scanline_pad: UInt8


@fieldwise_init
struct Visualtype(Copyable, ImplicitlyCopyable):
    var visual_id: UInt32
    var class_code: UInt8
    var bits_per_rgb_value: UInt8
    var colormap_entries: UInt16
    var red_mask: UInt32
    var green_mask: UInt32
    var blue_mask: UInt32


struct Depth(Copyable, Movable):
    var depth: UInt8
    var visuals: List[Visualtype]

    def __init__(out self, depth: UInt8, var visuals: List[Visualtype]):
        self.depth = depth
        self.visuals = visuals^


@fieldwise_init
struct Screen(Copyable, Movable):
    var root: UInt32
    var default_colormap: UInt32
    var white_pixel: UInt32
    var black_pixel: UInt32
    var current_input_masks: UInt32
    var width_in_pixels: UInt16
    var height_in_pixels: UInt16
    var width_in_millimeters: UInt16
    var height_in_millimeters: UInt16
    var min_installed_maps: UInt16
    var max_installed_maps: UInt16
    var root_visual: UInt32
    var backing_stores: UInt8
    var save_unders: Bool
    var root_depth: UInt8
    var allowed_depths: List[Depth]


@fieldwise_init
struct Setup(Copyable, Movable):
    var status: UInt8
    var protocol_major_version: UInt16
    var protocol_minor_version: UInt16
    var release_number: UInt32
    var resource_id_base: UInt32
    var resource_id_mask: UInt32
    var motion_buffer_size: UInt32
    var maximum_request_length: UInt16
    var image_byte_order: UInt8
    var bitmap_format_bit_order: UInt8
    var bitmap_format_scanline_unit: UInt8
    var bitmap_format_scanline_pad: UInt8
    var min_keycode: UInt8
    var max_keycode: UInt8
    var vendor: List[UInt8]
    var pixmap_formats: List[Format]
    var roots: List[Screen]

    @staticmethod
    def parse(buf: List[UInt8]) raises -> Setup:
        if len(buf) < 40:
            raise parse_error(PARSE_INSUFFICIENT_DATA)
        var status = buf[0]
        var major = rd_u16(buf, 2)
        var minor = rd_u16(buf, 4)
        var release = rd_u32(buf, 8)
        var rid_base = rd_u32(buf, 12)
        var rid_mask = rd_u32(buf, 16)
        var motion = rd_u32(buf, 20)
        var vendor_len = Int(rd_u16(buf, 24))
        var max_req = rd_u16(buf, 26)
        var roots_len = Int(buf[28])
        var formats_len = Int(buf[29])
        var img_order = buf[30]
        var bit_order = buf[31]
        var scan_unit = buf[32]
        var scan_pad = buf[33]
        var min_kc = buf[34]
        var max_kc = buf[35]

        var pos = 40
        if pos + vendor_len > len(buf):
            raise parse_error(PARSE_INSUFFICIENT_DATA)
        var vendor = List[UInt8](capacity=vendor_len)
        for i in range(vendor_len):
            vendor.append(buf[pos + i])
        pos += (vendor_len + 3) & ~3

        _ = check_capacity(len(buf) - pos if len(buf) > pos else 0, formats_len, 8)
        var formats = List[Format](capacity=formats_len)
        for _ in range(formats_len):
            if pos + 8 > len(buf):
                raise parse_error(PARSE_INSUFFICIENT_DATA)
            formats.append(Format(buf[pos], buf[pos + 1], buf[pos + 2]))
            pos += 8

        _ = check_capacity(len(buf) - pos if len(buf) > pos else 0, roots_len, 40)
        var roots = List[Screen](capacity=roots_len)
        for _ in range(roots_len):
            if len(buf) - pos < 40:
                raise parse_error(PARSE_INSUFFICIENT_DATA)
            var root = rd_u32(buf, pos)
            var dcm = rd_u32(buf, pos + 4)
            var white = rd_u32(buf, pos + 8)
            var black = rd_u32(buf, pos + 12)
            var masks = rd_u32(buf, pos + 16)
            var wpx = rd_u16(buf, pos + 20)
            var hpx = rd_u16(buf, pos + 22)
            var wmm = rd_u16(buf, pos + 24)
            var hmm = rd_u16(buf, pos + 26)
            var mins = rd_u16(buf, pos + 28)
            var maxs = rd_u16(buf, pos + 30)
            var rvis = rd_u32(buf, pos + 32)
            var bstores = buf[pos + 36]
            var sunders = buf[pos + 37] != 0
            var rdepth = buf[pos + 38]
            var depths_len = Int(buf[pos + 39])
            pos += 40

            _ = check_capacity(len(buf) - pos if len(buf) > pos else 0, depths_len, 8)
            var depths = List[Depth](capacity=depths_len)
            for _ in range(depths_len):
                if len(buf) - pos < 8:
                    raise parse_error(PARSE_INSUFFICIENT_DATA)
                var depth = buf[pos]
                var vis_len = Int(rd_u16(buf, pos + 2))
                pos += 8

                _ = check_capacity(len(buf) - pos if len(buf) > pos else 0, vis_len, 24)
                var visuals = List[Visualtype](capacity=vis_len)
                for _ in range(vis_len):
                    if len(buf) - pos < 24:
                        raise parse_error(PARSE_INSUFFICIENT_DATA)
                    visuals.append(
                        Visualtype(
                            rd_u32(buf, pos),
                            buf[pos + 4],
                            buf[pos + 5],
                            rd_u16(buf, pos + 6),
                            rd_u32(buf, pos + 8),
                            rd_u32(buf, pos + 12),
                            rd_u32(buf, pos + 16),
                        )
                    )
                    pos += 24
                depths.append(Depth(depth, visuals^))

            roots.append(
                Screen(
                    root, dcm, white, black, masks, wpx, hpx, wmm, hmm, mins, maxs, rvis,
                    bstores, sunders, rdepth, depths^,
                )
            )

        return Setup(
            status, major, minor, release, rid_base, rid_mask, motion, max_req, img_order,
            bit_order, scan_unit, scan_pad, min_kc, max_kc, vendor^, formats^, roots^,
        )
