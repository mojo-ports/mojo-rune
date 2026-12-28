# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/lib.rs (public API)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Public API of rune_preview: the names upstream re-exports from lib.rs.

lib.rs holds no logic: it declares the modules (assets, bundle, codec, diff, fs_safe, manifest,
mode, render, sanitize, script_summary, validate) and re-exports their items. Mojo has no
`pub use`, so this file lists the same names (`public_api_names`, lib.rs order) that
golden/lib/ diffs against lib.rs. Import each name from its owning module, for example
`from rune_preview.manifest import PreviewManifest`.

Not listed: `RUNE_BUILD_REV` and `RUNE_DYLIB_ABI_FINGERPRINT`, which lib.rs defines itself from
build.rs environment values (devtools/hot builds only) and which have no Mojo equivalent here.
Names whose owning module is not ported yet (bundle, diff, render, sanitize, validate,
script_summary) exist only as names until their parts land.
"""


def public_api_names() -> List[String]:
    """Every name lib.rs re-exports (default features), in lib.rs order."""
    var out = List[String]()
    out.append("InteractiveInput")
    out.append("NamedBytes")
    out.append("PreviewBuildInput")
    out.append("RenderedBundle")
    out.append("ViewportInput")
    out.append("build_bundle")
    out.append("load_manifest")
    out.append("parse_action_script_json")
    out.append("verify_bundle_assets")
    out.append("write_bundle")
    out.append("ViewportDiffInput")
    out.append("compute_viewport_diff")
    out.append("count_html_elements")
    out.append("extract_visible_text_tokens")
    out.append("split_exported_html")
    out.append("strip_script_tags")
    out.append("ByteBudget")
    out.append("ActionStep")
    out.append("AssetRole")
    out.append("BundleDiffSummary")
    out.append("CapabilitiesSpec")
    out.append("FORMAT_ID")
    out.append("GitMetadata")
    out.append("HandoffMeasurement")
    out.append("HashedAsset")
    out.append("InteractiveSpec")
    out.append("JSPI_MIN_BROWSERS")
    out.append("MAX_ACTIONS")
    out.append("MAX_ASSET_DEPTH")
    out.append("MAX_ASSET_PATH_BYTES")
    out.append("MAX_ASSETS")
    out.append("MAX_MANIFEST_BYTES")
    out.append("MAX_NOTES")
    out.append("MAX_RECOMMENDED_HEADERS")
    out.append("MAX_SAMPLE_CHANGES")
    out.append("MAX_SINGLE_ASSET_BYTES")
    out.append("MAX_TOTAL_BUNDLE_BYTES")
    out.append("MAX_VIEWPORTS")
    out.append("PreviewManifest")
    out.append("PreviewTheme")
    out.append("RECOMMENDED_INTERACTIVE_WARN_BYTES")
    out.append("SCHEMA_VERSION")
    out.append("ScenarioMetadata")
    out.append("SecurityPolicy")
    out.append("ViewportAssets")
    out.append("ViewportDiffStats")
    out.append("canonical_security_policy")
    out.append("content_hash")
    out.append("hashed_asset_rel_path")
    out.append("is_safe_path_segment")
    out.append("is_safe_relative_asset_path")
    out.append("is_safe_relative_subpath")
    out.append("is_valid_blake3_hex")
    out.append("is_windows_reserved_device_name")
    out.append("sanitize_slug")
    out.append("BrowserCapabilities")
    out.append("FallbackReason")
    out.append("PreviewEffect")
    out.append("PreviewEvent")
    out.append("PreviewMode")
    out.append("check_interactive_capabilities")
    out.append("step_preview_mode")
    out.append("build_security_policy")
    out.append("escape_html")
    out.append("format_bytes")
    out.append("render_chrome_css")
    out.append("render_index_html")
    out.append("render_interactive_loader_js")
    out.append("render_snapshot_frame_html")
    out.append("escape_style_text")
    out.append("sanitize_html_fragment")
    out.append("validate_svg_still")
    return out^
