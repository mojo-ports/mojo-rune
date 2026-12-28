# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/validate.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Structural, bounds, capability, path-safety, and canonical security validation for PreviewManifest.

Upstream `impl PreviewManifest { pub fn validate }` becomes the free function `validate_manifest`
(Mojo has no inherent impls across modules). Failures raise `Error` with the upstream message text.
Rust `{:?}` on a string is `debug_str`; Rust `{}` on a float is `_fmt_f64`, which matches Rust
Display for integral values and for shortest-repr decimals (the only values the golden uses).
Trim and whitespace follow ASCII only (Rust `trim` also strips Unicode White_Space).
Usize counters are `Int`; their checked adds are plain adds (counts are bounded by the caps).
"""
from std.collections import Optional, Set
from std.math import floor, isfinite
from rune_preview.manifest import (
    FORMAT_ID,
    MAX_ACTIONS,
    MAX_ASSETS,
    MAX_NOTES,
    MAX_RECOMMENDED_HEADERS,
    MAX_SAMPLE_CHANGES,
    MAX_SINGLE_ASSET_BYTES,
    MAX_TEXT_FIELD_BYTES,
    MAX_TOTAL_BUNDLE_BYTES,
    MAX_VIEWPORTS,
    PreviewManifest,
    SCHEMA_VERSION,
    canonical_security_policy,
    is_safe_relative_asset_path,
    is_valid_blake3_hex,
)


def _lower(s: String) -> String:
    """ASCII lower-case fold (Rust `to_ascii_lowercase`)."""
    var out = List[UInt8]()
    for b in s.as_bytes():
        if b >= 65 and b <= 90:
            out.append(b + 32)
        else:
            out.append(b)
    return String(unsafe_from_utf8=Span(out))


def _has_upper(s: String) -> Bool:
    for b in s.as_bytes():
        if b >= 65 and b <= 90:
            return True
    return False


def _is_blank(s: String) -> Bool:
    """True when every byte is ASCII whitespace (Rust `trim().is_empty()`, ASCII subset)."""
    for b in s.as_bytes():
        if not (b == 32 or (b >= 9 and b <= 13)):
            return False
    return True


def _has_byte(s: String, needle: UInt8) -> Bool:
    for b in s.as_bytes():
        if b == needle:
            return True
    return False


def debug_str(s: String) -> String:
    """Rust `{:?}` for &str: double-quoted with \\ \" \n \r \t escaped (other bytes verbatim)."""
    var out = List[UInt8]()
    out.append(34)
    for b in s.as_bytes():
        if b == 34:
            out.append(92)
            out.append(34)
        elif b == 92:
            out.append(92)
            out.append(92)
        elif b == 10:
            out.append(92)
            out.append(110)
        elif b == 13:
            out.append(92)
            out.append(114)
        elif b == 9:
            out.append(92)
            out.append(116)
        else:
            out.append(b)
    out.append(34)
    return String(unsafe_from_utf8=Span(out))


def _fmt_f64(x: Float64) -> String:
    """Rust `{}` for f64 on integral values and plain decimals."""
    if x == floor(x) and x < 1e15 and x > -1e15:
        return String(Int(x))
    return String(x)


def _has[T: Copyable](o: Optional[T]) -> Bool:
    return o.__bool__()


def _check_bounded_text(field: String, value: String) raises:
    if len(value.as_bytes()) > MAX_TEXT_FIELD_BYTES:
        raise Error(
            field
            + " length "
            + String(len(value.as_bytes()))
            + " exceeds limit "
            + String(MAX_TEXT_FIELD_BYTES)
        )
    if _has_byte(value, 0):
        raise Error(field + " must not contain NUL bytes")


def _check_non_empty_text(field: String, value: String) raises:
    if _is_blank(value):
        raise Error(field + " must not be empty")
    _check_bounded_text(field, value)


def _check_opt_text(field: String, value: Optional[String]) raises:
    if value:
        _check_bounded_text(field, value.value())


def _check_opt_non_neg_finite(field: String, value: Optional[Float64]) raises:
    if value:
        var v = value.value()
        if not (isfinite(v) and v >= 0.0):
            raise Error(field + " must be finite and >= 0; got " + _fmt_f64(v))


