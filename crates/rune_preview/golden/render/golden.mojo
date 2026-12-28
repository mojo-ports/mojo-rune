# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/render.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Golden driver: same fixtures, cases and output as render_ref.rs (Rust side compiles the upstream
# render.rs, render/compare.rs, sanitize and assets unchanged via #[path]).
# Run: pixi run mojo run --Werror --fp-mode contract=off -I crates crates/rune_preview/golden/render/golden.mojo
#      > crates/rune_preview/golden/render/mojo_out.txt; diff rust_out.txt mojo_out.txt
from std.collections import Optional
from rune_preview.manifest import (
    ActionStep,
    AssetRole,
    BundleDiffSummary,
    CapabilitiesSpec,
    FORMAT_ID,
    GitMetadata,
    HandoffMeasurement,
    HashedAsset,
    InteractiveSpec,
    JSPI_MIN_BROWSERS,
    PreviewManifest,
    PreviewTheme,
    SCHEMA_VERSION,
    ScenarioMetadata,
    ViewportAssets,
    ViewportDiffStats,
    canonical_security_policy,
)
from rune_preview.render.mod import render_index_html, render_snapshot_frame_html
from rune_preview.render.compare import escape_html, format_bytes, format_signed


comptime H = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"


def _os(s: String) -> Optional[String]:
    return Optional[String](s)


def _oi(v: Int) -> Optional[Int]:
    return Optional[Int](v)


def _of(v: Float64) -> Optional[Float64]:
    return Optional[Float64](v)


def vp(
    width: UInt32,
    height: UInt32,
    head_nodes: Int,
    has_base: Bool,
    omitted_in: Int,
    omitted_sec: Int,
) -> ViewportAssets:
    var w = String(width)
    var head_still = Optional[String]()
    if width == 390:
        head_still = _os("assets/ccc-still-w390.png")
    var base_html = Optional[String]()
    var base_css = Optional[String]()
    var base_nodes = Optional[Int]()
    if has_base:
        base_html = _os("assets/ddd-frame-w" + w + ".html")
        base_css = _os("assets/eee.css")
        base_nodes = _oi(10)
    return ViewportAssets(
        width,
        height,
        "assets/aaa-frame-w" + w + ".html",
        "assets/bbb.css",
        head_still,
        base_html,
        base_css,
        Optional[String](),
        head_nodes,
        base_nodes,
        omitted_in,
        omitted_sec,
    )


def diffstat(width: UInt32, head_nodes: Int, base_nodes: Int, changed: Bool) -> ViewportDiffStats:
    var samples = List[String]()
    if changed:
        samples.append("+ hello")
        samples.append("- world")
    var delta = Int64(head_nodes - base_nodes)
    return ViewportDiffStats(
        width,
        head_nodes,
        base_nodes,
        delta,
        900,
        800,
        Int64(100) if changed else Int64(0),
        500,
        520,
        Int64(-20) if changed else Int64(0),
        not changed,
        not changed,
        3 if changed else 0,
        1 if changed else 0,
        2 if changed else 0,
        0,
        samples^,
    )


def asset(path: String, nbytes: UInt64, media: String, role: AssetRole) -> HashedAsset:
    return HashedAsset(path, String(H), nbytes, media, role)


