const P1: u64 = 0x9E37_79B1_85EB_CA87;
const P2: u64 = 0xC2B2_AE3D_27D4_EB4F;
const P3: u64 = 0x1656_67B1_9E37_79F9;
const P4: u64 = 0x85EB_CA77_C2B2_AE63;
const P5: u64 = 0x27D4_EB2F_1656_67C5;

fn round(acc: u64, lane: u64) -> u64 { acc.wrapping_add(lane.wrapping_mul(P2)).rotate_left(31).wrapping_mul(P1) }
fn merge_round(acc: u64, value: u64) -> u64 { (acc ^ round(0, value)).wrapping_mul(P1).wrapping_add(P4) }
fn merge_lanes(v1: u64, v2: u64, v3: u64, v4: u64) -> u64 {
    let h = v1.rotate_left(1).wrapping_add(v2.rotate_left(7)).wrapping_add(v3.rotate_left(12)).wrapping_add(v4.rotate_left(18));
    merge_round(merge_round(merge_round(merge_round(h, v1), v2), v3), v4)
}
fn finalize(mut h: u64, mut bytes: &[u8]) -> u64 {
    while bytes.len() >= 8 {
        h = (h ^ round(0, u64::from_le_bytes(bytes[..8].try_into().unwrap()))).rotate_left(27).wrapping_mul(P1).wrapping_add(P4);
        bytes = &bytes[8..];
    }
    if bytes.len() >= 4 {
        h = (h ^ (u32::from_le_bytes(bytes[..4].try_into().unwrap()) as u64).wrapping_mul(P1)).rotate_left(23).wrapping_mul(P2).wrapping_add(P3);
        bytes = &bytes[4..];
    }
    for &byte in bytes {
        h = (h ^ (byte as u64).wrapping_mul(P5)).rotate_left(11).wrapping_mul(P1);
    }
    h ^= h >> 33;
    h = h.wrapping_mul(P2);
    h ^= h >> 29;
    h = h.wrapping_mul(P3);
    h ^ (h >> 32)
}
fn fx_hash_bytes(bytes: &[u8]) -> u64 {
    let mut chunks = bytes.chunks_exact(32);
    let base = if bytes.len() >= 32 {
        let (mut v1, mut v2, mut v3, mut v4) = (P1.wrapping_add(P2), P2, 0, 0u64.wrapping_sub(P1));
        for chunk in chunks.by_ref() {
            v1 = round(v1, u64::from_le_bytes(chunk[..8].try_into().unwrap()));
            v2 = round(v2, u64::from_le_bytes(chunk[8..16].try_into().unwrap()));
            v3 = round(v3, u64::from_le_bytes(chunk[16..24].try_into().unwrap()));
            v4 = round(v4, u64::from_le_bytes(chunk[24..32].try_into().unwrap()));
        }
        merge_lanes(v1, v2, v3, v4)
    } else { P5 };
    finalize(base.wrapping_add(bytes.len() as u64), chunks.remainder())
}

fn main() {
    for text in ["", "a", "abc", "abcd", "1234567", "12345678", "aaaaaaaaaaaaaaa", "aaaaaaaaaaaaaaaa",
                 "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
                 "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
                 "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
                 "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
                 "préedit 🙂 text", "a fairly long edit hint body with a second block"] {
        println!("{} {}", text.len(), fx_hash_bytes(text.as_bytes()));
    }
}
