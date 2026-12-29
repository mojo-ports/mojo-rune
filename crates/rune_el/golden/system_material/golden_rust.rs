// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/system_material/*.rs and crates/rune-el/src/runtime_pods/system_material.rs
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Golden printer for the system material PODs: the same lines as golden.mojo, calling rune-el directly.
use rune_core::color::Color;
use rune_el::runtime_pods::system_material::{
    MaterialDraw, WAYLAND_BLUR_MIN_OPACITY, clamp_max_native_materials, clamp_radius,
    fallback_fill, fallback_notice,
};
use rune_el::system_material::{
    FadeMaskKey, MAX_NATIVE_MATERIALS, MacVisualEffectMaterial, MaterialParams, SystemMaterial,
    visual_effect_config,
};
use rune_motion::NodeId;

fn bits(v: f32) -> String {
    format!("{:08x}", v.to_bits())
}

fn bits64(v: f64) -> String {
    format!("{:016x}", v.to_bits())
}

fn color(c: Color) -> String {
    format!("{},{},{},{}", bits(c.r), bits(c.g), bits(c.b), bits(c.a))
}

fn opt_f(v: Option<f32>) -> String {
    match v {
        Some(x) => bits(x),
        None => "-".to_string(),
    }
}

fn opt_pair(v: Option<(f32, f32)>) -> String {
    match v {
        Some((a, b)) => format!("{},{}", bits(a), bits(b)),
        None => "-".to_string(),
    }
}

fn opt_color(v: Option<Color>) -> String {
    match v {
        Some(c) => color(c),
        None => "-".to_string(),
    }
}

fn opt_mac(v: Option<MacVisualEffectMaterial>) -> String {
    match v {
        Some(m) => m.to_raw().to_string(),
        None => "-".to_string(),
    }
}

fn mat_name(m: SystemMaterial) -> &'static str {
    match m {
        SystemMaterial::Glass => "glass",
        SystemMaterial::Popover => "popover",
        SystemMaterial::Sidebar => "sidebar",
        SystemMaterial::Backdrop => "backdrop",
        _ => "other",
    }
}

fn dump(p: &MaterialParams) -> String {
    format!(
        "tint={} tint_opacity={} lum={} sat={} mac={} fx={} fy={} blur={} bright={} lift={} hl={} sh={}",
        opt_color(p.tint),
        opt_f(p.tint_opacity),
        opt_f(p.luminosity_opacity),
        opt_f(p.saturation),
        opt_mac(p.macos_material),
        opt_pair(p.fade_x),
        opt_pair(p.fade_y),
        opt_f(p.blur),
        opt_f(p.brightness),
        opt_f(p.lift),
        opt_f(p.highlights),
        opt_f(p.shadows),
    )
}

fn main() {
    println!("max_native {}", MAX_NATIVE_MATERIALS);
    for n in [0usize, 1, 4, 64, 65, 1000] {
        println!("cap {} {}", n, clamp_max_native_materials(n));
    }
    println!("wayland_min {}", bits(WAYLAND_BLUR_MIN_OPACITY));

    let sets: Vec<(&str, MaterialParams)> = vec![
        ("none", MaterialParams::new()),
        ("mac_hud", MaterialParams::new().macos_material(MacVisualEffectMaterial::HudWindow)),
        ("fade", MaterialParams::new().fade_x(1.0, 0.0).fade_y(0.5, 0.5)),
        ("fade_full", MaterialParams::new().fade_x(1.0, 1.0)),
        ("fade_nan", MaterialParams::new().fade_x(f32::NAN, 0.5)),
        ("fade_neg", MaterialParams::new().fade_x(-0.0, 2.0).fade_y(0.25, -3.0)),
        (
            "scalars",
            MaterialParams::new()
                .tint(Color { r: 0.1, g: 0.2, b: 0.4, a: 1.0 })
                .tint_opacity(1.5)
                .luminosity_opacity(0.7)
                .saturation(9.0)
                .blur(200.0)
                .brightness(-1.0)
                .lift(-2.0)
                .highlights(0.5)
                .shadows(f32::INFINITY),
        ),
        ("clear", MaterialParams::new().blur(3.0).blur(f32::NAN).saturation(0.0)),
        (
            "signed",
            MaterialParams::new()
                .lift(0.25)
                .brightness(4.5)
                .shadows(0.0)
                .highlights(f32::NEG_INFINITY),
        ),
    ];

    let mats = [
        SystemMaterial::Glass,
        SystemMaterial::Popover,
        SystemMaterial::Sidebar,
        SystemMaterial::Backdrop,
    ];
    for (name, p) in &sets {
        println!("params {} {}", name, dump(p));
        let key = match FadeMaskKey::from_params(*p) {
            Some(k) => format!("{},{},{},{}", k.left, k.right, k.top, k.bottom),
            None => "-".to_string(),
        };
        println!("fadekey {} {}", name, key);
        for m in mats {
            let (a, b, c) = visual_effect_config(m, *p);
            println!("vec {} {} {},{},{}", mat_name(m), name, a, b, c);
        }
    }

    println!("notice {}", fallback_notice(1, 3, 2));
    println!("notice {}", fallback_notice(2, 5, 4));

    println!(
        "fill_a {}",
        color(fallback_fill(Color { r: 0.5, g: 0.25, b: 0.125, a: 0.5 }, false))
    );
    println!("fill_dark {}", color(fallback_fill(Color { r: 0.0, g: 0.0, b: 0.0, a: 0.0 }, true)));
    println!("fill_light {}", color(fallback_fill(Color { r: 0.0, g: 0.0, b: 0.0, a: 0.0 }, false)));

    println!("radius {}", bits(clamp_radius([1.0, 5.0, 2.0, 3.0], 20.0, 10.0)));
    println!("radius {}", bits(clamp_radius([30.0, 0.0, 0.0, 0.0], 40.0, 60.0)));
    println!("radius {}", bits(clamp_radius([-4.0, -1.0, 0.0, 0.0], 10.0, 10.0)));

    let d = MaterialDraw::new(
        NodeId(7),
        SystemMaterial::Backdrop,
        [10.0, 20.0, 300.0, 40.0],
        12.0,
        true,
        0.5,
        MaterialParams::new().blur(8.0),
    );
    println!(
        "draw id={} mat={} rect={} radius={} cont={} op={} params={}",
        d.id.0,
        mat_name(d.material),
        d.rect.iter().map(|v| bits(*v)).collect::<Vec<_>>().join(","),
        bits(d.radius),
        d.continuous,
        bits(d.opacity),
        dump(&d.params),
    );
    for scale in [2.0f32, 0.0] {
        let (rect, radius) = d.points(scale);
        println!(
            "points {} {} {}",
            bits(scale),
            rect.iter().map(|v| bits64(*v)).collect::<Vec<_>>().join(","),
            bits64(radius)
        );
    }
}
