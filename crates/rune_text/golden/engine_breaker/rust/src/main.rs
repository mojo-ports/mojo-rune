use std::sync::Arc;

use rune_text::engine::breaker::{BreakParams, BreakerScratch, BrokenParagraph, LineConstraint, TotalFitConfig};
use rune_text::engine::{BidiLevel, ShapedCluster, ShapedParagraph, ShapedRun, SpanStyleMetrics, Whitespace};

fn shape(text: &str, advances: &[f32], whitespace: &[Whitespace], soft_before: &[bool]) -> ShapedParagraph {
    let clusters: Vec<_> = advances
        .iter()
        .enumerate()
        .map(|(i, &advance)| ShapedCluster::new(
            i as u32,
            1,
            advance,
            i as u32,
            1,
            true,
            whitespace[i],
            soft_before[i],
            false,
            false,
            true,
        ))
        .collect();
    let advance = advances.iter().copied().sum();
    ShapedParagraph {
        text_len: text.len() as u32,
        base_level: BidiLevel::new(0),
        quantize: false,
        has_notdef: false,
        runs: vec![ShapedRun {
            byte_start: 0,
            byte_end: text.len() as u32,
            cluster_start: 0,
            cluster_end: clusters.len() as u32,
            glyph_start: 0,
            glyph_end: clusters.len() as u32,
            face_id: 0,
            span_id: 0,
            font_size: 12.0,
            advance,
            mono_shift_px: 0.0,
            metrics_index: 0,
            coords_start: 0,
            coords_len: 0,
            bidi_level: BidiLevel::new(0),
            synth_bold: false,
            flags: 0,
        }],
        clusters,
        glyphs: Vec::new(),
        faces: Vec::new(),
        font_metrics: Vec::new(),
        normalized_coords: Vec::new(),
        span_metrics: vec![SpanStyleMetrics {
            ascent: 8.0,
            descent: 2.0,
            over: 8.0,
            under: 2.0,
            baseline_offset: 0.0,
            letter_spacing: 0.0,
            word_spacing: 0.0,
        }],
        span_flags: vec![1],
        style_span_ids: vec![0],
        run_style_indices: vec![0],
        para_base_levels: Vec::new(),
        isolate_events: Vec::new(),
        inline_boxes: Vec::new(),
        l1_resettable_clusters: Vec::new(),
        rare: None,
    }
}

fn print_lines(name: &str, broken: &BrokenParagraph) {
    for (idx, line) in broken.lines.iter().enumerate() {
        println!(
            "{name}|{idx}|{:?}|{}|{}|{}",
            line.break_reason(),
            line.advance.to_bits(),
            line.byte_start,
            line.byte_end,
        );
    }
}

fn main() {
    let greedy_text = "aa bb";
    let advances = [2.0, 2.0, 1.0, 2.0, 2.0];
    let whitespace = [
        Whitespace::None,
        Whitespace::None,
        Whitespace::Space,
        Whitespace::None,
        Whitespace::None,
    ];
    let soft_before = [false, false, false, true, false];
    let mut scratch = BreakerScratch::default();

    let mut greedy = BrokenParagraph::empty();
    greedy.rebreak_into(
        Arc::new(shape(greedy_text, &advances, &whitespace, &soft_before)),
        &BreakParams { max_width: Some(6.0), ..BreakParams::default() },
        &mut scratch,
    );
    print_lines("greedy", &greedy);

    let mut total_fit = BrokenParagraph::empty();
    let total_fit_params = BreakParams {
        max_width: Some(6.0),
        total_fit: Some((greedy_text, TotalFitConfig::default_with(0.0, &[]))),
        ..BreakParams::default()
    };
    total_fit.rebreak_into(
        Arc::new(shape(greedy_text, &advances, &whitespace, &soft_before)),
        &total_fit_params,
        &mut scratch,
    );
    print_lines("total-fit", &total_fit);

    let cap_text = "abcdef";
    let cap_advances = [1.0; 6];
    let cap_whitespace = [Whitespace::None; 6];
    let cap_soft = [false; 6];
    let mut capped = BrokenParagraph::empty();
    capped.rebreak_into_with(
        Arc::new(shape(cap_text, &cap_advances, &cap_whitespace, &cap_soft)),
        &BreakParams::default(),
        &mut scratch,
        |_, _| LineConstraint { char_cap: Some(2), ..LineConstraint::default() },
    );
    print_lines("char-cap", &capped);

    let newline_text = "a\n\n";
    let newline_advances = [0.1, 0.25, 0.0];
    let newline_whitespace = [Whitespace::None, Whitespace::Newline, Whitespace::Newline];
    let newline_soft = [false; 3];
    let mut newlines = BrokenParagraph::empty();
    newlines.rebreak_into(
        Arc::new(shape(newline_text, &newline_advances, &newline_whitespace, &newline_soft)),
        &BreakParams::default(),
        &mut scratch,
    );
    print_lines("explicit", &newlines);

}