def _require_asset(known: Set[String], field: String, path: String) raises:
    if not is_safe_relative_asset_path(path):
        raise Error(field + " has unsafe relative asset path " + debug_str(path))
    if path not in known:
        raise Error(field + " references missing asset " + debug_str(path))


def _validate_diff(m: PreviewManifest, baseline_vp_count: Int) raises:
    var expected_has_baseline = baseline_vp_count > 0
    if m.diff.has_baseline != expected_has_baseline:
        raise Error("diff.has_baseline must match presence of viewport baselines")
    var counted = m.diff.identical_viewports + m.diff.changed_viewports
    if counted != baseline_vp_count:
        raise Error(
            "diff identical+changed ("
            + String(counted)
            + ") must match baseline viewport count ("
            + String(baseline_vp_count)
            + ")"
        )
    if len(m.diff.viewports) != len(m.viewports):
        raise Error("diff.viewports length must match viewports length")
    for idx in range(len(m.diff.viewports)):
        ref d = m.diff.viewports[idx]
        if d.width_px != m.viewports[idx].width_px:
            raise Error(
                "diff.viewports["
                + String(idx)
                + "].width_px ("
                + String(d.width_px)
                + ") does not match viewports["
                + String(idx)
                + "].width_px ("
                + String(m.viewports[idx].width_px)
                + ")"
            )
        if len(d.sample_changes) > MAX_SAMPLE_CHANGES:
            raise Error(
                "diff.viewports["
                + String(idx)
                + "].sample_changes length "
                + String(len(d.sample_changes))
                + " exceeds limit "
                + String(MAX_SAMPLE_CHANGES)
            )
        for sample in d.sample_changes:
            _check_bounded_text("diff.sample_changes[]", sample)


def _validate_handoff_and_notes(m: PreviewManifest) raises:
    if len(m.handoff) > MAX_VIEWPORTS:
        raise Error(
            "handoff length "
            + String(len(m.handoff))
            + " exceeds maximum "
            + String(MAX_VIEWPORTS)
        )
    for ref meas in m.handoff:
        if meas.viewport_width_px == 0:
            raise Error("handoff measurement viewport_width_px must be > 0")
        _check_non_empty_text("handoff.font_pack_id", meas.font_pack_id)
        _check_bounded_text("handoff.note", meas.note)
        _check_opt_non_neg_finite("handoff.visual_displacement_px", meas.visual_displacement_px)
        _check_opt_non_neg_finite("handoff.browser_cls", meas.browser_cls)
        _check_opt_non_neg_finite("handoff.first_present_ms", meas.first_present_ms)
    if len(m.notes) > MAX_NOTES:
        raise Error("notes length " + String(len(m.notes)) + " exceeds maximum " + String(MAX_NOTES))
    for note in m.notes:
        _check_bounded_text("notes[]", note)


