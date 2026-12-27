# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-avif-parse/src/lib.rs and boxes.rs (parse_file, FileType)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""AVIF container parser: `read_avif` returns the primary/alpha item payloads, grids, Exif and properties.

Deviations: Rust `Option<T>` fields are `has_*` flags; the borrowed resolver struct becomes free functions taking the
file bytes, `Meta` and mdat list; `OutOfMemory` is never raised; `try_*` allocation helpers are plain allocations.
"""

from rune_avif_parse.avif_error import (
    BoxBudget,
    ParseLimits,
    err_invalid_box,
    err_invalid_signature,
    err_unsupported,
    err_limit,
    err_missing_box,
    err_duplicate_box,
    err_invalid_location,
    err_invalid_reference,
)
from rune_avif_parse.avif_reader import (
    Span,
    BoxIter,
    read_u8,
    read_u16,
    read_u32,
    read_fourcc,
    is_plain_container,
    validate_nested_container,
    FTYP,
    META,
    MDAT,
    AVIF,
    AVIS,
    AV01,
    GRID,
    EXIF,
    DIMG,
    CDSC,
    U64_MAX,
)
from rune_avif_parse.avif_props import (
    ImageSpatialExtents,
    NclxColor,
    ImageRotation,
    ImageMirror,
    CleanAperture,
    PixelAspectRatio,
    Av1Config,
    Property,
    PropKind,
)
from rune_avif_parse.avif_meta import Meta, ConstructionMethod, ItemExtent, parse_meta


struct FileType(Copyable):
    var major_brand: Int
    var minor_version: Int
    var compatible_brands: List[Int]

    def __init__(out self):
        self.major_brand = 0
        self.minor_version = 0
        self.compatible_brands = List[Int]()

    def has_brand(self, brand: Int) -> Bool:
        if self.major_brand == brand:
            return True
        for i in range(len(self.compatible_brands)):
            if self.compatible_brands[i] == brand:
                return True
        return False

    def is_still(self) -> Bool:
        return self.has_brand(AVIF)

    def is_animated(self) -> Bool:
        return self.has_brand(AVIS)


@fieldwise_init
struct Mdat(Copyable, ImplicitlyCopyable):
    var offset: UInt64
    var data: Span


struct ParsedFile(Copyable):
    var file_type: FileType
    var meta: Meta
    var mdats: List[Mdat]

    def __init__(out self, var file_type: FileType, var meta: Meta, var mdats: List[Mdat]):
        self.file_type = file_type^
        self.meta = meta^
        self.mdats = mdats^


def parse_ftyp(bytes: List[UInt8], payload: Span, limits: ParseLimits) raises -> FileType:
    if payload.len() > limits.max_metadata_bytes:
        raise err_limit("ftyp box exceeds metadata limit")
    var d = payload
    var ft = FileType()
    ft.major_brand = read_fourcc(bytes, d)
    ft.minor_version = read_u32(bytes, d)
    if d.len() % 4 != 0:
        raise err_invalid_box("ftyp compatible brands length is not a multiple of 4")
    while not d.is_empty():
        ft.compatible_brands.append(read_fourcc(bytes, d))
    if not ft.has_brand(AVIF) and not ft.has_brand(AVIS):
        raise err_invalid_signature("ftyp box lacks an 'avif' or 'avis' brand")
    return ft^


def parse_file(bytes: List[UInt8], limits: ParseLimits) raises -> ParsedFile:
    var budget = BoxBudget(limits)
    var top = BoxIter(Span(0, len(bytes)), 0, 0)
    var nb = top.next_box(bytes, budget)
    if not nb[0]:
        raise Error("UnexpectedEof")
    var first = nb[1]
    if first.kind != FTYP:
        raise err_invalid_signature("AVIF file must start with an 'ftyp' box")
    var file_type = parse_ftyp(bytes, first.payload, limits)
    var has_meta = False
    var meta = Meta()
    var mdats = List[Mdat]()
    while True:
        var n2 = top.next_box(bytes, budget)
        if not n2[0]:
            break
        var b = n2[1]
        if b.kind == FTYP:
            raise err_duplicate_box("ftyp")
        elif b.kind == META:
            if has_meta:
                raise err_duplicate_box("meta")
            meta = parse_meta(bytes, b.payload, b.file_offset, 1, budget, limits)
            has_meta = True
        elif b.kind == MDAT:
            if not b.payload.is_empty():
                mdats.append(Mdat(b.file_offset, b.payload))
        elif is_plain_container(b.kind):
            validate_nested_container(bytes, b.payload, b.file_offset, 1, budget)
    if not has_meta:
        raise err_missing_box("meta")
    return ParsedFile(file_type^, meta^, mdats^)


struct GridImage(Copyable):
    var rows: Int
    var columns: Int
    var output_width: Int
    var output_height: Int
    var tiles: List[List[UInt8]]

    def __init__(out self):
        self.rows = 0
        self.columns = 0
        self.output_width = 0
        self.output_height = 0
        self.tiles = List[List[UInt8]]()


enum ColorKind(Copyable, ImplicitlyCopyable, Equatable):
    case Nclx
    case RestrictedIcc
    case UnrestrictedIcc


struct ColorInformation(Copyable):
    var kind: ColorKind
    var nclx: NclxColor
    var icc: List[UInt8]

    def __init__(out self, kind: ColorKind):
        self.kind = kind
        self.nclx = NclxColor(0, 0, 0, False)
        self.icc = List[UInt8]()


enum TransformKind(Copyable, ImplicitlyCopyable, Equatable):
    case Rotation
    case Mirror


@fieldwise_init
struct Transform(Copyable, ImplicitlyCopyable):
    var kind: TransformKind
    var value: Int  # rotation angle or mirror axis


struct AvifData(Copyable):
    var file_type: FileType
    var has_primary_item_type: Bool
    var primary_item_type: Int
    var primary_item: List[UInt8]
    var has_alpha_item: Bool
    var alpha_item: List[UInt8]
    var premultiplied_alpha: Bool
    var color_information: List[ColorInformation]
    var has_ispe: Bool
    var ispe: ImageSpatialExtents
    var has_alpha_ispe: Bool
    var alpha_ispe: ImageSpatialExtents
    var has_irot: Bool
    var irot: ImageRotation
    var has_imir: Bool
    var imir: ImageMirror
    var transforms: List[Transform]
    var has_pixi: Bool
    var pixi_bits: List[UInt8]
    var has_av1c: Bool
    var av1c: Av1Config
    var has_clap: Bool
    var clap: CleanAperture
    var has_pasp: Bool
    var pasp: PixelAspectRatio
    var has_exif: Bool
    var exif: List[UInt8]
    var has_grid: Bool
    var grid: GridImage
    var has_alpha_grid: Bool
    var alpha_grid: GridImage
    var has_alpha_item_type: Bool
    var alpha_item_type: Int
    var has_derived_items: Bool

    def __init__(out self):
        self.file_type = FileType()
        self.has_primary_item_type = False
        self.primary_item_type = 0
        self.primary_item = List[UInt8]()
        self.has_alpha_item = False
        self.alpha_item = List[UInt8]()
        self.premultiplied_alpha = False
        self.color_information = List[ColorInformation]()
        self.has_ispe = False
        self.ispe = ImageSpatialExtents(0, 0)
        self.has_alpha_ispe = False
        self.alpha_ispe = ImageSpatialExtents(0, 0)
        self.has_irot = False
        self.irot = ImageRotation(0)
        self.has_imir = False
        self.imir = ImageMirror(0)
        self.transforms = List[Transform]()
        self.has_pixi = False
        self.pixi_bits = List[UInt8]()
        self.has_av1c = False
        self.av1c = Av1Config(0, 0, 0, False, False, 0, False, False, False, 0, False, 0, List[UInt8]())
        self.has_clap = False
        self.clap = CleanAperture(0, 0, 0, 0, 0, 0, 0, 0)
        self.has_pasp = False
        self.pasp = PixelAspectRatio(0, 0)
        self.has_exif = False
        self.exif = List[UInt8]()
        self.has_grid = False
        self.grid = GridImage()
        self.has_alpha_grid = False
        self.alpha_grid = GridImage()
        self.has_alpha_item_type = False
        self.alpha_item_type = 0
        self.has_derived_items = False

    def has_nclx(self) -> Bool:
        for i in range(len(self.color_information)):
            if self.color_information[i].kind == ColorKind.Nclx:
                return True
        return False

    def nclx(self) -> NclxColor:
        """First nclx entry (check `has_nclx` first)."""
        for i in range(len(self.color_information)):
            if self.color_information[i].kind == ColorKind.Nclx:
                return self.color_information[i].nclx
        return NclxColor(0, 0, 0, False)

    def icc_profile_index(self) -> Int:
        """Index into `color_information` of the first ICC entry, or -1."""
        for i in range(len(self.color_information)):
            if self.color_information[i].kind != ColorKind.Nclx:
                return i
        return -1


def span_copy(bytes: List[UInt8], s: Span) -> List[UInt8]:
    var out = List[UInt8](capacity=s.len())
    for i in range(s.lo, s.hi):
        out.append(bytes[i])
    return out^


def check_essential_properties(meta: Meta, item_id: Int) raises:
    for i in range(len(meta.associations)):
        var a = meta.associations[i]
        if a.item_id == item_id and a.essential:
            if a.property_index < len(meta.properties):
                var k = meta.properties[a.property_index].kind
                if k == PropKind.Unknown:
                    raise err_unsupported("unsupported essential item property")
                if k == PropKind.OversizedIcc:
                    raise err_limit("essential ICC profile exceeds metadata limit")


def slice_at_offset(buf: Span, base: UInt64, ext: ItemExtent) raises -> Tuple[Bool, Span]:
    """`Option<Result<&[u8]>>`: `(False, _)` is `None`; errors are raised."""
    if ext.offset < base:
        return (False, Span(0, 0))
    var rel = ext.offset - base
    if rel >= UInt64(buf.len()):
        return (False, Span(0, 0))
    var r = Int(rel)
    if not ext.has_length:
        return (True, Span(buf.lo + r, buf.hi))
    if ext.length > UInt64(buf.len() - r):
        raise err_invalid_location("extent crosses container boundary")
    return (True, Span(buf.lo + r, buf.lo + r + Int(ext.length)))


def resolve_extent(
    bytes: List[UInt8], meta: Meta, mdats: List[Mdat], use_idat: Bool, ext: ItemExtent
) raises -> Span:
    if use_idat:
        var r = slice_at_offset(meta.idat, 0, ext)
        if not r[0]:
            raise err_invalid_location("iloc extent outside idat")
        return r[1]
    for i in range(len(mdats)):
        var r = slice_at_offset(mdats[i].data, mdats[i].offset, ext)
        if r[0]:
            return r[1]
    raise err_invalid_location("iloc extent is not inside an mdat box")


def resolve_payload(
    bytes: List[UInt8], meta: Meta, mdats: List[Mdat], item_id: Int, max_bytes: Int
) raises -> List[UInt8]:
    var ii = meta.item_info(item_id)
    if ii >= 0 and meta.items[ii].protection_index != 0:
        raise err_unsupported("protected items are not supported")
    var li = meta.item_location(item_id)
    if li < 0:
        raise err_invalid_location("missing iloc entry for item")
    var loc = meta.locations[li]
    if loc.extent_count == 0:
        raise err_invalid_location("item has no iloc extents")
    var use_idat = False
    if loc.method == ConstructionMethod.Idat:
        if not meta.has_idat:
            raise err_missing_box("idat")
        use_idat = True
    elif loc.method == ConstructionMethod.Item:
        raise err_unsupported("item-offset iloc construction method is not supported")
    var total = 0
    for k in range(loc.extent_start, loc.extent_start + loc.extent_count):
        var s = resolve_extent(bytes, meta, mdats, use_idat, meta.extents[k])
        total += s.len()
        if total > max_bytes or total > len(bytes):
            raise err_limit("item payload exceeds configured limit")
    var out = List[UInt8](capacity=total)
    for k in range(loc.extent_start, loc.extent_start + loc.extent_count):
        var s = resolve_extent(bytes, meta, mdats, use_idat, meta.extents[k])
        for i in range(s.lo, s.hi):
            out.append(bytes[i])
    return out^


def resolve_image_item(
    bytes: List[UInt8], meta: Meta, mdats: List[Mdat], limits: ParseLimits, item_id: Int, mut allocated: Int
) raises -> List[UInt8]:
    var remaining = max(limits.max_item_bytes - allocated, 0)
    var data = resolve_payload(bytes, meta, mdats, item_id, remaining)
    allocated += len(data)
    return data^


def resolve_grid(
    bytes: List[UInt8], meta: Meta, mdats: List[Mdat], limits: ParseLimits, item_id: Int, mut allocated: Int
) raises -> GridImage:
    var desc = resolve_payload(bytes, meta, mdats, item_id, limits.max_metadata_bytes)
    var d = Span(0, len(desc))
    var version = read_u8(desc, d)
    if version != 0:
        raise err_unsupported("unsupported grid descriptor version")
    var flags = read_u8(desc, d)
    if (flags & ~1) != 0:
        raise err_invalid_box("grid descriptor reserved flags must be zero")
    var rows = read_u8(desc, d) + 1
    var columns = read_u8(desc, d) + 1
    var ow: Int
    var oh: Int
    if (flags & 1) == 0:
        ow = read_u16(desc, d)
        oh = read_u16(desc, d)
    else:
        ow = read_u32(desc, d)
        oh = read_u32(desc, d)
    if not d.is_empty():
        raise err_invalid_box("trailing bytes in grid descriptor")
    if ow == 0 or oh == 0:
        raise err_invalid_box("grid output dimensions must be non-zero")
    var tile_count = rows * columns
    if tile_count > limits.max_grid_tiles:
        raise err_limit("grid tile count exceeds limit")
    var tile_ids = List[Int]()
    for i in range(len(meta.references)):
        var r = meta.references[i]
        if r.kind == DIMG and r.from_id == item_id:
            if len(tile_ids) == tile_count:
                raise err_invalid_reference("grid has more dimg references than rows * columns")
            tile_ids.append(r.to_id)
    if len(tile_ids) != tile_count:
        raise err_invalid_reference("grid dimg reference count does not match rows * columns")
    var grid = GridImage()
    grid.rows = rows
    grid.columns = columns
    grid.output_width = ow
    grid.output_height = oh
    for t in range(len(tile_ids)):
        var tile_id = tile_ids[t]
        var ii = meta.item_info(tile_id)
        if ii >= 0 and meta.items[ii].item_type != AV01:
            raise err_unsupported("grid tile item must be 'av01'")
        check_essential_properties(meta, tile_id)
        grid.tiles.append(resolve_image_item(bytes, meta, mdats, limits, tile_id, allocated))
    return grid^


struct ResolvedImage(Copyable):
    var is_grid: Bool
    var coded: List[UInt8]
    var grid: GridImage

    def __init__(out self):
        self.is_grid = False
        self.coded = List[UInt8]()
        self.grid = GridImage()


def resolve_coded_or_grid(
    bytes: List[UInt8], meta: Meta, mdats: List[Mdat], limits: ParseLimits, item_id: Int, mut allocated: Int
) raises -> ResolvedImage:
    var out = ResolvedImage()
    var ii = meta.item_info(item_id)
    if ii < 0 or meta.items[ii].item_type == AV01:
        out.coded = resolve_image_item(bytes, meta, mdats, limits, item_id, allocated)
        return out^
    if meta.items[ii].item_type == GRID:
        out.is_grid = True
        out.grid = resolve_grid(bytes, meta, mdats, limits, item_id, allocated)
        return out^
    raise err_unsupported("unsupported image item type")


def resolve_exif(
    bytes: List[UInt8], meta: Meta, mdats: List[Mdat], limits: ParseLimits, primary_id: Int
) raises -> Tuple[Bool, List[UInt8]]:
    var exif_id = -1
    for i in range(len(meta.references)):
        var r = meta.references[i]
        if r.kind == CDSC and r.to_id == primary_id:
            var ii = meta.item_info(r.from_id)
            if ii >= 0 and meta.items[ii].item_type == EXIF:
                exif_id = r.from_id
                break
    if exif_id < 0:
        return (False, List[UInt8]())
    check_essential_properties(meta, exif_id)
    var raw = resolve_payload(bytes, meta, mdats, exif_id, limits.max_metadata_bytes)
    var d = Span(0, len(raw))
    var tiff_offset = read_u32(raw, d)
    if tiff_offset > d.len():
        raise err_invalid_box("Exif TIFF header offset exceeds item size")
    return (True, span_copy(raw, Span(d.lo + tiff_offset, d.hi)))


def collect_properties(
    bytes: List[UInt8], meta: Meta, primary_id: Int, alpha_id: Int, mut out: AvifData
) raises:
    var has_nclx = False
    var has_icc = False
    for ai in range(len(meta.associations)):
        var assoc = meta.associations[ai]
        if assoc.property_index >= len(meta.properties):
            continue
        ref prop = meta.properties[assoc.property_index]
        var k = prop.kind
        if assoc.item_id == primary_id:
            if k == PropKind.Ispe:
                if not out.has_ispe:
                    out.has_ispe = True
                    out.ispe = prop.ispe
            elif k == PropKind.Pixi:
                if not out.has_pixi:
                    out.has_pixi = True
                    out.pixi_bits = span_copy(bytes, prop.span)
            elif k == PropKind.Av1C:
                if not out.has_av1c:
                    out.has_av1c = True
                    out.av1c = prop.av1c.copy()
                    out.av1c.config_obus = span_copy(bytes, prop.span)
            elif k == PropKind.ColrNclx:
                if not has_nclx:
                    has_nclx = True
                    var ci = ColorInformation(ColorKind.Nclx)
                    ci.nclx = prop.nclx
                    out.color_information.append(ci^)
            elif k == PropKind.ColrRestrictedIcc:
                if not has_icc:
                    has_icc = True
                    var ci = ColorInformation(ColorKind.RestrictedIcc)
                    ci.icc = span_copy(bytes, prop.span)
                    out.color_information.append(ci^)
            elif k == PropKind.ColrUnrestrictedIcc:
                if not has_icc:
                    has_icc = True
                    var ci = ColorInformation(ColorKind.UnrestrictedIcc)
                    ci.icc = span_copy(bytes, prop.span)
                    out.color_information.append(ci^)
            elif k == PropKind.Irot:
                if not out.has_irot:
                    out.has_irot = True
                    out.irot = prop.irot
                out.transforms.append(Transform(TransformKind.Rotation, prop.irot.angle))
            elif k == PropKind.Imir:
                if not out.has_imir:
                    out.has_imir = True
                    out.imir = prop.imir
                out.transforms.append(Transform(TransformKind.Mirror, prop.imir.axis))
            elif k == PropKind.Clap:
                if not out.has_clap:
                    out.has_clap = True
                    out.clap = prop.clap
            elif k == PropKind.Pasp:
                if not out.has_pasp:
                    out.has_pasp = True
                    out.pasp = prop.pasp
            elif k == PropKind.OversizedIcc:
                if assoc.essential:
                    raise err_limit("essential ICC profile exceeds metadata limit")
            elif k == PropKind.Unknown:
                if assoc.essential:
                    raise err_unsupported("unsupported essential item property")
        elif alpha_id >= 0 and assoc.item_id == alpha_id:
            if k == PropKind.Ispe:
                if not out.has_alpha_ispe:
                    out.has_alpha_ispe = True
                    out.alpha_ispe = prop.ispe
            elif k == PropKind.OversizedIcc and assoc.essential:
                raise err_limit("essential ICC profile exceeds metadata limit")
            elif k == PropKind.Unknown and assoc.essential:
                raise err_unsupported("unsupported essential item property")


def read_avif_with_limits(bytes: List[UInt8], limits: ParseLimits) raises -> AvifData:
    var parsed = parse_file(bytes, limits)
    var primary_id = parsed.meta.primary_item_id
    var out = AvifData()
    var pii = parsed.meta.item_info(primary_id)
    if pii >= 0:
        out.has_primary_item_type = True
        out.primary_item_type = parsed.meta.items[pii].item_type
    var alpha_id = parsed.meta.find_alpha_item(primary_id)
    if alpha_id >= 0:
        var aii = parsed.meta.item_info(alpha_id)
        if aii >= 0:
            out.has_alpha_item_type = True
            out.alpha_item_type = parsed.meta.items[aii].item_type
    out.has_derived_items = parsed.meta.has_derived_items()
    out.premultiplied_alpha = alpha_id >= 0 and parsed.meta.has_prem_ref(primary_id, alpha_id)

    var allocated = 0
    var prim = resolve_coded_or_grid(bytes, parsed.meta, parsed.mdats, limits, primary_id, allocated)
    if prim.is_grid:
        out.has_grid = True
        out.grid = prim.grid.copy()
    else:
        out.primary_item = prim.coded.copy()
    if alpha_id >= 0:
        var al = resolve_coded_or_grid(bytes, parsed.meta, parsed.mdats, limits, alpha_id, allocated)
        if al.is_grid:
            out.has_alpha_grid = True
            out.alpha_grid = al.grid.copy()
        else:
            out.has_alpha_item = True
            out.alpha_item = al.coded.copy()
    var ex = resolve_exif(bytes, parsed.meta, parsed.mdats, limits, primary_id)
    out.has_exif = ex[0]
    if ex[0]:
        out.exif = ex[1].copy()
    collect_properties(bytes, parsed.meta, primary_id, alpha_id, out)
    out.file_type = parsed.file_type.copy()
    return out^


def read_avif(bytes: List[UInt8]) raises -> AvifData:
    return read_avif_with_limits(bytes, ParseLimits.new())
