#[derive(Clone, Copy, PartialEq, Eq)]
enum TextStage { Shape, GlyphAtlas, Warm, SystemFallback }

impl TextStage {
    fn label(self) -> &'static str {
        match self {
            Self::Shape => "Shape",
            Self::GlyphAtlas => "GlyphAtlas",
            Self::Warm => "Warm",
            Self::SystemFallback => "SystemFallback",
        }
    }
}

fn main() {
    for stage in [TextStage::Shape, TextStage::GlyphAtlas, TextStage::Warm, TextStage::SystemFallback] {
        println!("{}", stage.label());
    }
}
