# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/bundle.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Deterministic in-memory assembly, symlink-safe bounded disk serialization, and offline
`blake3` integrity verification for story preview bundles.

Upstream `pub use super::script_summary::parse_action_script_json` is not re-exported here:
lib.mojo names it, and callers import it from rune_preview.script_summary (not yet ported).
Upstream BTreeMap assets are sorted by key where order matters; the pool's Dict is unordered.
"""
from std.collections import Dict, Optional
from rune_preview.bundle.interactive import (
    InteractiveInput,
    NamedBytes,
    insert_interactive_tree,
    is_svg_asset,
    split_name_ext,
)
from rune_preview.bundle.pool import AssetPool
from rune_preview.assets import render_chrome_css
from rune_preview.codec.read import manifest_from_json_str
from rune_preview.codec.write import manifest_to_json_pretty
from rune_preview.diff import ViewportDiffInput, compute_viewport_diff, count_html_elements
from rune_preview.fs_safe import (
    ByteBudget,
    check_no_symlink_dir,
    check_no_symlink_within,
    ensure_dir_no_symlink,
    read_file_bounded,
    read_file_with_budget,
    write_file_no_symlink,
)
from rune_preview.manifest import (
    ActionStep,
    AssetRole,
    BundleDiffSummary,
    CapabilitiesSpec,
    FORMAT_ID,
    HandoffMeasurement,
    HashedAsset,
    InteractiveSpec,
    JSPI_MIN_BROWSERS,
    MAX_ACTIONS,
    MAX_MANIFEST_BYTES,
    MAX_NOTES,
    MAX_SINGLE_ASSET_BYTES,
    MAX_TOTAL_BUNDLE_BYTES,
    MAX_VIEWPORTS,
    PreviewManifest,
    SCHEMA_VERSION,
    ScenarioMetadata,
    ViewportAssets,
    ViewportDiffStats,
    canonical_security_policy,
    content_hash,
    is_safe_relative_asset_path,
)
from rune_preview.render.mod import render_index_html, render_snapshot_frame_html
from rune_preview.sanitize.mod import sanitize_html_fragment, validate_svg_still
from rune_preview.validate import validate_manifest


struct ViewportInput(Copyable, Movable):
    """Head and optional baseline static exports for a single viewport width."""

    var width_px: UInt32
    var height_px: UInt32
    var head_html: String
    var head_css: String
    var head_nodes: Optional[Int]
    var head_still: Optional[NamedBytes]
    var baseline_html: Optional[String]
    var baseline_css: Optional[String]
    var baseline_nodes: Optional[Int]
    var baseline_still: Optional[NamedBytes]
    var omitted_input_nodes: Int
    var omitted_secure_nodes: Int

    def __init__(
        out self,
        width_px: UInt32,
        height_px: UInt32,
        var head_html: String,
        var head_css: String,
        head_nodes: Optional[Int],
        var head_still: Optional[NamedBytes],
        var baseline_html: Optional[String],
        var baseline_css: Optional[String],
        baseline_nodes: Optional[Int],
        var baseline_still: Optional[NamedBytes],
        omitted_input_nodes: Int,
        omitted_secure_nodes: Int,
    ):
        self.width_px = width_px
        self.height_px = height_px
        self.head_html = head_html^
        self.head_css = head_css^
        self.head_nodes = head_nodes
        self.head_still = head_still^
        self.baseline_html = baseline_html^
        self.baseline_css = baseline_css^
        self.baseline_nodes = baseline_nodes
        self.baseline_still = baseline_still^
        self.omitted_input_nodes = omitted_input_nodes
        self.omitted_secure_nodes = omitted_secure_nodes


struct PreviewBuildInput(Copyable, Movable):
    """Complete input specification passed to `build_bundle`."""

    var scenario: ScenarioMetadata
    var viewports: List[ViewportInput]
    var actions: List[ActionStep]
    var handoff: List[HandoffMeasurement]
    var extra_assets: List[Tuple[AssetRole, NamedBytes]]
    var interactive: Optional[InteractiveInput]
    var notes: List[String]

    def __init__(
        out self,
        var scenario: ScenarioMetadata,
        var viewports: List[ViewportInput],
        var actions: List[ActionStep],
        var handoff: List[HandoffMeasurement],
        var extra_assets: List[Tuple[AssetRole, NamedBytes]],
        var interactive: Optional[InteractiveInput],
        var notes: List[String],
    ):
        self.scenario = scenario^
        self.viewports = viewports^
        self.actions = actions^
        self.handoff = handoff^
        self.extra_assets = extra_assets^
        self.interactive = interactive^
        self.notes = notes^


struct RenderedBundle(Movable):
    """Fully rendered, validated, content-addressed preview bundle ready for disk output.
    `files` maps relative `assets/...` POSIX paths to exact raw file bytes."""

    var manifest: PreviewManifest
    var manifest_json: String
    var index_html: String
    var files: Dict[String, List[UInt8]]

    def __init__(
        out self,
        var manifest: PreviewManifest,
        var manifest_json: String,
        var index_html: String,
        var files: Dict[String, List[UInt8]],
    ):
        self.manifest = manifest^
        self.manifest_json = manifest_json^
        self.index_html = index_html^
        self.files = files^


def _bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _slice(s: String, start: Int, end: Int) -> String:
    var out = List[UInt8]()
    var bytes = s.as_bytes()
    for i in range(start, end):
        out.append(bytes[i])
    return String(unsafe_from_utf8=Span(out))


def _sort_strings(mut xs: List[String]):
    """Insertion sort (upstream BTreeMap key order)."""
    for i in range(1, len(xs)):
        var j = i
        while j > 0 and xs[j] < xs[j - 1]:
            xs.swap_elements(j, j - 1)
            j -= 1


def _sat_add(a: UInt64, b: UInt64) -> UInt64:
    if b > 0xFFFFFFFFFFFFFFFF - a:
        return 0xFFFFFFFFFFFFFFFF
    return a + b


def _insert_optional_still(
    mut pool: AssetPool,
    var still: Optional[NamedBytes],
    width_px: UInt32,
) raises -> Optional[String]:
    if not still:
        return Optional[String]()
    var item = still.value().copy()
    var parts = split_name_ext(item.name, "still", "png")
    var stem = parts[0]
    var ext = parts[1]
    if is_svg_asset(item.media_type, ext):
        validate_svg_still(Span(item.bytes))
    var path = pool.insert(
        AssetRole.StillImage,
        stem + "-w" + String(width_px),
        ext,
        item.media_type,
        item.bytes.copy(),
    )
    return Optional[String](path)


def _sort_by_width(var viewports: List[ViewportInput]) -> List[ViewportInput]:
    """Selection sort by width_px (upstream `sort_unstable_by_key`; n <= MAX_VIEWPORTS)."""
    var out = List[ViewportInput]()
    while len(viewports) > 0:
        var best = 0
        for i in range(1, len(viewports)):
            if viewports[i].width_px < viewports[best].width_px:
                best = i
        out.append(viewports.pop(best))
    return out^


def build_bundle(var input: PreviewBuildInput) raises -> RenderedBundle:
    """Assembles, sanitizes, content-addresses, renders, and validates a complete preview bundle
    in memory."""
    var nvp = len(input.viewports)
    if nvp == 0 or nvp > MAX_VIEWPORTS:
        raise Error("preview bundle requires 1.." + String(MAX_VIEWPORTS) + " viewports; got " + String(nvp))
    if len(input.handoff) > MAX_VIEWPORTS:
        raise Error("handoff length " + String(len(input.handoff)) + " exceeds maximum " + String(MAX_VIEWPORTS))
    if len(input.notes) > MAX_NOTES:
        raise Error("notes length " + String(len(input.notes)) + " exceeds maximum " + String(MAX_NOTES))
    # Duplicate widths are rejected right after the sort, so valid inputs have unique keys.
    var viewports = _sort_by_width(input.viewports.copy())
    for i in range(1, len(viewports)):
        if viewports[i - 1].width_px == viewports[i].width_px:
            raise Error("duplicate viewport width " + String(viewports[i].width_px) + "px")
    if len(input.actions) > MAX_ACTIONS:
        raise Error("action script length " + String(len(input.actions)) + " exceeds maximum " + String(MAX_ACTIONS))

    var has_interactive = False
    if input.interactive:
        has_interactive = True
    var security = canonical_security_policy(has_interactive)
    var pool = AssetPool()

    var chrome_css_text = render_chrome_css(nvp, input.scenario.theme)
    var chrome_css = pool.insert(
        AssetRole.ChromeCss, "preview-chrome", "css", "text/css; charset=utf-8", _bytes_of(chrome_css_text)
    )

    var viewport_widths = List[UInt32]()
    var viewport_assets = List[ViewportAssets]()
    var viewport_diffs = List[ViewportDiffStats]()
    var has_baseline = False
    var identical_viewports = 0
    var changed_viewports = 0

    for vp in viewports:
        if vp.width_px == 0 or vp.height_px == 0:
            raise Error("viewport width and height must be greater than 0")
        var w = String(vp.width_px)
        var clean_head_html = sanitize_html_fragment(vp.head_html)
        var head_nodes = count_html_elements(clean_head_html)
        if vp.head_nodes:
            head_nodes = vp.head_nodes.value()
        var head_css_path = pool.insert(
            AssetRole.HeadCss, "style-w" + w, "css", "text/css; charset=utf-8", _bytes_of(vp.head_css)
        )
        var head_frame = render_snapshot_frame_html(
            input.scenario.story, vp.width_px, vp.head_css, clean_head_html, security.frame_csp
        )
        var head_html_path = pool.insert(
            AssetRole.HeadHtml, "frame-w" + w, "html", "text/html; charset=utf-8", _bytes_of(head_frame)
        )
        var head_still = _insert_optional_still(pool, vp.head_still.copy(), vp.width_px)

        var clean_base_html = Optional[String]()
        if vp.baseline_html:
            clean_base_html = Optional[String](sanitize_html_fragment(vp.baseline_html.value()))
        var base_present = False
        if clean_base_html:
            base_present = True
            has_baseline = True
        var baseline_css_str = String("")
        if vp.baseline_css:
            baseline_css_str = vp.baseline_css.value()
        var baseline_html_path = Optional[String]()
        var baseline_css_path = Optional[String]()
        var baseline_nodes = Optional[Int]()
        if clean_base_html:
            var base_body = clean_base_html.value()
            var base_nodes = count_html_elements(base_body)
            if vp.baseline_nodes:
                base_nodes = vp.baseline_nodes.value()
            baseline_css_path = Optional[String](
                pool.insert(
                    AssetRole.BaselineCss,
                    "style-w" + w,
                    "css",
                    "text/css; charset=utf-8",
                    _bytes_of(baseline_css_str),
                )
            )
            var frame = render_snapshot_frame_html(
                input.scenario.story, vp.width_px, baseline_css_str, base_body, security.frame_csp
            )
            baseline_html_path = Optional[String](
                pool.insert(
                    AssetRole.BaselineHtml, "frame-w" + w, "html", "text/html; charset=utf-8", _bytes_of(frame)
                )
            )
            baseline_nodes = Optional[Int](base_nodes)

        var baseline_still = _insert_optional_still(pool, vp.baseline_still.copy(), vp.width_px)

        var diff_input = ViewportDiffInput(
            vp.width_px,
            clean_head_html,
            vp.head_css,
            head_nodes,
            clean_base_html,
            Optional[String](baseline_css_str) if base_present else Optional[String](),
            baseline_nodes,
        )
        var diff_stat = compute_viewport_diff(diff_input)
        if base_present:
            if diff_stat.html_identical and diff_stat.css_identical:
                identical_viewports += 1
            else:
                changed_viewports += 1

        viewport_widths.append(vp.width_px)
        viewport_assets.append(
            ViewportAssets(
                vp.width_px,
                vp.height_px,
                head_html_path,
                head_css_path,
                head_still,
                baseline_html_path,
                baseline_css_path,
                baseline_still,
                head_nodes,
                baseline_nodes,
                vp.omitted_input_nodes,
                vp.omitted_secure_nodes,
            )
        )
        viewport_diffs.append(diff_stat^)

    for entry in input.extra_assets:
        var item = entry[1].copy()
        var parts = split_name_ext(item.name, "asset", "bin")
        if is_svg_asset(item.media_type, parts[1]):
            validate_svg_still(Span(item.bytes))
        _ = pool.insert(entry[0], parts[0], parts[1], item.media_type, item.bytes.copy())

    var interactive = Optional[InteractiveSpec]()
    if input.interactive:
        interactive = Optional[InteractiveSpec](insert_interactive_tree(pool, input.interactive.value().copy()))

    var keys = List[String]()
    for key in pool.entries.keys():
        keys.append(key)
    _sort_strings(keys)
    var assets = List[HashedAsset]()
    var static_transfer_bytes: UInt64 = 0
    for key in keys:
        var asset = pool.entries[key].copy()
        if not asset.role.is_on_demand_interactive():
            static_transfer_bytes = _sat_add(static_transfer_bytes, asset.bytes)
        assets.append(asset^)
    var interactive_transfer_bytes: UInt64 = 0
    if interactive:
        interactive_transfer_bytes = interactive.value().total_bytes

    var handoff = List[HandoffMeasurement]()
    if len(input.handoff) == 0:
        for w in viewport_widths:
            handoff.append(
                HandoffMeasurement(
                    w,
                    input.scenario.font_pack_id,
                    Optional[Float64](),
                    Optional[Float64](),
                    Optional[Float64](),
                    "Unmeasured in offline static export; measure aligned element displacement alongside browser CLS for this story, viewport, and font pack.",
                )
            )
    else:
        handoff = input.handoff.copy()

    var requires_jspi = False
    var requires_webgpu = False
    var supports_webgl2 = False
    if interactive:
        requires_jspi = interactive.value().requires_jspi
        requires_webgpu = interactive.value().requires_webgpu
        supports_webgl2 = interactive.value().supports_webgl2
    var capabilities = CapabilitiesSpec(
        True,
        has_baseline,
        interactive.__bool__(),
        False,
        False,
        requires_jspi,
        requires_webgpu,
        supports_webgl2,
        False,
        String(JSPI_MIN_BROWSERS),
    )

    var reused_count = pool.reused_count
    var reused_bytes = pool.reused_bytes
    var manifest = PreviewManifest(
        String(FORMAT_ID),
        SCHEMA_VERSION,
        input.scenario.copy(),
        viewport_widths^,
        viewport_assets^,
        input.actions.copy(),
        BundleDiffSummary(
            has_baseline,
            identical_viewports,
            changed_viewports,
            reused_count,
            reused_bytes,
            static_transfer_bytes,
            interactive_transfer_bytes,
            viewport_diffs^,
        ),
        handoff^,
        capabilities^,
        interactive^,
        security^,
        chrome_css,
        assets^,
        input.notes.copy(),
    )

    var manifest_json = manifest_to_json_pretty(manifest)
    var index_html = render_index_html(manifest)
    return RenderedBundle(manifest^, manifest_json, index_html, pool.files.copy())


def write_bundle(out_dir: String, bundle: RenderedBundle) raises:
    """Writes `index.html`, `manifest.json` and `assets/...` to `out_dir`, rejecting symlinks for
    `out_dir`, `assets/`, nested interactive subdirectories and every destination file."""
    validate_manifest(bundle.manifest)
    _ = ensure_dir_no_symlink(out_dir, "assets")

    for entry in bundle.files.items():
        var rel_path = entry.key
        if not is_safe_relative_asset_path(rel_path):
            raise Error("refusing to write unsafe asset path " + rel_path)
        var slash = -1
        var rb = rel_path.as_bytes()
        for i in range(len(rb)):
            if rb[i] == 47:
                slash = i
        if slash <= 0 or slash + 1 >= len(rb):
            raise Error("refusing to write malformed asset path " + rel_path)
        var parent_rel = _slice(rel_path, 0, slash)
        var file_name = _slice(rel_path, slash + 1, len(rb))
        var parent_dir = ensure_dir_no_symlink(out_dir, parent_rel)
        write_file_no_symlink(parent_dir + "/" + file_name, entry.value.copy())

    write_file_no_symlink(out_dir + "/manifest.json", _bytes_of(bundle.manifest_json))
    write_file_no_symlink(out_dir + "/index.html", _bytes_of(bundle.index_html))


def load_manifest(bundle_dir: String) raises -> PreviewManifest:
    """Reads and validates `manifest.json` inside `bundle_dir`, rejecting symlinks and enforcing
    MAX_MANIFEST_BYTES with a size-capped read."""
    check_no_symlink_dir(bundle_dir)
    var manifest_path = check_no_symlink_within(bundle_dir, "manifest.json")
    var raw_bytes = read_file_bounded(manifest_path, UInt64(MAX_MANIFEST_BYTES))
    var raw = String(unsafe_from_utf8=Span(raw_bytes))
    return manifest_from_json_str(raw)


def verify_bundle_assets(bundle_dir: String, manifest: PreviewManifest) raises:
    """Verifies every content-addressed asset declared in `manifest` exists as a regular
    non-symlink file under non-symlink directories in `bundle_dir`, stays within the running
    MAX_TOTAL_BUNDLE_BYTES read budget, and matches both declared byte size and `blake3`."""
    validate_manifest(manifest)
    check_no_symlink_dir(bundle_dir)
    check_no_symlink_dir(bundle_dir + "/assets")
    var budget = ByteBudget(MAX_TOTAL_BUNDLE_BYTES)
    for asset in manifest.assets:
        var full = check_no_symlink_within(bundle_dir, asset.path)
        var bytes = read_file_with_budget(full, MAX_SINGLE_ASSET_BYTES, budget)
        var actual_len = UInt64(len(bytes))
        if actual_len != asset.bytes:
            raise Error(
                "asset " + asset.path + " size mismatch: expected " + String(asset.bytes)
                + " bytes, found " + String(actual_len)
            )
        var actual = content_hash(Span(bytes))
        if actual != asset.blake3:
            raise Error(
                "asset " + asset.path + " blake3 digest mismatch: expected " + asset.blake3
                + ", found " + actual
            )
