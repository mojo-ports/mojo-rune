# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/validate.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Golden driver: same fixtures, cases and line format as validate_ref.rs (Rust side compiles upstream
# validate.rs and bundle/pool.rs unchanged).
# Run: pixi run mojo run --Werror --fp-mode contract=off -I crates crates/rune_preview/golden/validate/golden.mojo
#      > crates/rune_preview/golden/validate/mojo_out.txt; diff rust_out.txt mojo_out.txt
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
from rune_preview.validate import validate_manifest
from rune_preview.bundle.pool import AssetPool


comptime H = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"


def _repeat(s: String, n: Int) -> String:
    var out = String("")
    for _ in range(n):
        out += s
    return out


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def asset(path: String, nbytes: UInt64, role: AssetRole) -> HashedAsset:
    return HashedAsset(path, String(H), nbytes, "text/html", role)


def vp_diff(w: UInt32) -> ViewportDiffStats:
    return ViewportDiffStats(
        w, 1, 0, 0, 1, 0, 0, 1, 0, 0, False, False, 0, 0, 0, 0, List[String]()
    )


def base() -> PreviewManifest:
    var scenario = ScenarioMetadata(
        "story",
        "title",
        None,
        "fx",
        "fp",
        1,
        "vc",
        PreviewTheme.Light,
        Float32(1.0),
        600,
        GitMetadata.empty(),
    )
    var viewports = List[ViewportAssets]()
    viewports.append(
        ViewportAssets(
            800,
            600,
            "assets/aaaaaaaaaaaaaaaa-head.html",
            "assets/bbbbbbbbbbbbbbbb-head.css",
            None,
            None,
            None,
            None,
            1,
            None,
            0,
            0,
        )
    )
    var diff_vps = List[ViewportDiffStats]()
    diff_vps.append(vp_diff(800))
    var diff = BundleDiffSummary(False, 0, 0, 0, 0, 0, 0, diff_vps^)
    var caps = CapabilitiesSpec(
        True, False, False, False, False, False, False, False, False, String(JSPI_MIN_BROWSERS)
    )
    var assets = List[HashedAsset]()
    assets.append(asset("assets/aaaaaaaaaaaaaaaa-head.html", 10, AssetRole.HeadHtml))
    assets.append(asset("assets/bbbbbbbbbbbbbbbb-head.css", 10, AssetRole.HeadCss))
    assets.append(asset("assets/cccccccccccccccc-chrome.css", 10, AssetRole.ChromeCss))
    var widths = List[UInt32]()
    widths.append(800)
    return PreviewManifest(
        String(FORMAT_ID),
        SCHEMA_VERSION,
        scenario^,
        widths^,
        viewports^,
        List[ActionStep](),
        diff^,
        List[HandoffMeasurement](),
        caps^,
        None,
        canonical_security_policy(False),
        "assets/cccccccccccccccc-chrome.css",
        assets^,
        List[String](),
    )


def make_case(i: Int) -> PreviewManifest:
    var m = base()
    if i == 1:
        m.format = "bogus"
    if i == 2:
        m.schema_version = 2
    if i == 3:
        m.scenario.story = ""
    if i == 4:
        m.scenario.title = " \t "
    if i == 5:
        m.scenario.variant = Optional[String]("v\0x")
    if i == 6:
        m.scenario.scale = Float32(0.0)
    if i == 7:
        m.scenario.scale = Float32(17.0)
    if i == 8:
        m.scenario.height_px = 0
    if i == 9:
        m.viewports.clear()
        m.viewport_widths.clear()
    if i == 10:
        m.viewport_widths.clear()
        m.viewport_widths.append(801)
    if i == 11:
        m.actions.append(ActionStep(3, 90000.0, "tap", None, None))
    if i == 12:
        m.assets.append(asset("assets/aaaaaaaaaaaaaaaa-head.html", 1, AssetRole.HeadHtml))
    if i == 13:
        m.assets[0].blake3 = "xyz"
    if i == 14:
        m.assets[0].bytes = 64 * 1024 * 1024 + 1
    if i == 15:
        m.assets[0].bytes = 64 * 1024 * 1024
        m.assets[1].bytes = 64 * 1024 * 1024
        m.assets[2].bytes = 1
    if i == 16:
        m.chrome_css = "assets/dddddddddddddddd-x.css"
    if i == 17:
        m.assets[0].path = "../secret.js"
    if i == 18:
        m.assets.append(asset("assets/CCCCCCCCCCCCCCCC-CHROME.css", 1, AssetRole.ChromeCss))
    if i == 19:
        m.assets.append(asset("assets/cccccccccccccccc-CHROME.css", 1, AssetRole.ChromeCss))
    if i == 20:
        var vp = m.viewports[0].copy()
        vp.width_px = 700
        m.viewports.append(vp^)
        m.viewport_widths.append(700)
        m.diff.viewports.append(vp_diff(700))
    if i == 21:
        m.viewports[0].baseline_html = Optional[String]("assets/aaaaaaaaaaaaaaaa-head.html")
    if i == 22:
        m.diff.has_baseline = True
    if i == 23:
        m.capabilities.requires_network = True
    if i == 24:
        m.handoff.append(
            HandoffMeasurement(800, "fp", Optional[Float64](-1.0), None, None, "n")
        )
    if i == 25:
        m.handoff.append(
            HandoffMeasurement(800, "fp", None, None, None, "a\0b")
        )
    if i == 26:
        var notes = List[String]()
        for _ in range(65):
            notes.append("n")
        m.notes = notes^
    if i == 27:
        m.security.referrer_policy = "unsafe-url"
    if i == 28:
        m.security.recommended_headers.append(("X-Test", "ok\r\nInjected: 1"))
    if i == 29:
        m.scenario.git.baseline_rev = Optional[String](_repeat("r", 5000))
    if i == 30:
        m.capabilities.requires_jspi = True
    if i == 31:
        m.security.origin_isolation_note = _repeat("x", 4097)
    return m^


