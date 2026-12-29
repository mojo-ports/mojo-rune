// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cpu-boot/src/{bin,bin/cutout,cache,pool}.rs (golden printer)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
//
// Golden printer for the part 75.1 shared types. run.sh copies this file into a scratch copy of the
// upstream workspace (upstream/ is never edited) as examples/shared_types_75_1.rs, where the
// crate-private items it prints are made public. The Mojo driver (golden.mojo) prints the same
// lines; the two outputs must be identical.

use rune_core::BlendMode;
use rune_cpu_boot::bin::cutout::{detect_inline_cutouts, MAX_INLINE_CUTOUT_HOLES};
use rune_cpu_boot::bin::{layer_counts, Bins, Layer, Show, Turn, TILE_H, TILE_W, TOP};
use rune_cpu_boot::cache::{CacheEntry, CacheKey, CacheRef, LayerCache, DEFAULT_CACHE_BUDGET};
use rune_cpu_boot::Pool;
use rune_paint::Instance;

fn show_name(s: Show) -> &'static str {
    match s {
        Show::Hidden => "Hidden",
        Show::Flat => "Flat",
        Show::InlineCutout(_) => "InlineCutout",
        Show::Render => "Render",
    }
}

fn zeroed() -> Instance {
    Instance {
        rect: [0.0; 4],
        radii: [0.0; 4],
        fill: [0.0; 4],
        border: [0.0; 4],
        params: [0.0; 4],
        uv: [0.0; 4],
        clip: [0.0; 4],
        fade: [0; 4],
    }
}

fn plain_layer(begin: u32, end: u32, show: Show, hole: [f32; 4]) -> Layer {
    Layer {
        begin,
        end,
        show,
        bounds: [0; 4],
        vis: [0; 4],
        edges: [0; 4],
        additive: false,
        blend_mode: BlendMode::Normal,
        hole,
        turn: None,
        cache: None,
        cache_ref: None,
        cpu_effect: false,
    }
}

fn main() {
    println!("TILE_W {}", TILE_W);
    println!("TILE_H {}", TILE_H);
    println!("TOP {}", TOP);
    println!("DEFAULT_CACHE_BUDGET {}", DEFAULT_CACHE_BUDGET);
    println!("MAX_INLINE_CUTOUT_HOLES {}", MAX_INLINE_CUTOUT_HOLES);

    for s in [Show::Hidden, Show::Flat, Show::InlineCutout(7), Show::Render] {
        println!("show {}", show_name(s));
    }

    let a = CacheRef {
        key: (7u64, 9u64),
        generation: 3,
        width: 16,
        height: 8,
        slot: 0,
    };
    let b = CacheRef { slot: 5, ..a };
    let c = CacheRef { generation: 4, ..a };
    println!("cache_ref_eq_ignores_slot {}", (a == b) as u8);
    println!("cache_ref_ne_generation {}", (a != c) as u8);

    let cache = LayerCache::default();
    println!("layer_cache_entries {}", cache.entries.len());
    println!("layer_cache_by_key {}", cache.by_key.len());
    println!("layer_cache_bytes {}", cache.bytes);
    println!("layer_cache_budget {}", cache.budget);
    let mut cache = LayerCache::default();
    cache.budget = 1024;
    println!("layer_cache_budget_set {}", cache.budget);

    let bins = Bins::default();
    println!("bins_cols {}", bins.cols);
    println!("bins_rows {}", bins.rows);
    println!("bins_start {}", bins.start.len());
    println!("bins_index {}", bins.index.len());
    println!("bins_layers {}", bins.layers.len());
    println!("bins_inline_cutouts {}", bins.inline_cutouts.len());
    println!("bins_has_effects {}", bins.has_effects as u8);
    println!("bins_culled {}", bins.culled);

    println!("pool_threads {}", Pool::new(4).threads());

    let layers = vec![
        plain_layer(0, 3, Show::Render, [0.0; 4]),
        plain_layer(4, 6, Show::InlineCutout(1), [0.0; 4]),
        plain_layer(7, 9, Show::Hidden, [0.0; 4]),
        plain_layer(10, 12, Show::Flat, [0.0; 4]),
    ];
    let (isolated, inline) = layer_counts(&layers);
    println!("layer_counts {} {}", isolated, inline);

    // Promoted: one opaque scope [0, 2) around the leaf Rect at index 1, with one circular hole.
    let mut begin = zeroed();
    begin.fill[3] = 1.0;
    let instances = vec![begin, zeroed()];
    let mut layers = vec![plain_layer(0, 2, Show::Render, [10.0, 10.0, 4.0, 5.0])];
    let mut out = Vec::new();
    detect_inline_cutouts(&instances, &mut layers, &mut out);
    let spec = out[0];
    println!(
        "detect_promoted {} {} {} {} {}",
        show_name(layers[0].show),
        match layers[0].show {
            Show::InlineCutout(slot) => slot as i64,
            _ => -1,
        },
        out.len(),
        spec.leaf,
        spec.hole_count
    );
    let holes: Vec<String> = spec.holes.iter().flat_map(|h| h.iter()).map(|v| (*v as i64).to_string()).collect();
    println!("detect_holes {}", holes.join(" "));

    // Not promoted: three instances under one scope, so no single leaf.
    let instances = vec![zeroed(), zeroed(), zeroed()];
    let mut layers = vec![plain_layer(0, 3, Show::Render, [10.0, 10.0, 4.0, 5.0])];
    let mut out = Vec::new();
    detect_inline_cutouts(&instances, &mut layers, &mut out);
    println!("detect_none {} {}", out.len(), show_name(layers[0].show));

    let t = Turn {
        cs: [0.0, 1.0],
        pivot: [5.0, 6.0],
        target: [0, 0, 64, 32],
        offset: [2.5, -2.0],
        unrotated: true,
    };
    println!("turn_cs {} {}", t.cs[0] as i64, t.cs[1] as i64);
    println!("turn_pivot {} {}", t.pivot[0] as i64, t.pivot[1] as i64);
    println!("turn_target {} {} {} {}", t.target[0], t.target[1], t.target[2], t.target[3]);
    println!("turn_offset {} {}", t.offset[0] as i64, t.offset[1] as i64);
    println!("turn_unrotated {}", t.unrotated as u8);

    let e = CacheEntry::sample();
    println!("entry_key {} {}", e.key.0, e.key.1);
    println!("entry_generation {}", e.generation);
    println!("entry_size {} {}", e.width, e.height);
    println!("entry_opaque {}", e.opaque as u8);
    println!("entry_has_glyphs {}", e.has_glyphs as u8);
    println!("entry_last_used {}", e.last_used);
    println!("entry_bytes {}", e.bytes());
}
