# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/shader_consts_tests.rs,
# shader_consts_tests/parse_tests.rs and shader_consts_tests/sources_tests.rs (local shader load).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""WGSL freshness check for the checked-in constants.

`parse_shader_consts` parses the six `shaders/*.wgsl` files and returns the exact Rust text that
`src/shader_consts.rs` must contain. The Rust test compares that text with the checked-in file;
here the golden driver and the test compare it with a copy of that file.

Deviations (recorded, not ported):
- `load_shaders` reads only the crate-local `shaders/` folder. The Rust sibling-crate parity check
  (`crates/rune-render-core/src/shaders`, `crates/rune-render-fx/src/shaders`) and the Cargo
  vendoring tests in `sources_tests` and `shader_sources_tests.rs` have no counterpart in this
  tree. The six copies were compared byte-for-byte with upstream when they were copied.
- Float literals are parsed as Float64 and rounded to Float32. The output text does not depend on
  that rounding; only the comparisons (`fract`, `PI` bit match, equal bounds) do.
- Rust's `{:?}` for the two debug strings (`PINNED_KIND_OFF_DECL`, `FS_ENTRY_DECL`,
  `OUTLINE_SUBPIXEL_OFF_DECL`) is emitted by `_dbg`, which escapes `"`, backslash, newline and tab.
