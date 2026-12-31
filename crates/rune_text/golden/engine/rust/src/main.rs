use rune_text::engine::breaker::BreakParams;
use rune_text::engine::{
    AnalysisMode, BaseDirection, EngineScratch, FamilyStack, LineBreakConfig, SpanInput,
};
use rune_text::fonts::blob::FontBlob;
use rune_text::fonts::collection::FontCollection;

const INTER_REG: &[u8] = include_bytes!(
    "../../../../../../upstream/src/crates/rune-text-fonts/assets/Inter-Regular.ttf"
);

fn main() {
    let mut collection = FontCollection::new();
    let registered = collection.register_fonts(FontBlob::from_static(INTER_REG), None);
    let family = registered[0].0;
    let span = SpanInput::plain(FamilyStack::from_slice(&[family]), 12.0);
    let mut scratch = EngineScratch::new();
    let shaped = scratch.shape_paragraph(
        "Hello",
        &span,
        &[],
        &[],
        &[],
        BaseDirection::Ltr,
        AnalysisMode::default(),
        LineBreakConfig::default(),
        true,
        &collection,
    );
    println!("shape_passes {}", scratch.shape_passes());
    println!("runs {}", shaped.runs.len());
    for run in &shaped.runs {
        println!(
            "run {} {} {} {} {} {} {} {} {}",
            run.byte_start,
            run.byte_end,
            run.cluster_start,
            run.cluster_end,
            run.glyph_start,
            run.glyph_end,
            run.advance.to_bits(),
            run.metrics_index,
            run.flags,
        );
    }
    println!("clusters {}", shaped.clusters.len());
    for cluster in &shaped.clusters {
        println!(
            "cluster {} {} {} {} {}",
            cluster.byte_start,
            cluster.byte_len,
            cluster.advance.to_bits(),
            cluster.glyph_data,
            cluster.flags,
        );
    }
    println!("glyphs {}", shaped.glyphs.len());
    for glyph in &shaped.glyphs {
        println!(
            "glyph {} {} {} {}",
            glyph.id,
            glyph.x.to_bits(),
            glyph.y.to_bits(),
            glyph.advance.to_bits(),
        );
    }
    let params = BreakParams {
        max_width: Some(14.0),
        ..BreakParams::default()
    };
    let broken = scratch.break_paragraph(shaped, &params);
    println!("lines {}", broken.lines.len());
    for (i, line) in broken.lines.iter().enumerate() {
        println!(
            "line {} {:?} {} {} {}",
            i,
            line.break_reason(),
            line.advance.to_bits(),
            line.byte_start,
            line.byte_end,
        );
    }
}
