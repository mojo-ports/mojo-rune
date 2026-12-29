// Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/platform/embed/options.rs
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Golden printer: the same lines as golden.mojo. options.rs is included unchanged via #[path].
#[path = "../../../../../upstream/src/crates/rune/src/platform/embed/options.rs"]
#[allow(dead_code)]
mod options;

use options::{EmbedError, LayerHostOptions, select_embed_alpha_mode};
use rune_gpu::CompositeAlphaMode;

const MODES: [CompositeAlphaMode; 5] = [
    CompositeAlphaMode::Auto,
    CompositeAlphaMode::Opaque,
    CompositeAlphaMode::PreMultiplied,
    CompositeAlphaMode::PostMultiplied,
    CompositeAlphaMode::Inherit,
];

fn main() {
    let new_opts = LayerHostOptions::new();
    let def_opts = LayerHostOptions::default();
    println!("new = {:?}", new_opts);
    println!("default = {:?}", def_opts);
    println!("new == default = {}", new_opts == def_opts);
    println!("is_transparent = {}", new_opts.is_transparent());
    let t = LayerHostOptions::new().transparent(true);
    println!("transparent(true) = {:?}", t);
    println!("transparent(true).is_transparent = {}", t.is_transparent());
    println!("transparent(false) = {:?}", LayerHostOptions::new().transparent(false));
    for f in [0u32, 1, 2, 3, 100, u32::MAX] {
        let req = LayerHostOptions::new().frame_latency(f).requested_frame_latency();
        println!("frame_latency({}) = {:?}", f, req);
    }
    println!(
        "transparent(true).frame_latency(1) = {:?}",
        LayerHostOptions::new().transparent(true).frame_latency(1)
    );
    let e1 = EmbedError::TransparentUnsupported;
    let e2 = EmbedError::Surface("device lost".to_string());
    println!("display TransparentUnsupported = {}", e1);
    println!("display Surface = {}", e2);
    println!("debug TransparentUnsupported = {:?}", e1);
    println!("debug Surface = {:?}", e2);
    println!("to_string TransparentUnsupported = {}", String::from(e1.clone()));
    println!("to_string Surface = {}", String::from(e2.clone()));
    for transparent in [false, true] {
        for mask in 0u32..32 {
            for rev in [false, true] {
                let mut supported: Vec<CompositeAlphaMode> = Vec::new();
                for k in 0..5usize {
                    let idx = if rev { 4 - k } else { k };
                    if (mask >> idx) & 1 == 1 {
                        supported.push(MODES[idx]);
                    }
                }
                let names: Vec<String> = supported.iter().map(|m| format!("{:?}", m)).collect();
                let res = select_embed_alpha_mode(transparent, &supported);
                let res_text = match res {
                    Ok(m) => format!("Ok({:?})", m),
                    Err(e) => format!("Err({:?})", e),
                };
                println!(
                    "select transparent={} supported=[{}] = {}",
                    transparent,
                    names.join(", "),
                    res_text
                );
            }
        }
    }
}
