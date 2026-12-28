// Golden side for render.rs, render/compare.rs and the snapshot helpers of render.rs: compiles the
// upstream sources unchanged (via #[path]) and prints the same fixtures and line format as golden.mojo.
// Build and run (scratch dir outside the repo):
//   rustc --edition 2024 -O -A warnings crates/rune_preview/golden/render/render_ref.rs -o <scratch>/render_ref
//   <scratch>/render_ref > crates/rune_preview/golden/render/rust_out.txt
#[path = "../../../../upstream/src/crates/rune-preview/src/blake3.rs"]
mod blake3;
#[path = "../../../../upstream/src/crates/rune-preview/src/manifest.rs"]
mod manifest;
#[path = "scratch/render/src/sanitize/mod.rs"]
mod sanitize;
#[path = "../../../../upstream/src/crates/rune-preview/src/assets.rs"]
mod assets;
#[path = "scratch/render/src/render/mod.rs"]
mod render;

use manifest::*;

const H: &str = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

fn vp(width: u32, height: u32, head_nodes: usize, base: Option<usize>, omitted: (usize, usize)) -> ViewportAssets {
    ViewportAssets {
        width_px: width,
        height_px: height,
        head_html: format!("assets/aaa-frame-w{width}.html"),
        head_css: "assets/bbb.css".to_owned(),
        head_still: if width == 390 { Some("assets/ccc-still-w390.png".to_owned()) } else { None },
        baseline_html: base.map(|_| format!("assets/ddd-frame-w{width}.html")),
        baseline_css: base.map(|_| "assets/eee.css".to_owned()),
        baseline_still: None,
        head_nodes,
        baseline_nodes: base,
        omitted_input_nodes: omitted.0,
        omitted_secure_nodes: omitted.1,
    }
}

fn diffstat(width: u32, head_nodes: usize, base_nodes: usize, changed: bool) -> ViewportDiffStats {
    ViewportDiffStats {
        width_px: width,
        head_nodes,
        baseline_nodes: base_nodes,
        node_delta: head_nodes as i64 - base_nodes as i64,
        head_html_bytes: 900,
        baseline_html_bytes: 800,
        html_byte_delta: if changed { 100 } else { 0 },
        head_css_bytes: 500,
        baseline_css_bytes: 520,
        css_byte_delta: if changed { -20 } else { 0 },
        html_identical: !changed,
        css_identical: !changed,
        added_lines: if changed { 3 } else { 0 },
        removed_lines: if changed { 1 } else { 0 },
        text_added: if changed { 2 } else { 0 },
        text_removed: 0,
        sample_changes: if changed { vec!["+ hello".to_owned(), "- world".to_owned()] } else { vec![] },
    }
}

fn asset(path: &str, bytes: u64, media: &str, role: AssetRole) -> HashedAsset {
    HashedAsset { path: path.to_owned(), blake3: H.to_owned(), bytes, media_type: media.to_owned(), role }
}

fn fixture_static() -> PreviewManifest {
    PreviewManifest {
        format: FORMAT_ID.to_owned(),
        schema_version: SCHEMA_VERSION,
        scenario: ScenarioMetadata {
            story: "checkout".to_owned(),
            title: "Checkout <Cart>".to_owned(),
            variant: Some("compact".to_owned()),
            fixture_id: "fx-1".to_owned(),
            font_pack_id: "inter-v4".to_owned(),
            seed: 42,
            virtual_clock: "2026-01-01T00:00:00Z".to_owned(),
            theme: PreviewTheme::Dark,
            scale: 1.5,
            height_px: 800,
            git: GitMetadata {
                baseline_rev: Some("0123456789abcdef0123".to_owned()),
                head_rev: Some("fedcba9876543210".to_owned()),
                baseline_ref: Some("main".to_owned()),
                head_ref: None,
            },
        },
        viewport_widths: vec![390, 1280],
        viewports: vec![vp(390, 844, 12, Some(10), (1, 0)), vp(1280, 720, 30, None, (0, 0))],
        actions: vec![
            ActionStep { index: 0, t_secs: 0.0, kind: "click".to_owned(), target: Some("#buy".to_owned()), detail: None },
            ActionStep { index: 1, t_secs: 1.5, kind: "type".to_owned(), target: None, detail: Some("hi <b>".to_owned()) },
        ],
        diff: BundleDiffSummary {
            has_baseline: true,
            identical_viewports: 0,
            changed_viewports: 1,
            reused_asset_count: 2,
            reused_asset_bytes: 2048,
            static_transfer_bytes: 3_000_000,
            interactive_transfer_bytes: 0,
            viewports: vec![diffstat(390, 12, 10, true), diffstat(1280, 30, 0, false)],
        },
        handoff: vec![HandoffMeasurement {
            viewport_width_px: 390,
            font_pack_id: "inter-v4".to_owned(),
            visual_displacement_px: Some(1.234),
            browser_cls: None,
            first_present_ms: Some(16.0),
            note: "note a".to_owned(),
        }],
        capabilities: CapabilitiesSpec {
            static_no_js: true,
            baseline_comparison: true,
            interactive_available: false,
            requires_network: false,
            requires_credentials: false,
            requires_jspi: false,
            requires_webgpu: false,
            supports_webgl2: false,
            multi_window: false,
            jspi_min_browsers: JSPI_MIN_BROWSERS.to_owned(),
        },
        interactive: None,
        security: canonical_security_policy(false),
        chrome_css: "assets/chrome-0.css".to_owned(),
        assets: vec![
            asset("assets/abc.css", 1500, "text/css", AssetRole::ChromeCss),
            asset("assets/x-frame.html", 3_000_000, "text/html", AssetRole::HeadHtml),
        ],
        notes: vec!["note <one>".to_owned(), "two & three".to_owned()],
    }
}

