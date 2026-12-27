use rune_font::{aat::collect_aat_selectors, Feature, Tag};
use rune_font::aat::FeatureSelector;
use std::io::{self, BufRead};

fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?;
        let (tag, value) = line.split_once(' ').unwrap();
        let feature = Feature::new(Tag::new(tag.as_bytes().try_into().unwrap()), value.parse().unwrap());
        let mut selectors: Vec<FeatureSelector> = Vec::new();
        collect_aat_selectors(&[feature], None, &mut selectors).unwrap();
        if let Some(s) = selectors.first() {
            println!("{} {} {}", s.feature_type, s.selector, u8::from(s.is_exclusive));
        } else {
            println!("-");
        }
    }
    Ok(())
}