def fixture_static() -> PreviewManifest:
    var vps = List[ViewportAssets]()
    vps.append(vp(390, 844, 12, True, 1, 0))
    vps.append(vp(1280, 720, 30, False, 0, 0))
    var widths = List[UInt32]()
    widths.append(390)
    widths.append(1280)
    var actions = List[ActionStep]()
    actions.append(ActionStep(0, 0.0, "click", _os("#buy"), Optional[String]()))
    actions.append(ActionStep(1, 1.5, "type", Optional[String](), _os("hi <b>")))
    var dvps = List[ViewportDiffStats]()
    dvps.append(diffstat(390, 12, 10, True))
    dvps.append(diffstat(1280, 30, 0, False))
    var handoff = List[HandoffMeasurement]()
    handoff.append(
        HandoffMeasurement(390, "inter-v4", _of(1.234), Optional[Float64](), _of(16.0), "note a")
    )
    var assets = List[HashedAsset]()
    assets.append(asset("assets/abc.css", 1500, "text/css", AssetRole.ChromeCss))
    assets.append(asset("assets/x-frame.html", 3000000, "text/html", AssetRole.HeadHtml))
    var notes = List[String]()
    notes.append("note <one>")
    notes.append("two & three")
    var git = GitMetadata(
        _os("0123456789abcdef0123"), _os("fedcba9876543210"), _os("main"), Optional[String]()
    )
    var scenario = ScenarioMetadata(
        "checkout",
        "Checkout <Cart>",
        _os("compact"),
        "fx-1",
        "inter-v4",
        42,
        "2026-01-01T00:00:00Z",
        PreviewTheme.Dark,
        Float32(1.5),
        800,
        git^,
    )
    var diff = BundleDiffSummary(True, 0, 1, 2, 2048, 3000000, 0, dvps^)
    var caps = CapabilitiesSpec(
        True, True, False, False, False, False, False, False, False, String(JSPI_MIN_BROWSERS)
    )
    return PreviewManifest(
        String(FORMAT_ID),
        SCHEMA_VERSION,
        scenario^,
        widths^,
        vps^,
        actions^,
        diff^,
        handoff^,
        caps^,
        Optional[InteractiveSpec](),
        canonical_security_policy(False),
        "assets/chrome-0.css",
        assets^,
        notes^,
    )


def fixture_interactive() -> PreviewManifest:
    var vps = List[ViewportAssets]()
    vps.append(vp(800, 600, 5, False, 0, 0))
    var widths = List[UInt32]()
    widths.append(800)
    var dvps = List[ViewportDiffStats]()
    dvps.append(diffstat(800, 5, 0, False))
    var scenario = ScenarioMetadata(
        "s2",
        "Dash",
        Optional[String](),
        "fx-1",
        "inter-v4",
        42,
        "2026-01-01T00:00:00Z",
        PreviewTheme.Light,
        Float32(2.0),
        800,
        GitMetadata.empty(),
    )
    var diff = BundleDiffSummary(False, 0, 0, 2, 2048, 3000000, 0, dvps^)
    var caps = CapabilitiesSpec(
        True, False, True, False, False, True, True, False, False, String(JSPI_MIN_BROWSERS)
    )
    var inter = InteractiveSpec(
        "assets/t-interactive/entry.js",
        "assets/t-interactive/app.wasm",
        "assets/loader.js",
        2500000,
        True,
        True,
        False,
        True,
        "rune-interactive-stage",
    )
    return PreviewManifest(
        String(FORMAT_ID),
        SCHEMA_VERSION,
        scenario^,
        widths^,
        vps^,
        List[ActionStep](),
        diff^,
        List[HandoffMeasurement](),
        caps^,
        Optional[InteractiveSpec](inter^),
        canonical_security_policy(True),
        "assets/chrome-0.css",
        List[HashedAsset](),
        List[String](),
    )


def fixture_interactive_small() -> PreviewManifest:
    var m = fixture_interactive()
    m.scenario.story = "s3 <x>"
    m.diff.has_baseline = True
    m.diff.changed_viewports = 1
    m.viewports[0].baseline_html = _os("assets/q-frame.html")
    m.viewports[0].baseline_css = _os("assets/q.css")
    m.viewports[0].baseline_nodes = _oi(4)
    m.diff.viewports[0] = diffstat(800, 5, 4, True)
    m.interactive.value().requires_jspi = False
    m.interactive.value().requires_webgpu = False
    m.interactive.value().supports_webgl2 = True
    m.interactive.value().oversized_warning = False
    return m^


def main() raises:
    print("escape|" + escape_html("a&b<c>\"d'e"))
    print(
        "bytes|" + format_bytes(0) + "|" + format_bytes(1023) + "|" + format_bytes(1024) + "|"
        + format_bytes(1536) + "|" + format_bytes(1048575) + "|" + format_bytes(3000000)
    )
    print("signed|" + format_signed(0) + "|" + format_signed(5) + "|" + format_signed(-5))
    print(
        render_snapshot_frame_html(
            "sto<ry",
            390,
            "a{}</STYLE>x",
            "<p onclick=x>hi</p><script>bad</script>",
            "default-src 'none'",
        ),
        end="",
    )
    print(render_index_html(fixture_static()), end="")
    print(render_index_html(fixture_interactive()), end="")
    print(render_index_html(fixture_interactive_small()), end="")
