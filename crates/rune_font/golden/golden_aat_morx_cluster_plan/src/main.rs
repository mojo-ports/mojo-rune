use rune_font::{Feature, Tag, aat::{collect_aat_selectors, Feat, FeatureSelector}};
use std::io::{self, BufRead};

fn u16_at(data: &[u8], offset: usize) -> Option<u16> {
    Some(u16::from_be_bytes(data.get(offset..offset.checked_add(2)?)?.try_into().ok()?))
}

fn u32_at(data: &[u8], offset: usize) -> Option<u32> {
    Some(u32::from_be_bytes(data.get(offset..offset.checked_add(4)?)?.try_into().ok()?))
}

include!(concat!(env!("MORX_CLUSTER_PLAN_ORACLE_DIR"), "/resolve_chain_flags.rs"));

fn decode_hex(value: &str) -> Option<Vec<u8>> {
    if value == "-" { return Some(Vec::new()); }
    value.as_bytes().chunks_exact(2).map(|pair| {
        u8::from_str_radix(std::str::from_utf8(pair).ok()?, 16).ok()
    }).collect()
}

fn parse_features(value: &str) -> Option<Vec<Feature>> {
    if value == "-" { return Some(Vec::new()); }
    value.split(';').map(|row| {
        let (setting, range) = row.split_once('@')?;
        let (tag, number) = setting.split_once('=')?;
        let (start, end) = range.split_once(':')?;
        let tag: [u8; 4] = tag.as_bytes().try_into().ok()?;
        Some(Feature::with_range(
            Tag::new(tag), number.parse().ok()?, start.parse().ok()?,
            if end == "max" { usize::MAX } else { end.parse().ok()? },
        ))
    }).collect()
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct SubDecision { kind: u8, coverage: u32, flags: u32, eligible: bool, reverse: bool }

#[derive(Clone, Debug)]
struct Group { start: usize, end: usize, first_cluster: u32, last_cluster: u32, active: u32, subs: Vec<SubDecision> }

fn cluster_decision(chain: &[u8], features: &[Feature], feat: Option<&Feat<'_>>, cluster: u32, rtl: bool) -> Option<(u32, Vec<SubDecision>)> {
    let default = u32_at(chain, 0)?;
    let chain_len = u32_at(chain, 4)? as usize;
    let feature_count = u32_at(chain, 8)? as usize;
    let subtable_count = u32_at(chain, 12)? as usize;
    if chain_len < 16 || chain_len > chain.len() || subtable_count > 256 { return None; }
    let feature_end = 16usize.checked_add(feature_count.checked_mul(12)?)?;
    if feature_end > chain_len { return None; }
    let entries = &chain[16..feature_end];
    let mut active = default;
    for ranged in features {
        if !(ranged.start == 0 && ranged.end == usize::MAX || ranged.start <= cluster as usize && (cluster as usize) < ranged.end) { continue; }
        let global = Feature::new(ranged.tag, ranged.value);
        let mut selectors: Vec<FeatureSelector> = Vec::new();
        collect_aat_selectors(std::slice::from_ref(&global), feat, &mut selectors).ok()?;
        if !selectors.is_empty() { active = resolve_chain_flags(active, entries, &selectors); }
    }
    let mut off = feature_end;
    let mut subs = Vec::with_capacity(subtable_count);
    for _ in 0..subtable_count {
        let length = u32_at(chain, off)? as usize;
        let coverage = u32_at(chain, off.checked_add(4)?)?;
        let flags = u32_at(chain, off.checked_add(8)?)?;
        if length < 12 || off.checked_add(length)? > chain_len { return None; }
        let vertical = coverage & 0x8000_0000 != 0;
        let all_directions = coverage & 0x2000_0000 != 0;
        let descending = coverage & 0x4000_0000 != 0;
        let logical = coverage & 0x1000_0000 != 0;
        let reverse = if logical { descending } else { rtl != descending };
        subs.push(SubDecision {
            kind: (coverage & 0xff) as u8,
            coverage,
            flags,
            eligible: !(vertical && !all_directions) && flags & active != 0,
            reverse,
        });
        off += length;
    }
    Some((active, subs))
}

fn plan(chain: &[u8], features: &[Feature], feat: Option<&Feat<'_>>, clusters: &[u32], rtl: bool) -> Option<Vec<Group>> {
    let mut groups: Vec<Group> = Vec::new();
    for (index, cluster) in clusters.iter().copied().enumerate() {
        let (active, subs) = cluster_decision(chain, features, feat, cluster, rtl)?;
        if let Some(last) = groups.last_mut() {
            if last.active == active && last.subs == subs {
                last.end = index + 1;
                last.last_cluster = cluster;
                continue;
            }
        }
        groups.push(Group { start: index, end: index + 1, first_cluster: cluster, last_cluster: cluster, active, subs });
    }
    Some(groups)
}

fn encode(groups: &[Group]) -> String {
    groups.iter().map(|group| {
        let subs = group.subs.iter().map(|sub| format!("{},{},{},{},{}", sub.kind, sub.coverage, sub.flags, u8::from(sub.eligible), u8::from(sub.reverse))).collect::<Vec<_>>().join(";");
        format!("{}-{}:{}-{}:{}:[{}]", group.start, group.end, group.first_cluster, group.last_cluster, group.active, subs)
    }).collect::<Vec<_>>().join("|")
}

fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?;
        let mut parts = line.split('|');
        let feat_bytes = decode_hex(parts.next().unwrap()).unwrap();
        let feat = Feat::parse(&feat_bytes).ok();
        let features = parse_features(parts.next().unwrap()).unwrap();
        let chain = decode_hex(parts.next().unwrap()).unwrap();
        let clusters = parts.next().unwrap().split(',').filter(|s| !s.is_empty() && *s != "-").map(|s| s.parse().unwrap()).collect::<Vec<u32>>();
        let rtl = parts.next().unwrap() == "1";
        let result = plan(&chain, &features, feat.as_ref(), &clusters, rtl);
        match result { Some(groups) => println!("{}", encode(&groups)), None => println!("ERR") }
    }
    Ok(())
}
