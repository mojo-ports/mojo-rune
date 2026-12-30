use rune_text::engine::BrokenParagraph;
use rune_text::engine::breaker::{GlyphSliceRecord, LineExtra, LineRecord, VisualItem};
use rune_text::engine::shaped::ShapedParagraphBuilder;
use rune_text::engine::{
    BidiLevel, BreakReason, ShapedCluster, ShapedParagraph, ShapedRun, SpanStyleMetrics, Whitespace,
};

fn shape() -> std::sync::Arc<ShapedParagraph> {
    let mut builder = ShapedParagraphBuilder::new(3, BidiLevel::new(0), false);
    for (i, (advance, whitespace)) in [
        (5.0, Whitespace::None),
        (4.0, Whitespace::Space),
        (6.0, Whitespace::None),
    ]
    .into_iter()
    .enumerate()
    {
        builder.clusters.push(ShapedCluster::new(
            i as u32,
            1,
            advance,
            (97 + i) as u32,
            1,
            true,
            whitespace,
            false,
            false,
            false,
            true,
        ));
    }
    builder.runs.push(ShapedRun {
        byte_start: 0,
        byte_end: 3,
        cluster_start: 0,
        cluster_end: 3,
        glyph_start: 0,
        glyph_end: 3,
        face_id: 0,
        span_id: 0,
        font_size: 12.0,
        advance: 15.0,
        mono_shift_px: 0.0,
        metrics_index: 0,
        coords_start: 0,
        coords_len: 0,
        bidi_level: BidiLevel::new(0),
        synth_bold: false,
        flags: 0,
    });
    builder.run_style_indices.push(0);
    builder.style_span_ids.push(23);
    builder.span_metrics.push(SpanStyleMetrics::default());
    builder.span_flags.push(0);
    builder.finish(&[])
}

fn bits(value: f32) -> u32 {
    value.to_bits()
}

fn main() {
    let mut broken = BrokenParagraph::empty();
    broken.shaped = shape();
    broken.width = 24.0;
    broken.max_width = Some(24.0);
    let extra = LineExtra {
        line_index: 0,
        offset: 1.0,
        indent: 2.0,
        hanging_advance: 0.0,
        inline_min_coord: 4.0,
        inline_max_coord: 24.0,
        content_top: 3.0,
        content_bottom: 13.0,
        line_height: 12.0,
        justify_per_gap: 1.0,
        justify_end_cluster: 3,
        num_justify_gaps: 1,
    };
    broken.line_extras.push(extra);
    let mut rec =
        LineRecord::new(0, 1, BreakReason::Regular, 2.0, 8.0, 14.0, 16.0).with_byte_range(0, 3);
    rec.set_extra_index(0);
    broken.lines.push(rec);
    broken
        .items
        .push(VisualItem::text_run(0.0, 16.0, 0, 0, BidiLevel::new(0)));
    broken.glyph_slices.push(GlyphSliceRecord {
        run_index: 0,
        cluster_start: 0,
        cluster_end: 3,
    });

    let line = broken.line(0).unwrap();
    let m = line.metrics();
    println!(
        "line|{}|{}|{}|{}|{}|{}",
        line.index(),
        line.len(),
        line.text_range().start,
        line.text_range().end,
        bits(line.advance()),
        bits(m.max_coord),
    );
    println!(
        "metrics|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}",
        bits(m.ascent),
        bits(m.descent),
        bits(m.leading),
        bits(m.line_height),
        bits(m.baseline),
        bits(m.offset),
        bits(m.advance),
        bits(m.trailing_whitespace),
        bits(m.min_coord),
        bits(m.max_coord),
        bits(m.block_min_coord),
        bits(m.block_max_coord),
        bits(m.content_block_min_coord),
        bits(m.content_block_max_coord),
        bits(m.inline_min_coord),
        bits(m.inline_max_coord),
        bits(m.indent),
        bits(m.hanging_advance),
    );
    let run = line.runs().next().unwrap();
    println!(
        "run|{}|{}|{}|{}|{}|{}",
        run.index(),
        run.byte_range().start,
        run.byte_range().end,
        bits(run.offset()),
        bits(run.advance()),
        run.is_rtl() as u8,
    );
    for item in line.items() {
        match item {
            rune_text::engine::views::PositionedItem::GlyphRun(glyph_run) => {
                println!("item|glyph-run|{}", glyph_run.index());
            }
            rune_text::engine::views::PositionedItem::InlineBox(box_view) => {
                println!("item|inline-box|{}", box_view.index);
            }
        }
    }
    for item in line.visual_clusters() {
        println!(
            "visual|{}|{}|{}|{}|{}",
            item.cluster.byte_range().start,
            item.cluster.byte_range().end,
            bits(item.x0),
            bits(item.x1),
            bits(item.cluster.advance()),
        );
    }
    let glyph_run = line.glyph_runs().next().unwrap();
    println!(
        "glyph-run|{}|{}|{}|{}|{}|{}",
        glyph_run.text_range().start,
        glyph_run.text_range().end,
        glyph_run.span_id(),
        bits(glyph_run.offset()),
        bits(glyph_run.baseline()),
        bits(glyph_run.advance()),
    );
    for glyph in glyph_run.positioned_glyphs() {
        println!(
            "positioned|{}|{}|{}|{}",
            glyph.id,
            bits(glyph.x),
            bits(glyph.y),
            bits(glyph.advance)
        );
    }
    let cluster = broken.cluster_at_byte(1).unwrap();
    println!(
        "cluster|{}|{}|{}|{}|{}|{}",
        cluster.byte_range().start,
        cluster.byte_range().end,
        cluster.style_index(),
        cluster.span_id(),
        cluster.is_space_or_nbsp() as u8,
        bits(cluster.advance()),
    );
    println!(
        "lookup|{}|{}",
        broken.line_at_y(100.0).unwrap().index(),
        broken.line_at_byte(100).unwrap().index()
    );
    let mut lines = broken.lines();
    println!(
        "lines|{}|{}|{}",
        lines.len(),
        lines.next().unwrap().index(),
        broken.get(0).unwrap().index()
    );
}
