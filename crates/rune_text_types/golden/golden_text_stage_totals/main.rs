#[derive(Clone, Copy)]
enum TextStage { Shape, GlyphAtlas, Warm, SystemFallback }

#[derive(Default)]
struct TextStageTotals {
    count: [u64; 4],
    elapsed_ns: [u64; 4],
}

impl TextStage {
    fn index(self) -> usize {
        match self { Self::Shape => 0, Self::GlyphAtlas => 1, Self::Warm => 2, Self::SystemFallback => 3 }
    }
}

impl TextStageTotals {
    fn record(&mut self, stage: TextStage, elapsed_ns: u64) {
        let index = stage.index();
        self.count[index] = self.count[index].saturating_add(1);
        self.elapsed_ns[index] = self.elapsed_ns[index].saturating_add(elapsed_ns);
    }
}

fn main() {
    let mut totals = TextStageTotals::default();
    totals.record(TextStage::Shape, 12);
    totals.record(TextStage::Shape, 8);
    totals.record(TextStage::GlyphAtlas, 30);
    totals.record(TextStage::SystemFallback, 5);
    totals.record(TextStage::Warm, u64::MAX - 4);
    totals.record(TextStage::Warm, 10);
    for stage in [TextStage::Shape, TextStage::GlyphAtlas, TextStage::Warm, TextStage::SystemFallback] {
        let i = stage.index();
        println!("{} {}", totals.count[i], totals.elapsed_ns[i]);
    }
}
