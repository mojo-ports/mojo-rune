# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/render.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure static-first HTML rendering for fixture-backed story preview bundles.

Every user-supplied string is escaped via `escape_html`. `index.html` contains zero inline
`<script>` or inline `<style>` tags and always derives its CSP, sandbox, and referrer policy
deterministically from `canonical_security_policy` rather than trusting deserialized strings.
Snapshot frame documents inline their stylesheet inside `<style data-rune-static>`.

The escape and number-format helpers live in render/compare.mojo (leaf module; Mojo has no
cyclic imports) and are re-used here from there.
"""
from rune_preview.manifest import (
    ActionStep,
    AssetRole,
    HashedAsset,
    InteractiveSpec,
    JSPI_MIN_BROWSERS,
    PreviewManifest,
    SecurityPolicy,
    canonical_security_policy,
)
from rune_preview.sanitize.mod import escape_style_text, sanitize_html_fragment
from rune_preview.assets import render_chrome_css, render_interactive_loader_js
from rune_preview.render.compare import (
    escape_html,
    fixed,
    format_bytes,
    format_signed,
    push_chip,
    render_compare_shell,
)


def _sub(s: String, start: Int, end: Int) -> String:
    var out = List[UInt8]()
    var bytes = s.as_bytes()
    for i in range(start, end):
        out.append(bytes[i])
    return String(unsafe_from_utf8=Span(out))


def build_security_policy(has_interactive: Bool) -> SecurityPolicy:
    """Upstream `build_security_policy` re-export of `canonical_security_policy`."""
    return canonical_security_policy(has_interactive)


def render_snapshot_frame_html(
    story: String,
    width_px: UInt32,
    css_text: String,
    body_html: String,
    frame_csp: String,
) -> String:
    """Renders one isolated static viewport document stored under `assets/`."""
    var safe_css = escape_style_text(css_text)
    var safe_body = sanitize_html_fragment(body_html)
    return (
        "<!doctype html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n<meta name=\"viewport\" content=\"width="
        + String(width_px) + ",initial-scale=1\">\n<meta name=\"referrer\" content=\"no-referrer\">\n"
        "<meta http-equiv=\"Content-Security-Policy\" content=\"" + escape_html(frame_csp) + "\">\n<title>"
        + escape_html(story) + " (" + String(width_px) + "px)</title>\n<style data-rune-static>" + safe_css
        + "</style>\n</head>\n<body>\n" + safe_body + "\n</body>\n</html>\n"
    )


def render_index_html(manifest: PreviewManifest) -> String:
    """Renders the self-contained, static-first `index.html` review page for `manifest`."""
    var has_baseline = manifest.diff.has_baseline
    var has_interactive = False
    if manifest.interactive:
        has_interactive = True
    var policy = build_security_policy(has_interactive)
    var out = String("")

    out += (
        "<!doctype html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">\n<meta name=\"referrer\" content=\""
        + escape_html(policy.referrer_policy)
        + "\">\n<meta http-equiv=\"Content-Security-Policy\" content=\"" + escape_html(policy.meta_csp)
        + "\">\n<title>" + escape_html(manifest.scenario.title) + " — Rune Story Preview</title>\n<link rel=\"stylesheet\" href=\""
        + escape_html(manifest.chrome_css)
        + "\">\n</head>\n<body>\n<main class=\"page\">\n"
    )

    _render_header(out, manifest)

    out += "<noscript><div class=\"notice notice-ok\"><strong>JavaScript disabled:</strong> showing the full static comparison, viewport selector, diff statistics, and declared action sequence without JavaScript. On-demand interactive activation requires JavaScript and browser capability checks.</div></noscript>\n"

    _render_kpis(out, manifest)
    _render_interactive_card(out, manifest)
    render_compare_shell(out, manifest, has_baseline)
    _render_actions_panel(out, manifest.actions)
    _render_handoff_panel(out, manifest)
    _render_assets_panel(out, manifest.assets)
    _render_security_panel(out, policy)

    out += (
        "<footer class=\"ftr\"><span>Rune preview bundle · schema v" + String(manifest.schema_version)
        + " · single-window static-first review · no server or live credentials required</span><a href=\"manifest.json\" download=\"manifest.json\" rel=\"noopener noreferrer\">manifest.json</a></footer>\n</main>\n"
    )

    if manifest.interactive:
        out += "<script defer src=\"" + escape_html(manifest.interactive.value().loader_js) + "\"></script>\n"
    out += "</body>\n</html>\n"
    return out


def _render_header(mut out: String, manifest: PreviewManifest):
    ref sc = manifest.scenario
    out += "<header class=\"hdr\">\n"
    out += (
        "<p class=\"eyebrow\">Rune Story Preview · " + escape_html(sc.story) + "</p>\n<h1>"
        + escape_html(sc.title) + "</h1>\n<div class=\"chips\">\n"
    )
    if sc.variant:
        push_chip(out, "variant", sc.variant.value())
    push_chip(out, "fixture (declared)", sc.fixture_id)
    push_chip(out, "font pack (declared)", sc.font_pack_id)
    push_chip(out, "seed (declared)", String(sc.seed))
    push_chip(out, "clock (declared)", sc.virtual_clock)
    push_chip(out, "theme", sc.theme.as_str())
    push_chip(out, "scale", fixed(Float64(sc.scale), 2) + "x")
    if sc.git.baseline_rev:
        var label = String("baseline")
        if sc.git.baseline_ref:
            label = sc.git.baseline_ref.value()
        push_chip(out, label, _short_rev(sc.git.baseline_rev.value()))
    elif sc.git.baseline_ref:
        push_chip(out, "baseline", sc.git.baseline_ref.value())
    if sc.git.head_rev:
        var label = String("head")
        if sc.git.head_ref:
            label = sc.git.head_ref.value()
        push_chip(out, label, _short_rev(sc.git.head_rev.value()))
    elif sc.git.head_ref:
        push_chip(out, "head", sc.git.head_ref.value())
    out += "<span class=\"chip chip-ok\">offline · no credentials</span>\n"
    out += "</div>\n</header>\n"


def _short_rev(rev: String) -> String:
    var ascii = True
    for b in rev.as_bytes():
        if b >= 128:
            ascii = False
    if len(rev.as_bytes()) > 12 and ascii:
        return _sub(rev, 0, 12)
    return rev


def _render_kpis(mut out: String, manifest: PreviewManifest):
    ref diff = manifest.diff
    var widths_list = String("")
    for i in range(len(manifest.viewport_widths)):
        if i > 0:
            widths_list += ", "
        widths_list += String(manifest.viewport_widths[i]) + "px"
    var diff_headline: String
    var diff_sub: String
    if diff.has_baseline:
        diff_headline = String(diff.changed_viewports) + " changed / " + String(diff.identical_viewports) + " identical"
        diff_sub = "baseline vs head viewports"
    else:
        diff_headline = "Head only"
        diff_sub = "no baseline attached"
    var interactive_headline: String
    var interactive_sub: String
    if manifest.interactive:
        ref spec = manifest.interactive.value()
        interactive_headline = format_bytes(spec.total_bytes)
        if spec.requires_jspi:
            interactive_sub = "on-demand · requires JSPI"
        else:
            interactive_sub = "on-demand · click to load"
    else:
        interactive_headline = "Static only"
        interactive_sub = "no WASM attached"

    out += "<section class=\"kpis\" aria-label=\"Bundle summary\">\n"
    _push_kpi(out, "Viewports", String(len(manifest.viewports)), widths_list)
    _push_kpi(out, "Comparison", diff_headline, diff_sub)
    _push_kpi(out, "Static assets", format_bytes(diff.static_transfer_bytes), "hashed & cacheable across PRs")
    _push_kpi(
        out,
        "Deduplicated",
        format_bytes(diff.reused_asset_bytes),
        String(diff.reused_asset_count) + " shared asset ref(s)",
    )
    _push_kpi(out, "Interactive WASM", interactive_headline, interactive_sub)
    out += "</section>\n"


def _push_kpi(mut out: String, label: String, value: String, sub: String):
    out += (
        "<div class=\"kpi\"><div class=\"kpi-lbl\">" + escape_html(label) + "</div><div class=\"kpi-val\">"
        + escape_html(value) + "</div><div class=\"kpi-sub\">" + escape_html(sub) + "</div></div>\n"
    )


def _render_interactive_card(mut out: String, manifest: PreviewManifest):
    if not manifest.interactive:
        out += (
            "<section class=\"interactive-card\" id=\"rune-interactive\" data-state=\"static-only\">\n"
            "<div class=\"interactive-row\">\n"
            "<div><strong>Static-first comparison bundle</strong><p class=\"interactive-status\">No standalone interactive story WASM artifact is attached. Pass <code>--interactive &lt;wasm-dir&gt;</code> to enable opt-in reviewer activation while keeping the initial download static.</p></div>\n"
            "<span class=\"chip\">no JS required</span>\n"
            "</div>\n"
            "</section>\n"
        )
        return
    _render_interactive_spec_card(out, manifest, manifest.interactive.value())


def _render_interactive_spec_card(mut out: String, manifest: PreviewManifest, spec: InteractiveSpec):
    ref sc = manifest.scenario
    out += (
        "<section class=\"interactive-card\" id=\"rune-interactive\" data-state=\"awaiting-probe\" data-entry=\""
        + escape_html(spec.entry_js) + "\" data-wasm=\"" + escape_html(spec.wasm_asset)
        + "\" data-bytes=\"" + String(spec.total_bytes) + "\" data-requires-jspi=\""
        + _bool_str(spec.requires_jspi) + "\" data-requires-webgpu=\"" + _bool_str(spec.requires_webgpu)
        + "\" data-supports-webgl2=\"" + _bool_str(spec.supports_webgl2) + "\" data-story=\""
        + escape_html(sc.story) + "\" data-seed=\"" + String(sc.seed) + "\" data-clock=\""
        + escape_html(sc.virtual_clock) + "\" data-mount-id=\"" + escape_html(spec.mount_id) + "\">\n"
    )

    out += "<div class=\"interactive-row\">\n<div class=\"chips\">\n"
    out += "<span class=\"chip\"><strong>mode:</strong> on-demand only</span>\n"
    push_chip(out, "payload", format_bytes(spec.total_bytes))
    if spec.requires_jspi:
        out += "<span class=\"chip chip-wn\">requires JSPI</span>\n"
    else:
        out += "<span class=\"chip chip-ok\">non-JSPI entry</span>\n"
    if spec.requires_webgpu and not spec.supports_webgl2:
        out += "<span class=\"chip\">WebGPU</span>\n"
    else:
        out += "<span class=\"chip\">WebGPU / WebGL2</span>\n"
    if spec.oversized_warning:
        out += "<span class=\"chip chip-wn\">oversized (&gt; 2 MiB)</span>\n"
    out += "</div>\n<div>\n"
    out += (
        "<button type=\"button\" class=\"btn\" id=\"rune-try-interactive\" disabled>Try interactive ("
        + escape_html(format_bytes(spec.total_bytes)) + ")</button>\n"
    )
    out += "<button type=\"button\" class=\"btn btn-sec\" id=\"rune-back-static\" hidden>Back to static</button>\n"
    out += "</div>\n</div>\n"

    var default_status: String
    if spec.requires_jspi:
        default_status = (
            "Nothing downloads until you click Try interactive. Requires JavaScript, HTTP(S) origin, WebAssembly.Suspending / WebAssembly.promising ("
            + String(JSPI_MIN_BROWSERS)
            + "), and GPU support. Older or non-JSPI browsers retain the static before/after comparison and recorded action trace below."
        )
    else:
        default_status = "Nothing downloads until you click Try interactive. Requires JavaScript, HTTP(S) origin, and WebAssembly + WebGPU/WebGL2. Unsupported browsers retain the static before/after comparison and recorded action trace below."
    out += (
        "<p class=\"interactive-status\" id=\"rune-interactive-status\" role=\"status\">"
        + escape_html(default_status) + "</p>\n"
    )
    if spec.oversized_warning:
        out += "<p class=\"notice notice-wn\"><strong>Size notice:</strong> This interactive payload exceeds 2 MiB. Consider building a standalone single-story entry instead of bundling a full application module.</p>\n"
    out += (
        "<div class=\"interactive-stage\" id=\"" + escape_html(spec.mount_id)
        + "\" hidden></div>\n</section>\n"
    )


def _bool_str(b: Bool) -> String:
    if b:
        return "true"
    return "false"


def _render_actions_panel(mut out: String, actions: List[ActionStep]):
    out += (
        "<details class=\"panel\" open>\n<summary><span>Declared action sequence (metadata)</span><span class=\"mono\">"
        + String(len(actions)) + " step(s)</span></summary>\n<div class=\"panel-body\">\n"
    )
    if len(actions) == 0:
        out += "<p class=\"note-text\">No scripted action metadata attached to this preview bundle (settled initial state only). Pass <code>--script &lt;file.json&gt;</code> to attach a declared action sequence.</p>\n"
    else:
        out += "<p class=\"note-text\">Declared action sequence metadata attached via <code>--script</code>. Live <code>--html</code> captures export the settled initial scene without executing script steps automatically unless pre-captured via a scripted run.</p>\n"
        out += "<table>\n<thead><tr><th class=\"num\">#</th><th class=\"num\">t (s)</th><th>Action</th><th>Target</th><th>Detail</th></tr></thead>\n<tbody>\n"
        for step in actions:
            var target = String("—")
            if step.target:
                target = step.target.value()
            var detail = String("—")
            if step.detail:
                detail = step.detail.value()
            out += (
                "<tr><td class=\"num\">" + String(step.index + 1)
                + "</td><td class=\"num\">" + fixed(step.t_secs, 3)
                + "</td><td class=\"mono\">" + escape_html(step.kind)
                + "</td><td class=\"mono\">" + escape_html(target)
                + "</td><td>" + escape_html(detail) + "</td></tr>\n"
            )
        out += "</tbody>\n</table>\n"
    out += "</div>\n</details>\n"


def _render_handoff_panel(mut out: String, manifest: PreviewManifest):
    out += (
        "<details class=\"panel\">\n<summary><span>Handoff &amp; layout measurement contract</span><span class=\"mono\">"
        + String(len(manifest.handoff)) + " slot(s)</span></summary>\n<div class=\"panel-body\">\n"
    )
    out += "<p class=\"note-text\">Static HTML export performs a visual handoff when an interactive canvas mounts; it is not universal zero-CLS hydration. Measurements below apply strictly to the declared story, viewport width, and font pack. Fixture ID, font pack ID, seed, and virtual clock values in the header are recorded metadata unless enforced by the capture harness. Omitted input/secure node counts are measured only during direct capture_app exports and are unavailable (unknown, recorded as 0) for pre-captured or CLI --app-bin/--html imports. Visual handoff displacement is tracked separately from browser CLS because canvas contents can shift inside a stationary rectangle without reporting layout shift.</p>\n"
    out += "<table>\n<thead><tr><th>Viewport</th><th>Font pack</th><th class=\"num\">Visual displacement</th><th class=\"num\">Browser CLS</th><th class=\"num\">First present</th><th>Note</th></tr></thead>\n<tbody>\n"
    for h in manifest.handoff:
        var disp = _format_opt_metric(h.visual_displacement_px, " px")
        var cls = _format_opt_metric(h.browser_cls, "")
        var present = _format_opt_metric(h.first_present_ms, " ms")
        out += (
            "<tr><td class=\"mono\">" + String(h.viewport_width_px) + "px</td><td class=\"mono\">"
            + escape_html(h.font_pack_id) + "</td><td class=\"num\">" + escape_html(disp)
            + "</td><td class=\"num\">" + escape_html(cls) + "</td><td class=\"num\">"
            + escape_html(present) + "</td><td>" + escape_html(h.note) + "</td></tr>\n"
        )
    out += "</tbody>\n</table>\n"
    if len(manifest.notes) > 0:
        out += "<ul class=\"samples\">\n"
        for note in manifest.notes:
            out += "<li>" + escape_html(note) + "</li>\n"
        out += "</ul>\n"
    out += "</div>\n</details>\n"


def _format_opt_metric(value: Optional[Float64], suffix: String) -> String:
    if value:
        return fixed(value.value(), 2) + suffix
    return "unmeasured"


def _render_assets_panel(mut out: String, assets: List[HashedAsset]):
    out += (
        "<details class=\"panel\">\n<summary><span>Content-addressed assets</span><span class=\"mono\">"
        + String(len(assets)) + " file(s)</span></summary>\n<div class=\"panel-body\">\n"
    )
    out += "<p class=\"note-text\">Assets are keyed by their <code>blake3</code> content digest under <code>assets/</code> rather than base64-inlined into <code>index.html</code>, allowing immutable caching and reuse across PRs. Active documents (HTML frames, SVG stills, scripts, WASM) are listed as plain paths rather than top-level navigable same-origin links.</p>\n"
    out += "<table>\n<thead><tr><th>Path</th><th>Role</th><th>Delivery</th><th>Media type</th><th class=\"num\">Size</th><th>BLAKE3</th></tr></thead>\n<tbody>\n"
    for asset in assets:
        var delivery: String
        if asset.role.is_on_demand_interactive():
            delivery = "on-demand"
        elif asset.role == AssetRole.InteractiveLoader:
            delivery = "deferred loader"
        else:
            delivery = "static"
        var short_hash = asset.blake3
        var ascii = True
        for b in asset.blake3.as_bytes():
            if b >= 128:
                ascii = False
        if len(asset.blake3.as_bytes()) >= 16 and ascii:
            short_hash = _sub(asset.blake3, 0, 16)
        out += (
            "<tr><td class=\"mono\"><code>" + escape_html(asset.path) + "</code></td><td class=\"mono\">"
            + escape_html(asset.role.as_str()) + "</td><td class=\"mono\">" + delivery
            + "</td><td class=\"mono\">" + escape_html(asset.media_type) + "</td><td class=\"num\">"
            + escape_html(format_bytes(asset.bytes)) + "</td><td class=\"mono\" title=\""
            + escape_html(asset.blake3) + "\">" + escape_html(short_hash) + "…</td></tr>\n"
        )
    out += "</tbody>\n</table>\n</div>\n</details>\n"


def _render_security_panel(mut out: String, sec: SecurityPolicy):
    out += "<details class=\"panel\">\n<summary><span>Security &amp; origin isolation</span><span class=\"mono\">sandbox=&quot;&quot; · no-referrer</span></summary>\n<div class=\"panel-body\">\n"
    out += "<p class=\"note-text\">" + escape_html(sec.origin_isolation_note) + "</p>\n"
    out += "<table>\n<thead><tr><th>Control / Header</th><th>Value</th></tr></thead>\n<tbody>\n"
    out += "<tr><td class=\"mono\">meta CSP</td><td class=\"mono\">" + escape_html(sec.meta_csp) + "</td></tr>\n"
    out += "<tr><td class=\"mono\">snapshot frame CSP</td><td class=\"mono\">" + escape_html(sec.frame_csp) + "</td></tr>\n"
    for pair in sec.recommended_headers:
        out += "<tr><td class=\"mono\">" + escape_html(pair[0]) + "</td><td class=\"mono\">" + escape_html(pair[1]) + "</td></tr>\n"
    out += "</tbody>\n</table>\n</div>\n</details>\n"
