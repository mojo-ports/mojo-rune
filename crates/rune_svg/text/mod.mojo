# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/text/mod.rs
# (generic CSS family names, FontSet, strict SFNT/TTC validator). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""SVG text package: generic font-family detection, the isolated FontSet and its validator.

Not yet ported from upstream mod.rs: `FaceMetrics` caching for shaping, `normalized_weight_coords`
and `shape_run_to_path`. They need the rune_font shaping API and the text scratch shape buffers.

Deviations from upstream FontSet:
- Font bytes are owned `List[UInt8]` blobs held by the FontSet; there is no `'static` borrow
  (`SvgFontData::Static`). `add_static_font_bytes` is therefore not ported.
- `blob_id` is the blob's slot index inside one FontSet. Upstream uses a process-wide atomic
  counter so shape-plan caches never collide across sets; that counter comes with the shape cache.
"""

from rune_font.sfnt import FontRef
from rune_font.metrics import Head, Os2


comptime MAX_SVG_FONT_BLOBS: Int = 64
comptime MAX_SVG_FONT_BYTES: Int = 64 << 20
comptime MAX_SVG_TTC_FACES: Int = 64
comptime HEAD_MAC_STYLE_BOLD: UInt16 = 1 << 0
comptime HEAD_MAC_STYLE_ITALIC: UInt16 = 1 << 1
comptime NAME_FAMILY: UInt16 = 1
comptime NAME_TYPO_FAMILY: UInt16 = 16


def is_generic_family(name: String) -> Bool:
    """True for the CSS generic family keywords (ASCII case-insensitive), including `ui-*` variants."""
    var lower = name.lower()
    return (
        lower == "serif"
        or lower == "sans-serif"
        or lower == "monospace"
        or lower == "cursive"
        or lower == "fantasy"
        or lower == "system-ui"
        or lower == "ui-sans-serif"
        or lower == "ui-serif"
        or lower == "ui-monospace"
        or lower == "ui-rounded"
    )


def _is_monospace_generic(name: String) -> Bool:
    var lower = name.lower()
    return lower == "monospace" or lower == "ui-monospace"


@fieldwise_init
struct FaceMetrics(Copyable, ImplicitlyCopyable, Movable):
    """Pre-parsed per-face metrics in unscaled font design units."""

    var units_per_em: UInt16
    var ascender: Float32
    var descender: Float32
    var has_fvar: Bool


@fieldwise_init
struct LoadedFace(Copyable, Movable):
    """One validated face inside a FontSet blob (the bytes live in `FontSet.blobs[blob_slot]`)."""

    var blob_id: Int
    var blob_slot: Int
    var index: UInt32
    var families: List[String]
    var weight: Int
    var italic: Bool
    var is_fixed_pitch: Bool
    var has_metrics: Bool
    var metrics: FaceMetrics


struct FontSet(Copyable, Movable):
    """Validated, isolated in-memory font set for SVG `<text>` rendering (zero host OS fonts)."""

    var faces: List[LoadedFace]
    var blobs: List[List[UInt8]]
    var fallback_family: Optional[String]
    var total_bytes: Int

    def __init__(out self):
        self.faces = List[LoadedFace]()
        self.blobs = List[List[UInt8]]()
        self.fallback_family = None
        self.total_bytes = 0

    def add_font_bytes(mut self, var bytes: List[UInt8]) raises:
        """Validates and adds an SFNT (.ttf/.otf) or TTC (.ttc/.otc) font blob."""
        if len(self.blobs) >= MAX_SVG_FONT_BLOBS:
            raise Error("SVG exceeds maximum font count of " + String(MAX_SVG_FONT_BLOBS))
        if len(bytes) == 0:
            raise Error("SVG font data is empty")
        var next_total = self.total_bytes + len(bytes)
        if next_total > MAX_SVG_FONT_BYTES:
            raise Error("SVG font data exceeds maximum budget of " + String(MAX_SVG_FONT_BYTES) + " bytes")
        var count = validate_font_blob(bytes)
        if count == 0:
            raise Error("SVG font data contains incomplete or malformed font tables")

        var slot = len(self.blobs)
        var pending = List[LoadedFace]()
        for idx in range(count):
            var font: FontRef
            try:
                font = FontRef(bytes.copy(), UInt32(idx))
            except:
                continue
            pending.append(_load_face(font, slot, UInt32(idx)))
        if len(pending) == 0:
            raise Error("SVG font data contains no valid font faces")
        self.faces.extend(pending^)
        self.blobs.append(bytes^)
        self.total_bytes = next_total

    def set_fallback_family(mut self, family: String):
        """Sets the fallback family for generic names, omitted `font-family`, and unknown names."""
        var trimmed = _trim_family_token(family)
        if trimmed.byte_length() > 0:
            self.fallback_family = trimmed

    def is_empty(self) -> Bool:
        return len(self.faces) == 0

    def select_face(self, family_list: String, weight: Int, italic: Bool) -> Optional[LoadedFace]:
        """Resolves the best loaded face for a CSS `font-family` list, `weight` and `italic`."""
        if len(self.faces) == 0:
            return None
        var fallback_name = self.fallback_family
        if not fallback_name:
            var first_families = self.faces[0].families.copy()
            if len(first_families) > 0:
                fallback_name = Optional[String](first_families[0])

        for raw in family_list.split(","):
            var name = _trim_family_token(String(raw))
            if name.byte_length() == 0:
                continue
            if _is_monospace_generic(name):
                var mono = self._best_fixed_pitch(weight, italic)
                if mono >= 0:
                    return self.faces[mono].copy()
            var target: Optional[String]
            if is_generic_family(name):
                target = fallback_name
            else:
                target = Optional[String](name)
            if target:
                var hit = self._best_for_family(target.value(), weight, italic)
                if hit >= 0:
                    return self.faces[hit].copy()
        if fallback_name:
            var hit = self._best_for_family(fallback_name.value(), weight, italic)
            if hit >= 0:
                return self.faces[hit].copy()
        return self.faces[0].copy()

    def _best_fixed_pitch(self, weight: Int, italic: Bool) -> Int:
        var best = -1
        var best_italic = 0
        var best_weight = 0
        for i in range(len(self.faces)):
            if not self.faces[i].is_fixed_pitch:
                continue
            var score = _score(self.faces[i], weight, italic)
            if best < 0 or score[0] < best_italic or (score[0] == best_italic and score[1] < best_weight):
                best = i
                best_italic = score[0]
                best_weight = score[1]
        return best

    def _best_for_family(self, family: String, weight: Int, italic: Bool) -> Int:
        var best = -1
        var best_italic = 0
        var best_weight = 0
        var wanted = family.lower()
        for i in range(len(self.faces)):
            var matched = False
            for f in self.faces[i].families:
                if f.lower() == wanted:
                    matched = True
                    break
            if not matched:
                continue
            var score = _score(self.faces[i], weight, italic)
            if best < 0 or score[0] < best_italic or (score[0] == best_italic and score[1] < best_weight):
                best = i
                best_italic = score[0]
                best_weight = score[1]
        return best


def _score(face: LoadedFace, weight: Int, italic: Bool) -> Tuple[Int, Int]:
    var italic_miss = 0 if face.italic == italic else 1
    var diff = face.weight - weight
    if diff < 0:
        diff = -diff
    return (italic_miss, diff)


def _is_ws(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 13 or b == 12


def _trim_family_token(raw: String) -> String:
    """Rust `trim().trim_matches('"').trim_matches('\'').trim()` over ASCII bytes."""
    var bytes = raw.as_bytes()
    var start = 0
    var end = len(bytes)
    var changed = True
    while changed:
        changed = False
        while start < end and (_is_ws(bytes[start]) or bytes[start] == 34 or bytes[start] == 39):
            start += 1
            changed = True
        while end > start and (_is_ws(bytes[end - 1]) or bytes[end - 1] == 34 or bytes[end - 1] == 39):
            end -= 1
            changed = True
    var out = String()
    for i in range(start, end):
        out += chr(Int(bytes[i]))
    return out


def _push_unique_family(mut families: List[String], raw: String):
    var trimmed = _trim_family_token(raw)
    if trimmed.byte_length() == 0:
        return
    var lower = trimmed.lower()
    for f in families:
        if f.lower() == lower:
            return
    families.append(trimmed)


def _load_face(font: FontRef, blob_slot: Int, index: UInt32) -> LoadedFace:
    var families = List[String]()
    try:
        var name_table = font.name()
        for sid in [NAME_TYPO_FAMILY, NAME_FAMILY]:
            var preferred = name_table.get(sid)
            if preferred:
                _push_unique_family(families, preferred.value())
            for rec in name_table.records():
                if rec.name_id == sid:
                    var decoded = name_table.decode_record(rec)
                    if decoded:
                        _push_unique_family(families, decoded.value())
    except:
        pass

    var os2_opt = Optional[Os2]()
    try:
        os2_opt = Optional[Os2](font.os2())
    except:
        pass
    var head_opt = Optional[Head]()
    try:
        head_opt = Optional[Head](font.head())
    except:
        pass

    var weight = 400
    var italic = False
    if os2_opt:
        var os2 = os2_opt.value().copy()
        weight = Int(os2.weight_class)
        if weight < 100:
            weight = 100
        elif weight > 900:
            weight = 900
        italic = os2.is_italic() or os2.is_oblique()
    elif head_opt:
        var head = head_opt.value()
        weight = 700 if (head.mac_style & HEAD_MAC_STYLE_BOLD) != 0 else 400
        italic = (head.mac_style & HEAD_MAC_STYLE_ITALIC) != 0

    var is_fixed = False
    try:
        is_fixed = font.post().is_fixed_pitch
    except:
        pass

    var metrics = FaceMetrics(UInt16(0), Float32(0), Float32(0), False)
    var has_metrics = False
    if head_opt:
        var head = head_opt.value()
        var line = _unscaled_line_metrics(font, os2_opt)
        var has_fvar = False
        try:
            var fvar = font.fvar()
            if fvar and fvar.value().axis_count > 0:
                has_fvar = True
        except:
            pass
        metrics = FaceMetrics(head.units_per_em, line[0], line[1], has_fvar)
        has_metrics = True

    return LoadedFace(
        blob_id=blob_slot,
        blob_slot=blob_slot,
        index=index,
        families=families^,
        weight=weight,
        italic=italic,
        is_fixed_pitch=is_fixed,
        has_metrics=has_metrics,
        metrics=metrics,
    )


def _unscaled_line_metrics(font: FontRef, os2_opt: Optional[Os2]) -> Tuple[Float32, Float32]:
    """Unscaled (ascent, descent) in y-up font units, following OpenType / FreeType order."""
    if os2_opt:
        var os2 = os2_opt.value().copy()
        if os2.use_typo_metrics():
            return (Float32(os2.s_typo_ascender), Float32(os2.s_typo_descender))
    var ascent = Float32(0)
    var descent = Float32(0)
    try:
        var hhea = font.hhea()
        ascent = Float32(hhea.ascender)
        descent = Float32(hhea.descender)
    except:
        pass
    if ascent == 0 and descent == 0 and os2_opt:
        var os2 = os2_opt.value().copy()
        if os2.s_typo_ascender != 0 or os2.s_typo_descender != 0:
            ascent = Float32(os2.s_typo_ascender)
            descent = Float32(os2.s_typo_descender)
        else:
            ascent = Float32(os2.us_win_ascent)
            descent = -Float32(os2.us_win_descent)
    return (ascent, descent)


# --- Strict SFNT / TTC pre-validator (matches rune-image's security contract) ---
# Reads return -1 for any out-of-range access, so every bound check is a single comparison.


def _u8(data: List[UInt8], off: Int) -> Int:
    if off < 0 or off >= len(data):
        return -1
    return Int(data[off])


def _u16(data: List[UInt8], off: Int) -> Int:
    if off < 0 or off + 2 > len(data):
        return -1
    return (Int(data[off]) << 8) | Int(data[off + 1])


def _u32(data: List[UInt8], off: Int) -> Int:
    if off < 0 or off + 4 > len(data):
        return -1
    return (
        (Int(data[off]) << 24)
        | (Int(data[off + 1]) << 16)
        | (Int(data[off + 2]) << 8)
        | Int(data[off + 3])
    )


def _sub(data: List[UInt8], off: Int, length: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=length)
    for i in range(length):
        out.append(data[off + i])
    return out^


def validate_font_blob(data: List[UInt8]) -> Int:
    """Validates an SFNT or TTC blob upfront; returns the face count, or 0 when invalid."""
    if _u32(data, 0) == 0x74746366:  # 'ttcf'
        if len(data) < 12:
            return 0
        var version = _u32(data, 4)
        if version != 0x0001_0000 and version != 0x0002_0000:
            return 0
        var num_fonts = _u32(data, 8)
        if num_fonts == 0 or num_fonts > MAX_SVG_TTC_FACES:
            return 0
        if 12 + num_fonts * 4 > len(data):
            return 0
        for i in range(num_fonts):
            var face_offset = _u32(data, 12 + i * 4)
            if face_offset < 0 or not _validate_sfnt_face_at(data, face_offset):
                return 0
        return num_fonts
    return 1 if _validate_sfnt_face_at(data, 0) else 0


struct _TableRef(Copyable, Movable):
    var off: Int
    var length: Int
    var present: Bool

    def __init__(out self):
        self.off = 0
        self.length = 0
        self.present = False


def _validate_sfnt_face_at(data: List[UInt8], sfnt_offset: Int) -> Bool:
    var sfnt_ver = _u32(data, sfnt_offset)
    if sfnt_ver != 0x0001_0000 and sfnt_ver != 0x4F54544F and sfnt_ver != 0x74727565:  # 1.0, OTTO, true
        return False
    var num_tables = _u16(data, sfnt_offset + 4)
    if num_tables <= 0:
        return False
    var dir_start = sfnt_offset + 12
    if dir_start + num_tables * 16 > len(data):
        return False

    var head = _TableRef()
    var maxp = _TableRef()
    var hhea = _TableRef()
    var hmtx = _TableRef()
    var cmap = _TableRef()
    var glyf = _TableRef()
    var loca = _TableRef()
    var cff = _TableRef()
    var cff2 = _TableRef()

    for i in range(num_tables):
        var rec = dir_start + i * 16
        var tag = _u32(data, rec)
        var offset = _u32(data, rec + 8)
        var length = _u32(data, rec + 12)
        if offset < 0 or length < 0 or offset + length > len(data):
            return False
        var tref = _TableRef()
        tref.off = offset
        tref.length = length
        tref.present = True
        if tag == 0x68656164:  # head
            head = tref^
        elif tag == 0x6D617870:  # maxp
            maxp = tref^
        elif tag == 0x68686561:  # hhea
            hhea = tref^
        elif tag == 0x686D7478:  # hmtx
            hmtx = tref^
        elif tag == 0x636D6170:  # cmap
            cmap = tref^
        elif tag == 0x676C7966:  # glyf
            glyf = tref^
        elif tag == 0x6C6F6361:  # loca
            loca = tref^
        elif tag == 0x43464620:  # 'CFF '
            cff = tref^
        elif tag == 0x43464632:  # 'CFF2'
            cff2 = tref^

    if not head.present or head.length < 54 or _u32(data, head.off + 12) != 0x5F0F_3CF5:
        return False
    var upem = _u16(data, head.off + 18)
    if upem < 16 or upem > 16384:
        return False
    var loc_fmt = _u16(data, head.off + 50)
    if loc_fmt != 0 and loc_fmt != 1:
        return False

    if not maxp.present or maxp.length < 6:
        return False
    var num_glyphs = _u16(data, maxp.off + 4)
    if num_glyphs <= 0:
        return False

    if not hhea.present or hhea.length < 36:
        return False
    var num_h = _u16(data, hhea.off + 34)
    if num_h <= 0 or num_h > num_glyphs:
        return False

    if not hmtx.present:
        return False
    if hmtx.length < num_h * 4 + (num_glyphs - num_h) * 2:
        return False

    if not cmap.present or cmap.length < 4:
        return False
    var cmap_tables = _u16(data, cmap.off + 2)
    if cmap_tables <= 0:
        return False
    var cmap_dir_end = 4 + cmap_tables * 8
    if cmap_dir_end > cmap.length:
        return False
    var cmap_bytes = _sub(data, cmap.off, cmap.length)
    var has_cmap = False
    for j in range(cmap_tables):
        var sub_off = _u32(cmap_bytes, 8 + j * 8)
        if sub_off < 0:
            return False
        if sub_off >= cmap_dir_end and _validate_cmap_subtable(cmap_bytes, sub_off):
            has_cmap = True
            break
    if not has_cmap:
        return False

    var has_tt = False
    if glyf.present and loca.present:
        var loca_bytes = _sub(data, loca.off, loca.length)
        has_tt = _validate_loca(glyf.length, loca_bytes, num_glyphs, loc_fmt)
    var has_cff = False
    if cff.present:
        has_cff = _validate_cff(_sub(data, cff.off, cff.length))
    var has_cff2 = False
    if cff2.present:
        has_cff2 = _validate_cff2(_sub(data, cff2.off, cff2.length))
    return has_tt or has_cff or has_cff2


def _validate_cmap_subtable(cmap: List[UInt8], sub_off: Int) -> Bool:
    var format = _u16(cmap, sub_off)
    if format < 0:
        return False
    var min_len: Int
    var decl_len: Int
    if format == 0 or format == 2 or format == 4 or format == 6:
        var len16 = _u16(cmap, sub_off + 2)
        if len16 < 0:
            return False
        min_len = 6
        decl_len = len16
    elif format == 8 or format == 10 or format == 12 or format == 13:
        var len32 = _u32(cmap, sub_off + 4)
        if len32 < 0:
            return False
        min_len = 12
        decl_len = len32
    elif format == 14:
        var len32 = _u32(cmap, sub_off + 2)
        if len32 < 0:
            return False
        min_len = 10
        decl_len = len32
    else:
        return False
    return decl_len >= min_len and sub_off + decl_len <= len(cmap)


def _validate_loca(glyf_len: Int, loca: List[UInt8], num_glyphs: Int, loc_fmt: Int) -> Bool:
    if glyf_len == 0:
        return False
    var count = num_glyphs + 1
    var step = 2 if loc_fmt == 0 else 4
    if len(loca) < count * step:
        return False
    var prev = 0
    for i in range(count):
        var off: Int
        if loc_fmt == 0:
            off = _u16(loca, i * 2) * 2
        else:
            off = _u32(loca, i * 4)
        if off < prev or off > glyf_len:
            return False
        prev = off
    return True


def _validate_cff_index(t: List[UInt8], pos: Int, count_size: Int) -> Int:
    """Returns the end offset of a CFF INDEX starting at `pos`, or -1 when it is malformed."""
    var count: Int
    if count_size == 2:
        count = _u16(t, pos)
    else:
        count = _u32(t, pos)
    if count < 0:
        return -1
    var after_count = pos + count_size
    if count == 0:
        return after_count if after_count <= len(t) else -1
    var off_size = _u8(t, after_count)
    if off_size < 1 or off_size > 4:
        return -1
    var offsets_start = after_count + 1
    var data_base = offsets_start + (count + 1) * off_size
    if data_base > len(t):
        return -1
    var last_off_pos = offsets_start + count * off_size
    var last_off = 0
    for k in range(off_size):
        var b = _u8(t, last_off_pos + k)
        if b < 0:
            return -1
        last_off = (last_off << 8) | b
    if last_off == 0:
        return -1
    var end = data_base + last_off - 1
    return end if end <= len(t) else -1


def _validate_cff(t: List[UInt8]) -> Bool:
    if len(t) < 4 or t[0] != 1 or t[2] < 4 or Int(t[2]) > len(t):
        return False
    var pos = Int(t[2])
    for _ in range(4):
        var next = _validate_cff_index(t, pos, 2)
        if next < 0:
            return False
        pos = next
    return True


def _validate_cff2(t: List[UInt8]) -> Bool:
    if len(t) < 5 or t[0] != 2 or t[2] < 5 or Int(t[2]) > len(t):
        return False
    var top_dict_len = _u16(t, 3)
    if top_dict_len < 0:
        return False
    var subr_pos = Int(t[2]) + top_dict_len
    if subr_pos > len(t):
        return False
    return _validate_cff_index(t, subr_pos, 4) >= 0
