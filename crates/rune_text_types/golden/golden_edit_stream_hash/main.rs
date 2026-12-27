const P1: u64 = 0x9E37_79B1_85EB_CA87;
const P2: u64 = 0xC2B2_AE3D_27D4_EB4F;
const P3: u64 = 0x1656_67B1_9E37_79F9;
const P4: u64 = 0x85EB_CA77_C2B2_AE63;
const P5: u64 = 0x27D4_EB2F_1656_67C5;
fn round(a: u64, b: u64) -> u64 { a.wrapping_add(b.wrapping_mul(P2)).rotate_left(31).wrapping_mul(P1) }
fn merge_round(a: u64, b: u64) -> u64 { (a ^ round(0,b)).wrapping_mul(P1).wrapping_add(P4) }
fn merge(a:u64,b:u64,c:u64,d:u64)->u64 { merge_round(merge_round(merge_round(merge_round(a.rotate_left(1).wrapping_add(b.rotate_left(7)).wrapping_add(c.rotate_left(12)).wrapping_add(d.rotate_left(18)),a),b),c),d) }
fn read64(b:&[u8])->u64 { u64::from_le_bytes(b[..8].try_into().unwrap()) }
fn finalize(mut h:u64, mut b:&[u8])->u64 {
    while b.len()>=8 { h=(h^round(0,read64(b))).rotate_left(27).wrapping_mul(P1).wrapping_add(P4); b=&b[8..]; }
    if b.len()>=4 { h=(h^(u32::from_le_bytes(b[..4].try_into().unwrap()) as u64).wrapping_mul(P1)).rotate_left(23).wrapping_mul(P2).wrapping_add(P3); b=&b[4..]; }
    for &x in b { h=(h^(x as u64).wrapping_mul(P5)).rotate_left(11).wrapping_mul(P1); }
    h^=h>>33; h=h.wrapping_mul(P2); h^=h>>29; h=h.wrapping_mul(P3); h^(h>>32)
}
fn hash(bytes:&[u8])->u64 {
    let mut at=0;
    let (mut a,mut b,mut c,mut d)=(P1.wrapping_add(P2),P2,0,0u64.wrapping_sub(P1));
    let large=bytes.len()>=32;
    if large { while bytes.len()-at>=32 { a=round(a,read64(&bytes[at..])); b=round(b,read64(&bytes[at+8..])); c=round(c,read64(&bytes[at+16..])); d=round(d,read64(&bytes[at+24..])); at+=32; } }
    let base=if large {merge(a,b,c,d)} else {P5};
    finalize(base.wrapping_add(bytes.len() as u64), &bytes[at..])
}
fn main() {
    for text in ["", "x", "abc", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
                 "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", "ccccccccccccccccccccccccccccccccc",
                 "a fairly long edit string that crosses multiple blocks", "preedit 猫🙂"] {
        for chunk in [1usize,3,7,16,31,32,33,64] {
            println!("{} {} {}", text.len(), chunk, hash(text.as_bytes()));
        }
    }
}