def _validate_capabilities_and_interactive(m: PreviewManifest, asset_paths: Set[String]) raises:
    if m.capabilities.requires_network:
        raise Error("preview bundles must not require network access")
    if m.capabilities.requires_credentials:
        raise Error("preview bundles must not require live credentials")
    _check_bounded_text("capabilities.jspi_min_browsers", m.capabilities.jspi_min_browsers)
    if m.capabilities.baseline_comparison != m.diff.has_baseline:
        raise Error("capabilities.baseline_comparison must match diff.has_baseline")
    if m.capabilities.interactive_available != _has(m.interactive):
        raise Error("capabilities.interactive_available must match presence of interactive spec")
    if m.interactive:
        ref spec = m.interactive.value()
        _require_asset(asset_paths, "interactive.entry_js", spec.entry_js)
        _require_asset(asset_paths, "interactive.wasm_asset", spec.wasm_asset)
        _require_asset(asset_paths, "interactive.loader_js", spec.loader_js)
        if spec.total_bytes > MAX_TOTAL_BUNDLE_BYTES:
            raise Error(
                "interactive.total_bytes "
                + String(spec.total_bytes)
                + " exceeds limit "
                + String(MAX_TOTAL_BUNDLE_BYTES)
            )
        if spec.requires_jspi != m.capabilities.requires_jspi:
            raise Error("capabilities.requires_jspi must match interactive.requires_jspi")
        if spec.requires_webgpu != m.capabilities.requires_webgpu:
            raise Error("capabilities.requires_webgpu must match interactive.requires_webgpu")
        if spec.supports_webgl2 != m.capabilities.supports_webgl2:
            raise Error("capabilities.supports_webgl2 must match interactive.supports_webgl2")
        _check_non_empty_text("interactive.mount_id", spec.mount_id)
        for b in spec.mount_id.as_bytes():
            var alnum = (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
            if not (alnum or b == 45 or b == 95):
                raise Error("unsafe interactive.mount_id " + debug_str(spec.mount_id))
    elif m.capabilities.requires_jspi or m.capabilities.requires_webgpu or m.capabilities.supports_webgl2:
        raise Error(
            "static-only bundle cannot declare requires_jspi, requires_webgpu, or supports_webgl2"
        )


def _validate_security(m: PreviewManifest) raises:
    var expected = canonical_security_policy(_has(m.interactive))
    if m.security.meta_csp != expected.meta_csp:
        raise Error("security.meta_csp does not match canonical preview CSP policy")
    if m.security.frame_csp != expected.frame_csp:
        raise Error("security.frame_csp does not match canonical snapshot frame CSP policy")
    if m.security.iframe_sandbox != expected.iframe_sandbox:
        raise Error('security.iframe_sandbox must be empty ("") for full isolation')
    if m.security.referrer_policy != expected.referrer_policy:
        raise Error('security.referrer_policy must be "no-referrer"')
    if len(m.security.recommended_headers) > MAX_RECOMMENDED_HEADERS:
        raise Error(
            "security.recommended_headers length "
            + String(len(m.security.recommended_headers))
            + " exceeds limit "
            + String(MAX_RECOMMENDED_HEADERS)
        )
    for header in m.security.recommended_headers:
        var name = header[0]
        var value = header[1]
        _check_non_empty_text("security.recommended_headers[].name", name)
        _check_non_empty_text("security.recommended_headers[].value", value)
        if _has_byte(name, 13) or _has_byte(name, 10) or _has_byte(value, 13) or _has_byte(value, 10):
            raise Error("security.recommended_headers entries must not contain CR or LF")
    _check_bounded_text("security.origin_isolation_note", m.security.origin_isolation_note)


def validate_manifest(m: PreviewManifest) raises:
    """Structural invariants, collection caps, size bounds, digest formatting, path safety,
    capability consistency, and canonical security policy fields (upstream `validate`)."""
    if m.format != FORMAT_ID:
        raise Error(
            "unsupported preview manifest format "
            + debug_str(m.format)
            + "; expected "
            + debug_str(String(FORMAT_ID))
        )
    if m.schema_version != SCHEMA_VERSION:
        raise Error(
            "unsupported preview manifest schema_version "
            + String(m.schema_version)
            + "; expected "
            + String(SCHEMA_VERSION)
        )
    _check_non_empty_text("scenario.story", m.scenario.story)
    _check_non_empty_text("scenario.title", m.scenario.title)
    _check_opt_text("scenario.variant", m.scenario.variant)
    _check_non_empty_text("scenario.fixture_id", m.scenario.fixture_id)
    _check_non_empty_text("scenario.font_pack_id", m.scenario.font_pack_id)
    _check_non_empty_text("scenario.virtual_clock", m.scenario.virtual_clock)
    _check_opt_text("scenario.git.baseline_rev", m.scenario.git.baseline_rev)
    _check_opt_text("scenario.git.head_rev", m.scenario.git.head_rev)
    _check_opt_text("scenario.git.baseline_ref", m.scenario.git.baseline_ref)
    _check_opt_text("scenario.git.head_ref", m.scenario.git.head_ref)
    var scale = Float64(m.scenario.scale)
    if not (isfinite(scale) and scale > 0.0 and scale <= 16.0):
        raise Error("scenario.scale must be finite and in (0, 16]; got " + _fmt_f64(scale))
    if m.scenario.height_px == 0:
        raise Error("scenario.height_px must be greater than 0")
    if len(m.viewports) == 0 or len(m.viewports) > MAX_VIEWPORTS:
        raise Error(
            "viewports length "
            + String(len(m.viewports))
            + " must be in 1..="
            + String(MAX_VIEWPORTS)
        )
    if len(m.viewport_widths) != len(m.viewports):
        raise Error("viewport_widths length must match viewports length")
    if len(m.actions) > MAX_ACTIONS:
        raise Error(
            "actions length " + String(len(m.actions)) + " exceeds maximum " + String(MAX_ACTIONS)
        )
    for ref action in m.actions:
        var t = action.t_secs
        if not (isfinite(t) and t >= 0.0 and t <= 86400.0):
            raise Error(
                "action " + String(action.index) + " has out-of-range timestamp " + _fmt_f64(t)
            )
        _check_non_empty_text("action.kind", action.kind)
        _check_opt_text("action.target", action.target)
        _check_opt_text("action.detail", action.detail)
    if len(m.assets) > MAX_ASSETS:
        raise Error(
            "assets length " + String(len(m.assets)) + " exceeds maximum " + String(MAX_ASSETS)
        )
    var asset_paths = Set[String]()
    var asset_paths_lower = Set[String]()
    var total_bytes: UInt64 = 0
    for ref asset in m.assets:
        if not is_safe_relative_asset_path(asset.path):
            raise Error("unsafe relative asset path " + debug_str(asset.path))
        if asset.path in asset_paths:
            raise Error("duplicate asset path " + debug_str(asset.path))
        asset_paths.add(asset.path)
        # ASCII fast path: a path with no upper-case ASCII is its own lower-case key.
        var lower = _lower(asset.path) if _has_upper(asset.path) else asset.path
        if lower in asset_paths_lower:
            raise Error(
                "case-colliding asset path "
                + debug_str(asset.path)
                + " is disallowed for cross-platform safety"
            )
        asset_paths_lower.add(lower)
        if not is_valid_blake3_hex(asset.blake3):
            raise Error(
                "asset "
                + debug_str(asset.path)
                + " has invalid blake3 digest "
                + debug_str(asset.blake3)
            )
        if asset.bytes > MAX_SINGLE_ASSET_BYTES:
            raise Error(
                "asset "
                + debug_str(asset.path)
                + " size "
                + String(asset.bytes)
                + " exceeds single-asset limit "
                + String(MAX_SINGLE_ASSET_BYTES)
            )
        if asset.bytes > 0xFFFFFFFFFFFFFFFF - total_bytes:
            raise Error("total asset byte count overflowed u64")
        total_bytes += asset.bytes
        if total_bytes > MAX_TOTAL_BUNDLE_BYTES:
            raise Error(
                "total bundle asset size "
                + String(total_bytes)
                + " exceeds limit "
                + String(MAX_TOTAL_BUNDLE_BYTES)
            )
        _check_non_empty_text("asset.media_type", asset.media_type)

    _require_asset(asset_paths, "chrome_css", m.chrome_css)
    var prev_w: UInt32 = 0
    var baseline_vp_count = 0
    for idx in range(len(m.viewports)):
        ref vp = m.viewports[idx]
        if vp.width_px == 0 or vp.height_px == 0:
            raise Error("viewport " + String(idx) + " must have non-zero width and height")
        if vp.width_px <= prev_w:
            raise Error(
                "viewports must be strictly ascending and unique; saw "
                + String(vp.width_px)
                + " after "
                + String(prev_w)
            )
        if m.viewport_widths[idx] != vp.width_px:
            raise Error(
                "viewport_widths["
                + String(idx)
                + "] ("
                + String(m.viewport_widths[idx])
                + ") does not match viewports["
                + String(idx)
                + "].width_px ("
                + String(vp.width_px)
                + ")"
            )
        prev_w = vp.width_px
        _require_asset(asset_paths, "viewport.head_html", vp.head_html)
        _require_asset(asset_paths, "viewport.head_css", vp.head_css)
        if vp.head_still:
            _require_asset(asset_paths, "viewport.head_still", vp.head_still.value())
        if _has(vp.baseline_html) != _has(vp.baseline_css):
            raise Error(
                "viewport "
                + String(vp.width_px)
                + " must set both baseline_html and baseline_css together"
            )
        if vp.baseline_html:
            _require_asset(asset_paths, "viewport.baseline_html", vp.baseline_html.value())
            baseline_vp_count += 1
        if vp.baseline_css:
            _require_asset(asset_paths, "viewport.baseline_css", vp.baseline_css.value())
        if vp.baseline_still:
            _require_asset(asset_paths, "viewport.baseline_still", vp.baseline_still.value())

    _validate_diff(m, baseline_vp_count)
    _validate_handoff_and_notes(m)
    _validate_capabilities_and_interactive(m, asset_paths)
    _validate_security(m)
