// Rust reference for crates/rune_text_raster/golden/atlas/place_golden.mojo.
// Usage: cargo run --quiet --manifest-path crates/rune_text_raster/golden/atlas/rust/Cargo.toml

use rune_text_raster::atlas::place::{place, RunPlacePlan};

fn bits(value: f32) -> u32 {
    value.to_bits()
}

fn packed(value: ([f32; 2], [u8; 2])) -> String {
    format!(
        "{} {} {} {}",
        bits(value.0[0]),
        bits(value.0[1]),
        value.1[0],
        value.1[1]
    )
}

fn main() {
    let ppems = [
        -1.0_f32,
        0.0,
        6.0,
        8.3,
        8.34,
        10.0,
        11.1,
        11.12,
        13.0,
        16.66,
        16.67,
        20.0,
        33.33,
        33.34,
        48.0,
        f32::NAN,
    ];
    let scales = [1.0_f32, 1.1, 1.25, 1.3333334, 1.5, 1.75, 2.0];
    let glides = [
        [0.0_f32, 0.0],
        [-0.0, -0.0],
        [-0.05, -0.05],
        [0.125, -0.125],
        [-0.25, 0.25],
        [0.375, -0.375],
        [-0.5, 0.5],
    ];
    let baselines = [-1024.0_f32, -0.0, 0.0, 16.0];
    let y_offsets = [0.0_f32, -0.0, 0.25, -0.25, 0.5, -0.5, 3.0, -3.5];
    let key_xs = [
        -300000.25_f32,
        -353.00390625,
        -1.0 / 3.0,
        -1.0 / 5.0,
        -1.0 / 256.0,
        -0.0,
        0.0,
        1.0 / 256.0,
        1.0 / 5.0,
        1.0 / 3.0,
        0.5,
        0.999,
        353.0 - 1.0 / 256.0,
        262144.25,
        300000.25,
        1.0e7,
    ];

    for skia in [false, true] {
        let mode = u8::from(skia);
        for ppem_base in ppems {
            for scale in scales {
                let ppem = ppem_base * scale;
                for glide in glides {
                    for baseline in baselines {
                        let plan = RunPlacePlan::new(baseline, ppem, glide, skia);
                        for x in key_xs {
                            let at = [x, baseline];
                            println!(
                                "A {} {} {} {} {} {} | {} | {} | {}",
                                mode,
                                bits(ppem),
                                bits(glide[0]),
                                bits(glide[1]),
                                bits(baseline),
                                bits(x),
                                packed(place(at, ppem, glide, skia)),
                                packed(plan.place(at)),
                                packed(plan.place_baseline(x)),
                            );
                        }
                    }
                }
            }
        }
    }

    for skia in [false, true] {
        let mode = u8::from(skia);
        for ppem in [6.0_f32, 10.0, 14.0, 20.0, 40.0] {
            for glide in [[0.0_f32, 0.0], [-0.05, -0.05], [0.25, -0.375]] {
                let baseline = 16.0_f32;
                let plan = RunPlacePlan::new(baseline, ppem, glide, skia);
                for i in -512..=512 {
                    let x = i as f32 / 256.0;
                    let at = [x, baseline];
                    println!(
                        "D {} {} {} {} {} {} | {} | {} | {}",
                        mode,
                        bits(ppem),
                        bits(glide[0]),
                        bits(glide[1]),
                        bits(baseline),
                        bits(x),
                        packed(place(at, ppem, glide, skia)),
                        packed(plan.place(at)),
                        packed(plan.place_baseline(x)),
                    );
                }
            }
        }
    }

    for skia in [false, true] {
        let mode = u8::from(skia);
        for baseline in baselines {
            for glide in glides {
                let plan = RunPlacePlan::new(baseline, 14.0, glide, skia);
                for dy in y_offsets {
                    for x in [-1.25_f32, -0.0, 0.0, 1.0 / 3.0, 12.75] {
                        let at = [x, baseline + dy];
                        println!(
                            "Y {} {} {} {} {} {} | {} | {}",
                            mode,
                            bits(baseline),
                            bits(glide[0]),
                            bits(glide[1]),
                            bits(dy),
                            bits(x),
                            packed(plan.place(at)),
                            packed(place(at, 14.0, glide, skia)),
                        );
                    }
                }
            }
        }
    }

    for skia in [false, true] {
        let mode = u8::from(skia);
        let plan = RunPlacePlan::new(f32::NAN, 14.0, [0.0, 0.0], skia);
        println!(
            "N {} | {} | {}",
            mode,
            packed(plan.place([1.25, 16.0])),
            packed(place([1.25, 16.0], 14.0, [0.0, 0.0], skia)),
        );
        println!("NY {} | {}", mode, packed(plan.place([1.25, f32::NAN])));
    }
}