def interactive_case(i: Int) -> PreviewManifest:
    var m = base()
    var mount = String("root-1_x")
    if i == 0:
        mount = "bad id"
    m.interactive = Optional[InteractiveSpec](
        InteractiveSpec(
            "assets/aaaaaaaaaaaaaaaa-head.html",
            "assets/bbbbbbbbbbbbbbbb-head.css",
            "assets/cccccccccccccccc-chrome.css",
            10,
            False,
            False,
            False,
            False,
            mount,
        )
    )
    m.capabilities.interactive_available = True
    m.security = canonical_security_policy(True)
    return m^


def report_validate(i: Int, m: PreviewManifest):
    try:
        validate_manifest(m)
        print("validate", i, "ok")
    except e:
        print("validate", i, "err", String(e))


def pool_line(tag: String, p: AssetPool, result: String):
    var sum: UInt64 = 0
    for e in p.entries.values():
        sum += e.bytes
    print(
        "pool", tag, "ok", result, "reused", p.reused_count, p.reused_bytes,
        "entries", len(p.entries), "bytes", sum,
    )


def main() raises:
    for i in range(32):
        report_validate(i, make_case(i))
    for i in range(2):
        report_validate(100 + i, interactive_case(i))

    var p = AssetPool()
    try:
        var r = p.insert(AssetRole.ChromeCss, "style", "css", "text/css", _bytes("body{}"))
        pool_line("1", p, r)
    except e:
        print("pool 1 err", String(e))
    try:
        var r = p.insert(AssetRole.ChromeCss, "style", "css", "text/css", _bytes("body{}"))
        pool_line("2", p, r)
    except e:
        print("pool 2 err", String(e))
    try:
        var r = p.insert(AssetRole.ChromeCss, "style", "js", "text/javascript", _bytes("body{}"))
        pool_line("3", p, r)
    except e:
        print("pool 3 err", String(e))
    try:
        var r = p.insert(AssetRole.InteractiveSupport, "empty", "css", "text/css", List[UInt8]())
        pool_line("4", p, r)
    except e:
        print("pool 4 err", String(e))
    try:
        var r = p.insert(AssetRole.InteractiveSupport, "empty", "js", "text/javascript", List[UInt8]())
        pool_line("5", p, r)
    except e:
        print("pool 5 err", String(e))
    try:
        var data = List[UInt8]()
        data.append(1)
        data.append(2)
        data.append(3)
        var r = p.insert(AssetRole.Font, "Weird Slug!", "../EVIL", "font/woff2", data^)
        pool_line("6", p, r)
    except e:
        print("pool 6 err", String(e))
    try:
        var data = List[UInt8]()
        data.append(9)
        var r = p.insert_exact(AssetRole.Font, "assets/ffffffffffffffff-a.bin", "application/octet-stream", data^)
        pool_line("7", p, r)
    except e:
        print("pool 7 err", String(e))
    try:
        var data = List[UInt8]()
        data.append(9)
        var r = p.insert_exact(AssetRole.Font, "assets/ffffffffffffffff-a.bin", "application/octet-stream", data^)
        pool_line("8", p, r)
    except e:
        print("pool 8 err", String(e))
    try:
        var data = List[UInt8]()
        data.append(9)
        var r = p.insert_exact(AssetRole.Font, "../x", "application/octet-stream", data^)
        pool_line("9", p, r)
    except e:
        print("pool 9 err", String(e))
