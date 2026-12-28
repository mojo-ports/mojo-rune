// Golden side for validate.rs and bundle/pool.rs: compiles the upstream sources unchanged (via #[path])
// and prints one line per case. Same cases and line format as golden.mojo.
// Build and run:
//   rustc --edition 2024 -O -A warnings crates/rune_preview/golden/validate/validate_ref.rs -o <scratch>/validate_ref
//   <scratch>/validate_ref > crates/rune_preview/golden/validate/rust_out.txt
// (<scratch> is a scratch directory outside the repo.)
#[path = "../../../../upstream/src/crates/rune-preview/src/blake3.rs"]
mod blake3;
#[path = "../../../../upstream/src/crates/rune-preview/src/manifest.rs"]
mod manifest;
#[path = "../../../../upstream/src/crates/rune-preview/src/validate.rs"]
mod validate;
#[path = "../../../../upstream/src/crates/rune-preview/src/bundle/pool.rs"]
mod pool;

use manifest::*;

const H: &str = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

fn asset(path: &str, bytes: u64, role: AssetRole) -> HashedAsset {
    HashedAsset {
        path: path.to_owned(),
        blake3: H.to_owned(),
        bytes,
        media_type: "text/html".to_owned(),
        role,
    }
}

fn vp_diff(w: u32) -> ViewportDiffStats {
    ViewportDiffStats {
        width_px: w,
        head_nodes: 1,
        baseline_nodes: 0,
        node_delta: 0,
        head_html_bytes: 1,
        baseline_html_bytes: 0,
        html_byte_delta: 0,
        head_css_bytes: 1,
        baseline_css_bytes: 0,
        css_byte_delta: 0,
        html_identical: false,
        css_identical: false,
        added_lines: 0,
        removed_lines: 0,
        text_added: 0,
        text_removed: 0,
        sample_changes: vec![],
    }
}