"""


comptime FS_ENTRY = "@fragment\nfn fs(i: Out) -> @location(0) vec4<f32> {"


# ---- byte-level string helpers ------------------------------------------------------------------


def _find(hay: String, needle: String, start: Int) -> Int:
    """Index of the first `needle` at or after `start`, or -1 (Rust `find` on `hay[start..]`)."""
    var h = hay.as_bytes()
    var n = needle.as_bytes()
    var nl = len(n)
    var i = start
    while i + nl <= len(h):
        var ok = True
        for k in range(nl):
            if h[i + k] != n[k]:
                ok = False
                break
        if ok:
            return i
        i += 1
    return -1


def _sub(s: String, a: Int, b: Int) -> String:
    return String(s[byte=a:b])


def _is_ws(c: UInt8) -> Bool:
    return c == 32 or c == 9 or c == 10 or c == 11 or c == 12 or c == 13


def _trim(s: String) -> String:
    var b = s.as_bytes()
    var lo = 0
    var hi = len(b)
    while lo < hi and _is_ws(b[lo]):
        lo += 1
    while hi > lo and _is_ws(b[hi - 1]):
        hi -= 1
    return _sub(s, lo, hi)


def _starts(s: String, p: String) -> Bool:
    return s.byte_length() >= p.byte_length() and _sub(s, 0, p.byte_length()) == p


def _ends(s: String, p: String) -> Bool:
    return s.byte_length() >= p.byte_length() and _sub(s, s.byte_length() - p.byte_length(), s.byte_length()) == p


def _count(hay: String, needle: String) -> Int:
    var n = 0
    var pos = 0
    while True:
        var at = _find(hay, needle, pos)
        if at < 0:
            return n
        n += 1
        pos = at + needle.byte_length()


def _split_once(s: String, sep: String) -> Tuple[Bool, String, String]:
    var at = _find(s, sep, 0)
    if at < 0:
        return (False, String(""), String(""))
    return (True, _sub(s, 0, at), _sub(s, at + sep.byte_length(), s.byte_length()))


def _lines(s: String) -> List[String]:
    var out = List[String]()
    var b = s.as_bytes()
    var start = 0
    for i in range(len(b)):
        if b[i] == 10:
            out.append(_sub(s, start, i))
            start = i + 1
    if start < len(b):
        out.append(_sub(s, start, len(b)))
    return out^


def _join_lines(lines: List[String]) -> String:
    var out = String()
    for i in range(len(lines)):
        if i > 0:
            out += "\n"
        out += lines[i]
    return out


def _strip_comments(src: String) -> String:
    """Drops `//` to end of line on every line, keeping the newlines."""
    var kept = List[String]()
    for line in _lines(src):
        var parts = _split_once(line, "//")
        if parts[0]:
            kept.append(parts[1])
        else:
            kept.append(line)
    return _join_lines(kept)


def _normalize_ws(src: String) -> String:
    """Collapses runs of ASCII whitespace into single spaces and trims the ends."""
    var b = src.as_bytes()
    var out = String()
    var i = 0
    var first = True
    while i < len(b):
        while i < len(b) and _is_ws(b[i]):
            i += 1
        if i >= len(b):
            break
        var start = i
        while i < len(b) and not _is_ws(b[i]):
            i += 1
        if not first:
            out += " "
        out += _sub(src, start, i)
        first = False
    return out


def _is_ident(c: UInt8) -> Bool:
    return (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 95


def _dbg(s: String) -> String:
    """Rust `{:?}` for a plain string without control characters."""
    return "\"" + s.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n").replace("\t", "\\t") + "\""


def _hex(v: UInt32, digits: Int) -> String:
    """Lowercase hex of `v`, zero-padded to `digits` digits (no `0x` prefix)."""
    var table = "0123456789abcdef"
    var pieces = List[String]()
    var x = v
    while True:
        var d = Int(x & 15)
        pieces.append(_sub(table, d, d + 1))
        x = x >> 4
        if x == 0:
            break
    while len(pieces) < digits:
        pieces.append("0")
    var out = String()
    for i in range(len(pieces)):
        out += pieces[len(pieces) - 1 - i]
    return out


def _bool_str(b: Bool) -> String:
    if b:
        return "true"
    return "false"


# ---- declaration, literal and block extraction --------------------------------------------------


def _decl(path: String, code: String, keyword: String, name: String, expected_ty: String) raises -> Tuple[String, String]:
    """Unique top-level `<keyword> <name>: <expected_ty> = <value>;`. Returns (raw value, line)."""
    var prefix = keyword + " "
    var found_raw = List[String]()
    var found_line = List[String]()
    for raw_line in _lines(code):
        var line = _trim(raw_line)
        if not _starts(line, prefix):
            continue
        var rest = _sub(line, prefix.byte_length(), line.byte_length())
        var lhs_rhs = _split_once(rest, ":")
        if not lhs_rhs[0]:
            continue
        if _trim(lhs_rhs[1]) != name:
            continue
        var ty_val = _split_once(lhs_rhs[2], "=")
        if not ty_val[0]:
            raise Error(path + ": malformed `" + keyword + " " + name + "` declaration: `" + line + "`")
        if _trim(ty_val[1]) != expected_ty:
            raise Error(path + ": `" + keyword + " " + name + "` must have type `" + expected_ty + "`")
        var value = _trim(ty_val[2])
        if not _ends(value, ";"):
            raise Error(path + ": `" + keyword + " " + name + "` missing trailing `;`: `" + line + "`")
        found_raw.append(_trim(_sub(value, 0, value.byte_length() - 1)))
        found_line.append(line)
    if len(found_raw) != 1:
        raise Error(path + ": expected exactly one `" + keyword + " " + name + "`, found " + String(len(found_raw)))
    return (found_raw[0], found_line[0])


def _parse_f32(path: String, what: String, raw: String) raises -> Tuple[Float32, String]:
    var t = _trim(raw)
    if _ends(t, "f"):
        t = _sub(t, 0, t.byte_length() - 1)
    var digits = 0
    for c in t.as_bytes():
        var ok = (c >= 48 and c <= 57) or c == 46 or c == 101 or c == 69 or c == 45 or c == 43
        if not ok:
            raise Error(path + ": invalid f32 for " + what + " (`" + raw + "`)")
        if c >= 48 and c <= 57:
            digits += 1
    if digits == 0:
        raise Error(path + ": invalid f32 for " + what + " (`" + raw + "`)")
    var val = Float32(Float64(t))
    # Rust emits `core::f32::consts::PI` when the literal has PI's exact f32 bits.
    var pi = Float32(Float64("3.14159265358979323846"))
    var lit: String
    if val == pi:
        lit = "core::f32::consts::PI"
    elif _find(t, ".", 0) >= 0 or _find(t, "e", 0) >= 0 or _find(t, "E", 0) >= 0:
        lit = t + "_f32"
    else:
        lit = t + ".0_f32"
    return (val, lit)


def _parse_u32(path: String, what: String, raw: String) raises -> UInt32:
    var t = _trim(raw)
    if _ends(t, "u"):
        t = _sub(t, 0, t.byte_length() - 1)
    var hex_digits = -1
    if _starts(t, "0x") or _starts(t, "0X"):
        hex_digits = 2
    if hex_digits == 2:
        var body = _sub(t, 2, t.byte_length())
        if body.byte_length() == 0:
            raise Error(path + ": invalid hex u32 for " + what + " (`" + raw + "`)")
        var acc: UInt64 = 0
        for c in body.as_bytes():
            var d: UInt64
            if c >= 48 and c <= 57:
                d = UInt64(c - 48)
            elif c >= 97 and c <= 102:
                d = UInt64(c - 87)
            elif c >= 65 and c <= 70:
                d = UInt64(c - 55)
            else:
                raise Error(path + ": invalid hex u32 for " + what + " (`" + raw + "`)")
            acc = acc * 16 + d
            if acc > 0xFFFFFFFF:
                raise Error(path + ": hex u32 overflow for " + what)
        return UInt32(acc)
    if t.byte_length() == 0:
        raise Error(path + ": invalid u32 for " + what + " (`" + raw + "`)")
    var acc: UInt64 = 0
    for c in t.as_bytes():
        if not (c >= 48 and c <= 57):
            raise Error(path + ": invalid u32 for " + what + " (`" + raw + "`)")
        acc = acc * 10 + UInt64(c - 48)
        if acc > 0xFFFFFFFF:
            raise Error(path + ": u32 overflow for " + what)
    return UInt32(acc)


def _parse_bool(path: String, what: String, raw: String) raises -> Bool:
    var t = _trim(raw)
    if t == "true":
        return True
    if t == "false":
        return False
    raise Error(path + ": invalid bool for " + what + " (`" + t + "`)")


def _block(path: String, code: String, kind: String, name: String) raises -> String:
    """Whitespace-normalized body of the unique WGSL `fn <name>(...)` or `struct <name> {...}`."""
    var needle = kind + " " + name
    var bytes = code.as_bytes()
    var matches = List[String]()
    var from_pos = 0
    while True:
        var rel = _find(code, needle, from_pos)
        if rel < 0:
            break
        var start = rel
        var after = start + needle.byte_length()
        from_pos = after
        var prev_ok = start == 0 or not _is_ident(bytes[start - 1])
        var nxt = after
        while nxt < len(bytes) and _is_ws(bytes[nxt]):
            nxt += 1
        var next_byte: UInt8 = 0
        if nxt < len(bytes):
            next_byte = bytes[nxt]
        var next_ok: Bool
        if kind == "fn":
            next_ok = next_byte == 40
        elif kind == "struct":
            next_ok = next_byte == 123
        else:
            next_ok = False
        if not prev_ok or not next_ok:
            continue
        var open_at = _find(code, "{", after)
        if open_at < 0:
            raise Error(path + ": `" + kind + " " + name + "` has no opening brace")
        var body_start = open_at + 1
        var depth = 1
        var body_end = -1
        for i in range(body_start, len(bytes)):
            if bytes[i] == 123:
                depth += 1
            elif bytes[i] == 125:
                depth -= 1
                if depth == 0:
                    body_end = i
                    break
        if body_end < 0:
            raise Error(path + ": `" + kind + " " + name + "` has unbalanced braces")
        matches.append(_normalize_ws(_sub(code, body_start, body_end)))
    if len(matches) != 1:
        raise Error(path + ": expected exactly one `" + kind + " " + name + "`, found " + String(len(matches)))
    return matches[0]


def _capture_all(hay: String, pattern: String) raises -> List[List[String]]:
    """Matches a template with `{}` holes; holes never span `;`, `{` or `}`."""
    var parts = _split_holes(pattern)
    if len(parts) < 2:
        raise Error("template must contain at least one hole: " + pattern)
    var out = List[List[String]]()
    var pos = 0
    while True:
        var rel = _find(hay, parts[0], pos)
        if rel < 0:
            break
        var cursor = rel + parts[0].byte_length()
        var caps = List[String]()
        var ok = True
        for pi in range(1, len(parts)):
            var part = parts[pi]
            var next_at = _find(hay, part, cursor)
            if next_at < 0:
                ok = False
                break
            var cap = _trim(_sub(hay, cursor, next_at))
            if cap.byte_length() == 0 or _find(cap, ";", 0) >= 0 or _find(cap, "{", 0) >= 0 or _find(cap, "}", 0) >= 0:
                ok = False
                break
            caps.append(cap)
            cursor = next_at + part.byte_length()
        if ok:
            out.append(caps^)
            pos = cursor
        else:
            pos = rel + 1
    return out^


def _split_holes(pattern: String) -> List[String]:
    var parts = List[String]()
    var pos = 0
    while True:
        var at = _find(pattern, "{}", pos)
        if at < 0:
            parts.append(_sub(pattern, pos, pattern.byte_length()))
            return parts^
        parts.append(_sub(pattern, pos, at))
        pos = at + 2


def _same(a: List[String], b: List[String]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def _capture_once(path: String, label: String, hay: String, pattern: String) raises -> List[String]:
    var all = _capture_all(hay, pattern)
    if len(all) != 1:
        raise Error(path + ": expected exactly one `" + label + "` matching `" + pattern + "`, found " + String(len(all)))
    return all[0].copy()


def _capture_unique(path: String, label: String, hay: String, pattern: String) raises -> List[String]:
    var all = _capture_all(hay, pattern)
    if len(all) == 0:
        raise Error(path + ": expected at least one `" + label + "` matching `" + pattern + "`, found none")
    for i in range(1, len(all)):
        if not _same(all[i], all[0]):
            raise Error(path + ": conflicting `" + label + "` values across shader")
    return all[0].copy()


def _kind_between(path: String, label: String, lo: Float32, hi: Float32) raises -> UInt8:
    var span = hi - lo - 1.0
    if not (span < 1e-6 and span > -1e-6):
        raise Error(path + ": " + label + " bounds must bracket one integer kind")
    var mid = lo + 0.5
    if not (mid >= 0.0 and mid <= 255.0 and mid == Float32(Int(mid))):
        raise Error(path + ": " + label + " midpoint is not a valid kind")
    return UInt8(Int(mid))


def _floor_i(x: Float32) -> Int:
    var i = Int(x)
    if Float32(i) > x:
        i -= 1
    return i


def _ceil_i(x: Float32) -> Int:
    var i = Int(x)
    if Float32(i) < x:
        i += 1
    return i


def _unique_kind_in(path: String, label: String, lo_excl: Float32, hi_excl: Float32) raises -> UInt8:
    var first = _floor_i(lo_excl) + 1
    var last = _ceil_i(hi_excl) - 1
    if not (first == last and first >= 0 and first <= 255):
        raise Error(path + ": " + label + " bounds must enclose a single integer kind")
    return UInt8(first)


def _vertex_locs(path: String, body: String) raises -> Tuple[List[String], List[UInt32]]:
    var names = List[String]()
    var locs = List[UInt32]()
    for c in _capture_all(body, "@location({}) {}:"):
        names.append(c[1].copy())
        locs.append(_parse_u32(path, "@location(" + c[1] + ")", c[0]))
    return (names^, locs^)


def _require_location(path: String, names: List[String], locs: List[UInt32], field: String) raises -> UInt32:
    var found = List[UInt32]()
    for i in range(len(names)):
        if names[i] == field:
            found.append(locs[i])
    if len(found) != 1:
        raise Error(path + ": struct In must declare `@location(...) " + field + ":` once")
    return found[0]


# ---- shader loading ------------------------------------------------------------------------------

def load_shader_sources(dir: String) raises -> List[String]:
    """Reads the six WGSL files of `dir` (clip, shader, outline, layer_blur, backdrop_blur,
    backdrop_composite), normalizing CRLF to LF."""
    var names = List[String]()
    names.append("clip.wgsl")
    names.append("shader.wgsl")
    names.append("outline.wgsl")
    names.append("layer_blur.wgsl")
    names.append("backdrop_blur.wgsl")
    names.append("backdrop_composite.wgsl")
    var out = List[String]()
    for name in names:
        var text = open(dir + "/" + name, "r").read()
        out.append(text.replace("\r\n", "\n"))
    return out^


# ---- the parse -----------------------------------------------------------------------------------


def parse_shader_consts(
    dir: String,
    clip: String,
    shader: String,
    outline: String,
    layer_blur: String,
    backdrop_blur: String,
    backdrop_composite: String,
) raises -> String:
    # 1. clip.wgsl
    var clip_path = dir + "/clip.wgsl"
    var clip_code = _strip_comments(clip)
    var ck = _decl(clip_path, clip_code, "const", "CONTINUOUS_K", "f32")
    var continuous_k_lit = _parse_f32(clip_path, "CONTINUOUS_K", ck[0])[1]
    var sd_cont = _block(clip_path, clip_code, "fn", "sd_continuous")
    var continuous_pi_lit = _parse_f32(
        clip_path, "CONTINUOUS_PI",
        _capture_once(clip_path, "sd_continuous pi", sd_cont, "atan2(v.y, v.x) * (4.0 / {}) - 1.0;")[0],
    )[1]
    var poly = _capture_once(clip_path, "sd_continuous poly", sd_cont, "e * ({} + u2 * ({} + u2 * ({} - {} * u2)))")
    var cp0 = _parse_f32(clip_path, "CONTINUOUS_POLY[0]", poly[0])[1]
    var cp1 = _parse_f32(clip_path, "CONTINUOUS_POLY[1]", poly[1])[1]
    var cp2 = _parse_f32(clip_path, "CONTINUOUS_POLY[2]", poly[2])[1]
    var cp3_pos = _parse_f32(clip_path, "CONTINUOUS_POLY[3]", poly[3])[0]
    if not (cp3_pos > 0.0):
        raise Error(clip_path + ": expected positive subtracted term in sd_continuous poly")
    var cp3 = _parse_f32(clip_path, "CONTINUOUS_POLY[3]", "-" + poly[3])[1]

    var unpack = _block(clip_path, clip_code, "fn", "unpack_clip_radii")
    var tag = _capture_once(clip_path, "clip radii mixed tag", unpack, "((w & {}) != {})")
    var clip_radii_mixed_tag = _parse_u32(clip_path, "CLIP_RADII_MIXED_TAG mask", tag[0])
    var tag_cmp = _parse_u32(clip_path, "CLIP_RADII_MIXED_TAG value", tag[1])
    if clip_radii_mixed_tag != tag_cmp:
        raise Error(clip_path + ": unpack_clip_radii tag mask and compare differ")
    var step = _capture_once(clip_path, "clip radii step", unpack, "let step = select({}, {}, (w & {}) != 0u);")
    var clip_fine_lit = _parse_f32(clip_path, "CLIP_RADII_FINE_STEP", step[0])[1]
    var clip_coarse_lit = _parse_f32(clip_path, "CLIP_RADII_COARSE_STEP", step[1])[1]
    var clip_radii_coarse_bit = _parse_u32(clip_path, "CLIP_RADII_COARSE_BIT", step[2])
    var clip_radii_continuous_bit = _parse_u32(
        clip_path, "CLIP_RADII_CONTINUOUS_BIT",
        _capture_once(clip_path, "clip radii sign", unpack, "let sgn = select(1.0, -1.0, (w & {}) != 0u);")[0],
    )
    var lane = _capture_once(
        clip_path, "clip radii lanes", unpack,
        "f32(w & {}), f32((w >> {}) & {}), f32((w >> {}) & {}), f32((w >> {}) & {}),",
    )
    var lane_masks = List[UInt32]()
    lane_masks.append(_parse_u32(clip_path, "lane 0 mask", lane[0]))
    lane_masks.append(_parse_u32(clip_path, "lane 1 mask", lane[2]))
    lane_masks.append(_parse_u32(clip_path, "lane 2 mask", lane[4]))
    lane_masks.append(_parse_u32(clip_path, "lane 3 mask", lane[6]))
    var lane_shifts = List[UInt32]()
    lane_shifts.append(_parse_u32(clip_path, "lane 1 shift", lane[1]))
    lane_shifts.append(_parse_u32(clip_path, "lane 2 shift", lane[3]))
    lane_shifts.append(_parse_u32(clip_path, "lane 3 shift", lane[5]))
    var clip_radii_lane_mask = lane_masks[0]
    var clip_radii_lane_bits = lane_shifts[0]
    for m in lane_masks:
        if m != clip_radii_lane_mask:
            raise Error(clip_path + ": inconsistent clip radii lane masks")
    if not (lane_shifts[0] == clip_radii_lane_bits and lane_shifts[1] == clip_radii_lane_bits * 2 and lane_shifts[2] == clip_radii_lane_bits * 3):
        raise Error(clip_path + ": inconsistent clip radii lane shifts")
    if (UInt32(1) << clip_radii_lane_bits) - 1 != clip_radii_lane_mask:
        raise Error(clip_path + ": clip radii lane mask/width mismatch")
    var payload_bits = (UInt32(1) << (4 * clip_radii_lane_bits)) - 1
    if clip_radii_mixed_tag & clip_radii_coarse_bit != 0:
        raise Error(clip_path + ": clip radii tag overlaps coarse bit")
    if clip_radii_mixed_tag & clip_radii_continuous_bit != 0:
        raise Error(clip_path + ": clip radii tag overlaps continuous bit")
    if clip_radii_coarse_bit & clip_radii_continuous_bit != 0:
        raise Error(clip_path + ": clip radii coarse and continuous bits overlap")
    if (clip_radii_mixed_tag | clip_radii_coarse_bit | clip_radii_continuous_bit) & payload_bits != 0:
        raise Error(clip_path + ": clip radii flags overlap payload")

    # 2. shader.wgsl
    var shader_path = dir + "/shader.wgsl"
    var shader_code = _strip_comments(shader)
    var shadow_inside = _decl(shader_path, shader_code, "const", "SHADOW_INSIDE", "f32")
    var shadow_inside_lit = _parse_f32(shader_path, "SHADOW_INSIDE", shadow_inside[0])[1]
    var pinned = _decl(shader_path, shader_code, "const", "PINNED_KIND", "f32")
    var pinned_kind_lit = _parse_f32(shader_path, "PINNED_KIND", pinned[0])[1]
    if _count(shader, FS_ENTRY) != 1:
        raise Error(shader_path + ": missing unique fragment entry")

    var struct_in = _block(shader_path, shader_code, "struct", "In")
    var in_v = _vertex_locs(shader_path, struct_in)
    var attr_rect = _require_location(shader_path, in_v[0], in_v[1], "rect")
    var attr_radii = _require_location(shader_path, in_v[0], in_v[1], "radii")
    var attr_fill = _require_location(shader_path, in_v[0], in_v[1], "fill")
    var attr_border = _require_location(shader_path, in_v[0], in_v[1], "border")
    var attr_params = _require_location(shader_path, in_v[0], in_v[1], "params")
    var attr_uv = _require_location(shader_path, in_v[0], in_v[1], "uv")
    var attr_clip = _require_location(shader_path, in_v[0], in_v[1], "clip")
    var attr_fade = _require_location(shader_path, in_v[0], in_v[1], "fade")
    var uber_attr_count = len(in_v[0])

    var base_vs = _block(shader_path, shader_code, "fn", "base_vs")
    var rect_grow = _capture_once(shader_path, "base_vs default grow", base_vs, "var grow = {} + i.params.z * {};")
    var grow_rect_pad_lit = _parse_f32(shader_path, "GROW_RECT_PAD", rect_grow[0])[1]
    var grow_rect_soft_lit = _parse_f32(shader_path, "GROW_RECT_SOFT", rect_grow[1])[1]
    var shadow_grow = _capture_once(shader_path, "base_vs shadow grow", base_vs, "if (kind > {} && kind < {}) { grow = i.params.z * {} + {}; }")
    var kind_shadow = _kind_between(
        shader_path, "KIND_SHADOW",
        _parse_f32(shader_path, "shadow lo", shadow_grow[0])[0],
        _parse_f32(shader_path, "shadow hi", shadow_grow[1])[0],
    )
    var grow_shadow_sigma_lit = _parse_f32(shader_path, "GROW_SHADOW_SIGMA", shadow_grow[2])[1]
    var grow_shadow_pad_lit = _parse_f32(shader_path, "GROW_SHADOW_PAD", shadow_grow[3])[1]
    var vs_grow = _capture_all(base_vs, "else if (kind > {} && kind < {}) { grow = {}; }")
    if len(vs_grow) != 3:
        raise Error(shader_path + ": expected 3 grow else-if branches in base_vs")
    var kind_glyph = _kind_between(
        shader_path, "KIND_GLYPH",
        _parse_f32(shader_path, "glyph lo", vs_grow[0][0])[0],
        _parse_f32(shader_path, "glyph hi", vs_grow[0][1])[0],
    )
    var grow_glyph_lit = _parse_f32(shader_path, "GROW_GLYPH", vs_grow[0][2])[1]
    var kind_inset = _kind_between(
        shader_path, "KIND_INSET",
        _parse_f32(shader_path, "inset lo", vs_grow[1][0])[0],
        _parse_f32(shader_path, "inset hi", vs_grow[1][1])[0],
    )
    var grow_flat_pair = _parse_f32(shader_path, "GROW_FLAT", vs_grow[1][2])
    var grow_flat = grow_flat_pair[0]
    var grow_flat_lit = grow_flat_pair[1]
    var flat_span_lo = _parse_f32(shader_path, "flat span lo", vs_grow[2][0])[0]
    var flat_span_hi = _parse_f32(shader_path, "flat span hi", vs_grow[2][1])[0]
    if _parse_f32(shader_path, "flat span grow", vs_grow[2][2])[0] != grow_flat:
        raise Error(shader_path + ": flat span grow differs from GROW_FLAT")
    var uber_max_pair = _parse_f32(
        shader_path, "UBER_MAX_KIND_THRESHOLD",
        _capture_once(shader_path, "base_vs max kind", base_vs, "vec2<f32>(0.0), kind > {});")[0],
    )
    var uber_max_kind = uber_max_pair[0]
    var uber_max_kind_lit = uber_max_pair[1]
    var rot_glyph = _capture_once(shader_path, "base_vs rotated glyph", base_vs, "if (kind > {} && kind < {} && i.params.x != 0.0)")
    if _kind_between(shader_path, "rotated glyph", _parse_f32(shader_path, "rot glyph lo", rot_glyph[0])[0], _parse_f32(shader_path, "rot glyph hi", rot_glyph[1])[0]) != kind_glyph:
        raise Error(shader_path + ": rotated glyph kind differs from KIND_GLYPH")
    var turned_layer = _capture_once(shader_path, "base_vs turned layer", base_vs, "if (kind > {} && kind < {} && i.border.y != 0.0)")
    var kind_layer = _kind_between(
        shader_path, "KIND_LAYER",
        _parse_f32(shader_path, "layer lo", turned_layer[0])[0],
        _parse_f32(shader_path, "layer hi", turned_layer[1])[0],
    )

    var fs = _block(shader_path, shader_code, "fn", "fs")
    var fs_layer_k = _parse_f32(shader_path, "fs layer kind", _capture_once(shader_path, "fs layer branch", fs, "if (fragment_kind(i) == {})")[0])[0]
    if fs_layer_k != Float32(Int(kind_layer)):
        raise Error(shader_path + ": fs layer kind differs from base_vs")
    var layer_additive_lit = _parse_f32(
        shader_path, "LAYER_ADDITIVE_PARAM",
        _capture_once(shader_path, "fs additive flag", fs, "let additive = i.params.x == {};")[0],
    )[1]
    var fs_max_kind = _parse_f32(shader_path, "fs max kind", _capture_once(shader_path, "fs discard threshold", fs, "if (kind > {}) { discard; }")[0])[0]
    if fs_max_kind != uber_max_kind:
        raise Error(shader_path + ": base_vs and fs max kind thresholds differ")
    var rect_thr = _parse_f32(shader_path, "fs rect threshold", _capture_once(shader_path, "fs rect branch", fs, "if (kind < {}) { let slanted = i.uv.z == 0.0 && i.uv.w < 0.0;")[0])[0]
    var kind_rect_f = _parse_f32(shader_path, "fs flat_fill kind", _capture_once(shader_path, "fs flat_fill kind", fs, "let flat_fill = kind == {} &&")[0])[0]
    if not (kind_rect_f >= 0.0 and kind_rect_f < rect_thr and kind_rect_f == Float32(_floor_i(kind_rect_f))):
        raise Error(shader_path + ": inconsistent KIND_RECT")
    var kind_rect = UInt8(Int(kind_rect_f))
    var kind_glyph_fs = _parse_f32(shader_path, "fs gray_mask kind", _capture_once(shader_path, "fs gray_mask kind", fs, "let gray_mask = kind == {} &&")[0])[0]
    if kind_glyph_fs != Float32(Int(kind_glyph)):
        raise Error(shader_path + ": fs glyph kind differs from base_vs")
    var shadow_fs = _capture_once(shader_path, "fs shadow branch", fs, "else if (kind < {}) { let sigma = max(i.params.z, {});")
    if _parse_f32(shader_path, "fs shadow threshold", shadow_fs[0])[0] != Float32(Int(kind_shadow)) + 0.5:
        raise Error(shader_path + ": fs shadow threshold differs from KIND_SHADOW + 0.5")
    var shadow_min_sigma_lit = _parse_f32(shader_path, "SHADOW_MIN_SIGMA", shadow_fs[1])[1]
    var hi_branch = _capture_once(shader_path, "fs high kinds", fs, "else if (kind > {}) { let d = sd_rounded(screen - center, half, i.radii); if (kind > {}) {")
    var image_lo = _parse_f32(shader_path, "fs image lo", hi_branch[0])[0]
    var radial_lo = _parse_f32(shader_path, "fs radial lo", hi_branch[1])[0]
    var kind_image = _unique_kind_in(shader_path, "KIND_IMAGE", image_lo, Float32(Int(kind_layer)) - 0.5)
    var kind_radial = _unique_kind_in(shader_path, "KIND_RADIAL", radial_lo, uber_max_kind)
    var dashed_caps = _capture_once(
        shader_path, "fs dashed branch", fs,
        "else if (kind > {}) { if (i.uv.w > 0.5) { col = i.fill * deco_line_cov(screen - i.rect.xy, i.rect.zw, i.params.x, i.uv); } else { let soft = max(i.params.z, {}); let bw = i.params.x; let ring =",
    )
    var dashed_lo = _parse_f32(shader_path, "fs dashed lo", dashed_caps[0])[0]
    var kind_dashed = _unique_kind_in(shader_path, "KIND_DASHED", dashed_lo, radial_lo)
    var kind_layer_end = _unique_kind_in(shader_path, "KIND_LAYER_END", Float32(Int(kind_layer)) + 0.5, dashed_lo)
    if flat_span_hi != Float32(Int(kind_layer_end)) + 0.5:
        raise Error(shader_path + ": base_vs flat span upper bound does not match KIND_LAYER_END")
    var seg_caps = _capture_once(shader_path, "fs segment branch", fs, "else if (kind > {} && kind < {}) { col = i.fill * segment(")
    var kind_segment = _kind_between(
        shader_path, "KIND_SEGMENT",
        _parse_f32(shader_path, "segment lo", seg_caps[0])[0],
        _parse_f32(shader_path, "segment hi", seg_caps[1])[0],
    )
    if flat_span_lo != Float32(Int(kind_segment)) - 0.5:
        raise Error(shader_path + ": base_vs flat span lower bound does not match KIND_SEGMENT")
    var tri_caps = _capture_once(shader_path, "fs triangle branch", fs, "else if (kind > {} && kind < {}) { col = i.fill * triangle(")
    var kind_triangle = _kind_between(
        shader_path, "KIND_TRIANGLE",
        _parse_f32(shader_path, "triangle lo", tri_caps[0])[0],
        _parse_f32(shader_path, "triangle hi", tri_caps[1])[0],
    )
    var inset_grad = _capture_once(shader_path, "fs inset/gradient branch", fs, "else if (kind > {}) { if (kind < {}) { let spread =")
    var inset_lo = _parse_f32(shader_path, "fs inset lo", inset_grad[0])[0]
    var inset_hi = _parse_f32(shader_path, "fs inset hi", inset_grad[1])[0]
    if _kind_between(shader_path, "fs inset", inset_lo, inset_hi) != kind_inset:
        raise Error(shader_path + ": fs inset kind differs from base_vs")
    var kind_gradient = _unique_kind_in(shader_path, "KIND_GRADIENT", inset_hi, Float32(Int(kind_segment)) - 0.5)

    var soft_min_lit = _parse_f32(shader_path, "SOFT_MIN", _capture_unique(shader_path, "soft min", fs, "let soft = max(i.params.z, {});")[0])[1]
    var radial_open = _capture_once(
        shader_path, "radial open stop", fs,
        "let lower_open = t0_raw >= {}; let upper_open = t1_raw >= {}; let t0 = select(t0_raw, t0_raw - {}, lower_open); let t1 = select(t1_raw, t1_raw - {}, upper_open);",
    )
    if radial_open[0] != radial_open[1]:
        raise Error(shader_path + ": radial lower/upper open thresholds differ")
    if radial_open[2] != radial_open[3]:
        raise Error(shader_path + ": radial lower/upper open offsets differ")
    var radial_open_thr_lit = _parse_f32(shader_path, "RADIAL_OPEN_THRESHOLD", radial_open[0])[1]
    var radial_open_off_lit = _parse_f32(shader_path, "RADIAL_OPEN_OFFSET", radial_open[2])[1]
    var radial_stop_eps_lit = _parse_f32(shader_path, "RADIAL_STOP_EPSILON", _capture_once(shader_path, "radial stop epsilon", fs, "t1 <= t0 + {})")[0])[1]
    var inset_sharp_lit = _parse_f32(shader_path, "INSET_SHARP_SIGMA", _capture_once(shader_path, "inset sharp sigma", fs, "if (i.params.z < {}) { lit = box_cov")[0])[1]
    var flag = _parse_f32(shader_path, "FLAG_ON_THRESHOLD", _capture_once(shader_path, "segment round-cap flag", fs, "segment(screen, i.radii.xy, i.radii.zw, i.params.x, i.params.z > {})")[0])
    var flag_on = flag[0]
    var flag_on_lit = flag[1]
    var img_texel = _block(shader_path, shader_code, "fn", "image_texel")
    if _parse_f32(shader_path, "g.flags.x", _capture_once(shader_path, "g.flags.x", img_texel, "if (g.flags.x > {})")[0])[0] != flag_on:
        raise Error(shader_path + ": g.flags.x threshold differs from FLAG_ON_THRESHOLD")
    if _parse_f32(shader_path, "g.flags.y", _capture_once(shader_path, "g.flags.y", fs, "if (g.flags.y > {} &&")[0])[0] != flag_on:
        raise Error(shader_path + ": g.flags.y threshold differs from FLAG_ON_THRESHOLD")
    var image_flag_premul = _parse_u32(shader_path, "IMAGE_FLAG_PREMULTIPLIED", _capture_once(shader_path, "image premultiplied bit", fs, "let premultiplied = (flags & {}) != 0u;")[0])
    var image_flag_tint = _parse_u32(shader_path, "IMAGE_FLAG_TINT", _capture_once(shader_path, "image tint bit", fs, "let tinted = (flags & {}) != 0u;")[0])
    var image_flag_nearest = _parse_u32(shader_path, "IMAGE_FLAG_NEAREST", _capture_once(shader_path, "image nearest bit", fs, "let nearest = (flags & {}) != 0u;")[0])
    var image_flag_display_p3 = _parse_u32(shader_path, "IMAGE_FLAG_DISPLAY_P3", _capture_once(shader_path, "image display p3 bit", fs, "let display_p3 = (flags & {}) != 0u;")[0])
    var image_flag_linear = _parse_u32(shader_path, "IMAGE_FLAG_LINEAR", _capture_once(shader_path, "image linear bit", fs, "let linear = (flags & {}) != 0u;")[0])
    var image_flag_bt2020 = _parse_u32(shader_path, "IMAGE_FLAG_BT2020", _capture_once(shader_path, "image bt2020 bit", fs, "let bt2020 = (flags & {}) != 0u;")[0])
    var image_flag_invert = _parse_u32(shader_path, "IMAGE_FLAG_INVERT", _capture_once(shader_path, "image invert bit", fs, "let invert = (flags & {}) != 0u;")[0])
    var image_flag_opaque = _parse_u32(shader_path, "IMAGE_FLAG_OPAQUE", _capture_once(shader_path, "image opaque bit", fs, "let opaque = (flags & {}) != 0u;")[0])
    var wrap_fn = _block(clip_path, clip_code, "fn", "wrap_texel")
    var image_wrap_extend = _parse_u32(shader_path, "IMAGE_WRAP_EXTEND", _capture_once(shader_path, "image wrap extend", fs, "if (wrap == {}) {")[0])
    var image_wrap_repeat = _parse_u32(clip_path, "IMAGE_WRAP_REPEAT", _capture_once(clip_path, "image wrap repeat", wrap_fn, "if (mode == {}) { var m = k % n;")[0])
    var image_wrap_mirror = _parse_u32(clip_path, "IMAGE_WRAP_MIRROR", _capture_once(clip_path, "image wrap mirror", wrap_fn, "if (mode == {}) { let p = 2 * n;")[0])
    if _parse_u32(shader_path, "fs mirror period", _capture_once(shader_path, "fs mirror period", fs, "select(1.0, 2.0, wrap == {})")[0]) != image_wrap_mirror:
        raise Error(shader_path + ": fs mirror period differs from IMAGE_WRAP_MIRROR")

    var erf2 = _block(shader_path, shader_code, "fn", "erf2")
    var erf = _capture_once(shader_path, "erf2 poly", erf2, "var r = 1.0 + ({} + ({} + {} * (a * a)) * a) * a;")
    var erf0 = _parse_f32(shader_path, "ERF_POLY[0]", erf[0])[1]
    var erf1 = _parse_f32(shader_path, "ERF_POLY[1]", erf[1])[1]
    var erf2_c = _parse_f32(shader_path, "ERF_POLY[2]", erf[2])[1]

    var shadow_fn = _block(shader_path, shader_code, "fn", "shadow")
    var s_in = _capture_once(shader_path, "shadow inside sigma", shadow_fn, "abs(p.x) <= half.x - {} * sigma && abs(p.y) <= half.y - corner - {} * sigma")
    if s_in[0] != s_in[1]:
        raise Error(shader_path + ": shadow inside sigma captures differ")
    var shadow_inside_sigma_lit = _parse_f32(shader_path, "SHADOW_INSIDE_SIGMA", s_in[0])[1]
    var s_win = _capture_once(shader_path, "shadow window sigma", shadow_fn, "let start = clamp(-{} * sigma, lo, hi); let end = clamp({} * sigma, lo, hi);")
    if s_win[0] != s_win[1]:
        raise Error(shader_path + ": shadow window sigma captures differ")
    var shadow_window_sigma_lit = _parse_f32(shader_path, "SHADOW_WINDOW_SIGMA", s_win[0])[1]
    var shadow_div = _parse_f32(shader_path, "shadow step div", _capture_once(shader_path, "shadow step", shadow_fn, "let step = (end - start) / {};")[0])[0]
    var shadow_samples = Int(_parse_u32(shader_path, "SHADOW_SAMPLES", _capture_once(shader_path, "shadow loop", shadow_fn, "for (var i = 0; i < {}; i = i + 1)")[0]))
    if shadow_div != Float32(shadow_samples):
        raise Error(shader_path + ": shadow step divisor and loop count differ")

    var seg_fn = _block(shader_path, shader_code, "fn", "segment")
    var seg_min_len_lit = _parse_f32(shader_path, "SEGMENT_MIN_LEN", _capture_once(shader_path, "segment min len", seg_fn, "if (len < {})")[0])[1]
    var edge_fn = _block(shader_path, shader_code, "fn", "edge")
    var soft_fn = _block(shader_path, shader_code, "fn", "soft")
    var edge = _parse_f32(shader_path, "EDGE_EPSILON", _capture_once(shader_path, "edge eps", edge_fn, "max(length(e), {})")[0])
    var edge_eps = edge[0]
    var edge_eps_lit = edge[1]
    if _parse_f32(shader_path, "soft eps", _capture_once(shader_path, "soft eps", soft_fn, "max(dot(e, e), {})")[0])[0] != edge_eps:
        raise Error(shader_path + ": soft and edge epsilons differ")
    var tri_fn = _block(shader_path, shader_code, "fn", "triangle")
    var tri_bits = _capture_all(tri_fn, "if ((aa & {}) == {})")
    if len(tri_bits) != 3:
        raise Error(shader_path + ": expected 3 triangle AA bit tests")
    var tri_aa = List[UInt32]()
    for c in tri_bits:
        var mask = _parse_u32(shader_path, "triangle AA mask", c[0])
        if mask != _parse_u32(shader_path, "triangle AA val", c[1]):
            raise Error(shader_path + ": triangle AA mask and compare differ")
        tri_aa.append(mask)
    var ring_fn = _block(shader_path, shader_code, "fn", "ring_arc")
    var quarter_turn_lit = _parse_f32(shader_path, "QUARTER_TURN", _capture_once(shader_path, "ring_arc quarter turn", ring_fn, "let arc = rc * {};")[0])[1]
    var dash_fn = _block(shader_path, shader_code, "fn", "dash_cov")
    var dash_min_total_lit = _parse_f32(shader_path, "DASH_MIN_TOTAL", _capture_once(shader_path, "dash_cov min total", dash_fn, "max(total, {})")[0])[1]
    var border_fn = _block(shader_path, shader_code, "fn", "border_over")
    var opacity_eps_lit = _parse_f32(shader_path, "OPACITY_EPSILON", _capture_once(shader_path, "border_over opacity eps", border_fn, "clamp(opacity, {}, 1.0)")[0])[1]
    var opaque_hide_lit = _parse_f32(shader_path, "OPAQUE_HIDE_THRESHOLD", _capture_once(shader_path, "border_over hide threshold", border_fn, "shrink && hide > {})")[0])[1]

    # 3. outline.wgsl
    var outline_path = dir + "/outline.wgsl"
    var outline_code = _strip_comments(outline)
    var outline_hint = _decl(outline_path, outline_code, "const", "OUTLINE_HINT_REACH", "f32")
    var outline_hint_lit = _parse_f32(outline_path, "OUTLINE_HINT_REACH", outline_hint[0])[1]
    var outline_subpixel_decl = _decl(outline_path, outline_code, "const", "OUTLINE_SUBPIXEL", "bool")
    var outline_subpixel = _parse_bool(outline_path, "OUTLINE_SUBPIXEL", outline_subpixel_decl[0])
    var outline_texel_fn = _block(outline_path, outline_code, "fn", "outline_texel")
    var texel = _capture_once(outline_path, "outline_texel coords", outline_texel_fn, "vec2<i32>(i32(i & {}), i32(i >> {}))")
    var tex_mask = _parse_u32(outline_path, "outline texel mask", texel[0])
    var tex_shift = _parse_u32(outline_path, "outline texel shift", texel[1])
    var outline_tex_width = UInt32(1) << tex_shift
    if outline_tex_width != tex_mask + 1:
        raise Error(outline_path + ": outline_texel mask/shift mismatch")
    var outline_glyph_fn = _block(outline_path, outline_code, "fn", "outline_glyph")
    var across = _capture_once(outline_path, "outline_glyph subpixel mask", outline_glyph_fn, "let across = select(1.0, {}, mode == {});")
    var outline_stride_pair = _parse_f32(outline_path, "OUTLINE_SUBPIXEL_STRIDE", across[0])
    var outline_stride = outline_stride_pair[0]
    var outline_stride_lit = outline_stride_pair[1]
    var outline_mode_subpixel_mask = _parse_u32(outline_path, "OUTLINE_MODE_SUBPIXEL_MASK", across[1])
    var outline_mode_slug = _parse_u32(outline_path, "OUTLINE_MODE_SLUG", _capture_once(outline_path, "outline_glyph slug", outline_glyph_fn, "if (mode == {}) { return outline_slug(")[0])
    var rgb = _capture_once(
        outline_path, "outline_glyph subpixel rgb/bgr", outline_glyph_fn,
        "if ((mode == {} || mode == {}) && OUTLINE_SUBPIXEL) { return outline_rgb(rec, hint, local, i.radii.z, i.border.z, hw, mode == {}); }",
    )
    var outline_mode_rgb = _parse_u32(outline_path, "OUTLINE_MODE_RGB", rgb[0])
    var outline_mode_bgr = _parse_u32(outline_path, "OUTLINE_MODE_BGR", rgb[1])
    var outline_mode_bgr_arg = _parse_u32(outline_path, "OUTLINE_MODE_BGR arg", rgb[2])
    if outline_mode_bgr != outline_mode_bgr_arg:
        raise Error(outline_path + ": outline_glyph BGR mode check and outline_rgb flag differ")
    var lcd_mask_fn = _block(outline_path, outline_code, "fn", "lcd_mask")
    var lcd_stride = _parse_u32(outline_path, "lcd_mask stride", _capture_once(outline_path, "lcd_mask stride", lcd_mask_fn, "i32(p.x) * {},")[0])
    if Float32(Int(lcd_stride)) != outline_stride:
        raise Error(outline_path + ": lcd_mask and outline_glyph subpixel strides differ")

    # 4. layer_blur.wgsl
    var lb_path = dir + "/layer_blur.wgsl"
    var lb_code = _strip_comments(layer_blur)
    var lb_mode_decl = _decl(lb_path, lb_code, "override", "MODE", "u32")
    var lb_mode_blur = _parse_u32(lb_path, "LAYER_BLUR_MODE_BLUR", lb_mode_decl[0])
    var lb_add_decl = _decl(lb_path, lb_code, "override", "ADDITIVE", "bool")
    if _parse_bool(lb_path, "ADDITIVE", lb_add_decl[0]):
        raise Error(lb_path + ": override ADDITIVE must default to false")
    var lb_uniforms = _block(lb_path, lb_code, "struct", "Uniforms")
    var lb_taps = Int(_parse_u32(lb_path, "LAYER_BLUR_TAPS", _capture_once(lb_path, "Uniforms.taps", lb_uniforms, "taps: array<vec4<f32>, {}>,")[0]))
    var lb_fs = _block(lb_path, lb_code, "fn", "fs")
    var lb_mode_prefilter = _parse_u32(lb_path, "LAYER_BLUR_MODE_PREFILTER", _capture_once(lb_path, "layer_blur prefilter", lb_fs, "if (MODE == {}) { let lo =")[0])
    var lb_mode_reconstruct = _parse_u32(
        lb_path, "LAYER_BLUR_MODE_RECONSTRUCT",
        _capture_once(lb_path, "layer_blur reconstruct", lb_fs, "if (MODE == {}) { return sample_zero(p.xy * u.mapping.xy); }")[0],
    )

    # 5. backdrop_blur.wgsl
    var bb_path = dir + "/backdrop_blur.wgsl"
    var bb_code = _strip_comments(backdrop_blur)
    var bb_down = _block(bb_path, bb_code, "fn", "fs_down")
    var down = _capture_once(
        bb_path, "fs_down weights", bb_down,
        "return (d + e + i + j) * {} + (a + b + g + f) * {} + (b + c + h + g) * {} + (f + g + l + k) * {} + (g + h + m + l) * {};",
    )
    var bb_down_inner_lit = _parse_f32(bb_path, "BACKDROP_DOWN_INNER_WEIGHT", down[0])[1]
    for i in range(2, len(down)):
        if down[i] != down[1]:
            raise Error(bb_path + ": fs_down outer quadrant weights differ")
    var bb_down_outer_lit = _parse_f32(bb_path, "BACKDROP_DOWN_OUTER_WEIGHT", down[1])[1]
    var bb_up = _block(bb_path, bb_code, "fn", "fs_up")
    var bb_up_center_lit = _parse_f32(bb_path, "BACKDROP_UP_CENTER_WEIGHT", _capture_once(bb_path, "fs_up center", bb_up, "var c = s(uv) * {};")[0])[1]
    var bb_up_axial_lit = _parse_f32(bb_path, "BACKDROP_UP_AXIAL_WEIGHT", _capture_once(bb_path, "fs_up axial", bb_up, "s(uv - vec2<f32>(0.0, t.y))) * {};")[0])[1]
    var bb_up_div_lit = _parse_f32(bb_path, "BACKDROP_UP_DIVISOR", _capture_once(bb_path, "fs_up divisor", bb_up, "c /= {};")[0])[1]

    # 6. backdrop_composite.wgsl
    var bc_path = dir + "/backdrop_composite.wgsl"
    var bc_code = _strip_comments(backdrop_composite)
    var bc_in = _block(bc_path, bc_code, "struct", "In")
    var bc_v = _vertex_locs(bc_path, bc_in)
    if _require_location(bc_path, bc_v[0], bc_v[1], "rect") != attr_rect:
        raise Error(bc_path + ": rect location differs from base shader")
    if _require_location(bc_path, bc_v[0], bc_v[1], "radii") != attr_radii:
        raise Error(bc_path + ": radii location differs from base shader")
    if _require_location(bc_path, bc_v[0], bc_v[1], "fill") != attr_fill:
        raise Error(bc_path + ": fill location differs from base shader")
    if _require_location(bc_path, bc_v[0], bc_v[1], "clip") != attr_clip:
        raise Error(bc_path + ": clip location differs from base shader")
    if _require_location(bc_path, bc_v[0], bc_v[1], "fade") != attr_fade:
        raise Error(bc_path + ": fade location differs from base shader")
    var bc_vs = _block(bc_path, bc_code, "fn", "vs")
    var bc_grow_caps = _capture_once(
        bc_path, "backdrop_composite grow", bc_vs,
        "var lo = i.rect.xy - vec2<f32>({}); var hi = lo + (i.rect.zw + vec2<f32>({}));",
    )
    var bc_grow_pair = _parse_f32(bc_path, "BACKDROP_COMPOSITE_GROW", bc_grow_caps[0])
    var bc_grow = bc_grow_pair[0]
    var bc_grow_lit = bc_grow_pair[1]
    if _parse_f32(bc_path, "BACKDROP_COMPOSITE_GROW * 2", bc_grow_caps[1])[0] != bc_grow * 2.0:
        raise Error(bc_path + ": vertex grow and size expansion mismatch")

    # Emit the Rust text.
    var o = String()
    o += "//! Constants and ABI parameters derived from `" + dir + "/*.wgsl`.\n"
    o += "//!\n"
    o += "//! Checked in directly so clean builds compile zero WGSL parser code; `shader_consts_tests`\n"
    o += "//! parses `" + dir + "/*.wgsl` and enforces byte-for-byte parity in `cargo test -p rune-paint --lib`.\n"
    o += "\n"
    o += "#![forbid(unsafe_code)]\n"
    o += "#![allow(\n"
    o += "    clippy::excessive_precision,\n"
    o += "    reason = \"the checked-in constants keep the digits the WGSL source wrote\"\n"
    o += ")]\n"
    o += "\n"
    o += "pub const CONTINUOUS_K: f32 = " + continuous_k_lit + ";\n"
    o += "pub const CONTINUOUS_PI: f32 = " + continuous_pi_lit + ";\n"
    o += "pub const CONTINUOUS_POLY: [f32; 4] = [" + cp0 + ", " + cp1 + ", " + cp2 + ", " + cp3 + "];\n"
    o += "pub const CLIP_RADII_MIXED_TAG: u32 = 0x" + _hex(clip_radii_mixed_tag, 8) + ";\n"
    o += "pub const CLIP_RADII_COARSE_BIT: u32 = 0x" + _hex(clip_radii_coarse_bit, 8) + ";\n"
    o += "pub const CLIP_RADII_CONTINUOUS_BIT: u32 = 0x" + _hex(clip_radii_continuous_bit, 8) + ";\n"
    o += "pub const CLIP_RADII_FINE_STEP: f32 = " + clip_fine_lit + ";\n"
    o += "pub const CLIP_RADII_COARSE_STEP: f32 = " + clip_coarse_lit + ";\n"
    o += "pub const CLIP_RADII_LANE_MASK: u32 = 0x" + _hex(clip_radii_lane_mask, 1) + ";\n"
    o += "pub const CLIP_RADII_LANE_BITS: u32 = " + String(Int(clip_radii_lane_bits)) + ";\n"
    o += "pub const SHADOW_INSIDE: f32 = " + shadow_inside_lit + ";\n"
    o += "pub const PINNED_KIND: f32 = " + pinned_kind_lit + ";\n"
    o += "pub const PINNED_KIND_OFF_DECL: &str = " + _dbg(pinned[1]) + ";\n"
    o += "pub const FS_ENTRY_DECL: &str = " + _dbg(FS_ENTRY) + ";\n"
    o += "pub const ATTR_RECT_LOC: u32 = " + String(Int(attr_rect)) + ";\n"
    o += "pub const ATTR_RADII_LOC: u32 = " + String(Int(attr_radii)) + ";\n"
    o += "pub const ATTR_FILL_LOC: u32 = " + String(Int(attr_fill)) + ";\n"
    o += "pub const ATTR_BORDER_LOC: u32 = " + String(Int(attr_border)) + ";\n"
    o += "pub const ATTR_PARAMS_LOC: u32 = " + String(Int(attr_params)) + ";\n"
    o += "pub const ATTR_UV_LOC: u32 = " + String(Int(attr_uv)) + ";\n"
    o += "pub const ATTR_CLIP_LOC: u32 = " + String(Int(attr_clip)) + ";\n"
    o += "pub const ATTR_FADE_LOC: u32 = " + String(Int(attr_fade)) + ";\n"
    o += "pub const UBER_ATTR_COUNT: usize = " + String(uber_attr_count) + ";\n"
    o += "pub const KIND_RECT_U8: u8 = " + String(Int(kind_rect)) + ";\n"
    o += "pub const KIND_SHADOW_U8: u8 = " + String(Int(kind_shadow)) + ";\n"
    o += "pub const KIND_GLYPH_U8: u8 = " + String(Int(kind_glyph)) + ";\n"
    o += "pub const KIND_INSET_U8: u8 = " + String(Int(kind_inset)) + ";\n"
    o += "pub const KIND_GRADIENT_U8: u8 = " + String(Int(kind_gradient)) + ";\n"
    o += "pub const KIND_SEGMENT_U8: u8 = " + String(Int(kind_segment)) + ";\n"
    o += "pub const KIND_TRIANGLE_U8: u8 = " + String(Int(kind_triangle)) + ";\n"
    o += "pub const KIND_IMAGE_U8: u8 = " + String(Int(kind_image)) + ";\n"
    o += "pub const KIND_LAYER_U8: u8 = " + String(Int(kind_layer)) + ";\n"
    o += "pub const KIND_LAYER_END_U8: u8 = " + String(Int(kind_layer_end)) + ";\n"
    o += "pub const KIND_DASHED_U8: u8 = " + String(Int(kind_dashed)) + ";\n"
    o += "pub const KIND_RADIAL_U8: u8 = " + String(Int(kind_radial)) + ";\n"
    o += "pub const UBER_MAX_KIND_THRESHOLD: f32 = " + uber_max_kind_lit + ";\n"
    o += "pub const GROW_RECT_PAD: f32 = " + grow_rect_pad_lit + ";\n"
    o += "pub const GROW_RECT_SOFT: f32 = " + grow_rect_soft_lit + ";\n"
    o += "pub const GROW_SHADOW_SIGMA: f32 = " + grow_shadow_sigma_lit + ";\n"
    o += "pub const GROW_SHADOW_PAD: f32 = " + grow_shadow_pad_lit + ";\n"
    o += "pub const GROW_GLYPH: f32 = " + grow_glyph_lit + ";\n"
    o += "pub const GROW_FLAT: f32 = " + grow_flat_lit + ";\n"
    o += "pub const ERF_POLY: [f32; 3] = [" + erf0 + ", " + erf1 + ", " + erf2_c + "];\n"
    o += "pub const SHADOW_INSIDE_SIGMA: f32 = " + shadow_inside_sigma_lit + ";\n"
    o += "pub const SHADOW_WINDOW_SIGMA: f32 = " + shadow_window_sigma_lit + ";\n"
    o += "pub const SHADOW_SAMPLES: usize = " + String(shadow_samples) + ";\n"
    o += "pub const SHADOW_MIN_SIGMA: f32 = " + shadow_min_sigma_lit + ";\n"
    o += "pub const SEGMENT_MIN_LEN: f32 = " + seg_min_len_lit + ";\n"
    o += "pub const EDGE_EPSILON: f32 = " + edge_eps_lit + ";\n"
    o += "pub const TRIANGLE_AA_AB: u32 = " + String(Int(tri_aa[0])) + ";\n"
    o += "pub const TRIANGLE_AA_BC: u32 = " + String(Int(tri_aa[1])) + ";\n"
    o += "pub const TRIANGLE_AA_CA: u32 = " + String(Int(tri_aa[2])) + ";\n"
    o += "pub const QUARTER_TURN: f32 = " + quarter_turn_lit + ";\n"
    o += "pub const DASH_MIN_TOTAL: f32 = " + dash_min_total_lit + ";\n"
    o += "pub const SOFT_MIN: f32 = " + soft_min_lit + ";\n"
    o += "pub const OPACITY_EPSILON: f32 = " + opacity_eps_lit + ";\n"
    o += "pub const OPAQUE_HIDE_THRESHOLD: f32 = " + opaque_hide_lit + ";\n"
    o += "pub const LAYER_ADDITIVE_PARAM: f32 = " + layer_additive_lit + ";\n"
    o += "pub const INSET_SHARP_SIGMA: f32 = " + inset_sharp_lit + ";\n"
    o += "pub const RADIAL_OPEN_THRESHOLD: f32 = " + radial_open_thr_lit + ";\n"
    o += "pub const RADIAL_OPEN_OFFSET: f32 = " + radial_open_off_lit + ";\n"
    o += "pub const RADIAL_STOP_EPSILON: f32 = " + radial_stop_eps_lit + ";\n"
    o += "pub const FLAG_ON_THRESHOLD: f32 = " + flag_on_lit + ";\n"
    o += "pub const IMAGE_FLAG_PREMULTIPLIED: u32 = " + String(Int(image_flag_premul)) + ";\n"
    o += "pub const IMAGE_FLAG_TINT: u32 = " + String(Int(image_flag_tint)) + ";\n"
    o += "pub const IMAGE_FLAG_NEAREST: u32 = " + String(Int(image_flag_nearest)) + ";\n"
    o += "pub const IMAGE_FLAG_DISPLAY_P3: u32 = " + String(Int(image_flag_display_p3)) + ";\n"
    o += "pub const IMAGE_FLAG_LINEAR: u32 = " + String(Int(image_flag_linear)) + ";\n"
    o += "pub const IMAGE_FLAG_BT2020: u32 = " + String(Int(image_flag_bt2020)) + ";\n"
    o += "pub const IMAGE_FLAG_INVERT: u32 = " + String(Int(image_flag_invert)) + ";\n"
    o += "pub const IMAGE_FLAG_OPAQUE: u32 = " + String(Int(image_flag_opaque)) + ";\n"
    o += "pub const IMAGE_WRAP_EXTEND: u32 = " + String(Int(image_wrap_extend)) + ";\n"
    o += "pub const IMAGE_WRAP_REPEAT: u32 = " + String(Int(image_wrap_repeat)) + ";\n"
    o += "pub const IMAGE_WRAP_MIRROR: u32 = " + String(Int(image_wrap_mirror)) + ";\n"
    o += "pub const OUTLINE_HINT_REACH: f32 = " + outline_hint_lit + ";\n"
    o += "pub const OUTLINE_SUBPIXEL: bool = " + _bool_str(outline_subpixel) + ";\n"
    o += "pub const OUTLINE_SUBPIXEL_OFF_DECL: &str = " + _dbg(outline_subpixel_decl[1]) + ";\n"
    o += "pub const OUTLINE_TEX_WIDTH: u32 = " + String(Int(outline_tex_width)) + ";\n"
    o += "pub const OUTLINE_MODE_SLUG: u32 = " + String(Int(outline_mode_slug)) + ";\n"
    o += "pub const OUTLINE_MODE_RGB: u32 = " + String(Int(outline_mode_rgb)) + ";\n"
    o += "pub const OUTLINE_MODE_BGR: u32 = " + String(Int(outline_mode_bgr)) + ";\n"
    o += "pub const OUTLINE_MODE_SUBPIXEL_MASK: u32 = " + String(Int(outline_mode_subpixel_mask)) + ";\n"
    o += "pub const OUTLINE_SUBPIXEL_STRIDE: f32 = " + outline_stride_lit + ";\n"
    o += "pub const LAYER_BLUR_TAPS: usize = " + String(lb_taps) + ";\n"
    o += "pub const LAYER_BLUR_OVERRIDE_MODE: &str = \"MODE\";\n"
    o += "pub const LAYER_BLUR_OVERRIDE_ADDITIVE: &str = \"ADDITIVE\";\n"
    o += "pub const LAYER_BLUR_MODE_BLUR: u32 = " + String(Int(lb_mode_blur)) + ";\n"
    o += "pub const LAYER_BLUR_MODE_PREFILTER: u32 = " + String(Int(lb_mode_prefilter)) + ";\n"
    o += "pub const LAYER_BLUR_MODE_RECONSTRUCT: u32 = " + String(Int(lb_mode_reconstruct)) + ";\n"
    o += "pub const BACKDROP_DOWN_INNER_WEIGHT: f32 = " + bb_down_inner_lit + ";\n"
    o += "pub const BACKDROP_DOWN_OUTER_WEIGHT: f32 = " + bb_down_outer_lit + ";\n"
    o += "pub const BACKDROP_UP_CENTER_WEIGHT: f32 = " + bb_up_center_lit + ";\n"
    o += "pub const BACKDROP_UP_AXIAL_WEIGHT: f32 = " + bb_up_axial_lit + ";\n"
    o += "pub const BACKDROP_UP_DIVISOR: f32 = " + bb_up_div_lit + ";\n"
    o += "pub const BACKDROP_COMPOSITE_GROW: f32 = " + bc_grow_lit + ";\n"
    return o^
