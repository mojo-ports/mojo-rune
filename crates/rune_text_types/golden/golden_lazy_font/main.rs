use std::ops::RangeInclusive;

struct LazyFont {
    family: Option<String>,
    weight: Option<RangeInclusive<f32>>,
    italic: Option<bool>,
    unicode_ranges: Vec<RangeInclusive<u32>>,
}

impl LazyFont {
    fn for_family(family: &str) -> Self {
        Self { family: Some(family.into()), weight: None, italic: None, unicode_ranges: Vec::new() }
    }
    fn for_ranges(ranges: Vec<RangeInclusive<u32>>) -> Self {
        Self { family: None, weight: None, italic: None, unicode_ranges: ranges }
    }
    fn matches_family(&self, requested: &str) -> bool {
        self.family.as_ref().is_none_or(|wanted| wanted.eq_ignore_ascii_case(requested))
    }
    fn matches_weight(&self, weight: f32) -> bool {
        self.weight.as_ref().is_none_or(|range| weight.is_finite() && *range.start() <= weight && weight <= *range.end())
    }
    fn matches_italic(&self, italic: bool) -> bool {
        self.italic.is_none_or(|want| want == italic)
    }
    fn matches_codepoint(&self, cp: u32) -> bool {
        self.unicode_ranges.is_empty() || self.unicode_ranges.iter().any(|range| *range.start() <= cp && cp <= *range.end())
    }
}

fn emit(label: &str, value: bool) { println!("{label} {}", value as u8); }

fn main() {
    let mut font = LazyFont::for_family("Noto Sans");
    font.weight = Some(500.0..=700.0);
    font.italic = Some(false);
    emit("family_exact", font.matches_family("Noto Sans"));
    emit("family_ascii_case", font.matches_family("nOtO sAnS"));
    emit("family_miss", font.matches_family("Noto Sans CJK"));
    emit("weight_low_out", font.matches_weight(499.0));
    emit("weight_low_edge", font.matches_weight(500.0));
    emit("weight_high_edge", font.matches_weight(700.0));
    emit("weight_high_out", font.matches_weight(701.0));
    emit("weight_nan", font.matches_weight(f32::NAN));
    emit("italic_requested", font.matches_italic(false));
    emit("upright_rejected", font.matches_italic(true));
    emit("empty_ranges_any", font.matches_codepoint(0x10FFFF));
    let fallback = LazyFont::for_ranges(vec![0x3000..=0x303F, 0x4E00..=0x9FFF]);
    emit("fallback_family_any", fallback.matches_family("Anything"));
    emit("range_first_edge", fallback.matches_codepoint(0x3000));
    emit("range_gap", fallback.matches_codepoint(0x3040));
    emit("range_last_edge", fallback.matches_codepoint(0x9FFF));
    emit("unbounded_weight", fallback.matches_weight(100.0));
    emit("unbounded_italic", fallback.matches_italic(true));
}