fn base() -> PreviewManifest {
    PreviewManifest {
        format: FORMAT_ID.to_owned(),
        schema_version: SCHEMA_VERSION,
        scenario: ScenarioMetadata {
            story: "story".to_owned(),
            title: "title".to_owned(),
            variant: None,
            fixture_id: "fx".to_owned(),
            font_pack_id: "fp".to_owned(),
            seed: 1,
            virtual_clock: "vc".to_owned(),
            theme: PreviewTheme::Light,
            scale: 1.0,
            height_px: 600,
            git: GitMetadata::default(),
        },
        viewport_widths: vec![800],
        viewports: vec![ViewportAssets {
            width_px: 800,
            height_px: 600,
            head_html: "assets/aaaaaaaaaaaaaaaa-head.html".to_owned(),
            head_css: "assets/bbbbbbbbbbbbbbbb-head.css".to_owned(),
            head_still: None,
            baseline_html: None,
            baseline_css: None,
            baseline_still: None,
            head_nodes: 1,
            baseline_nodes: None,
            omitted_input_nodes: 0,
            omitted_secure_nodes: 0,
        }],
        actions: vec![],
        diff: BundleDiffSummary {
            has_baseline: false,
            identical_viewports: 0,
            changed_viewports: 0,
            reused_asset_count: 0,
            reused_asset_bytes: 0,
            static_transfer_bytes: 0,
            interactive_transfer_bytes: 0,
            viewports: vec![vp_diff(800)],
        },
        handoff: vec![],
        capabilities: CapabilitiesSpec {
            static_no_js: true,
            baseline_comparison: false,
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
        chrome_css: "assets/cccccccccccccccc-chrome.css".to_owned(),
        assets: vec![
            asset("assets/aaaaaaaaaaaaaaaa-head.html", 10, AssetRole::HeadHtml),
            asset("assets/bbbbbbbbbbbbbbbb-head.css", 10, AssetRole::HeadCss),
            asset("assets/cccccccccccccccc-chrome.css", 10, AssetRole::ChromeCss),
        ],
        notes: vec![],
    }
}

fn case(i: usize) -> PreviewManifest {
    let mut m = base();
    match i {
        0 => {}
        1 => m.format = "bogus".to_owned(),
        2 => m.schema_version = 2,
        3 => m.scenario.story = "".to_owned(),
        4 => m.scenario.title = " \t ".to_owned(),
        5 => m.scenario.variant = Some("v\0x".to_owned()),
        6 => m.scenario.scale = 0.0,
        7 => m.scenario.scale = 17.0,
        8 => m.scenario.height_px = 0,
        9 => {
            m.viewports.clear();
            m.viewport_widths.clear();
        }
        10 => m.viewport_widths = vec![801],
        11 => m.actions.push(ActionStep {
            index: 3,
            t_secs: 90000.0,
            kind: "tap".to_owned(),
            target: None,
            detail: None,
        }),
        12 => m.assets.push(asset("assets/aaaaaaaaaaaaaaaa-head.html", 1, AssetRole::HeadHtml)),
        13 => m.assets[0].blake3 = "xyz".to_owned(),
        14 => m.assets[0].bytes = 64 * 1024 * 1024 + 1,
        15 => {
            m.assets[0].bytes = 64 * 1024 * 1024;
            m.assets[1].bytes = 64 * 1024 * 1024;
            m.assets[2].bytes = 1;
        }
        16 => m.chrome_css = "assets/dddddddddddddddd-x.css".to_owned(),
        17 => m.assets[0].path = "../secret.js".to_owned(),
        18 => m.assets.push(asset("assets/CCCCCCCCCCCCCCCC-CHROME.css", 1, AssetRole::ChromeCss)),
        19 => m.assets.push(asset("assets/cccccccccccccccc-CHROME.css", 1, AssetRole::ChromeCss)),
        20 => {
            m.viewports.push(ViewportAssets {
                width_px: 700,
                ..m.viewports[0].clone()
            });
            m.viewport_widths.push(700);
            m.diff.viewports.push(vp_diff(700));
        }
        21 => m.viewports[0].baseline_html = Some("assets/aaaaaaaaaaaaaaaa-head.html".to_owned()),
        22 => m.diff.has_baseline = true,
        23 => m.capabilities.requires_network = true,
        24 => m.handoff.push(HandoffMeasurement {
            viewport_width_px: 800,
            font_pack_id: "fp".to_owned(),
            visual_displacement_px: Some(-1.0),
            browser_cls: None,
            first_present_ms: None,
            note: "n".to_owned(),
        }),
        25 => m.handoff.push(HandoffMeasurement {
            viewport_width_px: 800,
            font_pack_id: "fp".to_owned(),
            visual_displacement_px: None,
            browser_cls: None,
            first_present_ms: None,
            note: "a\0b".to_owned(),
        }),
        26 => m.notes = vec!["n".to_owned(); 65],
        27 => m.security.referrer_policy = "unsafe-url".to_owned(),
        28 => m
            .security
            .recommended_headers
            .push(("X-Test".to_owned(), "ok\r\nInjected: 1".to_owned())),
        29 => m.scenario.git.baseline_rev = Some("r".repeat(5000)),
        30 => m.capabilities.requires_jspi = true,
        31 => m.security.origin_isolation_note = "x".repeat(4097),
        _ => {}
    }
    m
}

fn interactive_case(i: usize) -> PreviewManifest {
    let mut m = base();
    let spec = InteractiveSpec {
        entry_js: "assets/aaaaaaaaaaaaaaaa-head.html".to_owned(),
        wasm_asset: "assets/bbbbbbbbbbbbbbbb-head.css".to_owned(),
        loader_js: "assets/cccccccccccccccc-chrome.css".to_owned(),
        total_bytes: 10,
        requires_jspi: false,
        requires_webgpu: false,
        supports_webgl2: false,
        oversized_warning: false,
        mount_id: if i == 0 { "bad id".to_owned() } else { "root-1_x".to_owned() },
    };
    m.interactive = Some(spec);
    m.capabilities.interactive_available = true;
    m.security = canonical_security_policy(true);
    m
}

fn report_validate(i: usize, m: &PreviewManifest) {
    match m.validate() {
        Ok(()) => println!("validate {i} ok"),
        Err(e) => println!("validate {i} err {e}"),
    }
}

fn main() {
    for i in 0..=31 {
        report_validate(i, &case(i));
    }
    for i in 0..2 {
        report_validate(100 + i, &interactive_case(i));
    }

    let mut p = pool::AssetPool::new();
    let mut line = |tag: &str, r: Result<String, String>, p: &pool::AssetPool| match r {
        Ok(path) => {
            let sum: u64 = p.entries.values().map(|a| a.bytes).sum();
            println!(
                "pool {tag} ok {path} reused {} {} entries {} bytes {sum}",
                p.reused_count,
                p.reused_bytes,
                p.entries.len()
            );
        }
        Err(e) => println!("pool {tag} err {e}"),
    };
    let r = p.insert(AssetRole::ChromeCss, "style", "css", "text/css", b"body{}".to_vec());
    line("1", r, &p);
    let r = p.insert(AssetRole::ChromeCss, "style", "css", "text/css", b"body{}".to_vec());
    line("2", r, &p);
    let r = p.insert(AssetRole::ChromeCss, "style", "js", "text/javascript", b"body{}".to_vec());
    line("3", r, &p);
    let r = p.insert(AssetRole::InteractiveSupport, "empty", "css", "text/css", Vec::new());
    line("4", r, &p);
    let r = p.insert(AssetRole::InteractiveSupport, "empty", "js", "text/javascript", Vec::new());
    line("5", r, &p);
    let r = p.insert(AssetRole::Font, "Weird Slug!", "../EVIL", "font/woff2", vec![1, 2, 3]);
    line("6", r, &p);
    let r = p.insert_exact(AssetRole::Font, "assets/ffffffffffffffff-a.bin".to_owned(), "application/octet-stream", vec![9]);
    line("7", r, &p);
    let r = p.insert_exact(AssetRole::Font, "assets/ffffffffffffffff-a.bin".to_owned(), "application/octet-stream", vec![9]);
    line("8", r, &p);
    let r = p.insert_exact(AssetRole::Font, "../x".to_owned(), "application/octet-stream", vec![9]);
    line("9", r, &p);
}
