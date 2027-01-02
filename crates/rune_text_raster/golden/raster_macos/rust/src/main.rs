use rune_core::color::Color;
use rune_font::FontRef;
use rune_text_raster::raster::macos::mask::{smoothed_glyph, SmoothingInk};
use rune_text_raster::raster::macos::smoothing::{mask, prepare_outline, ApplePipeline, Cmd};

fn rect_ccw(x0: f64, y0: f64, x1: f64, y1: f64) -> Vec<Cmd> {
    vec![
        Cmd::Move([x0, y0]),
        Cmd::Line([x1, y0]),
        Cmd::Line([x1, y1]),
        Cmd::Line([x0, y1]),
        Cmd::Close,
    ]
}

fn rect_cw(x0: f64, y0: f64, x1: f64, y1: f64) -> Vec<Cmd> {
    vec![
        Cmd::Move([x0, y0]),
        Cmd::Line([x0, y1]),
        Cmd::Line([x1, y1]),
        Cmd::Line([x1, y0]),
        Cmd::Close,
    ]
}

fn emit(label: &str, path: &[Cmd], pipeline: ApplePipeline, radius: f64, phase: [f64; 2]) {
    let prepared = prepare_outline(path, pipeline, 24.0, radius, phase, None);
    let (bytes, at) = mask(&prepared);
    let hash = bytes
        .iter()
        .fold(0u64, |h, &b| (h * 131 + u64::from(b)) % 4_294_967_291);
    println!(
        "{label} {} {} {} {} {}",
        at.left, at.top, at.width, at.height, hash
    );
}

fn main() {
    let rect = rect_ccw(-0.25, -0.5, 10.25, 8.5);
    emit("R", &rect, ApplePipeline::SMOOTHED, 0.15, [0.25, 0.0]);

    let curve = vec![
        Cmd::Move([0.0, 0.0]),
        Cmd::Cubic([0.0, 8.0], [8.0, 8.0], [8.0, 0.0]),
        Cmd::Line([0.0, 0.0]),
        Cmd::Close,
    ];
    emit("C", &curve, ApplePipeline::SMOOTHED, 0.15, [0.0, 0.0]);

    let mut mixed = rect_ccw(0.0, 0.0, 10.0, 8.0);
    mixed.extend(rect_cw(5.0, 0.0, 15.0, 8.0));
    emit("X", &mixed, ApplePipeline::UNSMOOTHED, 0.0, [0.0, 0.0]);

    let mut same = rect_ccw(0.0, 0.0, 10.0, 8.0);
    same.extend(rect_ccw(5.0, 0.0, 15.0, 8.0));
    emit("M", &same, ApplePipeline::SMOOTHED, 0.15, [0.0, 0.0]);

    let mut touching = rect_ccw(0.0, 0.0, 10.0, 8.0);
    touching.extend(rect_ccw(10.0, 0.0, 20.0, 8.0));
    emit("T", &touching, ApplePipeline::SMOOTHED, 0.15, [0.0, 0.0]);

    let bow_tie = vec![
        Cmd::Move([0.0, 0.0]),
        Cmd::Line([10.0, 8.0]),
        Cmd::Line([0.0, 8.0]),
        Cmd::Line([10.0, 0.0]),
        Cmd::Close,
    ];
    emit("B", &bow_tie, ApplePipeline::UNSMOOTHED, 0.0, [0.0, 0.0]);

    let mut collapsed = rect_ccw(0.0, 0.0, 12.0, 8.0);
    collapsed.extend(rect_cw(2.0, 2.0, 2.0, 6.0));
    emit("D", &collapsed, ApplePipeline::SMOOTHED, 0.15, [0.0, 0.0]);

    let font_path = std::env::var("RUNE_GOLDEN_FONT").expect("RUNE_GOLDEN_FONT");
    let font_data = std::fs::read(font_path).expect("read Inter Regular");
    let font = FontRef::from_index(&font_data, 0).expect("parse Inter Regular");
    for name in ["H", "o"] {
        let glyph = font
            .post()
            .expect("Inter post table")
            .glyph_id_by_name(name)
            .expect("Inter post glyph name");
        for ppem in 9..=48 {
            for phase_index in 0..4 {
                let phase = phase_index as f32 * 0.25;
                for (bucket, color) in [(0, Color::BLACK), (4, Color::WHITE)] {
                    let (bytes, at) = smoothed_glyph(
                        &font_data,
                        0,
                        &[],
                        glyph,
                        ppem as f32,
                        phase,
                        SmoothingInk::of(color),
                    )
                    .expect("Inter glyph mask");
                    let hash = bytes
                        .iter()
                        .fold(0u64, |h, &b| (h * 131 + u64::from(b)) % 4_294_967_291);
                    println!(
                        "I {name} {ppem} {phase_index} {bucket} {} {} {} {} {hash}",
                        at.left, at.top, at.width, at.height
                    );
                }
            }
        }
    }
}
