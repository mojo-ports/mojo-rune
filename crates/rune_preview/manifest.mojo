# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/manifest.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Versioned manifest schema, bounds checks, canonical security policy, content-addressed hashing.

Upstream `PreviewManifest::validate` and `from_json_str` live in validate.rs (143.8) and the
codec (143.9); they are not ported here. The `invalid()` error helper is only used by `parse`
functions, which raise `Error` directly. Rust `Option<T>` is `Optional[T]`."""
from std.collections import Optional
from rune_preview.blake3 import hash_hex


comptime SCHEMA_VERSION: UInt32 = 1
comptime FORMAT_ID: StaticString = "rune.story.preview.bundle"
comptime JSPI_MIN_BROWSERS: StaticString = "Chrome/Edge 137+, Firefox 153+, Safari/iOS 27+"
comptime MAX_MANIFEST_BYTES: Int = 2 * 1024 * 1024
comptime MAX_VIEWPORTS: Int = 16
comptime MAX_ASSETS: Int = 256
comptime MAX_ACTIONS: Int = 512
comptime MAX_SAMPLE_CHANGES: Int = 12
comptime MAX_NOTES: Int = 64
comptime MAX_RECOMMENDED_HEADERS: Int = 32
comptime MAX_SINGLE_ASSET_BYTES: UInt64 = 64 * 1024 * 1024
comptime MAX_TOTAL_BUNDLE_BYTES: UInt64 = 128 * 1024 * 1024
comptime MAX_TEXT_FIELD_BYTES: Int = 4096
comptime MAX_ASSET_FILENAME_BYTES: Int = 128
comptime MAX_ASSET_PATH_BYTES: Int = 256
comptime MAX_ASSET_DEPTH: Int = 12
comptime RECOMMENDED_INTERACTIVE_WARN_BYTES: UInt64 = 2 * 1024 * 1024
comptime HASH_PREFIX_LEN: Int = 16


def _sub(s: String, start: Int, end: Int) -> String:
    """Byte range [start, end) of `s`; callers pass ASCII-delimited boundaries only."""
    return String(unsafe_from_utf8=s.as_bytes()[start:end])


def _is_lower(b: UInt8) -> Bool:
    return b >= 97 and b <= 122


def _is_upper(b: UInt8) -> Bool:
    return b >= 65 and b <= 90


def _is_digit(b: UInt8) -> Bool:
    return b >= 48 and b <= 57


def _is_alnum(b: UInt8) -> Bool:
    return _is_lower(b) or _is_upper(b) or _is_digit(b)


def _is_hex(b: UInt8) -> Bool:
    return _is_digit(b) or (b >= 97 and b <= 102) or (b >= 65 and b <= 70)


def _to_lower(b: UInt8) -> UInt8:
    if _is_upper(b):
        return b + 32
    return b


def _split_on(s: String, sep: UInt8) -> List[String]:
    """Rust `str::split(char)`: keeps empty pieces; "" yields one empty piece."""
    var out = List[String]()
    var b = s.as_bytes()
    var start = 0
    for i in range(len(b)):
        if b[i] == sep:
            out.append(_sub(s, start, i))
            start = i + 1
    out.append(_sub(s, start, len(b)))
    return out^


def _lower_ascii(s: String) -> String:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(_to_lower(b))
    return String(unsafe_from_utf8=Span(out))


def _eq_ignore_case(a: String, b: String) -> Bool:
    return _lower_ascii(a) == _lower_ascii(b)


def content_hash(data: Span[mut=False, UInt8, _]) -> String:
    """Canonical 64-character lowercase hex `blake3` digest of `data`."""
    return hash_hex(data)


def is_valid_blake3_hex(digest: String) -> Bool:
    """True when `digest` is 64 lowercase ASCII hex characters."""
    if len(digest.as_bytes()) != 64:
        return False
    for b in digest.as_bytes():
        if not (_is_digit(b) or (b >= 97 and b <= 102)):
            return False
    return True


def sanitize_slug(raw: String) -> String:
    """Bounded lowercase ASCII kebab-case slug (at most 48 bytes), "item" when empty or reserved."""
    comptime MAX_LEN = 48
    var out = List[UInt8]()
    var prev_dash = True
    for b in raw.as_bytes():
        if len(out) >= MAX_LEN:
            break
        if _is_alnum(b):
            out.append(_to_lower(b))
            prev_dash = False
        elif not prev_dash:
            out.append(45)
            prev_dash = True
    while len(out) > 0 and out[len(out) - 1] == 45:
        _ = out.pop()
    var s = String(unsafe_from_utf8=Span(out))
    if len(out) == 0 or is_windows_reserved_device_name(s):
        return "item"
    return s


def sanitize_ext(raw: String) -> String:
    """Lowercase ASCII alphanumerics of a file extension (at most 12 characters)."""
    var trimmed = raw.strip()
    var start = 0
    var tb = trimmed.as_bytes()
    while start < len(tb) and tb[start] == 46:
        start += 1
    var out = List[UInt8]()
    for i in range(start, len(tb)):
        if len(out) >= 12:
            break
        if _is_alnum(tb[i]):
            out.append(_to_lower(tb[i]))
    return String(unsafe_from_utf8=Span(out))


def is_windows_reserved_device_name(seg: String) -> Bool:
    """True when the stem before the first '.' is con/prn/aux/nul or com1-9/lpt1-9 (any case)."""
    var stem = _split_on(seg, 46)[0]
    var b = stem.as_bytes()
    if len(b) == 3:
        return (
            _eq_ignore_case(stem, "con")
            or _eq_ignore_case(stem, "prn")
            or _eq_ignore_case(stem, "aux")
            or _eq_ignore_case(stem, "nul")
        )
    if len(b) == 4:
        var head = _sub(stem, 0, 3)
        return (b[3] >= 49 and b[3] <= 57) and (
            _eq_ignore_case(head, "com") or _eq_ignore_case(head, "lpt")
        )
    return False


def is_safe_path_segment(seg: String, allow_upper: Bool) -> Bool:
    """One relative path segment: no '.'/'..' edges, no reserved names, [a-z0-9._-] (+A-Z if allowed)."""
    var b = seg.as_bytes()
    if (
        len(b) == 0
        or len(b) > MAX_ASSET_FILENAME_BYTES
        or b[0] == 46
        or b[len(b) - 1] == 46
        or ".." in seg
        or is_windows_reserved_device_name(seg)
    ):
        return False
    for c in b:
        var ok = (
            _is_lower(c)
            or (allow_upper and _is_upper(c))
            or _is_digit(c)
            or c == 45
            or c == 95
            or c == 46
        )
        if not ok:
            return False
    return True


def _is_safe_segments(rel: String, total_len: Int, max_segments: Int, upper_first: Bool) -> Bool:
    """Rejects empty, over-long, absolute, trailing-slash, backslash and '//' paths, then checks
    at most `max_segments` segments (uppercase in the first only with `upper_first`)."""
    if (
        len(rel.as_bytes()) == 0
        or total_len > MAX_ASSET_PATH_BYTES
        or rel.startswith("/")
        or rel.endswith("/")
        or "\\" in rel
        or "//" in rel
    ):
        return False
    var parts = _split_on(rel, 47)
    for i in range(len(parts)):
        if i >= max_segments or not is_safe_path_segment(parts[i], upper_first or i > 0):
            return False
    return True


def is_safe_relative_subpath(rel: String, max_segments: Int) -> Bool:
    """Normalized POSIX subpath beneath a content-addressed directory under `assets/`."""
    return _is_safe_segments(rel, len(rel.as_bytes()), max_segments, True)


def hex_prefix(digest: String) -> String:
    """Lowercase hex prefix of length HASH_PREFIX_LEN, zero-padded when the digest is short."""
    var out = List[UInt8]()
    for b in digest.as_bytes():
        if len(out) >= HASH_PREFIX_LEN:
            break
        if _is_hex(b):
            out.append(_to_lower(b))
    while len(out) < HASH_PREFIX_LEN:
        out.append(48)
    return String(unsafe_from_utf8=Span(out))


def hashed_asset_rel_path(digest: String, slug: String, ext: String) -> String:
    """Flat content-addressed path `assets/<hash16>-<slug>[.<ext>]`."""
    var prefix = hex_prefix(digest)
    var clean_slug = sanitize_slug(slug)
    var clean_ext = sanitize_ext(ext)
    if len(clean_ext.as_bytes()) == 0:
        return "assets/" + prefix + "-" + clean_slug
    return "assets/" + prefix + "-" + clean_slug + "." + clean_ext


def is_safe_relative_asset_path(path: String) -> Bool:
    """Safe relative reference under `assets/` (flat hashed files or bounded nested trees)."""
    if not path.startswith("assets/"):
        return False
    var rest = _sub(path, 7, len(path.as_bytes()))
    return _is_safe_segments(rest, len(path.as_bytes()), MAX_ASSET_DEPTH, False)


struct SecurityPolicy(Copyable, Movable):
    var meta_csp: String
    var frame_csp: String
    var iframe_sandbox: String
    var referrer_policy: String
    var recommended_headers: List[Tuple[String, String]]
    var origin_isolation_note: String

    def __init__(
        out self,
        var meta_csp: String,
        var frame_csp: String,
        var iframe_sandbox: String,
        var referrer_policy: String,
        var recommended_headers: List[Tuple[String, String]],
        var origin_isolation_note: String,
    ):
        self.meta_csp = meta_csp^
        self.frame_csp = frame_csp^
        self.iframe_sandbox = iframe_sandbox^
        self.referrer_policy = referrer_policy^
        self.recommended_headers = recommended_headers^
        self.origin_isolation_note = origin_isolation_note^


def canonical_security_policy(has_interactive: Bool) -> SecurityPolicy:
    """Canonical CSP, iframe sandbox, referrer policy and recommended isolation headers."""
    var frame = (
        "default-src 'none'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; "
        "form-action 'none'"
    )
    var live = (
        "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' "
        "'unsafe-inline'; img-src 'self' blob: data:; font-src 'self'; frame-src 'self'; "
        "connect-src 'self'; base-uri 'none'; form-action 'none'"
    )
    var static_csp = (
        "default-src 'none'; style-src 'self'; img-src 'self'; font-src 'self'; frame-src 'self'; "
        "base-uri 'none'; form-action 'none'"
    )
    var meta = live if has_interactive else static_csp
    var page_header_csp = meta + "; frame-ancestors 'none'"
    var frame_header_csp = frame + "; frame-ancestors 'self'"
    var headers = List[Tuple[String, String]]()
    headers.append(("Content-Security-Policy (index.html)", page_header_csp))
    headers.append(("Content-Security-Policy (assets/*-frame-*.html)", frame_header_csp))
    headers.append(("Referrer-Policy", "no-referrer"))
    headers.append(("X-Content-Type-Options", "nosniff"))
    headers.append(("Cross-Origin-Opener-Policy", "same-origin"))
    headers.append(("Cross-Origin-Resource-Policy", "same-origin"))
    headers.append(("Permissions-Policy", "camera=(), microphone=(), geolocation=()"))
    headers.append(("Cache-Control (assets/*)", "public, max-age=31536000, immutable"))
    headers.append(("Cache-Control (index.html, manifest.json)", "no-cache"))
    var note = (
        "Host shared PR preview bundles on a dedicated sandbox origin separate from application "
        "cookies, storage, and API credentials. Static snapshots render exclusively inside opaque "
        "sandboxed iframes (sandbox=\"\") with scripts and external network requests blocked. "
        "Apply the scoped Content-Security-Policy headers separately: index.html uses "
        "frame-ancestors 'none' (and style-src 'self' when static-only), while "
        "assets/*-frame-*.html uses style-src 'unsafe-inline' and frame-ancestors 'self' so "
        "embedded snapshot frames render their inlined stylesheet."
    )
    return SecurityPolicy(meta, frame, "", "no-referrer", headers^, note)


enum PreviewTheme(Copyable, ImplicitlyCopyable):
    """Color theme recorded for a deterministic story capture."""

    case Dark
    case Light

    def as_str(self) -> String:
        match self:
            case PreviewTheme.Dark:
                return "dark"
            case PreviewTheme.Light:
                return "light"

    @staticmethod
    def parse(raw: String) raises -> PreviewTheme:
        if raw == "dark":
            return PreviewTheme.Dark
        if raw == "light":
            return PreviewTheme.Light
        raise Error("invalid theme '" + raw + "'; expected 'dark' or 'light'")


enum AssetRole(Copyable, ImplicitlyCopyable):
    """Logical role of a content-addressed asset inside `assets/`."""

    case ChromeCss
    case HeadHtml
    case HeadCss
    case BaselineHtml
    case BaselineCss
    case StillImage
    case Font
    case InteractiveLoader
    case InteractiveGlue
    case InteractiveWasm
    case InteractiveSupport

    def as_str(self) -> String:
        match self:
            case AssetRole.ChromeCss:
                return "chrome_css"
            case AssetRole.HeadHtml:
                return "head_html"
            case AssetRole.HeadCss:
                return "head_css"
            case AssetRole.BaselineHtml:
                return "baseline_html"
            case AssetRole.BaselineCss:
                return "baseline_css"
            case AssetRole.StillImage:
                return "still_image"
            case AssetRole.Font:
                return "font"
            case AssetRole.InteractiveLoader:
                return "interactive_loader"
            case AssetRole.InteractiveGlue:
                return "interactive_glue"
            case AssetRole.InteractiveWasm:
                return "interactive_wasm"
            case AssetRole.InteractiveSupport:
                return "interactive_support"

    @staticmethod
    def parse(raw: String) raises -> AssetRole:
        for role in all_asset_roles():
            if role.as_str() == raw:
                return role
        raise Error("unknown asset role '" + raw + "'")

    def is_on_demand_interactive(self) -> Bool:
        """True when the asset downloads only after the reviewer clicks "Try interactive"."""
        match self:
            case AssetRole.InteractiveGlue:
                return True
            case AssetRole.InteractiveWasm:
                return True
            case AssetRole.InteractiveSupport:
                return True
            case _:
                return False


def all_asset_roles() -> List[AssetRole]:
    """Every role in declaration order (the wire-name table of upstream `AssetRole::NAMES`)."""
    var out = List[AssetRole]()
    out.append(AssetRole.ChromeCss)
    out.append(AssetRole.HeadHtml)
    out.append(AssetRole.HeadCss)
    out.append(AssetRole.BaselineHtml)
    out.append(AssetRole.BaselineCss)
    out.append(AssetRole.StillImage)
    out.append(AssetRole.Font)
    out.append(AssetRole.InteractiveLoader)
    out.append(AssetRole.InteractiveGlue)
    out.append(AssetRole.InteractiveWasm)
    out.append(AssetRole.InteractiveSupport)
    return out^


@fieldwise_init
struct HashedAsset(Copyable, Movable):
    """Content-addressed asset entry stored under `assets/`."""

    var path: String
    var blake3: String
    var bytes: UInt64
    var media_type: String
    var role: AssetRole


@fieldwise_init
struct GitMetadata(Copyable, Movable):
    """Git metadata comparing baseline and head revisions (informational only)."""

    var baseline_rev: Optional[String]
    var head_rev: Optional[String]
    var baseline_ref: Optional[String]
    var head_ref: Optional[String]

    @staticmethod
    def empty() -> GitMetadata:
        return GitMetadata(None, None, None, None)


@fieldwise_init
struct ScenarioMetadata(Copyable, Movable):
    """Deterministic scenario identity declared for baseline and head captures."""

    var story: String
    var title: String
    var variant: Optional[String]
    var fixture_id: String
    var font_pack_id: String
    var seed: UInt64
    var virtual_clock: String
    var theme: PreviewTheme
    var scale: Float32
    var height_px: UInt32
    var git: GitMetadata


@fieldwise_init
struct ActionStep(Copyable, Movable):
    """One step in a declared scripted action sequence attached to the bundle."""

    var index: Int
    var t_secs: Float64
    var kind: String
    var target: Optional[String]
    var detail: Optional[String]


@fieldwise_init
struct ViewportAssets(Copyable, Movable):
    """Content-addressed static snapshot assets for one logical viewport width."""

    var width_px: UInt32
    var height_px: UInt32
    var head_html: String
    var head_css: String
    var head_still: Optional[String]
    var baseline_html: Optional[String]
    var baseline_css: Optional[String]
    var baseline_still: Optional[String]
    var head_nodes: Int
    var baseline_nodes: Optional[Int]
    var omitted_input_nodes: Int
    var omitted_secure_nodes: Int


@fieldwise_init
struct ViewportDiffStats(Copyable, Movable):
    """Per-viewport static diff statistics between baseline and head captures."""

    var width_px: UInt32
    var head_nodes: Int
    var baseline_nodes: Int
    var node_delta: Int64
    var head_html_bytes: UInt64
    var baseline_html_bytes: UInt64
    var html_byte_delta: Int64
    var head_css_bytes: UInt64
    var baseline_css_bytes: UInt64
    var css_byte_delta: Int64
    var html_identical: Bool
    var css_identical: Bool
    var added_lines: Int
    var removed_lines: Int
    var text_added: Int
    var text_removed: Int
    var sample_changes: List[String]


@fieldwise_init
struct BundleDiffSummary(Copyable, Movable):
    """Bundle-wide diff and transfer-size summary (static cold load vs interactive size)."""

    var has_baseline: Bool
    var identical_viewports: Int
    var changed_viewports: Int
    var reused_asset_count: Int
    var reused_asset_bytes: UInt64
    var static_transfer_bytes: UInt64
    var interactive_transfer_bytes: UInt64
    var viewports: List[ViewportDiffStats]


@fieldwise_init
struct HandoffMeasurement(Copyable, Movable):
    """Optional measured visual handoff metrics for one (story, viewport, font_pack) tuple."""

    var viewport_width_px: UInt32
    var font_pack_id: String
    var visual_displacement_px: Optional[Float64]
    var browser_cls: Optional[Float64]
    var first_present_ms: Optional[Float64]
    var note: String


@fieldwise_init
struct CapabilitiesSpec(Copyable, Movable):
    """Explicit capability flags describing what a reviewer's browser needs for this bundle."""

    var static_no_js: Bool
    var baseline_comparison: Bool
    var interactive_available: Bool
    var requires_network: Bool
    var requires_credentials: Bool
    var requires_jspi: Bool
    var requires_webgpu: Bool
    var supports_webgl2: Bool
    var multi_window: Bool
    var jspi_min_browsers: String


@fieldwise_init
struct InteractiveSpec(Copyable, Movable):
    """Optional standalone interactive story build, loaded only on explicit reviewer activation."""

    var entry_js: String
    var wasm_asset: String
    var loader_js: String
    var total_bytes: UInt64
    var requires_jspi: Bool
    var requires_webgpu: Bool
    var supports_webgl2: Bool
    var oversized_warning: Bool
    var mount_id: String


@fieldwise_init
struct PreviewManifest(Copyable, Movable):
    """Top-level versioned manifest (`manifest.json`) for a story preview bundle."""

    var format: String
    var schema_version: UInt32
    var scenario: ScenarioMetadata
    var viewport_widths: List[UInt32]
    var viewports: List[ViewportAssets]
    var actions: List[ActionStep]
    var diff: BundleDiffSummary
    var handoff: List[HandoffMeasurement]
    var capabilities: CapabilitiesSpec
    var interactive: Optional[InteractiveSpec]
    var security: SecurityPolicy
    var chrome_css: String
    var assets: List[HashedAsset]
    var notes: List[String]
