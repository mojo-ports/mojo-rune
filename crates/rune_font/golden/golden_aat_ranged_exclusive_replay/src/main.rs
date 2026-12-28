use rune_font::{Feature, Tag, aat::{collect_aat_selectors, Feat, FeatureSelector}};

fn u16_at(data: &[u8], offset: usize) -> Option<u16> {
    Some(u16::from_be_bytes(data.get(offset..offset.checked_add(2)?)?.try_into().ok()?))
}

fn u32_at(data: &[u8], offset: usize) -> Option<u32> {
    Some(u32::from_be_bytes(data.get(offset..offset.checked_add(4)?)?.try_into().ok()?))
}

include!(concat!(env!("AAT_RANGE_ORACLE_DIR"), "/resolve_chain_flags.rs"));

fn u16(out: &mut Vec<u8>, value: u16) { out.extend(value.to_be_bytes()); }
fn u32(out: &mut Vec<u8>, value: u32) { out.extend(value.to_be_bytes()); }

fn fixtures() -> (Vec<u8>, Vec<u8>) {
    let mut chain = Vec::new();
    u32(&mut chain, 1); u32(&mut chain, 64); u32(&mut chain, 2); u32(&mut chain, 2);
    u16(&mut chain, 6); u16(&mut chain, 0); u32(&mut chain, 2); u32(&mut chain, 0xffff_fffd);
    u16(&mut chain, 6); u16(&mut chain, 1); u32(&mut chain, 4); u32(&mut chain, 0xffff_fffb);
    u32(&mut chain, 12); u32(&mut chain, 0x2000_0002); u32(&mut chain, 2);
    u32(&mut chain, 12); u32(&mut chain, 0x2000_0004); u32(&mut chain, 4);
    let mut feat = Vec::new();
    u32(&mut feat, 0x0001_0000); u16(&mut feat, 1); u16(&mut feat, 0); u32(&mut feat, 0);
    u16(&mut feat, 6); u16(&mut feat, 0); u32(&mut feat, 24); u16(&mut feat, 0x8000); u16(&mut feat, 0);
    (chain, feat)
}

#[derive(Clone, PartialEq, Eq)]
struct Sub { kind: u8, coverage: u32, flags: u32, eligible: bool }
struct Group { start: usize, end: usize, first: u32, last: u32, active: u32, subs: Vec<Sub> }

fn emit(chain: &[u8], feat_bytes: &[u8], features: &[Feature], clusters: &[u32]) {
    let feat = Feat::parse(&feat_bytes).unwrap();
    let default = u32::from_be_bytes(chain[0..4].try_into().unwrap());
    let entries = &chain[16..40];
    let mut groups: Vec<Group> = Vec::new();
    for (index, cluster) in clusters.iter().copied().enumerate() {
        let mut active = default;
        for ranged in features {
            if ranged.start <= cluster as usize && (cluster as usize) < ranged.end {
                let global = Feature::new(ranged.tag, ranged.value);
                let mut selectors: Vec<FeatureSelector> = Vec::new();
                collect_aat_selectors(std::slice::from_ref(&global), Some(&feat), &mut selectors).unwrap();
                active = resolve_chain_flags(active, entries, &selectors);
            }
        }
        let subs = [(0x2000_0002u32, 2u32), (0x2000_0004u32, 4u32)].into_iter().map(|(coverage, flags)| Sub {
            kind: coverage as u8, coverage, flags, eligible: flags & active != 0,
        }).collect::<Vec<_>>();
        if let Some(last) = groups.last_mut() {
            if last.active == active && last.subs == subs {
                last.end = index + 1; last.last = cluster; continue;
            }
        }
        groups.push(Group { start: index, end: index + 1, first: cluster, last: cluster, active, subs });
    }
    for (idx, group) in groups.iter().enumerate() {
        if idx != 0 { print!("|"); }
        print!("{}-{}:{}-{}:{}:[", group.start, group.end, group.first, group.last, group.active);
        for (sub_idx, sub) in group.subs.iter().enumerate() {
            if sub_idx != 0 { print!(";"); }
            print!("{},{},{},{},0", sub.kind, sub.coverage, sub.flags, u8::from(sub.eligible));
        }
        print!("]");
    }
    println!();
}

fn main() {
    let (chain, feat_bytes) = fixtures();
    let first_features = vec![
        Feature::with_range(Tag::new(*b"tnum"), 1, 10, 12),
        Feature::with_range(Tag::new(*b"pnum"), 1, 12, 13),
    ];
    emit(&chain, &feat_bytes, &first_features, &[9, 10, 11, 12, 12]);
    let overlap_and_gap_features = vec![
        Feature::with_range(Tag::new(*b"tnum"), 1, 10, 13),
        Feature::with_range(Tag::new(*b"pnum"), 1, 12, 14),
        Feature::with_range(Tag::new(*b"tnum"), 1, 16, 17),
    ];
    emit(&chain, &feat_bytes, &overlap_and_gap_features, &[9, 10, 11, 12, 13, 14, 15, 16, 17]);
}
