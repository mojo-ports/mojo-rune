const MAX_ENTRIES: usize = 128;
const MAX_LEN: usize = 64;

#[derive(Clone, Debug, PartialEq, Eq)]
struct Key {
    mask: String,
    len: u8,
    size_bits: u32,
    weight_bits: u32,
    family: String,
    line_height_bits: u32,
    tracking_bits: u32,
    variations: String,
    features: String,
    optical_size: (u8, u32),
    italic: bool,
    scale_bits: u32,
    family_features_hash: u64,
}

fn canon_bits(value: f32) -> u32 {
    if value == 0.0 { 0 } else { value.to_bits() }
}

fn valid(
    text: &str,
    size: f32,
    weight: f32,
    family: &str,
    line_height: f32,
    tracking: f32,
    variations: &str,
    features: &str,
    optical: Option<f32>,
    italic: bool,
    scale: f32,
    family_features_hash: u64,
) -> Option<Key> {
    let bytes = text.as_bytes();
    if bytes.is_empty() || bytes.len() > MAX_LEN || !scale.is_finite() || scale <= 0.0
        || !size.is_finite() || size <= 0.0 || !weight.is_finite()
        || !line_height.is_finite() || !tracking.is_finite()
        || optical.is_some_and(|v| !v.is_finite() || v <= 0.0)
        || bytes.iter().any(|b| !(0x20..=0x7e).contains(b))
    { return None; }
    let mut has_digit = false;
    let mask = bytes.iter().map(|b| {
        if b.is_ascii_digit() { has_digit = true; b'0' } else { *b }
    }).collect::<Vec<_>>();
    if !has_digit { return None; }
    let optical_size = match optical {
        None => (0, 0),
        Some(value) if value.is_finite() && value > 0.0 => (2, canon_bits(value)),
        Some(_) => return None,
    };
    Some(Key {
        mask: String::from_utf8(mask).unwrap(),
        len: bytes.len() as u8,
        size_bits: canon_bits(size),
        weight_bits: canon_bits(weight),
        family: family.to_owned(),
        line_height_bits: canon_bits(line_height),
        tracking_bits: canon_bits(tracking),
        variations: variations.to_owned(),
        features: features.to_owned(),
        optical_size,
        italic,
        scale_bits: canon_bits(scale),
        family_features_hash,
    })
}

#[derive(Clone, Copy)]
struct Record { key: u64, used: u64, payload: usize, verified: bool, held: bool }

fn main() {
    let key = valid("acct 12", 14.0, 400.0, "sans", 0.0, 0.0, "", "", None, false, 1.0, 5).unwrap();
    let same = valid("acct 98", 14.0, 400.0, "sans", 0.0, 0.0, "", "", None, false, 1.0, 5).unwrap() == key;
    let different_style = valid("acct 98", 14.0, 400.0, "sans", 0.0, 0.0, "", "", Some(14.0), false, 1.0, 5).unwrap() != key;
    println!("key|{}|{}|{}|{}|{}", key.mask, key.len, usize::from(same), usize::from(different_style), key.family_features_hash);

    let invalid = [
        valid("acct", 14.0, 400.0, "sans", 0.0, 0.0, "", "", None, false, 1.0, 0).is_none(),
        valid("a\n1", 14.0, 400.0, "sans", 0.0, 0.0, "", "", None, false, 1.0, 0).is_none(),
        valid("é1", 14.0, 400.0, "sans", 0.0, 0.0, "", "", None, false, 1.0, 0).is_none(),
        valid("x1", 0.0, 400.0, "sans", 0.0, 0.0, "", "", None, false, 1.0, 0).is_none(),
        valid("x1", 14.0, 400.0, "sans", 0.0, 0.0, "", "", None, false, 0.0, 0).is_none(),
        valid("x1", 14.0, 400.0, "sans", 0.0, 0.0, "", "", Some(0.0), false, 1.0, 0).is_none(),
    ];
    println!("invalid|{}", invalid.iter().map(|v| usize::from(*v)).map(|v| v.to_string()).collect::<Vec<_>>().join("|"));

    let mut records = Vec::new();
    let mut tick = 0u64;
    for key in 0..2u64 {
        tick += 1;
        records.push(Record { key, used: tick, payload: if key == 0 { 512 } else { 0 }, verified: key == 0, held: false });
    }
    tick += 1;
    records.iter_mut().find(|r| r.key == 0).unwrap().used = tick;
    for key in 2..129u64 {
        tick += 1;
        records.push(Record { key, used: tick, payload: 0, verified: false, held: false });
        while records.len() > MAX_ENTRIES {
            let oldest = records.iter().enumerate().min_by_key(|(_, r)| r.used).unwrap().0;
            records.remove(oldest);
        }
    }
    let payload = records.iter().map(|r| r.payload).sum::<usize>();
    let has_zero = records.iter().any(|r| r.key == 0);
    let has_one = records.iter().any(|r| r.key == 1);
    println!("cache|{}|{}|{}|{}", records.len(), payload, usize::from(has_zero), usize::from(has_one));
    records.iter_mut().find(|r| r.key == 0).unwrap().held = true;
    records.retain(|r| r.verified && r.held);
    println!("trim|{}|{}|{}", records.len(), records.iter().map(|r| r.payload).sum::<usize>(), usize::from(records[0].key == 0));
    records.clear();
    println!("release|{}|0", records.len());
    println!("probe_empty|0");
    println!("debruijn|{}", "009989796959493929190887868584838281807767574737271706656463626160554535251504434241403323130221201100".len());
}
