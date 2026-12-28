# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/header/bmff.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Zero-dependency, bounded ISO-BMFF header probes for AVIF still containers.

Deviations (dated 2026-12-28, step 73.1):
- AVIF only. The HEIF/HEIC functions (`is_heif`, `heif_*`, `parse_heif_dims`, `check_heif_rgba`,
  `heif_upright_size`, the `Mode::Heif` branches of `Scan`) belong to the HEIF step, which is not
  ported; `upright_size` returns None for non-AVIF input until then.
- Sub-slices are copied (`List[UInt8]`) instead of borrowed; mdat payloads are kept as
  `(offset, length)` ranges into the input and copied only when an item is resolved.
- `check_dimensions`, `invalid` and `read_u8` live in `header/av1.mojo` (Rust cycle, see that file).
- iloc 8-byte fields at or above 2^61 raise "iloc offset overflow" so the sums cannot wrap Int.
- Errors are raised as `Error("ImageError(\"AVIF: ...\")")`; over-budget ones as "AVIF is too large".
"""

from std.math import sqrt

from rune_image.limits import ImageLimits, fits, effective_max_pixels
from rune_image.header.common import be_u64, read_bmff_box, BmffBox
from rune_image.header.av1 import avif_invalid, avif_too_large_error, avif_check_bitstream
from rune_image.lib import ImageError


comptime MAX_BOX_DEPTH: Int = 8
comptime MAX_BOXES: Int = 4096
comptime MAX_PROPERTIES: Int = 4096
comptime MAX_ASSOCIATIONS: Int = 4096
comptime TRUNC: String = "truncated ISO-BMFF box"
comptime ALPHA_AUX_URN: String = "urn:mpeg:mpegB:cicp:systems:auxiliary:alpha"

comptime PROP_OTHER: Int = 0
comptime PROP_ISPE: Int = 1
comptime PROP_IROT: Int = 2
comptime PROP_IMIR: Int = 3
comptime PROP_ALPHA_AUX: Int = 4
comptime PROP_ICC: Int = 5


def avif_too_large() -> ImageError:
    """Rust `avif_too_large()`: the canonical AVIF over-budget error value."""
    return ImageError("AVIF is too large")


def bytes_eq(a: List[UInt8], s: String) -> Bool:
    """Whether `a` holds exactly the bytes of `s` (used for 4CC and URN comparisons)."""
    var sb = s.as_bytes()
    if len(a) != len(sb):
        return False
    for i in range(len(a)):
        if a[i] != sb[i]:
            return False
    return True


def sub(b: List[UInt8], s: Int, e: Int) -> List[UInt8]:
    """Copy of `b[s:e]`; the caller guarantees `0 <= s <= e <= len(b)`."""
    var out = List[UInt8]()
    for i in range(s, e):
        out.append(b[i])
    return out^


def be32(b: List[UInt8], at: Int) -> Int:
    return (Int(b[at]) << 24) | (Int(b[at + 1]) << 16) | (Int(b[at + 2]) << 8) | Int(b[at + 3])


def fourcc_at(b: List[UInt8], at: Int, s: String) -> Bool:
    """Whether `b[at:at+4]` equals the 4CC `s`; false when the bytes are not there."""
    if at < 0 or at + 4 > len(b):
        return False
    var sb = s.as_bytes()
    for i in range(4):
        if b[at + i] != sb[i]:
            return False
    return True


def fourcc_in(b: List[UInt8], start: Int, end: Int, s: String, max_chunks: Int) -> Bool:
    """Whether any of the first `max_chunks` full 4-byte chunks of `b[start:end]` equals `s`."""
    var n = (end - start) // 4
    if n > max_chunks:
        n = max_chunks
    for i in range(n):
        if fourcc_at(b, start + 4 * i, s):
            return True
    return False


struct Rd(Copyable, Movable):
    """Forward big-endian reader over a copied payload (Rust `&mut &[u8]` with `r_*` helpers)."""

    var b: List[UInt8]
    var p: Int

    def __init__(out self, var b: List[UInt8], p: Int):
        self.b = b^
        self.p = p

    def rem(self) -> Int:
        return len(self.b) - self.p

    def take(mut self, n: Int) raises -> Int:
        if self.rem() < n:
            raise avif_invalid("truncated ISO-BMFF field")
        var v = 0
        for i in range(n):
            v = (v << 8) | Int(self.b[self.p + i])
        self.p += n
        return v

    def u8(mut self) raises -> Int:
        return self.take(1)

    def u16(mut self) raises -> Int:
        return self.take(2)

    def u32(mut self) raises -> Int:
        return self.take(4)

    def id(mut self, wide: Bool) raises -> Int:
        if wide:
            return self.take(4)
        return self.take(2)

    def var_u64(mut self, n: Int) raises -> Int:
        if n == 0:
            return 0
        if n == 4:
            return self.take(4)
        if n == 8:
            if self.rem() < 8:
                raise avif_invalid("truncated ISO-BMFF field")
            if Int(self.b[self.p]) >= 0x20:
                raise avif_invalid("iloc offset overflow")
            return self.take(8)
        raise avif_invalid("invalid iloc field size")


@fieldwise_init
struct RawBox(Copyable, Movable):
    """One box: 4CC kind, payload range `[start, end)` in the buffer it was read from."""

    var kind: List[UInt8]
    var start: Int
    var end: Int


@fieldwise_init
struct IdPair(Copyable, Movable):
    var a: Int
    var b: Int


@fieldwise_init
struct Prop(Copyable, Movable):
    """Rust `Prop`. `kind` is one of the PROP_* codes; `w` carries the irot angle / imir axis."""

    var kind: Int
    var w: Int
    var h: Int
    var icc: List[UInt8]


@fieldwise_init
struct Ext(Copyable, Movable):
    var start: Int
    var length: Int
    var has_len: Bool


@fieldwise_init
struct IlocExts(Copyable, Movable):
    var primary: List[Ext]
    var alpha: List[Ext]


@fieldwise_init
struct MdatRef(Copyable, Movable):
    var off: Int
    var length: Int


@fieldwise_init
struct MetaBox(Copyable, Movable):
    var primary_id: Int
    var has_iloc: Bool
    var iloc: List[UInt8]
    var auxl: List[IdPair]
    var props: List[Prop]
    var assocs: List[IdPair]


@fieldwise_init
struct AvifPayload(Copyable, Movable):
    var has_icc: Bool
    var icc: List[UInt8]
    var has_dims: Bool
    var dw: Int
    var dh: Int
    var primary: List[UInt8]
    var has_alpha: Bool
    var alpha: List[UInt8]


@fieldwise_init
struct AvifInspect(Copyable, Movable):
    var has_icc: Bool
    var icc: List[UInt8]
    var w: Int
    var h: Int


def split_fullbox(data: List[UInt8]) raises -> Tuple[Int, Int, List[UInt8]]:
    """Rust `split_fullbox`: `(version, flags, rest)`."""
    if len(data) < 4:
        raise avif_invalid("truncated full box")
    var flags = (Int(data[1]) << 16) | (Int(data[2]) << 8) | Int(data[3])
    return (Int(data[0]), flags, sub(data, 4, len(data)))


def read_ftyp(bytes: List[UInt8]) -> Tuple[Bool, List[UInt8], List[UInt8]]:
    """Rust `read_ftyp(bytes, false)`: `(found, major_brand, compatible_brands_bytes)`."""
    var empty = List[UInt8]()
    if len(bytes) < 12 or not fourcc_at(bytes, 4, "ftyp"):
        return (False, empty^, List[UInt8]())
    var s32 = be32(bytes, 0)
    var hdr: Int
    var raw_end: Int
    if s32 == 0:
        hdr = 8
        raw_end = len(bytes)
    elif s32 == 1:
        if len(bytes) < 16:
            return (False, List[UInt8](), List[UInt8]())
        var s64_opt = be_u64(bytes, 8)
        if not s64_opt:
            return (False, List[UInt8](), List[UInt8]())
        hdr = 16
        raw_end = s64_opt.value()
    elif s32 < 8:
        return (False, List[UInt8](), List[UInt8]())
    else:
        hdr = 8
        raw_end = s32
    var end = raw_end if raw_end < len(bytes) else len(bytes)
    if hdr > end:
        return (False, List[UInt8](), List[UInt8]())
    var body = sub(bytes, hdr, end)
    if len(body) < 8:
        return (False, List[UInt8](), List[UInt8]())
    var major = sub(body, 0, 4)
    var compat = sub(body, 8, len(body))
    return (True, major^, compat^)


def avif_ftyp_brand(bytes: List[UInt8]) -> Int:
    """0 when `bytes` is not an AVIF `ftyp`, 1 for a still (`avif`), 2 for a sequence (`avis`).

    `avis` wins over `avif` so mixed-brand sequences are never treated as stills."""
    var ft = read_ftyp(bytes)
    if not ft[0]:
        return 0
    var major = ft[1].copy()
    var compat = ft[2].copy()
    var has_avis = bytes_eq(major, "avis") or fourcc_in(compat, 0, len(compat), "avis", 32)
    if has_avis:
        return 2
    var has_avif = bytes_eq(major, "avif") or fourcc_in(compat, 0, len(compat), "avif", 32)
    if has_avif:
        return 1
    return 0


def is_avif(bytes: List[UInt8]) -> Bool:
    """Whether `bytes` begin with an ISO-BMFF `ftyp` box of an AVIF brand (major or first 32 compatible)."""
    return avif_ftyp_brand(bytes) != 0


def has_aux_alpha(meta: MetaBox, id: Int) -> Bool:
    for pr in meta.assocs:
        if pr.a == id and pr.b < len(meta.props) and meta.props[pr.b].kind == PROP_ALPHA_AUX:
            return True
    return False


def avif_dimensions_with_limits(bytes: List[UInt8], limits: ImageLimits) raises -> Tuple[Int, Int]:
    """Validates an AVIF still container and its AV1 headers, returning the primary `(width, height)`."""
    var r = avif_inspect_with_dims(bytes, limits)
    return (r.w, r.h)


def avif_inspect_with_dims(bytes: List[UInt8], limits: ImageLimits) raises -> AvifInspect:
    """Validates an AVIF still container under `limits`, returning the embedded primary ICC profile
    (if any) and the `(width, height)` of the primary item."""
    var p = parse_avif_still(bytes, limits)
    avif_check_bitstream(p.primary, False, p.has_alpha, limits)
    if p.has_alpha:
        avif_check_bitstream(p.alpha, True, False, limits)
    if p.has_dims:
        return AvifInspect(p.has_icc, p.icc.copy(), p.dw, p.dh)
    var side = Int(sqrt(Float64(effective_max_pixels(limits))))
    if side < 1:
        side = 1
    var s = side if side < limits.max_side else limits.max_side
    if s < 1:
        s = 1
    return AvifInspect(p.has_icc, p.icc.copy(), s, s)


def parse_avif_still(bytes: List[UInt8], limits: ImageLimits) raises -> AvifPayload:
    var scan = Scan(False, MAX_BOXES, MAX_ASSOCIATIONS)
    var pos = 0
    var first_opt = scan.next(bytes, pos)
    if not first_opt:
        raise avif_invalid("empty file")
    var first = first_opt.value().copy()
    if not bytes_eq(first.kind, "ftyp"):
        raise avif_invalid("ftyp box must occur first")
    if first.end - first.start < 4:
        raise avif_invalid("truncated ftyp")
    var brand_ok_avis = fourcc_at(bytes, first.start, "avis")
    var compat_start = first.start + 8
    var compat_has_avis = False
    if first.end > compat_start:
        compat_has_avis = fourcc_in(bytes, compat_start, first.end, "avis", 1 << 30)
    if brand_ok_avis or compat_has_avis:
        raise avif_invalid("animated AVIF is not supported")
    if not fourcc_at(bytes, first.start, "avif"):
        raise avif_invalid("ftyp major brand must be avif")

    var has_meta = False
    var meta = MetaBox(0, False, List[UInt8](), List[IdPair](), List[Prop](), List[IdPair]())
    var mdats = List[MdatRef]()
    while True:
        var nxt = scan.next(bytes, pos)
        if not nxt:
            break
        var rb = nxt.value().copy()
        if bytes_eq(rb.kind, "meta"):
            if has_meta:
                raise avif_invalid("duplicate meta box")
            meta = scan.parse_meta(sub(bytes, rb.start, rb.end), 1)
            has_meta = True
        elif bytes_eq(rb.kind, "mdat") and rb.end > rb.start:
            mdats.append(MdatRef(rb.start, rb.end - rb.start))
    if not has_meta:
        raise avif_invalid("missing meta box")

    var has_alpha_id = False
    var alpha_id = 0
    for pr in meta.auxl:
        if pr.b == meta.primary_id and has_aux_alpha(meta, pr.a):
            has_alpha_id = True
            alpha_id = pr.a
            break

    var has_icc = False
    var icc = List[UInt8]()
    var has_dims = False
    var dw = 0
    var dh = 0
    for asc in meta.assocs:
        var id = asc.a
        if id != meta.primary_id and not (has_alpha_id and id == alpha_id):
            continue
        if asc.b >= len(meta.props):
            continue
        var pr = meta.props[asc.b].copy()
        if pr.kind == PROP_ISPE:
            if not fits(limits, pr.w, pr.h, 4):
                raise avif_too_large_error()
            if id == meta.primary_id:
                dw = pr.w
                dh = pr.h
                has_dims = True
        elif pr.kind == PROP_ICC and id == meta.primary_id and not has_icc:
            icc = pr.icc.copy()
            has_icc = True

    if not meta.has_iloc:
        raise avif_invalid("missing iloc box")
    var exts = parse_iloc(meta.iloc, meta.primary_id, has_alpha_id, alpha_id)
    var primary = resolve_extents(exts.primary, mdats, bytes)
    var has_alpha = len(exts.alpha) > 0
    var alpha = List[UInt8]()
    if has_alpha:
        alpha = resolve_extents(exts.alpha, mdats, bytes)
    return AvifPayload(has_icc, icc^, has_dims, dw, dh, primary^, has_alpha, alpha^)


def avif_orient_swaps(bytes: List[UInt8]) raises -> Bool:
    """Rust `scan_summary(bytes, AvifOrient, 0).swaps`: whether the primary item's `irot`/`imir`
    turn the picture by an odd number of quarter turns.

    The `ispe` arm is not reached in this mode (upstream skips `ispe` under `AvifOrient`)."""
    var scan = Scan(True, MAX_BOXES, MAX_ASSOCIATIONS)
    var pos = 0
    var has_meta = False
    var meta = MetaBox(0, False, List[UInt8](), List[IdPair](), List[Prop](), List[IdPair]())
    while True:
        var nxt = scan.next(bytes, pos)
        if not nxt:
            break
        var rb = nxt.value().copy()
        if bytes_eq(rb.kind, "meta"):
            if has_meta:
                raise avif_invalid("duplicate meta box")
            meta = scan.parse_meta(sub(bytes, rb.start, rb.end), 1)
            has_meta = True
    if not has_meta:
        raise avif_invalid("missing meta box")
    var cw_turns = 0
    var flip_h = False
    for asc in meta.assocs:
        if asc.b >= len(meta.props):
            continue
        var is_p = asc.a == meta.primary_id
        var pr = meta.props[asc.b].copy()
        if pr.kind == PROP_IROT and is_p:
            var cw = (4 - (pr.w & 0x03)) & 0x03
            var step = (4 - cw) if flip_h else cw
            cw_turns = (cw_turns + step) & 0x03
        elif pr.kind == PROP_IMIR and is_p:
            var add = 2 if (pr.w & 1) == 0 else 0
            cw_turns = (cw_turns + add) & 0x03
            flip_h = not flip_h
    return (cw_turns & 1) == 1


def upright_size(bytes: List[UInt8], w: Int, h: Int) -> Tuple[Bool, Int, Int]:
    """Upright display `(found, width, height)` for an AVIF still from its primary item's
    `irot`/`imir`; `found` is False for `avis` sequences, malformed containers and (until the HEIF
    step) every non-AVIF input."""
    var brand = avif_ftyp_brand(bytes)
    if brand != 1:
        return (False, 0, 0)
    try:
        var swaps = avif_orient_swaps(bytes)
        if swaps:
            return (True, h, w)
        return (True, w, h)
    except:
        return (False, 0, 0)


def parse_iloc(data: List[UInt8], primary_id: Int, has_alpha_id: Bool, alpha_id: Int) raises -> IlocExts:
    var fb = split_fullbox(data)
    var v = fb[0]
    if not (v <= 2 and fb[1] == 0):
        raise avif_invalid("unsupported iloc header")
    var d = Rd(fb[2].copy(), 0)
    var b0 = d.u8()
    var b1 = d.u8()
    var off_sz = _fsz(b0 >> 4)
    var len_sz = _fsz(b0 & 0x0F)
    var base_sz = _fsz(b1 >> 4)
    var idx_sz = 0 if v == 0 else _fsz(b1 & 0x0F)
    var items = d.id(v >= 2)
    var min_item = 6 if v == 0 else (8 if v == 1 else 10)
    if items > d.rem() // min_item:
        raise avif_invalid("iloc item count exceeds box")
    var ext_bytes = idx_sz + off_sz + len_sz
    var primary = List[Ext]()
    var alpha = List[Ext]()
    for _ in range(items):
        var item_id = d.id(v >= 2)
        var method = 0 if v == 0 else (d.u16() & 0x0F)
        if d.u16() != 0:
            raise avif_invalid("external iloc references unsupported")
        var base = d.var_u64(base_sz)
        var ext_count = d.u16()
        if ext_count == 0:
            raise avif_invalid("iloc item has zero extents")
        var target = 0
        if item_id == primary_id:
            target = 1
        elif has_alpha_id and item_id == alpha_id:
            target = 2
        if target != 0 and method != 0:
            raise avif_invalid("unsupported iloc method")
        if ext_bytes == 0 and ext_count > 1:
            raise avif_too_large_error()
        var ok = ext_bytes == 0 or ext_count <= d.rem() // ext_bytes
        if not ok:
            raise avif_invalid("iloc extent overflow")
        for _ in range(ext_count):
            _ = d.var_u64(idx_sz)
            var offset = d.var_u64(off_sz)
            var length = d.var_u64(len_sz)
            var ext = Ext(base + offset, length, length != 0)
            if target == 1:
                primary.append(ext^)
            elif target == 2:
                alpha.append(ext^)
    if d.rem() != 0:
        raise avif_invalid("trailing bytes in iloc")
    return IlocExts(primary^, alpha^)


def _fsz(n: Int) raises -> Int:
    if n == 0 or n == 4 or n == 8:
        return n
    raise avif_invalid("invalid iloc field size")


def slice_of(ext: Ext, mdats: List[MdatRef], bytes: List[UInt8]) raises -> List[UInt8]:
    """The bytes of one extent, which must lie inside a single mdat payload."""
    for m in mdats:
        if ext.start < m.off:
            continue
        var rel = ext.start - m.off
        if rel >= m.length:
            continue
        if not ext.has_len:
            return sub(bytes, m.off + rel, m.off + m.length)
        var end = rel + ext.length
        if end > m.length:
            raise avif_invalid("extent crosses mdat boundary")
        return sub(bytes, m.off + rel, m.off + end)
    raise avif_invalid("iloc extent is not in mdat")


def resolve_extents(extents: List[Ext], mdats: List[MdatRef], bytes: List[UInt8]) raises -> List[UInt8]:
    if len(extents) == 0:
        raise avif_invalid("item has no iloc extents")
    if len(extents) == 1:
        return slice_of(extents[0], mdats, bytes)
    var total = 0
    var parts = List[List[UInt8]]()
    for ext in extents:
        var s = slice_of(ext, mdats, bytes)
        total += len(s)
        if total > len(bytes):
            raise avif_too_large_error()
        parts.append(s^)
    var out = List[UInt8]()
    for p in parts:
        for x in p:
            out.append(x)
    return out^


def _read_box(buf: List[UInt8], pos: Int) raises -> Optional[BmffBox]:
    try:
        return read_bmff_box(buf, pos, TRUNC)
    except:
        raise avif_invalid(TRUNC)


struct Scan(Copyable, Movable):
    """Box walker with the per-file budgets of the bounded (`AvifOrient`) mode.

    `bounded` is True for the orientation scan and False for the still-image scan (Rust
    `Mode::AvifStill`); it gates the unbounded-only arms exactly as the Rust guards do."""

    var bounded: Bool
    var boxes: Int
    var assocs: Int

    def __init__(out self, bounded: Bool, boxes: Int, assocs: Int):
        self.bounded = bounded
        self.boxes = boxes
        self.assocs = assocs

    def check_depth(self, d: Int) raises:
        if self.bounded and d >= MAX_BOX_DEPTH:
            raise avif_invalid("box depth limit exceeded")

    def next(mut self, buf: List[UInt8], mut pos: Int) raises -> Optional[RawBox]:
        if pos == len(buf):
            return Optional[RawBox]()
        if self.bounded:
            if self.boxes <= 0:
                raise avif_invalid("box count limit exceeded")
            self.boxes -= 1
        elif len(buf) - pos >= 8 and be32(buf, pos) == 0:
            raise avif_invalid("unknown sized box")
        var raw = _read_box(buf, pos)
        if not raw:
            return Optional[RawBox]()
        var bx = raw.value().copy()
        var kind = bx.kind.copy()
        var start = bx.start
        var end = bx.end
        if bytes_eq(kind, "uuid"):
            if end - start >= 16:
                start += 16
            elif self.bounded:
                raise avif_invalid(TRUNC)
        pos = end
        return Optional[RawBox](RawBox(kind^, start, end))

    def parse_meta(mut self, data: List[UInt8], depth: Int) raises -> MetaBox:
        self.check_depth(depth)
        var fb = split_fullbox(data)
        if not (fb[0] == 0 and fb[1] == 0):
            raise avif_invalid("unsupported meta header")
        var rest = fb[2].copy()
        var has_primary = False
        var primary_id = 0
        var has_iloc = False
        var iloc = List[UInt8]()
        var saw_iprp = False
        var auxl = List[IdPair]()
        var props = List[Prop]()
        var assocs = List[IdPair]()
        var pos = 0
        while True:
            var nxt = self.next(rest, pos)
            if not nxt:
                break
            var rb = nxt.value().copy()
            if bytes_eq(rb.kind, "pitm"):
                if has_primary:
                    raise avif_invalid("duplicate pitm box")
                var pf = split_fullbox(sub(rest, rb.start, rb.end))
                if not (pf[0] <= 1 and pf[1] == 0):
                    raise avif_invalid("unsupported pitm header")
                var rd = Rd(pf[2].copy(), 0)
                primary_id = rd.id(pf[0] == 1)
                has_primary = True
            elif bytes_eq(rb.kind, "iinf") and not self.bounded:
                var fi = split_fullbox(sub(rest, rb.start, rb.end))
                if not (fi[0] <= 1 and fi[1] == 0):
                    raise avif_invalid("unsupported iinf header")
                var rd = Rd(fi[2].copy(), 0)
                var n = rd.id(fi[0] == 1)
                if n > rd.rem() // 12:
                    raise avif_invalid("iinf entry count exceeds box size")
            elif bytes_eq(rb.kind, "iloc") and not self.bounded:
                if has_iloc:
                    raise avif_invalid("duplicate iloc box")
                iloc = sub(rest, rb.start, rb.end)
                has_iloc = True
            elif bytes_eq(rb.kind, "iref") and not self.bounded:
                self.parse_iref(sub(rest, rb.start, rb.end), auxl)
            elif bytes_eq(rb.kind, "iprp"):
                if self.bounded and saw_iprp:
                    raise avif_invalid("duplicate iprp box")
                saw_iprp = True
                self.check_depth(depth + 1)
                var payload = sub(rest, rb.start, rb.end)
                var ip = 0
                var saw_ipco = False
                while True:
                    var nx2 = self.next(payload, ip)
                    if not nx2:
                        break
                    var cb = nx2.value().copy()
                    if bytes_eq(cb.kind, "ipco"):
                        if self.bounded:
                            if saw_ipco:
                                raise avif_invalid("duplicate ipco box")
                            saw_ipco = True
                        else:
                            props = List[Prop]()
                        self.parse_ipco(sub(payload, cb.start, cb.end), depth + 2, props)
                    elif bytes_eq(cb.kind, "ipma"):
                        self.parse_ipma(sub(payload, cb.start, cb.end), assocs)
                    else:
                        raise avif_invalid("unexpected iprp child")
        if not has_primary:
            raise avif_invalid("missing pitm box")
        return MetaBox(primary_id, has_iloc, iloc^, auxl^, props^, assocs^)

    def parse_iref(mut self, data: List[UInt8], mut auxl: List[IdPair]) raises:
        var fb = split_fullbox(data)
        if not (fb[0] <= 1 and fb[1] == 0):
            raise avif_invalid("unsupported iref header")
        var rest = fb[2].copy()
        var ver = fb[0]
        var pos = 0
        while True:
            var nxt = self.next(rest, pos)
            if not nxt:
                break
            var rb = nxt.value().copy()
            var d = Rd(sub(rest, rb.start, rb.end), 0)
            var from_id = d.id(ver == 1)
            var count = d.u16()
            for _ in range(count):
                var to_id = d.id(ver == 1)
                if from_id == to_id:
                    raise avif_invalid("self-referential iref")
                if bytes_eq(rb.kind, "auxl"):
                    auxl.append(IdPair(from_id, to_id))

    def parse_ipco(mut self, data: List[UInt8], d: Int, mut props: List[Prop]) raises:
        self.check_depth(d)
        var pos = 0
        while True:
            var nxt = self.next(data, pos)
            if not nxt:
                break
            var rb = nxt.value().copy()
            if self.bounded and len(props) >= MAX_PROPERTIES:
                raise avif_invalid("ipco limit exceeded")
            var payload = sub(data, rb.start, rb.end)
            var prop = Prop(PROP_OTHER, 0, 0, List[UInt8]())
            if bytes_eq(rb.kind, "ispe") and not self.bounded:
                var fb = split_fullbox(payload)
                if not (fb[0] == 0 and fb[1] == 0):
                    raise avif_invalid("unsupported ispe header")
                var rd = Rd(fb[2].copy(), 0)
                var w = rd.u32()
                var h = rd.u32()
                prop = Prop(PROP_ISPE, w, h, List[UInt8]())
            elif bytes_eq(rb.kind, "auxC") and not self.bounded:
                var fb = split_fullbox(payload)
                if not (fb[0] == 0 and fb[1] == 0):
                    raise avif_invalid("unsupported auxC header")
                var d2 = fb[2].copy()
                var n = len(d2)
                for i in range(len(d2)):
                    if d2[i] == 0:
                        n = i
                        break
                if bytes_eq(sub(d2, 0, n), ALPHA_AUX_URN):
                    prop = Prop(PROP_ALPHA_AUX, 0, 0, List[UInt8]())
            elif bytes_eq(rb.kind, "colr") and not self.bounded:
                if len(payload) > 4 and (fourcc_at(payload, 0, "prof") or fourcc_at(payload, 0, "rICC")):
                    prop = Prop(PROP_ICC, 0, 0, sub(payload, 4, len(payload)))
            elif bytes_eq(rb.kind, "irot") and self.bounded:
                if len(payload) != 1:
                    raise avif_invalid("invalid irot length")
                prop = Prop(PROP_IROT, Int(payload[0]) & 0x03, 0, List[UInt8]())
            elif bytes_eq(rb.kind, "imir") and self.bounded:
                if len(payload) != 1:
                    raise avif_invalid("invalid imir length")
                prop = Prop(PROP_IMIR, Int(payload[0]) & 0x01, 0, List[UInt8]())
            props.append(prop^)

    def parse_ipma(mut self, data: List[UInt8], mut assocs: List[IdPair]) raises:
        var fb = split_fullbox(data)
        var v = fb[0]
        var f = fb[1]
        var bounded = self.bounded
        if not (not bounded or v <= 1):
            raise avif_invalid("unsupported ipma version")
        var d = Rd(fb[2].copy(), 0)
        var entries = d.u32()
        var per = 3 if v == 0 else 5
        if entries > d.rem() // per:
            raise avif_invalid("ipma count exceeds box")
        if bounded and entries > self.assocs:
            raise avif_invalid("ipma entry budget exceeded")
        var wide_idx = (f & 1) != 0
        for _ in range(entries):
            if bounded:
                if self.assocs <= 0:
                    raise avif_invalid("ipma association budget exceeded")
                self.assocs -= 1
            var item_id = d.id(v != 0)
            var count = d.u8()
            if bounded:
                var need = 2 if wide_idx else 1
                var ok = count <= d.rem() // need and count <= self.assocs
                if not ok:
                    raise avif_invalid("ipma budget exceeded")
                self.assocs -= count
            for _ in range(count):
                var idx = (d.u16() & 0x7FFF) if wide_idx else (d.u8() & 0x7F)
                if idx == 0:
                    continue
                assocs.append(IdPair(item_id, idx - 1))
