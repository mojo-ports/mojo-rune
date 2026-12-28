# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/render/compare.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The static comparison shell of `index.html`: view and viewport radios, one panel of
sandboxed frames per viewport, and the static diff statistics table.

Upstream compare.rs imports `escape_html`, `format_bytes`, `format_signed` and `push_chip` from
its parent render.rs, and render.rs imports this module. Mojo has no cyclic imports, so the
leaf helpers live here and render/mod.mojo imports them from this module.
"""
from std.math import floor
from rune_preview.manifest import PreviewManifest, ViewportAssets, ViewportDiffStats


def _sub(s: String, start: Int, end: Int) -> String:
    """Byte range [start, end) of `s` (callers only cut on ASCII boundaries)."""
    var out = List[UInt8]()
    var bytes = s.as_bytes()
    for i in range(start, end):
        out.append(bytes[i])
    return String(unsafe_from_utf8=Span(out))


def escape_html(raw: String) -> String:
    """Escapes HTML text and attribute values strictly (including single quotes) and drops NUL
    bytes (upstream `escape_html`)."""
    var out = List[UInt8]()
    for b in raw.as_bytes():
        if b == 38:
            out.extend("&amp;".as_bytes())
        elif b == 60:
            out.extend("&lt;".as_bytes())
        elif b == 62:
            out.extend("&gt;".as_bytes())
        elif b == 34:
            out.extend("&quot;".as_bytes())
        elif b == 39:
            out.extend("&#39;".as_bytes())
        elif b == 0:
            pass
        else:
            out.append(b)
    return String(unsafe_from_utf8=Span(out))


def fixed(x: Float64, prec: Int) -> String:
    """Rust `format!("{:.prec}", x)`: round half to even on the scaled value."""
    if x != x:
        return "NaN"
    var neg = x < 0.0
    var a = -x if neg else x
    var scale: Float64 = 1.0
    for _ in range(prec):
        scale *= 10.0
    var scaled = a * scale
    var q = floor(scaled)
    var r = scaled - q
    var n = Int(q)
    if r > 0.5 or (r == 0.5 and n % 2 == 1):
        n += 1
    var unit = Int(scale)
    var ip = n // unit
    var fp = n % unit
    var out = String("-") if neg else String("")
    out += String(ip)
    if prec > 0:
        var digits = String(fp)
        var pad = prec - len(digits.as_bytes())
        out += "."
        for _ in range(pad):
            out += "0"
        out += digits
    return out


def format_bytes(bytes: UInt64) -> String:
    """Formats byte counts compactly with binary units (`B`, `KiB`, `MiB`)."""
    if bytes < 1024:
        return String(bytes) + " B"
    if bytes < 1024 * 1024:
        return fixed(Float64(bytes) / 1024.0, 1) + " KiB"
    return fixed(Float64(bytes) / 1048576.0, 2) + " MiB"


def format_signed(delta: Int64) -> String:
    """Formats a signed delta with an explicit leading `+` when positive."""
    if delta > 0:
        return "+" + String(delta)
    return String(delta)


def push_chip(mut out: String, label: String, value: String):
    """One `chip` span with an escaped `label:` and value (upstream `push_chip`)."""
    out += "<span class=\"chip\"><strong>" + escape_html(label) + ":</strong> " + escape_html(value) + "</span>\n"


def render_compare_shell(mut out: String, manifest: PreviewManifest, has_baseline: Bool):
    out += "<section class=\"compare-shell\" aria-label=\"Static story comparison\">\n"
    if has_baseline:
        out += (
            "<input class=\"view-radio\" type=\"radio\" name=\"rune-view\" id=\"view-side\" checked>\n"
            "<input class=\"view-radio\" type=\"radio\" name=\"rune-view\" id=\"view-head\">\n"
            "<input class=\"view-radio\" type=\"radio\" name=\"rune-view\" id=\"view-base\">\n"
            "<input class=\"view-radio\" type=\"radio\" name=\"rune-view\" id=\"view-diff\">\n"
        )
    else:
        out += (
            "<input class=\"view-radio\" type=\"radio\" name=\"rune-view\" id=\"view-head\" checked>\n"
            "<input class=\"view-radio\" type=\"radio\" name=\"rune-view\" id=\"view-diff\">\n"
        )

    out += "<input class=\"vp-radio\" type=\"radio\" name=\"rune-vp\" id=\"vp-all\" checked>\n"
    for idx in range(len(manifest.viewports)):
        out += "<input class=\"vp-radio\" type=\"radio\" name=\"rune-vp\" id=\"vp-" + String(idx) + "\">\n"

    out += "<div class=\"tab-bars\">\n<div class=\"tab-group\" role=\"group\" aria-label=\"Comparison view\">\n"
    if has_baseline:
        out += "<label class=\"tab-btn\" for=\"view-side\">Side by side</label>\n"
        out += "<label class=\"tab-btn\" for=\"view-head\">Head only</label>\n"
        out += "<label class=\"tab-btn\" for=\"view-base\">Baseline only</label>\n"
    else:
        out += "<label class=\"tab-btn\" for=\"view-head\">Head preview</label>\n"
    out += "<label class=\"tab-btn\" for=\"view-diff\">Diff summary</label>\n</div>\n"

    out += "<div class=\"tab-group\" role=\"group\" aria-label=\"Viewport width\">\n"
    out += "<label class=\"tab-btn\" for=\"vp-all\">All widths</label>\n"
    for idx in range(len(manifest.viewports)):
        out += (
            "<label class=\"tab-btn\" for=\"vp-" + String(idx) + "\">"
            + String(manifest.viewports[idx].width_px) + "px</label>\n"
        )
    out += "</div>\n</div>\n"

    out += "<div class=\"viewports-wrap\">\n"
    for idx in range(len(manifest.viewports)):
        var found = -1
        for j in range(len(manifest.diff.viewports)):
            if manifest.diff.viewports[j].width_px == manifest.viewports[idx].width_px:
                found = j
                break
        _render_viewport_panel(out, idx, manifest.viewports[idx], found, manifest)
    out += "</div>\n"

    _render_diff_panel(out, manifest)
    out += "</section>\n"


def _render_viewport_panel(
    mut out: String,
    idx: Int,
    vp: ViewportAssets,
    diff_idx: Int,
    manifest: PreviewManifest,
):
    out += (
        "<article class=\"vp-panel vp-panel-" + String(idx) + "\">\n<div class=\"vp-head\">\n"
        "<h2>Viewport " + String(vp.width_px) + " &times; " + String(vp.height_px) + " px</h2>\n"
        "<div class=\"chips\">\n"
    )
    if diff_idx >= 0:
        ref d = manifest.diff.viewports[diff_idx]
        if vp.baseline_html:
            if d.html_identical and d.css_identical:
                out += "<span class=\"chip chip-ok\">identical</span>\n"
            else:
                out += "<span class=\"chip chip-wn\">changed</span>\n"
            var sign = "+" if d.node_delta > 0 else ""
            push_chip(
                out,
                "nodes",
                String(d.head_nodes) + " (" + sign + String(d.node_delta) + ")",
            )
            push_chip(out, "html Δ", format_signed(d.html_byte_delta) + " B")
            push_chip(out, "css Δ", format_signed(d.css_byte_delta) + " B")
        else:
            push_chip(out, "nodes", String(vp.head_nodes))
            push_chip(out, "html", format_bytes(d.head_html_bytes))
            push_chip(out, "css", format_bytes(d.head_css_bytes))
    if vp.omitted_input_nodes > 0 or vp.omitted_secure_nodes > 0:
        out += (
            "<span class=\"chip chip-wn\">omitted inputs: " + String(vp.omitted_input_nodes)
            + ", secure: " + String(vp.omitted_secure_nodes) + "</span>\n"
        )
    out += "</div>\n</div>\n<div class=\"frames-grid\">\n"

    if vp.baseline_html:
        _render_frame_card(
            out,
            "frame-baseline",
            "Baseline",
            manifest.scenario.story,
            vp.width_px,
            vp.height_px,
            vp.baseline_html.value(),
            vp.baseline_still,
        )
    _render_frame_card(
        out,
        "frame-head",
        "Head",
        manifest.scenario.story,
        vp.width_px,
        vp.height_px,
        vp.head_html,
        vp.head_still,
    )

    out += "</div>\n</article>\n"


def _render_frame_card(
    mut out: String,
    class_name: String,
    label: String,
    story: String,
    width_px: UInt32,
    height_px: UInt32,
    frame_path: String,
    still_path: Optional[String],
):
    var escaped_path = escape_html(frame_path)
    var iframe_title = escape_html(label + " static preview for " + story + " at " + String(width_px) + "px")
    # Snapshot HTML frames are never linked as top-level same-origin navigable pages; they render
    # strictly inside `<iframe sandbox="" referrerpolicy="no-referrer">`.
    out += (
        "<figure class=\"frame-card " + class_name + "\">\n<figcaption><span>" + label + " · "
        + String(width_px) + "px</span><span>isolated · sandbox=&quot;&quot; · data: URLs stripped</span></figcaption>\n"
        "<div class=\"frame-scroll\">\n<iframe sandbox=\"\" referrerpolicy=\"no-referrer\" loading=\"lazy\" width=\""
        + String(width_px) + "\" height=\"" + String(height_px) + "\" src=\"" + escaped_path
        + "\" title=\"" + iframe_title + "\"></iframe>\n"
    )
    if still_path:
        var escaped_still = escape_html(still_path.value())
        var alt = escape_html(label + " rendered still for " + story + " at " + String(width_px) + "px")
        out += (
            "<img class=\"still-img\" src=\"" + escaped_still + "\" alt=\"" + alt
            + "\" loading=\"lazy\" decoding=\"async\">\n"
        )
    out += "</div>\n</figure>\n"


def _render_diff_panel(mut out: String, manifest: PreviewManifest):
    out += "<details class=\"panel\" open>\n<summary><span>Static diff statistics</span><span class=\"mono\">"
    if manifest.diff.has_baseline:
        out += (
            String(manifest.diff.changed_viewports) + " changed · "
            + String(manifest.diff.identical_viewports) + " identical"
        )
    else:
        out += "head only (no baseline)"
    out += "</span></summary>\n<div class=\"panel-body\">\n"
    out += "<table>\n<thead><tr><th>Width</th><th>Status</th><th class=\"num\">Base nodes</th><th class=\"num\">Head nodes</th><th class=\"num\">Node Δ</th><th class=\"num\">HTML Δ</th><th class=\"num\">CSS Δ</th><th class=\"num\">Markup +/−</th><th class=\"num\">Text +/−</th></tr></thead>\n<tbody>\n"
    for d in manifest.diff.viewports:
        var vp_has_base = False
        for v in manifest.viewports:
            if v.width_px == d.width_px:
                if v.baseline_html:
                    vp_has_base = True
                break
        var status: String
        if not vp_has_base:
            status = "head-only"
        elif d.html_identical and d.css_identical:
            status = "identical"
        elif d.html_identical:
            status = "css-changed"
        elif d.css_identical:
            status = "html-changed"
        else:
            status = "html+css-changed"
        out += (
            "<tr><td class=\"mono\">" + String(d.width_px) + "px</td><td class=\"mono\">" + status
            + "</td><td class=\"num\">" + String(d.baseline_nodes)
            + "</td><td class=\"num\">" + String(d.head_nodes)
            + "</td><td class=\"num\">" + format_signed(d.node_delta)
            + "</td><td class=\"num\">" + format_signed(d.html_byte_delta) + " B"
            + "</td><td class=\"num\">" + format_signed(d.css_byte_delta) + " B"
            + "</td><td class=\"num\">+" + String(d.added_lines) + " / -" + String(d.removed_lines)
            + "</td><td class=\"num\">+" + String(d.text_added) + " / -" + String(d.text_removed)
            + "</td></tr>\n"
        )
    out += "</tbody>\n</table>\n"

    var any_samples = False
    for d in manifest.diff.viewports:
        if len(d.sample_changes) > 0:
            any_samples = True
    if any_samples:
        for d in manifest.diff.viewports:
            if len(d.sample_changes) == 0:
                continue
            out += (
                "<p class=\"note-text\">Sample text differences at <code>" + String(d.width_px)
                + "px</code>:</p>\n<ul class=\"samples\">\n"
            )
            for sample in d.sample_changes:
                var cls = "sample-add" if sample.startswith("+ ") else "sample-rem"
                out += "<li class=\"" + cls + "\">" + escape_html(sample) + "</li>\n"
            out += "</ul>\n"
    out += "</div>\n</details>\n"
