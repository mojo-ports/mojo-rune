# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream tests.rs (10 tests) for the 143.3 parts (lib, manifest, assets, mode).

Every upstream test is ported. Each one whose upstream body reaches build_bundle, render,
write_bundle or script_summary runs those through the Mojo modules (143.5, 143.12). The
symlink test uses the libc symlink call directly (no test helper exists in this crate).
Tests that need threads or unwinding are not part of tests.rs, so none are deferred.
"""
from std.testing import TestSuite, assert_true, assert_false, assert_equal
from std.collections import Optional
from std.ffi import external_call
from std.os import listdir, makedirs, remove, rmdir
from std.os.path import isdir, join
from std.pathlib import Path
from std.tempfile import mkdtemp
from rune_preview.manifest import (
    AssetRole,
    ActionStep,
    FORMAT_ID,
    GitMetadata,
    HandoffMeasurement,
    InteractiveSpec,
    PreviewTheme,
    MAX_MANIFEST_BYTES,
    MAX_NOTES,
    MAX_SINGLE_ASSET_BYTES,
    PreviewManifest,
    RECOMMENDED_INTERACTIVE_WARN_BYTES,
    SCHEMA_VERSION,
    ScenarioMetadata,
    content_hash,
    is_safe_relative_asset_path,
    is_valid_blake3_hex,
)
from rune_preview.mode import (
    BrowserCapabilities,
    FallbackReason,
    PreviewEffect,
    PreviewEvent,
    PreviewMode,
    step_preview_mode,
)
from rune_preview.bundle.pool import AssetPool
from rune_preview.bundle.interactive import InteractiveInput, NamedBytes
from rune_preview.bundle.mod import (
    PreviewBuildInput,
    ViewportInput,
    build_bundle,
    load_manifest,
    verify_bundle_assets,
    write_bundle,
)
from rune_preview.codec.read import manifest_from_json_str
from rune_preview.codec.write import manifest_to_json_pretty
from rune_preview.fs_safe import (
    ByteBudget,
    check_no_symlink_within,
    read_file_bounded,
    read_file_with_budget,
)
from rune_preview.render.mod import build_security_policy, render_index_html
from rune_preview.sanitize.mod import sanitize_html_fragment, validate_svg_still
from rune_preview.script_summary import parse_action_script_json
from rune_preview.validate import validate_manifest


def test_manifest_asset_path_rules() raises:
    """Path-rule part of upstream manifest_validation_rejects_unsafe_paths_security_overrides_and_overcaps."""
    var bad_paths: List[String] = [
        "",
        "index.html",
        "../secret.js",
        "assets/../secret.js",
        "assets/.hidden",
        "assets/trailing.",
        "assets/con.js",
        "assets/NUL.txt",
        "assets/com1",
        "assets/lpt9.wasm",
        "assets/root-interactive/sub/aux.js",
        "assets/root-interactive/bad.",
        "assets\\file.js",
        "https://evil.example/app.js",
        "assets/UPPER.js",
        "assets/has space.js",
        "assets/foo.js?x=1",
        "assets/a/b/c/d/e/f/g/h/i/j/k/l/m.js",
    ]
    for bad in bad_paths:
        assert_false(is_safe_relative_asset_path(bad))
    assert_true(
        is_safe_relative_asset_path(
            "assets/0123456789abcdef-interactive/snippets/rune-abc/Bridge.js"
        )
    )


def _state_name(mode: PreviewMode) -> String:
    match mode:
        case PreviewMode.StaticComparison(_):
            return "static-comparison"
        case PreviewMode.InteractiveReady(_, _, _):
            return "interactive-ready"
        case PreviewMode.StaticFallback(reason):
            return "fallback:" + reason.code()
        case PreviewMode.InteractiveLoading(_):
            return "loading"
        case PreviewMode.InteractiveActive(_, _):
            return "active"


def _has_fetch(effects: List[PreviewEffect]) -> Bool:
    for e in effects:
        match e:
            case PreviewEffect.FetchInteractiveEntry(_):
                return True
            case _:
                pass
    return False


def _has_banner(effects: List[PreviewEffect], want: FallbackReason) -> Bool:
    for e in effects:
        match e:
            case PreviewEffect.ShowFallbackBanner(reason):
                if reason == want:
                    return True
            case _:
                pass
    return False


def test_preview_mode_state_machine() raises:
    """Upstream preview_mode_state_machine_enforces_capability_and_click_gating, with a hand-built spec."""
    var spec = InteractiveSpec(
        "assets/story-interactive/entry.js",
        "assets/story-interactive/story.wasm",
        "assets/loader.js",
        64,
        True,
        True,
        True,
        False,
        "rune-interactive-stage",
    )
    var mode = PreviewMode.StaticComparison(True)
    var no_jspi = BrowserCapabilities(True, False, True, False, True, True)

    var effects = step_preview_mode(
        mode, Optional(spec.copy()), True, PreviewEvent.ProbeCapabilities(no_jspi)
    )
    assert_equal(_state_name(mode), "fallback:missing-jspi")
    assert_true(_has_banner(effects, FallbackReason.MissingJspi))
    var blocked = step_preview_mode(
        mode, Optional(spec.copy()), True, PreviewEvent.RequestInteractive()
    )
    assert_false(_has_fetch(blocked))

    var capable = BrowserCapabilities(True, False, True, True, True, True)
    var probe = step_preview_mode(
        mode, Optional(spec.copy()), True, PreviewEvent.ProbeCapabilities(capable)
    )
    assert_equal(len(probe), 1)
    var fetch = step_preview_mode(
        mode, Optional(spec.copy()), True, PreviewEvent.RequestInteractive()
    )
    assert_true(_has_fetch(fetch))
    assert_equal(_state_name(mode), "loading")
    var mounted = step_preview_mode(
        mode,
        Optional(spec.copy()),
        True,
        PreviewEvent.InteractiveLoaded(Optional(UInt32(12))),
    )
    assert_equal(len(mounted), 1)
    assert_equal(_state_name(mode), "active")
    var returned = step_preview_mode(
        mode, Optional(spec.copy()), True, PreviewEvent.ReturnToStatic()
    )
    assert_equal(len(returned), 2)
    _ = step_preview_mode(mode, Optional(spec.copy()), True, PreviewEvent.RequestInteractive())
    _ = step_preview_mode(mode, Optional(spec.copy()), True, PreviewEvent.InteractiveFailed())
    assert_equal(_state_name(mode), "fallback:load-failed")


def test_asset_pool_dedup_and_empty_js_css_no_alias() raises:
    """Pool-level part of upstream asset_pool_keys_dedup_by_digest_and_extension."""
    var pool = AssetPool()
    var css = pool.insert(
        AssetRole.HeadCss, "head", "css", "text/css; charset=utf-8", List[UInt8]()
    )
    assert_true(css.endswith(".css"))
    var js = pool.insert(
        AssetRole.InteractiveSupport,
        "empty",
        "js",
        "text/javascript; charset=utf-8",
        List[UInt8](),
    )
    assert_true(js.endswith(".js"))
    assert_true(css != js)
    var again = pool.insert(
        AssetRole.HeadCss, "other", "css", "text/css; charset=utf-8", List[UInt8]()
    )
    assert_equal(again, css)
    assert_equal(pool.reused_count, 1)


def _svg_ok(text: String) -> Bool:
    try:
        validate_svg_still(text.as_bytes())
        return True
    except:
        return False


def test_fixed_point_sanitizer_regressions_and_svg_stills() raises:
    """Sanitizer and SVG-still parts of upstream fixed_point_sanitizer_strips_nested_scripts_handlers_and_active_svg."""
    assert_true(_svg_ok("<svg viewBox=\"0 0 10 10\"><rect width=\"10\" height=\"10\"/></svg>"))
    assert_false(_svg_ok("<svg><script>alert(1)</script></svg>"))
    assert_false(_svg_ok("<svg onload=\"alert(1)\"></svg>"))
    assert_true(_svg_ok("<?xml version=\"1.0\"?><svg><rect width=\"1\" height=\"1\"/></svg>"))
    assert_false(_svg_ok("<?xml-stylesheet type=\"text/xsl\" href=\"evil.xsl\"?><svg/>"))
    assert_false(_svg_ok("<!DOCTYPE svg><svg></svg>"))
    assert_false(_svg_ok("<svg><foreignObject><div/></foreignObject></svg>"))
    assert_false(
        _svg_ok(
            "<svg xmlns:svg=\"http://www.w3.org/2000/svg\"><svg:script>alert(1)</svg:script></svg>"
        )
    )

    # Regression: stray quote in malformed tag must terminate cleanly without hanging.
    var malformed = sanitize_html_fragment("<p a\">b\">")
    assert_equal(malformed, "<p>b\">")
    assert_true(_svg_ok("<svg a\">b\">"))

    # Regression: truncated tag interrupted by `<` escapes its `<` so attributes stay inert.
    var truncated = sanitize_html_fragment("<img src=x onerror=alert(1) <b>hi</b>")
    assert_true(truncated.startswith("&lt;img "))
    assert_false("<img" in truncated)
    assert_true("<b>hi</b>" in truncated)

    # Regression: closing tag with stray quote/junk emits canonical `</p>` and strips following script.
    var bad_close = sanitize_html_fragment("<p>a</p \"><script>alert(1)</script>\">")
    assert_true(bad_close.startswith("<p>a</p>"))
    assert_false("<script" in bad_close.lower())
    assert_false("alert(1)" in bad_close)

    # Regression: XML namespace-prefixed disallowed tags (`<svg:script>`) are stripped.
    var ns_script = sanitize_html_fragment("<div><svg:script>evil()</svg:script><p>safe</p></div>")
    assert_false("evil()" in ns_script)
    assert_false("script" in ns_script.lower())
    assert_true("<p>safe</p>" in ns_script)


# ---- build_bundle, render, disk and script tests (upstream tests.rs, 143.12 and 143.5 parts) ----


def _b(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _str(b: List[UInt8]) -> String:
    return String(unsafe_from_utf8=Span(b))


def _sub(s: String, start: Int, end: Int) -> String:
    var src = s.as_bytes()
    var out = List[UInt8]()
    for i in range(start, end):
        out.append(src[i])
    return _str(out)


def _sample_scenario() -> ScenarioMetadata:
    return ScenarioMetadata(
        story="transcript/expand-tool-result",
        title="Expand tool result in seeded transcript",
        variant=Optional[String]("long-output"),
        fixture_id="seeded-transcript-v1",
        font_pack_id="inter-4.0+plex-mono",
        seed=42,
        virtual_clock="2026-06-01T12:00:00Z",
        theme=PreviewTheme.Dark,
        scale=Float32(2.0),
        height_px=720,
        git=GitMetadata(
            Optional[String]("1111111111111111111111111111111111111111"),
            Optional[String]("2222222222222222222222222222222222222222"),
            Optional[String]("dev"),
            Optional[String]("feat/expand-tool"),
        ),
    )


def _sample_actions() -> List[ActionStep]:
    var out = List[ActionStep]()
    out.append(ActionStep(0, 0.0, "mark", Optional[String](), Optional[String]("mark: initial")))
    out.append(
        ActionStep(
            1, 0.25, "tap", Optional[String]("tool-card-toggle"), Optional[String]("(180, 96)")
        )
    )
    return out^


def _sample_interactive(requires_jspi: Bool, wasm_size: Int) -> InteractiveInput:
    var wasm = List[UInt8]()
    wasm.append(0x00)
    wasm.append(0x61)
    wasm.append(0x73)
    wasm.append(0x6D)
    for _ in range(max(wasm_size - 4, 0)):
        wasm.append(0x01)
    var support = List[NamedBytes]()
    support.append(
        NamedBytes(
            "snippets/rune-0123abcd/src/platform/web/bridge.js",
            "text/javascript; charset=utf-8",
            _b("export function boot(opts) { return opts; }\n"),
        )
    )
    return InteractiveInput(
        NamedBytes(
            "story.js",
            "text/javascript; charset=utf-8",
            _b(
                "import { boot } from './snippets/rune-0123abcd/src/platform/web/bridge.js';\n"
                "export default async function init(opts) { return boot(opts); }\n"
                "export async function start_story() {}\n"
            ),
        ),
        NamedBytes("story_bg.wasm", "application/wasm", wasm^),
        support^,
        requires_jspi,
        True,
        True,
    )


def _sample_input(with_baseline: Bool, var interactive: Optional[InteractiveInput]) -> PreviewBuildInput:
    var viewports = List[ViewportInput]()
    var base_html_1: Optional[String]
    var base_css_1: Optional[String]
    var base_nodes_1: Optional[Int]
    if with_baseline:
        base_html_1 = Optional[String]("<div data-rune-static><p>Tool output collapsed</p></div>")
        base_css_1 = Optional[String](".a0{display:flex;color:#fff}")
        base_nodes_1 = Optional[Int](2)
    else:
        base_html_1 = Optional[String]()
        base_css_1 = Optional[String]()
        base_nodes_1 = Optional[Int]()
    viewports.append(
        ViewportInput(
            1024,
            720,
            "<div data-rune-static><p><span style=\"color:#6ea8fe;font-weight:600\">Tool output expanded</span></p><p>42 lines shown</p></div>",
            ".a0{display:flex;color:#fff}",
            Optional[Int](4),
            Optional[NamedBytes](),
            base_html_1^,
            base_css_1^,
            base_nodes_1,
            Optional[NamedBytes](),
            1,
            0,
        )
    )
    var base_html_2: Optional[String]
    var base_css_2: Optional[String]
    var base_nodes_2: Optional[Int]
    if with_baseline:
        base_html_2 = Optional[String]("<div data-rune-static><p>Same narrow view</p></div>")
        base_css_2 = Optional[String](".a0{flex-direction:column}")
        base_nodes_2 = Optional[Int](2)
    else:
        base_html_2 = Optional[String]()
        base_css_2 = Optional[String]()
        base_nodes_2 = Optional[Int]()
    viewports.append(
        ViewportInput(
            360,
            720,
            "<div data-rune-static><p>Same narrow view</p></div>",
            ".a0{flex-direction:column}",
            Optional[Int](2),
            Optional[NamedBytes](),
            base_html_2^,
            base_css_2^,
            base_nodes_2,
            Optional[NamedBytes](),
            0,
            0,
        )
    )
    var handoff = List[HandoffMeasurement]()
    handoff.append(
        HandoffMeasurement(
            360,
            "inter-4.0+plex-mono",
            Optional[Float64](0.5),
            Optional[Float64](0.0),
            Optional[Float64](18.4),
            "Measured on desktop Chromium for this viewport and font pack.",
        )
    )
    handoff.append(
        HandoffMeasurement(
            1024,
            "inter-4.0+plex-mono",
            Optional[Float64](),
            Optional[Float64](),
            Optional[Float64](),
            "Unmeasured.",
        )
    )
    var notes = List[String]()
    notes.append("Single-window synthetic fixture; zero network requests.")
    return PreviewBuildInput(
        _sample_scenario(),
        viewports^,
        _sample_actions(),
        handoff^,
        List[Tuple[AssetRole, NamedBytes]](),
        interactive^,
        notes^,
    )


def _tmp_dir(label: String) raises -> String:
    return mkdtemp(prefix="rune-preview-test-" + label + "-")


def _rm_rf(path: String) raises:
    if isdir(path):
        for name in listdir(path):
            _rm_rf(join(path, name))
        rmdir(path)
    else:
        try:
            remove(path)
        except:
            pass


def _header(headers: List[Tuple[String, String]], key: String) raises -> String:
    for h in headers:
        if h[0] == key:
            return h[1]
    raise Error("missing header " + key)


def test_manifest_round_trip_hash_determinism_and_snippets_tree() raises:
    var first = build_bundle(
        _sample_input(True, Optional[InteractiveInput](_sample_interactive(True, 128)))
    )
    var second = build_bundle(
        _sample_input(True, Optional[InteractiveInput](_sample_interactive(True, 128)))
    )
    assert_equal(first.manifest_json, second.manifest_json)
    assert_equal(first.index_html, second.index_html)
    assert_equal(len(first.files), len(second.files))
    for key in first.files.keys():
        assert_true(key in second.files)
        assert_true(first.files[key] == second.files[key])
    assert_equal(Int(first.manifest.viewport_widths[0]), 360)
    assert_equal(Int(first.manifest.viewport_widths[1]), 1024)
    assert_equal(first.manifest.format, String(FORMAT_ID))
    assert_equal(Int(first.manifest.schema_version), Int(SCHEMA_VERSION))
    assert_equal(first.manifest.diff.identical_viewports, 1)
    assert_equal(first.manifest.diff.changed_viewports, 1)
    assert_true(first.manifest.diff.reused_asset_count >= 3)
    assert_equal(first.manifest.viewports[0].head_html, first.manifest.viewports[0].baseline_html.value())
    assert_equal(first.manifest.viewports[1].head_css, first.manifest.viewports[1].baseline_css.value())

    # Interactive tree keeps the relative `./snippets/.../bridge.js` import path beneath one
    # content-addressed root.
    var inter = first.manifest.interactive.value().copy()
    var entry = inter.entry_js
    assert_true(entry.endswith("/story.js"))
    var tree_dir = _sub(entry, 0, entry.byte_length() - String("/story.js").byte_length())
    assert_true(tree_dir.startswith("assets/") and tree_dir.endswith("-interactive"))
    assert_equal(inter.wasm_asset, tree_dir + "/story_bg.wasm")
    var snippet_path = tree_dir + "/snippets/rune-0123abcd/src/platform/web/bridge.js"
    assert_true(snippet_path in first.files)

    var parsed = manifest_from_json_str(first.manifest_json)
    assert_equal(manifest_to_json_pretty(parsed), first.manifest_json)
    for asset in parsed.assets:
        assert_true(is_safe_relative_asset_path(asset.path))
        assert_true(is_valid_blake3_hex(asset.blake3))
        var raw = first.files[asset.path].copy()
        assert_equal(UInt64(len(raw)), asset.bytes)
        assert_equal(content_hash(Span(raw)), asset.blake3)


def test_asset_pool_keys_dedup_by_digest_and_extension_bundle() raises:
    var input = _sample_input(False, Optional[InteractiveInput]())
    input.viewports[0].head_css = String("")
    input.extra_assets.append(
        (AssetRole.InteractiveSupport, NamedBytes("empty.js", "text/javascript; charset=utf-8", List[UInt8]()))
    )
    var bundle = build_bundle(input^)
    var css_path = bundle.manifest.viewports[1].head_css
    assert_true(css_path.endswith(".css"))
    var found_js = False
    for a in bundle.manifest.assets:
        if a.path.endswith(".js") and a.bytes == 0:
            found_js = True
    assert_true(found_js)


def test_static_frames_inline_css_with_style_escape_and_no_top_level_html_links() raises:
    var input = _sample_input(True, Optional[InteractiveInput]())
    input.viewports[0].head_css = String(
        '.a0{content:"</STYLE><script>evil()</script>";color:#fff}'
    )
    var bundle = build_bundle(input^)
    var html = bundle.index_html

    # Pure HTML/CSS comparison controls for JS-disabled browsing.
    assert_true("id=\"view-side\" checked" in html)
    assert_true("id=\"view-head\"" in html)
    assert_true("id=\"view-base\"" in html)
    assert_true("id=\"view-diff\"" in html)
    assert_true("<noscript>" in html)
    assert_true("<iframe sandbox=\"\" referrerpolicy=\"no-referrer\"" in html)

    # Static-only index.html CSP: no 'unsafe-inline' or 'unsafe-eval' in the page policy.
    var policy = build_security_policy(False)
    assert_false("'unsafe-inline'" in policy.meta_csp)
    assert_false("'unsafe-eval'" in policy.meta_csp)
    assert_true(
        policy.frame_csp.startswith("default-src 'none'; style-src 'unsafe-inline'; img-src data:")
    )
    var page_csp = _header(policy.recommended_headers, "Content-Security-Policy (index.html)")
    assert_true("style-src 'self'" in page_csp)
    assert_true("frame-ancestors 'none'" in page_csp)
    var frame_csp = _header(
        policy.recommended_headers, "Content-Security-Policy (assets/*-frame-*.html)"
    )
    assert_true("style-src 'unsafe-inline'" in frame_csp)
    assert_true("frame-ancestors 'self'" in frame_csp)
    assert_false("<script" in html)
    assert_false("<style" in html)

    # Raw HTML frames and SVG stills are never exposed as navigable same-origin links.
    assert_false("Open frame" in html)
    assert_false("<a href=\"assets/" in html)

    # The snapshot frame inlines escaped <style data-rune-static> and keeps the harmless span style.
    var frame = _str(bundle.files[bundle.manifest.viewports[1].head_html].copy())
    assert_true("<style data-rune-static>" in frame)
    assert_false("<link rel=\"stylesheet\"" in frame)
    assert_false("</STYLE><script>" in frame)
    assert_true("<\\/STYLE>" in frame)
    assert_true("style=\"color:#6ea8fe;font-weight:600\"" in frame)


def test_fixed_point_sanitizer_bundle_part() raises:
    var payload = "<script>alert('xss')</script>\" onclick=\"evil()\" 'onmouseover='x"
    var input = _sample_input(True, Optional[InteractiveInput](_sample_interactive(True, 64)))
    input.scenario.title = payload
    input.viewports[0].head_html = String(
        "<div>"
        "<scr<script></script>ipt>nested_xss()</script>"
        '<iframe src="https://evil.example"></iframe>'
        '<object data="javascript:alert(1)"></object>'
        '<embed src="evil.swf">'
        '<meta http-equiv="refresh" content="0;url=https://evil.example">'
        '<base href="https://evil.example/">'
        "<style>body{background:url(https://evil.example)}</style>"
        '<a href="java&#x09;script:alert(1)" onclick="steal()">bad1</a>'
        '<a href="&#106avascript:alert(2)" ONMOUSEOVER=steal()>bad2</a>'
        "<img src=\"data:text/html,<script>alert(3)</script>\" onerror=\"x()\">"
        '<span style="color:#4fd18b;background:url(https://evil.example)">keep-color</span>'
        "</div>"
    )
    var bundle = build_bundle(input^)
    assert_false("<script>alert(" in bundle.index_html)
    assert_false("\" onclick=\"evil()\"" in bundle.index_html)

    var frame = _str(bundle.files[bundle.manifest.viewports[1].head_html].copy())
    var body_at = frame.find("<body>").value() + String("<body>").byte_length()
    var body = _sub(frame, body_at, frame.byte_length())
    var lower = body.lower()
    for forbidden in [
        "<script", "<iframe", "<object", "<embed", "<meta", "<base", "<style", "onclick",
        "onmouseover", "onerror", "javascript:", "data:text/html", "url(",
    ]:
        assert_false(String(forbidden) in lower)
    assert_true("style=\"color:#4fd18b\"" in body)
    assert_true("keep-color" in body)

    var bad_svg = _sample_input(False, Optional[InteractiveInput]())
    bad_svg.viewports[0].head_still = Optional[NamedBytes](
        NamedBytes("w1024.svg", "image/svg+xml", _b("<svg><script>evil()</script></svg>"))
    )
    var rejected = False
    try:
        _ = build_bundle(bad_svg^)
    except:
        rejected = True
    assert_true(rejected)


def test_interactive_on_demand_gating_loader_lifecycle_and_oversized_warning() raises:
    var oversized = Int(RECOMMENDED_INTERACTIVE_WARN_BYTES) + 64
    var bundle = build_bundle(
        _sample_input(True, Optional[InteractiveInput](_sample_interactive(True, oversized)))
    )
    var spec = bundle.manifest.interactive.value().copy()
    assert_true(spec.requires_jspi)
    assert_true(spec.oversized_warning)
    assert_true(bundle.manifest.diff.static_transfer_bytes < 64 * 1024)

    # Interactive CSP keeps script-src free of 'unsafe-inline' and 'unsafe-eval'; inline styles
    # stay allowed for the live canvas.
    var inter_policy = build_security_policy(True)
    assert_true("script-src 'self' 'wasm-unsafe-eval';" in inter_policy.meta_csp)
    assert_true("style-src 'self' 'unsafe-inline';" in inter_policy.meta_csp)

    var loader = _str(bundle.files[spec.loader_js].copy())
    assert_true("WebAssembly.Suspending" in loader)
    assert_true("WebAssembly.promising" in loader)
    assert_true("protocol === \"file:\"" in loader)
    assert_true("removeEventListener(\"runepresent\"" in loader)
    assert_true("Promise.resolve(mod.start_story(" in loader)
    assert_true("Promise.resolve(mod.start())" in loader)
    # `active = true` must precede `mod.start()` so sync `runepresent` events are not dropped.
    var active_pos = loader.find("active = true;").value()
    var start_pos = loader.find("mod.start_story(").value()
    assert_true(active_pos < start_pos)
    assert_false("innerHTML" in loader)


def test_disk_round_trip_tamper_detection_and_byte_budget() raises:
    var dir = _tmp_dir("disk")
    var bundle = build_bundle(
        _sample_input(True, Optional[InteractiveInput](_sample_interactive(False, 64)))
    )
    write_bundle(dir, bundle)

    var loaded = load_manifest(dir)
    assert_equal(manifest_to_json_pretty(loaded), bundle.manifest_json)
    verify_bundle_assets(dir, loaded)

    # ByteBudget rejects reads once the cumulative limit is exhausted.
    var probe = join(dir, "probe.bin")
    Path(probe).write_bytes(List[UInt8](length=100, fill=0xAB))
    var budget = ByteBudget(150)
    _ = read_file_with_budget(probe, 200, budget)
    assert_equal(Int(budget.remaining), 50)
    var second_failed = False
    try:
        _ = read_file_with_budget(probe, 200, budget)
    except:
        second_failed = True
    assert_true(second_failed)

    # Mutating one byte of a nested interactive asset fails verification.
    var target_rel = loaded.interactive.value().wasm_asset
    var target_path = check_no_symlink_within(dir, target_rel)
    var tampered = read_file_bounded(target_path, 1 << 20)
    tampered[0] = tampered[0] ^ 0xFF
    Path(target_path).write_bytes(tampered)
    var message = String("")
    try:
        verify_bundle_assets(dir, loaded)
    except e:
        message = String(e)
    assert_true("blake3 digest mismatch" in message)
    _rm_rf(dir)


def test_rejects_symlinks_on_verify_and_write() raises:
    var dir = _tmp_dir("symlink")
    var bundle = build_bundle(_sample_input(False, Optional[InteractiveInput]()))
    write_bundle(dir, bundle)

    var outside = join(dir, "outside.txt")
    Path(outside).write_bytes(_b("secret"))
    var link_dir = join(dir, "bad-out")
    makedirs(link_dir)
    var target = _b(outside)
    target.append(0)
    var link = _b(join(link_dir, "manifest.json"))
    link.append(0)
    _ = external_call["symlink", Int32](target.unsafe_ptr(), link.unsafe_ptr())

    var write_failed = False
    try:
        write_bundle(link_dir, bundle)
    except:
        write_failed = True
    assert_true(write_failed)
    var load_failed = False
    try:
        _ = load_manifest(link_dir)
    except:
        load_failed = True
    assert_true(load_failed)
    _rm_rf(dir)


def test_parse_action_script_aligns_with_script_rs_tap_and_key_rules() raises:
    var raw = """[
        {"t": 0.0, "mark": "ready"},
        {"t": 0.1, "key": "submit"},
        {"t": 0.2, "type": "key", "name": "Enter"},
        {"t": 0.5, "x": 120, "y": 48}
    ]"""
    var steps = parse_action_script_json(raw)
    assert_equal(len(steps), 4)
    assert_equal(steps[0].kind, "mark")
    assert_equal(steps[1].kind, "tap")
    assert_equal(steps[1].target.value(), "submit")
    assert_equal(steps[2].kind, "key")
    assert_equal(steps[2].detail.value(), "key: Enter")
    assert_equal(steps[3].kind, "tap")
    assert_equal(steps[3].detail.value(), "(120, 48)")

    var obj = """{"events": [{"t": 1.25, "text": "hello"}]}"""
    assert_equal(parse_action_script_json(obj)[0].kind, "text")
    var neg_failed = False
    try:
        _ = parse_action_script_json("""[{"t": -1.0, "mark": "bad"}]""")
    except:
        neg_failed = True
    assert_true(neg_failed)
    var nope_failed = False
    try:
        _ = parse_action_script_json("""{"nope": []}""")
    except:
        nope_failed = True
    assert_true(nope_failed)


def _vm_invalid(m: PreviewManifest) -> Bool:
    try:
        validate_manifest(m)
        return False
    except:
        return True


def _vm_parse_fails(raw: String) -> Bool:
    try:
        _ = manifest_from_json_str(raw)
        return False
    except:
        return True


def test_manifest_validation_security_overrides_and_overcaps() raises:
    """Validation part of upstream manifest_validation_rejects_unsafe_paths_security_overrides_and_overcaps.
    The path-rule list is covered by test_manifest_asset_path_rules."""
    var base = build_bundle(_sample_input(True, Optional(_sample_interactive(True, 64))))

    var wrong_ver = base.manifest.copy()
    wrong_ver.schema_version = UInt32(99)
    assert_true(_vm_invalid(wrong_ver))

    var bad_csp = base.manifest.copy()
    bad_csp.security.meta_csp = String("default-src * 'unsafe-inline'")
    assert_true(_vm_invalid(bad_csp))

    # Even an unvalidated tampered manifest renders the canonical strict CSP.
    var rendered = render_index_html(bad_csp)
    assert_false("default-src *" in rendered)
    assert_true("script-src &#39;self&#39; &#39;wasm-unsafe-eval&#39;" in rendered)

    var bad_sandbox = base.manifest.copy()
    bad_sandbox.security.iframe_sandbox = String("allow-scripts allow-same-origin")
    assert_true(_vm_invalid(bad_sandbox))

    var crlf_hdr = base.manifest.copy()
    crlf_hdr.security.recommended_headers.append((String("X-Test"), String("ok\r\nInjected: 1")))
    assert_true(_vm_invalid(crlf_hdr))

    var too_many_notes = base.manifest.copy()
    too_many_notes.notes = List[String]()
    for _ in range(MAX_NOTES + 1):
        too_many_notes.notes.append(String("n"))
    assert_true(_vm_invalid(too_many_notes))

    var mismatch_gpu = base.manifest.copy()
    mismatch_gpu.capabilities.requires_webgpu = False
    assert_true(_vm_invalid(mismatch_gpu))

    var mismatch_base = base.manifest.copy()
    mismatch_base.diff.has_baseline = False
    mismatch_base.capabilities.baseline_comparison = False
    assert_true(_vm_invalid(mismatch_base))

    var net_req = base.manifest.copy()
    net_req.capabilities.requires_network = True
    assert_true(_vm_invalid(net_req))

    var oversized_asset = base.manifest.copy()
    oversized_asset.assets[0].bytes = MAX_SINGLE_ASSET_BYTES + UInt64(1)
    assert_true(_vm_invalid(oversized_asset))

    var too_big_json = String(" ") * (MAX_MANIFEST_BYTES + 1)
    assert_true(_vm_parse_fails(too_big_json))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