fn fixture_interactive() -> PreviewManifest {
    let mut m = fixture_static();
    m.scenario.story = "s2".to_owned();
    m.scenario.title = "Dash".to_owned();
    m.scenario.variant = None;
    m.scenario.theme = PreviewTheme::Light;
    m.scenario.scale = 2.0;
    m.scenario.git = GitMetadata::default();
    m.viewport_widths = vec![800];
    m.viewports = vec![vp(800, 600, 5, None, (0, 0))];
    m.diff.has_baseline = false;
    m.diff.changed_viewports = 0;
    m.diff.viewports = vec![diffstat(800, 5, 0, false)];
    m.actions = vec![];
    m.handoff = vec![];
    m.notes = vec![];
    m.assets = vec![];
    m.interactive = Some(InteractiveSpec {
        entry_js: "assets/t-interactive/entry.js".to_owned(),
        wasm_asset: "assets/t-interactive/app.wasm".to_owned(),
        loader_js: "assets/loader.js".to_owned(),
        total_bytes: 2_500_000,
        requires_jspi: true,
        requires_webgpu: true,
        supports_webgl2: false,
        oversized_warning: true,
        mount_id: "rune-interactive-stage".to_owned(),
    });
    m.security = canonical_security_policy(true);
    m
}

fn fixture_interactive_small() -> PreviewManifest {
    let mut m = fixture_interactive();
    m.scenario.story = "s3 <x>".to_owned();
    m.diff.has_baseline = true;
    m.diff.changed_viewports = 1;
    m.viewports[0].baseline_html = Some("assets/q-frame.html".to_owned());
    m.viewports[0].baseline_css = Some("assets/q.css".to_owned());
    m.viewports[0].baseline_nodes = Some(4);
    m.diff.viewports = vec![diffstat(800, 5, 4, true)];
    m.interactive.as_mut().unwrap().requires_jspi = false;
    m.interactive.as_mut().unwrap().requires_webgpu = false;
    m.interactive.as_mut().unwrap().supports_webgl2 = true;
    m.interactive.as_mut().unwrap().oversized_warning = false;
    m
}

fn main() {
    println!("escape|{}", render::escape_html("a&b<c>\"d'e"));
    println!("bytes|{}|{}|{}|{}|{}|{}", render::format_bytes(0), render::format_bytes(1023), render::format_bytes(1024), render::format_bytes(1536), render::format_bytes(1048575), render::format_bytes(3_000_000));
    println!("signed|{}|{}|{}", render::format_signed(0), render::format_signed(5), render::format_signed(-5));
    print!(
        "{}",
        render::render_snapshot_frame_html(
            "sto<ry",
            390,
            "a{}</STYLE>x",
            "<p onclick=x>hi</p><script>bad</script>",
            "default-src 'none'"
        )
    );
    print!("{}", render::render_index_html(&fixture_static()));
    print!("{}", render::render_index_html(&fixture_interactive()));
    print!("{}", render::render_index_html(&fixture_interactive_small()));
}
