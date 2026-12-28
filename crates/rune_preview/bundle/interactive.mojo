# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/bundle/interactive.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Content-addressed insertion of an interactive `wasm-bindgen` story build into a preview bundle.

Upstream interactive.rs imports `NamedBytes`, `InteractiveInput`, `is_svg_asset` and
`split_name_ext` from its parent bundle.rs, which imports this module. Mojo has no cyclic
imports, so those input types and helpers live here and bundle/mod.mojo imports them.
"""
from rune_preview.assets import render_interactive_loader_js
from rune_preview.bundle.pool import AssetPool
from rune_preview.manifest import (
    AssetRole,
    InteractiveSpec,
    MAX_ASSET_DEPTH,
    RECOMMENDED_INTERACTIVE_WARN_BYTES,
    content_hash,
    hex_prefix,
    is_safe_relative_subpath,
)
from rune_preview.sanitize.mod import validate_svg_still
from rune_preview.validate import debug_str


struct NamedBytes(Copyable, Movable):
    """Named raw asset bytes supplied to `build_bundle`."""

    var name: String
    var media_type: String
    var bytes: List[UInt8]

    def __init__(out self, var name: String, var media_type: String, var bytes: List[UInt8]):
        self.name = name^
        self.media_type = media_type^
        self.bytes = bytes^


struct InteractiveInput(Copyable, Movable):
    """Optional standalone interactive story web build attached for on-demand activation."""

    var entry_js: NamedBytes
    var wasm: NamedBytes
    var support_files: List[NamedBytes]
    var requires_jspi: Bool
    var requires_webgpu: Bool
    var supports_webgl2: Bool

    def __init__(
        out self,
        var entry_js: NamedBytes,
        var wasm: NamedBytes,
        var support_files: List[NamedBytes],
        requires_jspi: Bool,
        requires_webgpu: Bool,
        supports_webgl2: Bool,
    ):
        self.entry_js = entry_js^
        self.wasm = wasm^
        self.support_files = support_files^
        self.requires_jspi = requires_jspi
        self.requires_webgpu = requires_webgpu
        self.supports_webgl2 = supports_webgl2


def _bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _sub(s: String, start: Int, end: Int) -> String:
    var out = List[UInt8]()
    var bytes = s.as_bytes()
    for i in range(start, end):
        out.append(bytes[i])
    return String(unsafe_from_utf8=Span(out))


def _lower_ascii_byte(b: UInt8) -> UInt8:
    if b >= 65 and b <= 90:
        return b + 32
    return b


def is_svg_asset(media_type: String, ext: String) -> Bool:
    """True when the extension is `svg` or the media type contains `svg` (ASCII case-insensitive)."""
    if _eq_ci(ext, "svg"):
        return True
    var mt = media_type.as_bytes()
    var n = len(mt)
    var i = 0
    while i + 3 <= n:
        if (
            _lower_ascii_byte(mt[i]) == 115
            and _lower_ascii_byte(mt[i + 1]) == 118
            and _lower_ascii_byte(mt[i + 2]) == 103
        ):
            return True
        i += 1
    return False


def _eq_ci(a: String, b: String) -> Bool:
    var x = a.as_bytes()
    var y = b.as_bytes()
    if len(x) != len(y):
        return False
    for i in range(len(x)):
        if _lower_ascii_byte(x[i]) != _lower_ascii_byte(y[i]):
            return False
    return True


def split_name_ext(raw: String, fallback_stem: String, fallback_ext: String) -> Tuple[String, String]:
    """Stem and extension of the last path segment of `raw` (upstream `split_name_ext`)."""
    var bytes = raw.as_bytes()
    var start = 0
    for i in range(len(bytes)):
        if bytes[i] == 47 or bytes[i] == 92:
            start = i + 1
    var base = _sub(raw, start, len(bytes))
    var dot = -1
    var bb = base.as_bytes()
    for i in range(len(bb)):
        if bb[i] == 46:
            dot = i
    if dot > 0 and dot + 1 < len(bb):
        return (_sub(base, 0, dot), _sub(base, dot + 1, len(bb)))
    if len(bb) > 0:
        return (base, fallback_ext)
    return (fallback_stem, fallback_ext)


def _normalize_interactive_rel(raw: String, max_segments: Int) raises -> String:
    for b in raw.as_bytes():
        if b == 92:
            raise Error(
                "interactive asset relative path must use '/' separators: " + debug_str(raw)
            )
    var trimmed = raw
    if raw.startswith("./"):
        trimmed = _sub(raw, 2, len(raw.as_bytes()))
    if not is_safe_relative_subpath(trimmed, max_segments):
        raise Error("unsafe interactive asset relative path " + debug_str(raw))
    return trimmed


def _bytes_lt(a: List[UInt8], b: List[UInt8]) -> Bool:
    var n = min(len(a), len(b))
    for i in range(n):
        if a[i] != b[i]:
            return a[i] < b[i]
    return len(a) < len(b)


def _u64_le(mut buf: List[UInt8], v: UInt64):
    for k in range(8):
        buf.append(UInt8((v >> UInt64(8 * k)) & 0xFF))


def insert_interactive_tree(mut pool: AssetPool, var inter: InteractiveInput) raises -> InteractiveSpec:
    """Inserts an interactive `wasm-bindgen` artifact tree under one content-addressed root
    `assets/<tree-hash>-interactive/...`, preserving nested relative paths so relative ES module
    imports resolve intact."""
    var loader_text = render_interactive_loader_js()
    var loader_js = pool.insert(
        AssetRole.InteractiveLoader,
        "preview-loader",
        "js",
        "text/javascript; charset=utf-8",
        _bytes_of(loader_text),
    )

    # One segment is used by `<tree-hash>-interactive` directly beneath `assets/`.
    var max_sub_depth = MAX_ASSET_DEPTH - 1
    var entry_rel = _normalize_interactive_rel(inter.entry_js.name, max_sub_depth)
    var wasm_rel = _normalize_interactive_rel(inter.wasm.name, max_sub_depth)
    var support_rel = List[String]()
    var normalized_support = List[NamedBytes]()
    for file in inter.support_files:
        var rel = _normalize_interactive_rel(file.name, max_sub_depth)
        if is_svg_asset(file.media_type, split_name_ext(rel, "asset", "")[1]):
            validate_svg_still(Span(file.bytes))
        support_rel.append(rel)
        normalized_support.append(file.copy())

    # Stable sort of the support entries by (relative path, name, bytes), insertion order.
    for i in range(1, len(normalized_support)):
        var j = i
        while j > 0 and _support_lt(support_rel[j], normalized_support[j], support_rel[j - 1], normalized_support[j - 1]):
            support_rel.swap_elements(j, j - 1)
            normalized_support.swap_elements(j, j - 1)
            j -= 1

    # Digest over the sorted (relative path, bytes) pairs, each framed by its u64 LE length.
    var pairs_rel = List[String]()
    var pairs_bytes = List[List[UInt8]]()
    pairs_rel.append(entry_rel)
    pairs_bytes.append(inter.entry_js.bytes.copy())
    pairs_rel.append(wasm_rel)
    pairs_bytes.append(inter.wasm.bytes.copy())
    for k in range(len(normalized_support)):
        pairs_rel.append(support_rel[k])
        pairs_bytes.append(normalized_support[k].bytes.copy())
    var order = List[Int]()
    for k in range(len(pairs_rel)):
        var pos = len(order)
        for m in range(len(order)):
            var o = order[m]
            if _pair_lt(pairs_rel[k], pairs_bytes[k], pairs_rel[o], pairs_bytes[o]):
                pos = m
                break
        order.insert(pos, k)

    var framed = List[UInt8]()
    for k in order:
        var rel_bytes = _bytes_of(pairs_rel[k])
        _u64_le(framed, UInt64(len(rel_bytes)))
        framed.extend(rel_bytes.copy())
        _u64_le(framed, UInt64(len(pairs_bytes[k])))
        framed.extend(pairs_bytes[k].copy())
    var tree_root = "assets/" + hex_prefix(content_hash(Span(framed))) + "-interactive"

    var inter_bytes: UInt64 = 0
    inter_bytes = _checked_add_len(inter_bytes, len(inter.wasm.bytes))
    var wasm_asset = pool.insert_exact(
        AssetRole.InteractiveWasm,
        tree_root + "/" + wasm_rel,
        inter.wasm.media_type,
        inter.wasm.bytes.copy(),
    )
    inter_bytes = _checked_add_len(inter_bytes, len(inter.entry_js.bytes))
    var entry_js = pool.insert_exact(
        AssetRole.InteractiveGlue,
        tree_root + "/" + entry_rel,
        inter.entry_js.media_type,
        inter.entry_js.bytes.copy(),
    )
    for k in range(len(normalized_support)):
        inter_bytes = _checked_add_len(inter_bytes, len(normalized_support[k].bytes))
        _ = pool.insert_exact(
            AssetRole.InteractiveSupport,
            tree_root + "/" + support_rel[k],
            normalized_support[k].media_type,
            normalized_support[k].bytes.copy(),
        )

    return InteractiveSpec(
        entry_js,
        wasm_asset,
        loader_js,
        inter_bytes,
        inter.requires_jspi,
        inter.requires_webgpu,
        inter.supports_webgl2,
        inter_bytes > RECOMMENDED_INTERACTIVE_WARN_BYTES,
        "rune-interactive-stage",
    )


def _pair_lt(ra: String, ba: List[UInt8], rb: String, bb: List[UInt8]) -> Bool:
    if ra != rb:
        return ra < rb
    return _bytes_lt(ba, bb)


def _support_lt(ra: String, na: NamedBytes, rb: String, nb: NamedBytes) -> Bool:
    if ra != rb:
        return ra < rb
    if na.name != nb.name:
        return na.name < nb.name
    return _bytes_lt(na.bytes, nb.bytes)


def _checked_add_len(acc: UInt64, length: Int) raises -> UInt64:
    var add = UInt64(length)
    if add > 0xFFFFFFFFFFFFFFFF - acc:
        raise Error("interactive payload byte size overflowed u64")
    return acc + add
