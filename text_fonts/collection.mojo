# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/collection/mod.rs, collection/scan.rs, collection/matching.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""In-memory font collection: face scanning, CSS Fonts 4 face matching, synthesis and fallback
candidate order.

Single-threaded port. Differences from upstream: no shared/COW storage (one private collection),
no `heap_bytes`, blobs are owned by the collection and referenced by `blob_id` (ids are
collection-local, starting at 1<<62), `FaceInfo` references its `cmap` subtable by slot in the
collection (the declared-length slice upstream's `CharmapIndex::charmap` returns), visitors with
`ControlFlow` become index lists (`matching_face_indices`, `cluster_candidates`)."""
from std.math import isfinite
from std.memory import bitcast
from std.sys.info import CompilationTarget
from be import Tag
from name import Name, NameRecord
from cmap import map_subtable, unicode_to_mac_roman
from sfnt import FontRef, face_count
from tt_locale import (
    Attributes,
    FallbackKey,
    FontStyle,
    FontWeight,
    FontWidth,
    GenericFamily,
    Language,
    Script,
    Synthesis,
)
from engine_types import ByteTag, Variation

comptime DEFAULT_OBLIQUE_ANGLE = Float32(14.0)
comptime F32_INF = Float32(1.0e30)

comptime STYLE_MASK: UInt16 = 0x0003
comptime STYLE_NORMAL: UInt16 = 0
comptime STYLE_ITALIC: UInt16 = 1
comptime STYLE_OBLIQUE_DEFAULT: UInt16 = 2
comptime STYLE_OBLIQUE_ANGLE: UInt16 = 3
comptime FLAG_IS_VARIABLE: UInt16 = 1 << 2
comptime FLAG_IS_COLOR: UInt16 = 1 << 3
comptime FLAG_CMAP_SYMBOL: UInt16 = 1 << 4
comptime FLAG_CMAP_MAC_ROMAN: UInt16 = 1 << 5
comptime FLAG_AXIS_WGHT: UInt16 = 1 << 6
comptime FLAG_AXIS_WDTH: UInt16 = 1 << 7
comptime FLAG_AXIS_SLNT: UInt16 = 1 << 8
comptime FLAG_AXIS_ITAL: UInt16 = 1 << 9

comptime TAG_WGHT = UInt32(0x77676874)
comptime TAG_WDTH = UInt32(0x77647468)
comptime TAG_SLNT = UInt32(0x736C6E74)
comptime TAG_ITAL = UInt32(0x6974616C)


def round_away(x: Float32) -> Float32:
    """Rust `f32::round` (half away from zero)."""
    if not isfinite(x):
        return x
    var t = Float32(Int(x))
    var d = x - t
    if d >= 0.5:
        return t + 1.0
    if d <= -0.5:
        return t - 1.0
    return t


def bitcast_u32(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


def total_lt(a: Float32, b: Float32) -> Bool:
    """`a.total_cmp(&b) == Less`."""
    return _total_key(a) < _total_key(b)


def _total_key(x: Float32) -> Int64:
    var u = Int64(bitcast_u32(x))
    if u >= 0x80000000:
        # negative: flip all bits so more negative sorts lower
        return -(u - 0x80000000) - 1
    return u


def clamp_f(x: Float32, lo: Float32, hi: Float32) -> Float32:
    if x < lo:
        return lo
    if x > hi:
        return hi
    return x


def sanitize_width_ratio(ratio: Float32) -> Float32:
    if isfinite(ratio) and ratio > 0.0:
        return clamp_f(ratio, 0.01, 100.0)
    return 1.0


def sanitize_weight_value(weight: Float32) -> Float32:
    if isfinite(weight):
        return clamp_f(weight, 1.0, 1000.0)
    return 400.0


def attrs_eq(a: Attributes, b: Attributes) -> Bool:
    return a.width.ratio() == b.width.ratio() and a.style == b.style and a.weight.value() == b.weight.value()


def sanitize_attributes(attrs: Attributes) -> Attributes:
    var style = attrs.style
    match attrs.style:
        case FontStyle.Oblique(angle):
            var out = Optional[Float32]()
            if angle:
                var d = angle.value()
                if isfinite(d):
                    out = Optional[Float32](Float32(0.0) if d == 0.0 else clamp_f(d, -90.0, 90.0))
            style = FontStyle.Oblique(out)
        case _:
            pass
    return Attributes(
        FontWidth.from_ratio(sanitize_width_ratio(attrs.width.ratio())),
        style,
        FontWeight.new(sanitize_weight_value(attrs.weight.value())),
    )


@fieldwise_init
struct FamilyId(Copyable, ImplicitlyCopyable, Equatable):
    var raw: UInt32

    def __eq__(self, o: FamilyId) -> Bool:
        return self.raw == o.raw


@fieldwise_init
struct SourceId(Copyable, ImplicitlyCopyable, Equatable):
    var raw: UInt32

    def __eq__(self, o: SourceId) -> Bool:
        return self.raw == o.raw


@fieldwise_init
struct AxisInfo(Copyable, ImplicitlyCopyable):
    var tag: UInt32
    var min: Float32
    var default: Float32
    var max: Float32


@fieldwise_init
struct FontInfoOverride(Copyable):
    var family_name: Optional[String]
    var width: Optional[FontWidth]
    var style: Optional[FontStyle]
    var weight: Optional[FontWeight]


struct FaceInfo(Copyable):
    var blob_id: UInt64
    var axes: List[AxisInfo]
    var index: UInt32
    var source_id: SourceId
    var charmap_slot: Int  # -1: no readable cmap subtable
    var weight: Float32
    var width: Float32
    var flags: UInt16
    var oblique_angle_q8: Int16

    def __init__(
        out self,
        blob_id: UInt64,
        index: UInt32,
        source_id: SourceId,
        width: FontWidth,
        style: FontStyle,
        weight: FontWeight,
        var axes: List[AxisInfo],
        charmap_slot: Int,
        is_symbol: Bool,
        is_mac_roman: Bool,
        is_color: Bool,
    ):
        var style_bits: UInt16 = STYLE_NORMAL
        var q8: Int16 = 0
        match style:
            case FontStyle.Italic():
                style_bits = STYLE_ITALIC
            case FontStyle.Oblique(a):
                if not a:
                    style_bits = STYLE_OBLIQUE_DEFAULT
                else:
                    var deg = a.value()
                    var d = clamp_f(deg, -127.0, 127.0) if isfinite(deg) else Float32(14.0)
                    style_bits = STYLE_OBLIQUE_ANGLE
                    q8 = Int16(Int(round_away(d * 256.0)))
            case _:
                pass
        var flags = style_bits
        if len(axes) > 0:
            flags |= FLAG_IS_VARIABLE
        for a in axes:
            if a.tag == TAG_WGHT:
                flags |= FLAG_AXIS_WGHT
            elif a.tag == TAG_WDTH:
                flags |= FLAG_AXIS_WDTH
            elif a.tag == TAG_SLNT:
                flags |= FLAG_AXIS_SLNT
            elif a.tag == TAG_ITAL:
                flags |= FLAG_AXIS_ITAL
        if is_color:
            flags |= FLAG_IS_COLOR
        if is_symbol:
            flags |= FLAG_CMAP_SYMBOL
        if is_mac_roman:
            flags |= FLAG_CMAP_MAC_ROMAN
        self.blob_id = blob_id
        self.axes = axes^
        self.index = index
        self.source_id = source_id
        self.charmap_slot = charmap_slot
        self.weight = sanitize_weight_value(weight.value())
        self.width = sanitize_width_ratio(width.ratio())
        self.flags = flags
        self.oblique_angle_q8 = q8

    def is_variable(self) -> Bool:
        return (self.flags & FLAG_IS_VARIABLE) != 0

    def is_color(self) -> Bool:
        return (self.flags & FLAG_IS_COLOR) != 0

    def has_weight_axis(self) -> Bool:
        return (self.flags & FLAG_AXIS_WGHT) != 0

    def has_width_axis(self) -> Bool:
        return (self.flags & FLAG_AXIS_WDTH) != 0

    def has_slant_axis(self) -> Bool:
        return (self.flags & FLAG_AXIS_SLNT) != 0

    def has_italic_axis(self) -> Bool:
        return (self.flags & FLAG_AXIS_ITAL) != 0

    def is_symbol(self) -> Bool:
        return (self.flags & FLAG_CMAP_SYMBOL) != 0

    def is_mac_roman(self) -> Bool:
        return (self.flags & FLAG_CMAP_MAC_ROMAN) != 0

    def get_weight(self) -> FontWeight:
        return FontWeight.new(self.weight)

    def get_width(self) -> FontWidth:
        return FontWidth.from_ratio(self.width)

    def weight_range(self) -> Tuple[Float32, Float32]:
        for a in self.axes:
            if a.tag == TAG_WGHT:
                return (a.min, a.max)
        return (self.weight, self.weight)

    def width_range(self) -> Tuple[Float32, Float32]:
        for a in self.axes:
            if a.tag == TAG_WDTH:
                return (a.min / 100.0, a.max / 100.0)
        return (self.width, self.width)

    def style(self) -> FontStyle:
        var s = self.flags & STYLE_MASK
        if s == STYLE_ITALIC:
            return FontStyle.Italic()
        if s == STYLE_OBLIQUE_DEFAULT:
            return FontStyle.Oblique(None)
        if s == STYLE_OBLIQUE_ANGLE:
            return FontStyle.Oblique(Optional[Float32](Float32(Int(self.oblique_angle_q8)) / 256.0))
        return FontStyle.Normal()

    def style_key(self) -> Tuple[UInt16, Int16]:
        """`(flags & STYLE_MASK, oblique_angle_q8)`."""
        return (self.flags & STYLE_MASK, self.oblique_angle_q8)


# ---------------------------------------------------------------- matching


@fieldwise_init
struct Bucket(Copyable, Equatable):
    var w_lo: Float32
    var w_hi: Float32
    var style: FontStyle
    var t_lo: Float32
    var t_hi: Float32

    def __eq__(self, o: Bucket) -> Bool:
        return self.w_lo == o.w_lo and self.w_hi == o.w_hi and self.style == o.style and self.t_lo == o.t_lo and self.t_hi == o.t_hi


def _sanitized_range(lo: Float32, hi: Float32, fallback: Float32, mn: Float32, mx: Float32, positive: Bool) -> Tuple[Float32, Float32]:
    var a = clamp_f(lo, mn, mx) if (isfinite(lo) and (not positive or lo > 0.0)) else fallback
    var b = clamp_f(hi, mn, mx) if (isfinite(hi) and (not positive or hi > 0.0)) else fallback
    return (min(a, b), max(a, b))


def sanitized_bucket(f: FaceInfo) -> Bucket:
    var wr = f.width_range()
    var w = _sanitized_range(wr[0], wr[1], sanitize_width_ratio(f.width), 0.01, 100.0, True)
    var tr = f.weight_range()
    var wt = _sanitized_range(tr[0], tr[1], sanitize_weight_value(f.weight), 1.0, 1000.0, False)
    return Bucket(w[0], w[1], f.style(), wt[0], wt[1])


@fieldwise_init
struct Candidate(Copyable):
    var index: Int
    var width_min: Int
    var width_max: Int
    var style: FontStyle
    var weight_min: Float32
    var weight_max: Float32
    var has_slnt: Bool

    def contains_width(self, w: Int) -> Bool:
        return self.width_min <= w and w <= self.width_max

    def contains_weight(self, w: Float32) -> Bool:
        return self.weight_min <= w and w <= self.weight_max


def _candidates(faces: List[FaceInfo]) -> List[Candidate]:
    var out = List[Candidate]()
    for i in range(len(faces)):
        var b = sanitized_bucket(faces[i])
        out.append(
            Candidate(
                i,
                Int(round_away(b.w_lo * 100.0)),
                Int(round_away(b.w_hi * 100.0)),
                b.style,
                b.t_lo,
                b.t_hi,
                faces[i].has_slant_axis(),
            )
        )
    return out^


def _retain_best_width(mut set: List[Candidate], width: Int):
    var any_contains = False
    for f in set:
        if f.contains_width(width):
            any_contains = True
            break
    if any_contains:
        var kept = List[Candidate]()
        for f in set:
            if f.contains_width(width):
                kept.append(f.copy())
        set = kept^
        return
    var target = Optional[Int]()
    if width <= 100:
        for f in set:
            if f.width_max < width:
                if not target or f.width_max > target.value():
                    target = Optional[Int](f.width_max)
        if not target:
            for f in set:
                if f.width_min > width:
                    if not target or f.width_min < target.value():
                        target = Optional[Int](f.width_min)
    else:
        for f in set:
            if f.width_min > width:
                if not target or f.width_min < target.value():
                    target = Optional[Int](f.width_min)
        if not target:
            for f in set:
                if f.width_max < width:
                    if not target or f.width_max > target.value():
                        target = Optional[Int](f.width_max)
    var use_width = target.value() if target else set[0].width_min
    var kept = List[Candidate]()
    for f in set:
        if use_width < width:
            if f.width_max == use_width:
                kept.append(f.copy())
        else:
            if f.width_min == use_width:
                kept.append(f.copy())
    set = kept^


def _ob(set: List[Candidate], want_max: Bool, lo: Float32, lo_inc: Bool, hi: Float32, hi_inc: Bool) -> Optional[FontStyle]:
    """Oblique candidates with angle in the range; `min_by` keeps the first minimum and `max_by`
    the last maximum, as Rust's iterator adaptors do."""
    var found = Optional[FontStyle]()
    var best = Float32(0.0)
    for f in set:
        var angle: Float32
        match f.style:
            case FontStyle.Oblique(a):
                angle = a.value() if a else DEFAULT_OBLIQUE_ANGLE
            case _:
                continue
        var ok_lo = angle >= lo if lo_inc else angle > lo
        var ok_hi = angle <= hi if hi_inc else angle < hi
        if not (ok_lo and ok_hi):
            continue
        if not found:
            found = Optional[FontStyle](f.style)
            best = angle
        elif want_max:
            if not total_lt(angle, best):
                found = Optional[FontStyle](f.style)
                best = angle
        else:
            if total_lt(angle, best):
                found = Optional[FontStyle](f.style)
                best = angle
    return found^


def _has_style(set: List[Candidate], style: FontStyle) -> Bool:
    for f in set:
        if f.style == style:
            return True
    return False


def _select_oblique_fallback(set: List[Candidate], positive_branch: Bool, synthesize_style: Bool) -> Optional[FontStyle]:
    if synthesize_style:
        for f in set:
            if f.has_slnt:
                return None
        if _has_style(set, FontStyle.Normal()):
            return Optional[FontStyle](FontStyle.Normal())
        return Optional[FontStyle](set[0].style)
    if _has_style(set, FontStyle.Italic()):
        return Optional[FontStyle](FontStyle.Italic())
    var found: Optional[FontStyle]
    if positive_branch:
        found = _ob(set, True, -F32_INF, True, 0.0, True)
    else:
        found = _ob(set, False, 0.0, True, F32_INF, True)
    if found:
        return found^
    return Optional[FontStyle](set[0].style)


def _select_style(set: List[Candidate], style: FontStyle, synthesize_style: Bool) -> Optional[FontStyle]:
    if _has_style(set, style):
        return Optional[FontStyle](style)
    var r: Optional[FontStyle]
    if style.is_italic():
        r = _ob(set, False, DEFAULT_OBLIQUE_ANGLE, True, F32_INF, True)
        if r:
            return r^
        r = _ob(set, True, 0.0, False, DEFAULT_OBLIQUE_ANGLE, False)
        if r:
            return r^
        r = _ob(set, True, -F32_INF, True, 0.0, False)
        if r:
            return r^
        return Optional[FontStyle](set[0].style)
    var has_angle = False
    var angle = Float32(0.0)
    match style:
        case FontStyle.Oblique(a):
            has_angle = True
            angle = a.value() if a else DEFAULT_OBLIQUE_ANGLE
        case _:
            pass
    if has_angle:
        if angle >= DEFAULT_OBLIQUE_ANGLE:
            r = _ob(set, False, angle, True, F32_INF, True)
            if r:
                return r^
            r = _ob(set, True, 0.0, False, angle, False)
            if r:
                return r^
            return _select_oblique_fallback(set, True, synthesize_style)
        if angle >= 0.0:
            r = _ob(set, True, 0.0, False, angle, False)
            if r:
                return r^
            r = _ob(set, False, angle, True, F32_INF, True)
            if r:
                return r^
            return _select_oblique_fallback(set, True, synthesize_style)
        if angle > -DEFAULT_OBLIQUE_ANGLE:
            r = _ob(set, False, angle, False, 0.0, False)
            if r:
                return r^
            r = _ob(set, True, -F32_INF, True, angle, True)
            if r:
                return r^
            return _select_oblique_fallback(set, False, synthesize_style)
        r = _ob(set, True, -F32_INF, True, angle, True)
        if r:
            return r^
        r = _ob(set, False, angle, False, 0.0, False)
        if r:
            return r^
        return _select_oblique_fallback(set, False, synthesize_style)
    r = _ob(set, False, 0.0, True, F32_INF, True)
    if r:
        return r^
    if _has_style(set, FontStyle.Italic()):
        return Optional[FontStyle](FontStyle.Italic())
    r = _ob(set, True, -F32_INF, True, 0.0, False)
    if r:
        return r^
    return Optional[FontStyle](set[0].style)


def _pick_weight(set: List[Candidate], want_max: Bool, use_min_key: Bool, pred: Int, w: Float32) -> Optional[Int]:
    """Filters (pred 0: `weight_min >= w && weight_min <= 500`, 1: `weight_max < w`, 2: `weight_min > 500`,
    3: `weight_max <= w`, 4: `weight_min > w`, 5: `weight_min >= w`) then max_by/min_by on the key."""
    var found = Optional[Int]()
    var best = Float32(0.0)
    for f in set:
        var ok: Bool
        if pred == 0:
            ok = f.weight_min >= w and f.weight_min <= 500.0
        elif pred == 1:
            ok = f.weight_max < w
        elif pred == 2:
            ok = f.weight_min > 500.0
        elif pred == 3:
            ok = f.weight_max <= w
        elif pred == 4:
            ok = f.weight_min > w
        else:
            ok = f.weight_min >= w
        if not ok:
            continue
        var key = f.weight_min if use_min_key else f.weight_max
        if not found:
            found = Optional[Int](f.index)
            best = key
        elif want_max:
            if not total_lt(key, best):
                found = Optional[Int](f.index)
                best = key
        else:
            if total_lt(key, best):
                found = Optional[Int](f.index)
                best = key
    return found


def _select_weight(set: List[Candidate], weight: Float32) -> Optional[Int]:
    for f in set:
        if f.contains_weight(weight):
            return Optional[Int](f.index)
    var r: Optional[Int]
    if weight >= 400.0 and weight <= 500.0:
        r = _pick_weight(set, False, True, 0, weight)
        if r:
            return r
        r = _pick_weight(set, True, False, 1, weight)
        if r:
            return r
        r = _pick_weight(set, False, True, 2, weight)
        if r:
            return r
    elif weight < 400.0:
        r = _pick_weight(set, True, False, 3, weight)
        if r:
            return r
        r = _pick_weight(set, False, True, 4, weight)
        if r:
            return r
    else:
        r = _pick_weight(set, False, True, 5, weight)
        if r:
            return r
        r = _pick_weight(set, True, False, 1, weight)
        if r:
            return r
    return None


def match_face(faces: List[FaceInfo], attrs_in: Attributes, synthesize_style: Bool) -> Optional[Int]:
    """Selects the best face index in `faces` for `attrs` per CSS Fonts Level 4 5.2."""
    var attrs = sanitize_attributes(attrs_in)
    if len(faces) == 0:
        return None
    if len(faces) == 1:
        return Optional[Int](0)
    var set = _candidates(faces)
    var width = Int(round_away(attrs.width.ratio() * 100.0))
    _retain_best_width(set, width)
    var use_style = _select_style(set, attrs.style, synthesize_style)
    if use_style:
        var kept = List[Candidate]()
        for f in set:
            if f.style == use_style.value():
                kept.append(f.copy())
        set = kept^
    return _select_weight(set, attrs.weight.value())


def matching_face_indices(faces: List[FaceInfo], attrs_in: Attributes, synthesize_style: Bool) -> List[Int]:
    """`visit_matching_faces` as an ordered list of indices into `faces` (the caller stops where
    upstream's visitor returned `Break`)."""
    var attrs = sanitize_attributes(attrs_in)
    var out = List[Int]()
    if len(faces) == 0:
        return out^
    if len(faces) == 1:
        out.append(0)
        return out^
    var winning = Optional[Bucket]()
    var best = match_face(faces, attrs, synthesize_style)
    if best:
        var bucket = sanitized_bucket(faces[best.value()])
        for i in range(len(faces)):
            if sanitized_bucket(faces[i]) == bucket:
                out.append(i)
        winning = Optional[Bucket](bucket^)
    var default_attrs = Attributes.default()
    if (not winning) or (not attrs_eq(attrs, default_attrs)):
        var d = match_face(faces, default_attrs, synthesize_style)
        if d:
            var def_bucket = sanitized_bucket(faces[d.value()])
            var same = False
            if winning:
                same = winning.value() == def_bucket
            if not same:
                out.append(d.value())
    return out^


def _set_var(mut s: Synthesis, tag: UInt32, value: Float32):
    var bt = ByteTag(UInt8((tag >> 24) & 0xFF), UInt8((tag >> 16) & 0xFF), UInt8((tag >> 8) & 0xFF), UInt8(tag & 0xFF))
    var v = Variation(bt, value)
    if s.len == 0:
        s.var0 = v
    elif s.len == 1:
        s.var1 = v
    else:
        s.var2 = v
    s.len += 1


def compute_synthesis(face: FaceInfo, attrs_in: Attributes) -> Synthesis:
    var attrs = sanitize_attributes(attrs_in)
    var synth = Synthesis()
    if face.has_width_axis() and face.get_width().ratio() != attrs.width.ratio():
        _set_var(synth, TAG_WDTH, attrs.width.percentage())
    var weight_axis = Optional[AxisInfo]()
    for a in face.axes:
        if a.tag == TAG_WGHT:
            weight_axis = Optional[AxisInfo](a)
            break
    if weight_axis:
        if weight_axis.value().default != attrs.weight.value():
            _set_var(synth, TAG_WGHT, attrs.weight.value())
    elif attrs.weight.value() > face.weight + 200.0:
        synth._embolden = True
    var fstyle = face.style()
    if not (fstyle == attrs.style):
        match attrs.style:
            case FontStyle.Italic():
                if fstyle.is_normal():
                    if face.has_italic_axis():
                        _set_var(synth, TAG_ITAL, 1.0)
                    elif face.has_slant_axis():
                        _set_var(synth, TAG_SLNT, -DEFAULT_OBLIQUE_ANGLE)
                    else:
                        synth._skew = Int8(14)
            case FontStyle.Oblique(angle):
                if fstyle.is_normal():
                    var degrees = angle.value() if angle else DEFAULT_OBLIQUE_ANGLE
                    if face.has_slant_axis():
                        _set_var(synth, TAG_SLNT, Float32(0.0) if degrees == 0.0 else -degrees)
                    elif face.has_italic_axis() and degrees > 0.0:
                        _set_var(synth, TAG_ITAL, 1.0)
                    else:
                        synth._skew = Int8(Int(clamp_f(degrees, -90.0, 90.0)))
            case _:
                pass
    return synth


# ---------------------------------------------------------------- scan


@fieldwise_init
struct ScannedFace(Copyable):
    var family_name: String
    var face: FaceInfo
    var charmap: List[UInt8]


def _ascii_lower(s: String) -> String:
    var out = String()
    for b in s.as_bytes():
        out += chr(Int(b) + 32) if (b >= 65 and b <= 90) else chr(Int(b))
    return out^


def _is_ascii(s: String) -> Bool:
    for b in s.as_bytes():
        if b >= 0x80:
            return False
    return True


def to_lowercase_owned(s: String) -> String:
    if _is_ascii(s):
        return _ascii_lower(s)
    return s.lower()


def _width_from_width_class(wc: UInt16) -> FontWidth:
    var r = Float32(2.0)
    if wc <= 1:
        r = 0.5
    elif wc == 2:
        r = 0.625
    elif wc == 3:
        r = 0.75
    elif wc == 4:
        r = 0.875
    elif wc == 5:
        r = 1.0
    elif wc == 6:
        r = 1.125
    elif wc == 7:
        r = 1.25
    elif wc == 8:
        r = 1.5
    return FontWidth.from_ratio(r)


@fieldwise_init
struct Attrs3(Copyable):
    var width: FontWidth
    var style: FontStyle
    var weight: FontWeight


def read_attributes(font: FontRef) -> Attrs3:
    try:
        var os2 = font.os2()
        var width = _width_from_width_class(os2.width_class)
        var style = FontStyle.Normal()
        if os2.is_italic():
            style = FontStyle.Italic()
        elif os2.is_oblique():
            var angle = Optional[Float32]()
            try:
                var p = font.post()
                var raw = -Float32(Float64(p.italic_angle_raw) / 65536.0)
                angle = Optional[Float32](Float32(0.0) if raw == 0.0 else raw)
            except:
                pass
            style = FontStyle.Oblique(angle)
        return Attrs3(width, style, FontWeight.new(Float32(Int(os2.weight_class))))
    except:
        pass
    try:
        var head = font.head()
        var style = FontStyle.Italic() if (head.mac_style & 2) != 0 else FontStyle.Normal()
        var weight = FontWeight.BOLD() if (head.mac_style & 1) != 0 else FontWeight.NORMAL()
        return Attrs3(FontWidth.NORMAL(), style, weight)
    except:
        pass
    return Attrs3(FontWidth.NORMAL(), FontStyle.Normal(), FontWeight.NORMAL())


def _read_axes(font: FontRef) -> List[AxisInfo]:
    var out = List[AxisInfo]()
    try:
        var fv = font.fvar()
        if not fv:
            return out^
        var f = fv.take()
        if f.axis_count == 0:
            return out^
        for a in f.axes():
            out.append(
                AxisInfo(
                    a.tag.value,
                    Float32(Float64(a.min_value) / 65536.0),
                    Float32(Float64(a.default_value) / 65536.0),
                    Float32(Float64(a.max_value) / 65536.0),
                )
            )
    except:
        pass
    return out^


def _has_color_table(font: FontRef) -> Bool:
    return (
        font.table_data(Tag(0x434F4C52)).__bool__()  # COLR
        or font.table_data(Tag(0x43424454)).__bool__()  # CBDT
        or font.table_data(Tag(0x73626978)).__bool__()  # sbix
    )


def _eq_ignore_ascii_case(a: String, b: String) -> Bool:
    return _ascii_lower(a) == _ascii_lower(b)


def _public_pingfang_family(name: String) raises -> Optional[String]:
    if _eq_ignore_ascii_case(name, ".PingFang SC"):
        return Optional[String]("PingFang SC")
    if _eq_ignore_ascii_case(name, ".PingFang TC"):
        return Optional[String]("PingFang TC")
    if _eq_ignore_ascii_case(name, ".PingFang HK"):
        return Optional[String]("PingFang HK")
    if _eq_ignore_ascii_case(name, ".PingFang MO"):
        return Optional[String]("PingFang MO")
    return None


# NameLookup: kind 0 Absent, 1 EmptyOrInvalid, 2 Found
@fieldwise_init
struct NameLookup(Copyable):
    var kind: Int
    var value: String


def pick_english_or_first(names: Name, id: UInt16) -> NameLookup:
    var best_rank = -1
    var best = Optional[NameRecord]()
    var i = 0
    for record in names.records():
        if record.name_id != id:
            continue
        var rank: Int
        var done = False
        if record.language_id == 0x0409:
            best = Optional[NameRecord](record)
            done = True
            rank = 0
        elif record.language_id == 0:
            rank = 2
        elif i == 0:
            rank = 1
        else:
            i += 1
            continue
        i += 1
        if done:
            break
        if rank > best_rank:
            best_rank = rank
            best = Optional[NameRecord](record)
    if not best:
        return NameLookup(0, "")
    var s = names.decode_record(best.value())
    if not s:
        return NameLookup(1, "")
    if len(s.value().as_bytes()) == 0:
        return NameLookup(1, "")
    return NameLookup(2, s.value())


def resolve_family_name_from_table(names: Name) raises -> Optional[String]:
    var a = pick_english_or_first(names, 16)
    var resolved: String
    if a.kind == 2:
        resolved = a.value
    elif a.kind == 1:
        return None
    else:
        var b = pick_english_or_first(names, 1)
        if b.kind != 2:
            return None
        resolved = b.value
    var pf = _public_pingfang_family(resolved)
    if pf:
        return pf
    return Optional[String](resolved)


def _resolve_family_name(font: FontRef, override_name: Optional[String]) -> Optional[String]:
    try:
        if override_name:
            if len(override_name.value().as_bytes()) == 0:
                return None
            return Optional[String](override_name.value())
        var names = font.name()
        return resolve_family_name_from_table(names)
    except:
        return None


def _u16(d: List[UInt8], at: Int) -> Int:
    return (Int(d[at]) << 8) | Int(d[at + 1])


def _u32(d: List[UInt8], at: Int) -> Int:
    return (Int(d[at]) << 24) | (Int(d[at + 1]) << 16) | (Int(d[at + 2]) << 8) | Int(d[at + 3])


def charmap_slice(font_data: List[UInt8], subtable_offset: Int) -> Optional[List[UInt8]]:
    """`CharmapIndex::charmap`: the declared-length cmap subtable, or `None` if unreadable."""
    var n = len(font_data)
    if subtable_offset > n or subtable_offset + 2 > n:
        return None
    var o = subtable_offset
    var rem = n - o
    var fmt = _u16(font_data, o)
    var declared: Int
    var min_len: Int
    if fmt == 0 or fmt == 4 or fmt == 6:
        if rem < 4:
            return None
        declared = _u16(font_data, o + 2)
        min_len = 262 if fmt == 0 else (16 if fmt == 4 else 10)
    elif fmt == 10 or fmt == 12 or fmt == 13:
        if rem < 8:
            return None
        declared = _u32(font_data, o + 4)
        min_len = 20 if fmt == 10 else 16
    else:
        return None
    if declared < min_len or declared > rem:
        return None
    return Optional[List[UInt8]](List[UInt8](font_data[o : o + declared]))


def charmap_map(face: FaceInfo, sub: List[UInt8], codepoint: UInt32) -> Optional[UInt32]:
    """`Charmap::map`."""
    var c = codepoint
    if face.is_mac_roman():
        var m = unicode_to_mac_roman(c)
        if not m:
            return None
        c = UInt32(m.value())
    var result = map_subtable(sub, 0, c)
    if not result and face.is_symbol() and c <= 0x00FF:
        var r2 = map_subtable(sub, 0, 0xF000 + c)
        if r2:
            return Optional[UInt32](UInt32(r2.value()))
        return None
    if result:
        return Optional[UInt32](UInt32(result.value()))
    return None


def scan_blob(
    data: List[UInt8], blob_id: UInt64, source_id: SourceId, override_info: Optional[FontInfoOverride], slot_base: Int
) -> List[ScannedFace]:
    """Scans every registerable face in `data`; `charmap_slot` of face k is `slot_base + k`."""
    var out = List[ScannedFace]()
    var count: UInt32
    try:
        count = face_count(data)
    except:
        return out^
    for i in range(Int(count)):
        try:
            var font = FontRef(data.copy(), UInt32(i))
            # has_unsupported_hvgl is false on Apple targets
            comptime if not CompilationTarget.is_macos():
                if font.table_data(Tag(0x6876676C)) and not (
                    font.table_data(Tag(0x676C7966)) or font.table_data(Tag(0x43464620)) or font.table_data(Tag(0x43464632))
                ):
                    continue
            var ov_name = Optional[String]()
            if override_info:
                ov_name = override_info.value().family_name
            var fam = _resolve_family_name(font, ov_name)
            if not fam:
                continue
            var cm = font.cmap()
            var cmap_rec = font.table_record(Tag(0x636D6170))
            if not cmap_rec or cm.primary_offset == 0xFFFFFFFF:
                continue
            var sub_off = Int(cmap_rec.value().offset) + Int(cm.primary_offset)
            if sub_off > 0xFFFFFFFF:
                continue
            var is_symbol = cm.primary_encoding == 1
            var is_mac = cm.primary_encoding == 2
            var a = read_attributes(font)
            var width = a.width
            var style = a.style
            var weight = a.weight
            if override_info:
                var ov = override_info.value().copy()
                if ov.width:
                    width = ov.width.value()
                if ov.style:
                    style = ov.style.value()
                if ov.weight:
                    weight = ov.weight.value()
            var axes = _read_axes(font)
            var is_color = _has_color_table(font)
            var sub = charmap_slice(data, sub_off)
            var slot = slot_base + len(out)
            var cmbytes = List[UInt8]()
            if sub:
                cmbytes = sub.take()
            var face = FaceInfo(
                blob_id, UInt32(i), source_id, width, style, weight, axes^, slot, is_symbol, is_mac, is_color
            )
            out.append(ScannedFace(fam.take(), face^, cmbytes^))
        except:
            continue
    return out^


# ---------------------------------------------------------------- collection


@fieldwise_init
struct PerScriptFallbacks(Copyable):
    var script: Script
    var has_default: Bool
    var default: List[FamilyId]
    var other_langs: List[Language]
    var other_lists: List[List[FamilyId]]


struct FamilyEntry(Copyable):
    var name: String
    var faces: List[FaceInfo]

    def __init__(out self, var name: String):
        self.name = name^
        self.faces = List[FaceInfo]()


@fieldwise_init
struct RegisteredGroup(Copyable):
    var family: FamilyId
    var faces: List[FaceInfo]


@fieldwise_init
struct MatchedFace(Copyable):
    var family: FamilyId
    var face: FaceInfo
    var synthesis: Synthesis


@fieldwise_init
struct ClusterCandidate(Copyable, ImplicitlyCopyable):
    """A `(family, face index in family)` visit. `group`: 0 the explicit/fallback family list,
    1 sans-serif, 2 serif, 3 monospace generics, 4 every family. Upstream calls
    `stop_before_generics()` after group 0 and after each of groups 1..=3; callers replicate by
    checking at those group transitions."""
    var family: FamilyId
    var face_index: Int
    var group: Int


@fieldwise_init
struct Bucket4(Copyable):
    var family: FamilyId
    var attrs: Attributes
    var start: UInt32
    var end: UInt32


@fieldwise_init
struct FaceRef(Copyable, ImplicitlyCopyable):
    var family: FamilyId
    var face_index: Int


struct FontCollection(Copyable):
    var families: List[FamilyEntry]
    var by_lower_names: List[String]
    var generics: List[List[FamilyId]]
    var fallbacks: List[PerScriptFallbacks]
    var blob_ids: List[UInt64]
    var blob_data: List[List[UInt8]]
    var charmaps: List[List[UInt8]]
    var next_source_id: UInt32
    var next_blob_id: UInt64
    var mutation_epoch: UInt64

    def __init__(out self):
        self.families = List[FamilyEntry]()
        self.by_lower_names = List[String]()
        self.generics = List[List[FamilyId]]()
        for _ in range(GenericFamily.COUNT()):
            self.generics.append(List[FamilyId]())
        self.fallbacks = List[PerScriptFallbacks]()
        self.blob_ids = List[UInt64]()
        self.blob_data = List[List[UInt8]]()
        self.charmaps = List[List[UInt8]]()
        self.next_source_id = 0
        self.next_blob_id = UInt64(1) << 62
        self.mutation_epoch = 0

    def family_count(self) -> Int:
        return len(self.families)

    def family_id(self, name: String) -> Optional[FamilyId]:
        var lower = to_lowercase_owned(name)
        for i in range(len(self.by_lower_names)):
            if self.by_lower_names[i] == lower:
                return Optional[FamilyId](FamilyId(UInt32(i)))
        return None

    def family_name(self, id: FamilyId) -> Optional[String]:
        if Int(id.raw) < len(self.families):
            return Optional[String](self.families[Int(id.raw)].name)
        return None

    def _get_or_insert_family(mut self, name: String) -> FamilyId:
        var f = self.family_id(name)
        if f:
            return f.value()
        var id = FamilyId(UInt32(len(self.families)))
        self.by_lower_names.append(to_lowercase_owned(name))
        self.families.append(FamilyEntry(name))
        return id

    def blob(self, blob_id: UInt64) -> Optional[Int]:
        for i in range(len(self.blob_ids)):
            if self.blob_ids[i] == blob_id:
                return Optional[Int](i)
        return None

    def register_fonts(mut self, var data: List[UInt8], info: Optional[FontInfoOverride]) -> List[RegisteredGroup]:
        """Registers every face in `data`; blob ids are allocated per collection."""
        var blob_id = self.next_blob_id
        self.next_blob_id += 1
        var source_id = SourceId(self.next_source_id)
        self.next_source_id += 1
        var scanned = scan_blob(data, blob_id, source_id, info, len(self.charmaps))
        var grouped = List[RegisteredGroup]()
        self.mutation_epoch += 1
        if len(scanned) == 0:
            return grouped^
        for item in scanned:
            self.charmaps.append(item.charmap.copy())
            var id = self._get_or_insert_family(item.family_name)
            self.families[Int(id.raw)].faces.append(item.face.copy())
            var found = False
            for g in range(len(grouped)):
                if grouped[g].family == id:
                    grouped[g].faces.append(item.face.copy())
                    found = True
                    break
            if not found:
                var l = List[FaceInfo]()
                l.append(item.face.copy())
                grouped.append(RegisteredGroup(id, l^))
        self.blob_ids.append(blob_id)
        self.blob_data.append(data^)
        return grouped^

    def unregister_font(mut self, id: FamilyId, width: FontWidth, style: FontStyle, weight: FontWeight) -> Bool:
        if Int(id.raw) >= len(self.families):
            return False
        var w = sanitize_width_ratio(width.ratio())
        var tmp = FaceInfo(0, 0, SourceId(0), FontWidth.NORMAL(), style, FontWeight.NORMAL(), List[AxisInfo](), -1, False, False, False)
        var sk = tmp.style_key()
        var wt = sanitize_weight_value(weight.value())
        var kept = List[FaceInfo]()
        var removed = False
        for f in self.families[Int(id.raw)].faces:
            var k = f.style_key()
            if f.width == w and k[0] == sk[0] and k[1] == sk[1] and f.weight == wt:
                removed = True
            else:
                kept.append(f.copy())
        self.families[Int(id.raw)].faces = kept^
        self.mutation_epoch += 1
        return removed

    def fallback_families(self, key: FallbackKey) -> List[FamilyId]:
        for e in self.fallbacks:
            if e.script == key.script():
                if key.is_default():
                    return e.default.copy()
                var loc = key.locale()
                if not loc:
                    return List[FamilyId]()
                for i in range(len(e.other_langs)):
                    if e.other_langs[i] == loc.value():
                        return e.other_lists[i].copy()
                return List[FamilyId]()
        return List[FamilyId]()

    def set_generic_families(mut self, generic: GenericFamily, ids: List[FamilyId]):
        self.generics[generic.index()] = ids.copy()
        self.mutation_epoch += 1

    def _set_or_append_fallbacks(mut self, key: FallbackKey, ids: List[FamilyId], do_set: Bool) -> Bool:
        if not key.is_tracked():
            return False
        var at = -1
        for i in range(len(self.fallbacks)):
            if self.fallbacks[i].script == key.script():
                at = i
                break
        if at < 0:
            self.fallbacks.append(
                PerScriptFallbacks(key.script(), False, List[FamilyId](), List[Language](), List[List[FamilyId]]())
            )
            at = len(self.fallbacks) - 1
        if key.is_default():
            self.fallbacks[at].has_default = True
            if do_set:
                self.fallbacks[at].default.clear()
            for id in ids:
                self.fallbacks[at].default.append(id)
        else:
            var loc = key.locale()
            if loc:
                var found = False
                for i in range(len(self.fallbacks[at].other_langs)):
                    if self.fallbacks[at].other_langs[i] == loc.value():
                        if do_set:
                            self.fallbacks[at].other_lists[i].clear()
                        for id in ids:
                            self.fallbacks[at].other_lists[i].append(id)
                        found = True
                        break
                if not found:
                    self.fallbacks[at].other_langs.append(loc.value())
                    self.fallbacks[at].other_lists.append(ids.copy())
        self.mutation_epoch += 1
        return True

    def set_fallbacks(mut self, key: FallbackKey, ids: List[FamilyId]) -> Bool:
        return self._set_or_append_fallbacks(key, ids, True)

    def append_fallbacks(mut self, key: FallbackKey, ids: List[FamilyId]) -> Bool:
        return self._set_or_append_fallbacks(key, ids, False)

    def default_font(self, id: FamilyId) -> Optional[Int]:
        """`FamilyInfo::default_font` as a face index."""
        if Int(id.raw) >= len(self.families):
            return None
        return match_face(self.families[Int(id.raw)].faces, Attributes.default(), True)

    def first_matching_face(self, families: List[FamilyId], attrs: Attributes) -> Optional[MatchedFace]:
        for id in families:
            if Int(id.raw) >= len(self.families):
                continue
            ref faces = self.families[Int(id.raw)].faces
            var idx = match_face(faces, attrs, True)
            if idx:
                var face = faces[idx.value()].copy()
                var synthesis = compute_synthesis(face, attrs)
                return Optional[MatchedFace](MatchedFace(id, face^, synthesis))
        return None

    def matching_faces(self, id: FamilyId, attrs: Attributes) -> List[FaceInfo]:
        var out = List[FaceInfo]()
        if Int(id.raw) >= len(self.families):
            return out^
        ref faces = self.families[Int(id.raw)].faces
        for i in matching_face_indices(faces, attrs, True):
            out.append(faces[i].copy())
        return out^

    def _push_unique(self, mut out: List[FamilyId], slice: List[FamilyId]):
        for id in slice:
            var has = False
            for o in out:
                if o == id:
                    has = True
                    break
            if not has:
                out.append(id)

    def fill_cluster_families(
        self, families: List[FamilyId], explicit_len: Int, is_emoji: Bool, script: Script, language: Optional[Language]
    ) -> List[FamilyId]:
        var split = min(explicit_len, len(families))
        var out = List[FamilyId]()
        for i in range(split):
            out.append(families[i])
        if is_emoji:
            self._push_unique(out, self.generics[GenericFamily.Emoji.index()])
        var fb_key = FallbackKey(script, language)
        self._push_unique(out, self.fallback_families(fb_key))
        if not fb_key.is_default():
            self._push_unique(out, self.fallback_families(FallbackKey(script, None)))
        var rest = List[FamilyId]()
        for i in range(split, len(families)):
            rest.append(families[i])
        self._push_unique(out, rest)
        return out^

    def cluster_candidates(
        self,
        families: List[FamilyId],
        explicit_len: Int,
        attrs: Attributes,
        is_emoji: Bool,
        script: Script,
        language: Optional[Language],
    ) -> List[ClusterCandidate]:
        """Every `(family, face)` `for_each_cluster_face` would visit, in order, tagged with the
        group it belongs to (see `ClusterCandidate`)."""
        var out = List[ClusterCandidate]()
        var buf = self.fill_cluster_families(families, explicit_len, is_emoji, script, language)
        for fid in buf:
            self._visit_family(fid, attrs, 0, out)
        var gens = List[GenericFamily]()
        gens.append(GenericFamily.SansSerif)
        gens.append(GenericFamily.Serif)
        gens.append(GenericFamily.Monospace)
        for g in range(3):
            for fid in self.generics[gens[g].index()]:
                self._visit_family(fid, attrs, g + 1, out)
        for i in range(len(self.families)):
            self._visit_family(FamilyId(UInt32(i)), attrs, 4, out)
        return out^

    def _visit_family(self, fid: FamilyId, attrs: Attributes, group: Int, mut out: List[ClusterCandidate]):
        if Int(fid.raw) >= len(self.families):
            return
        for i in matching_face_indices(self.families[Int(fid.raw)].faces, attrs, True):
            out.append(ClusterCandidate(fid, i, group))

    def populate_cluster_buckets(
        self,
        families: List[FamilyId],
        explicit_len: Int,
        attrs_in: Attributes,
        is_emoji: Bool,
        script: Script,
        language: Optional[Language],
        mut buckets: List[Bucket4],
        mut faces_out: List[FaceRef],
    ) -> List[FamilyId]:
        """Returns `family_buf`."""
        var attrs = sanitize_attributes(attrs_in)
        var buf = self.fill_cluster_families(families, explicit_len, is_emoji, script, language)
        for fid in buf:
            var seen = False
            for b in buckets:
                if b.family == fid and attrs_eq(b.attrs, attrs):
                    seen = True
                    break
            if seen:
                continue
            var start = UInt32(len(faces_out))
            if Int(fid.raw) < len(self.families):
                for i in matching_face_indices(self.families[Int(fid.raw)].faces, attrs, True):
                    faces_out.append(FaceRef(fid, i))
            buckets.append(Bucket4(fid, attrs, start, UInt32(len(faces_out))))
        return buf^

    def glyph_for(self, face: FaceInfo, codepoint: UInt32) -> Optional[UInt32]:
        """`face.charmap_index().charmap(blob).map(codepoint)`."""
        if face.charmap_slot < 0 or face.charmap_slot >= len(self.charmaps):
            return None
        ref sub = self.charmaps[face.charmap_slot]
        if len(sub) == 0:
            return None
        return charmap_map(face, sub, codepoint)
