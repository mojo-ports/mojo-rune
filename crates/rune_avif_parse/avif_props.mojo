# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-avif-parse/src/props.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""AVIF item property boxes (ispe, pixi, av1C, colr, auxC, irot, imir, clap, pasp).

Property payloads that borrow from the file in Rust are `Span`s into the input list. `Property` is a flat
struct with a `kind` tag (Mojo has no borrowed-payload unions); only the fields for its kind are meaningful.
"""

from rune_avif_parse.avif_error import ParseLimits, err_invalid_box, err_unsupported, err_limit
from rune_avif_parse.avif_reader import (
    Span,
    read_u8,
    read_u16,
    read_u32,
    read_i32,
    read_fourcc,
    read_cstr,
    split_fullbox,
    ISPE,
    PIXI,
    AV1C,
    COLR,
    AUXC,
    IROT,
    IMIR,
    CLAP,
    PASP,
    NCLX,
    RICC,
    PROF,
)

comptime ALPHA_AUX_URN: String = "urn:mpeg:mpegB:cicp:systems:auxiliary:alpha"
comptime HEIF_ALPHA_AUX_URN: String = "urn:mpeg:hevc:2015:auxid:1"


@fieldwise_init
struct ImageSpatialExtents(Copyable, ImplicitlyCopyable):
    var width: Int
    var height: Int


@fieldwise_init
struct NclxColor(Copyable, ImplicitlyCopyable):
    var color_primaries: Int
    var transfer_characteristics: Int
    var matrix_coefficients: Int
    var full_range: Bool


@fieldwise_init
struct ImageRotation(Copyable, ImplicitlyCopyable):
    var angle: Int

    def degrees_ccw(self) -> Int:
        return (self.angle & 3) * 90


@fieldwise_init
struct ImageMirror(Copyable, ImplicitlyCopyable):
    var axis: Int

    def is_vertical(self) -> Bool:
        return (self.axis & 1) == 0

    def is_horizontal(self) -> Bool:
        return (self.axis & 1) == 1


@fieldwise_init
struct CleanAperture(Copyable, ImplicitlyCopyable):
    var width_n: Int
    var width_d: Int
    var height_n: Int
    var height_d: Int
    var horiz_off_n: Int
    var horiz_off_d: Int
    var vert_off_n: Int
    var vert_off_d: Int


@fieldwise_init
struct PixelAspectRatio(Copyable, ImplicitlyCopyable):
    var h_spacing: Int
    var v_spacing: Int


@fieldwise_init
struct Av1Config(Copyable):
    var seq_profile: Int
    var seq_level_idx_0: Int
    var seq_tier_0: Int
    var high_bitdepth: Bool
    var twelve_bit: Bool
    var bit_depth: Int
    var monochrome: Bool
    var chroma_subsampling_x: Bool
    var chroma_subsampling_y: Bool
    var chroma_sample_position: Int
    var initial_presentation_delay_present: Bool
    var initial_presentation_delay_minus_one: Int
    var config_obus: List[UInt8]


enum PropKind(Copyable, ImplicitlyCopyable, Equatable):
    case Ispe
    case Pixi
    case Av1C
    case ColrNclx
    case ColrRestrictedIcc
    case ColrUnrestrictedIcc
    case AuxAlpha
    case Irot
    case Imir
    case Clap
    case Pasp
    case Ignored
    case OversizedIcc
    case Unknown


struct Property(Copyable):
    var kind: PropKind
    var ispe: ImageSpatialExtents
    var span: Span  # pixi bits / icc bytes / av1C configOBUs
    var nclx: NclxColor
    var irot: ImageRotation
    var imir: ImageMirror
    var clap: CleanAperture
    var pasp: PixelAspectRatio
    var av1c: Av1Config  # config_obus left empty; bytes are `span`

    def __init__(out self, kind: PropKind):
        self.kind = kind
        self.ispe = ImageSpatialExtents(0, 0)
        self.span = Span(0, 0)
        self.nclx = NclxColor(0, 0, 0, False)
        self.irot = ImageRotation(0)
        self.imir = ImageMirror(0)
        self.clap = CleanAperture(0, 0, 0, 0, 0, 0, 0, 0)
        self.pasp = PixelAspectRatio(0, 0)
        self.av1c = Av1Config(0, 0, 0, False, False, 0, False, False, False, 0, False, 0, List[UInt8]())


def parse_property(bytes: List[UInt8], kind: Int, payload: Span, limits: ParseLimits) raises -> Property:
    if kind == ISPE:
        return parse_ispe(bytes, payload)
    if kind == PIXI:
        return parse_pixi(bytes, payload)
    if kind == AV1C:
        return parse_av1c(bytes, payload, limits)
    if kind == COLR:
        return parse_colr(bytes, payload, limits)
    if kind == AUXC:
        return parse_auxc(bytes, payload)
    if kind == IROT:
        return parse_irot(bytes, payload)
    if kind == IMIR:
        return parse_imir(bytes, payload)
    if kind == CLAP:
        return parse_clap(bytes, payload)
    if kind == PASP:
        return parse_pasp(bytes, payload)
    return Property(PropKind.Unknown)


def parse_ispe(bytes: List[UInt8], payload: Span) raises -> Property:
    var fb = split_fullbox(bytes, payload)
    if fb.version != 0 or fb.flags != 0:
        raise err_unsupported("unsupported ispe header")
    var d = fb.body
    var width = read_u32(bytes, d)
    var height = read_u32(bytes, d)
    if not d.is_empty():
        raise err_invalid_box("trailing bytes in ispe box")
    var p = Property(PropKind.Ispe)
    p.ispe = ImageSpatialExtents(width, height)
    return p^


def parse_pixi(bytes: List[UInt8], payload: Span) raises -> Property:
    var fb = split_fullbox(bytes, payload)
    if fb.version != 0 or fb.flags != 0:
        raise err_unsupported("unsupported pixi header")
    var d = fb.body
    var num_channels = read_u8(bytes, d)
    if d.len() != num_channels:
        raise err_invalid_box("pixi channel count does not match box size")
    var p = Property(PropKind.Pixi)
    p.span = d
    return p^


def parse_av1c(bytes: List[UInt8], payload: Span, limits: ParseLimits) raises -> Property:
    var d = payload
    var b0 = read_u8(bytes, d)
    var b1 = read_u8(bytes, d)
    var b2 = read_u8(bytes, d)
    var b3 = read_u8(bytes, d)
    if (b0 & 0x80) == 0:
        raise err_invalid_box("av1C marker bit must be 1")
    if (b0 & 0x7F) != 1:
        raise err_unsupported("unsupported av1C version")
    var seq_profile = (b1 >> 5) & 7
    var seq_level_idx_0 = b1 & 0x1F
    var seq_tier_0 = (b2 >> 7) & 1
    var high_bitdepth = ((b2 >> 6) & 1) != 0
    var twelve_bit = ((b2 >> 5) & 1) != 0
    var monochrome = ((b2 >> 4) & 1) != 0
    var csx = ((b2 >> 3) & 1) != 0
    var csy = ((b2 >> 2) & 1) != 0
    var csp = b2 & 3
    var bit_depth: Int
    if high_bitdepth:
        if twelve_bit:
            if seq_profile != 2:
                raise err_invalid_box("av1C twelve_bit requires profile 2")
            bit_depth = 12
        else:
            bit_depth = 10
    elif twelve_bit:
        raise err_invalid_box("av1C twelve_bit requires high_bitdepth")
    else:
        bit_depth = 8
    var ipd_present = ((b3 >> 4) & 1) != 0
    var ipd = (b3 & 0x0F) if ipd_present else 0
    if d.len() > limits.max_metadata_bytes:
        raise err_limit("av1C configOBUs exceed metadata limit")
    var p = Property(PropKind.Av1C)
    p.span = d
    p.av1c = Av1Config(
        seq_profile, seq_level_idx_0, seq_tier_0, high_bitdepth, twelve_bit, bit_depth, monochrome,
        csx, csy, csp, ipd_present, ipd, List[UInt8](),
    )
    return p^


def parse_colr(bytes: List[UInt8], payload: Span, limits: ParseLimits) raises -> Property:
    var d = payload
    var color_type = read_fourcc(bytes, d)
    if color_type == NCLX:
        if d.len() != 7:
            raise err_invalid_box("invalid nclx colr payload length")
        var cp = read_u16(bytes, d)
        var tc = read_u16(bytes, d)
        var mc = read_u16(bytes, d)
        var full_range = (read_u8(bytes, d) & 0x80) != 0
        var p = Property(PropKind.ColrNclx)
        p.nclx = NclxColor(cp, tc, mc, full_range)
        return p^
    if color_type == RICC or color_type == PROF:
        if d.is_empty():
            return Property(PropKind.Ignored)
        if d.len() > limits.max_metadata_bytes:
            if limits.ignore_oversized_icc:
                return Property(PropKind.OversizedIcc)
            raise err_limit("ICC profile exceeds metadata limit")
        var p = Property(PropKind.ColrRestrictedIcc if color_type == RICC else PropKind.ColrUnrestrictedIcc)
        p.span = d
        return p^
    return Property(PropKind.Ignored)


def span_eq_str(bytes: List[UInt8], s: Span, lit: String) -> Bool:
    var lb = lit.as_bytes()
    if s.len() != len(lb):
        return False
    for i in range(len(lb)):
        if bytes[s.lo + i] != lb[i]:
            return False
    return True


def parse_auxc(bytes: List[UInt8], payload: Span) raises -> Property:
    var fb = split_fullbox(bytes, payload)
    if fb.version != 0 or fb.flags != 0:
        raise err_unsupported("unsupported auxC header")
    var d = fb.body
    var urn = read_cstr(bytes, d)
    if span_eq_str(bytes, urn, ALPHA_AUX_URN) or span_eq_str(bytes, urn, HEIF_ALPHA_AUX_URN):
        return Property(PropKind.AuxAlpha)
    return Property(PropKind.Ignored)


def parse_irot(bytes: List[UInt8], payload: Span) raises -> Property:
    if payload.len() != 1:
        raise err_invalid_box("irot box must be 1 byte")
    var v = Int(bytes[payload.lo])
    if (v & 0xFC) != 0:
        raise err_invalid_box("irot reserved bits must be zero")
    var p = Property(PropKind.Irot)
    p.irot = ImageRotation(v & 3)
    return p^


def parse_imir(bytes: List[UInt8], payload: Span) raises -> Property:
    if payload.len() != 1:
        raise err_invalid_box("imir box must be 1 byte")
    var v = Int(bytes[payload.lo])
    if (v & 0xFE) != 0:
        raise err_invalid_box("imir reserved bits must be zero")
    var p = Property(PropKind.Imir)
    p.imir = ImageMirror(v & 1)
    return p^


def parse_clap(bytes: List[UInt8], payload: Span) raises -> Property:
    if payload.len() != 32:
        raise err_invalid_box("clap box must be 32 bytes")
    var d = payload
    var width_n = read_u32(bytes, d)
    var width_d = read_u32(bytes, d)
    var height_n = read_u32(bytes, d)
    var height_d = read_u32(bytes, d)
    var horiz_off_n = read_i32(bytes, d)
    var horiz_off_d = read_u32(bytes, d)
    var vert_off_n = read_i32(bytes, d)
    var vert_off_d = read_u32(bytes, d)
    if width_d == 0 or height_d == 0 or horiz_off_d == 0 or vert_off_d == 0:
        raise err_invalid_box("clap denominator must be non-zero")
    var p = Property(PropKind.Clap)
    p.clap = CleanAperture(width_n, width_d, height_n, height_d, horiz_off_n, horiz_off_d, vert_off_n, vert_off_d)
    return p^


def parse_pasp(bytes: List[UInt8], payload: Span) raises -> Property:
    if payload.len() != 8:
        raise err_invalid_box("pasp box must be 8 bytes")
    var d = payload
    var h = read_u32(bytes, d)
    var v = read_u32(bytes, d)
    if h == 0 or v == 0:
        raise err_invalid_box("pasp spacing must be non-zero")
    var p = Property(PropKind.Pasp)
    p.pasp = PixelAspectRatio(h, v)
    return p^
