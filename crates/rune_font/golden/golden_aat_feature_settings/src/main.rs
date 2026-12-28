use rune_font::{aat::{collect_aat_selectors, Feat, FeatureSelector}, Feature, Tag};
use std::io::{self, BufRead};

fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line=line?;let mut p=line.split('|');
        let feat_hex=p.next().unwrap();
        let feat_data=if feat_hex=="-"{Vec::new()}else{feat_hex.as_bytes().chunks_exact(2).map(|x|u8::from_str_radix(std::str::from_utf8(x).unwrap(),16).unwrap()).collect::<Vec<_>>()};
        let feat=Feat::parse(&feat_data).ok();
        let features=p.next().unwrap().split(',').filter(|x|!x.is_empty()&&*x!="-").map(|row|{
            let (tag,value)=row.split_once('=').unwrap();
            Feature::new(Tag::new(tag.as_bytes().try_into().unwrap()),value.parse().unwrap())
        }).collect::<Vec<_>>();
        let mut selectors:Vec<FeatureSelector>=Vec::new();
        collect_aat_selectors(&features,feat.as_ref(),&mut selectors).unwrap();
        if selectors.is_empty(){println!("-");continue}
        println!("{}",selectors.iter().map(|s|format!("{},{},{}",s.feature_type,s.selector,u8::from(s.is_exclusive))).collect::<Vec<_>>().join(";"));
    }Ok(())
}
