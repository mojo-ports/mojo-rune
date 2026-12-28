const K0:u64=0x9e37_79b9_7f4a_7c15; const K1:u64=0xbf58_476d_1ce4_e5b9; const K2:u64=0x94d0_49bb_1331_11eb;
const H0:u64=0xa076_1d64_78bd_642f; const H1:u64=0xe703_7ed1_a0b4_28db;
fn fm(a:u64,b:u64)->u64 { let p=(a as u128)*(b as u128); p as u64 ^ (p>>64) as u64 }
fn mix(mut x:u64)->u64 { x^=x>>30; x=x.wrapping_mul(K1); x^=x>>27; x=x.wrapping_mul(K2); x^(x>>31) }
fn base()->u64 {
    let a=0x616263u64; let b=0u64; let s=0u64;
    let mut h=fm(s^a^H0,b.wrapping_add(H1)^3)^s.rotate_left(27).wrapping_add(a.wrapping_add(b.rotate_left(13)));
    let w0=12.0f32.to_bits() as u64 | ((400.0f32.to_bits() as u64)<<32); let w1=0u64; let w2=1.0f32.to_bits() as u64;
    h=mix(h.wrapping_add(K0) ^ w0.wrapping_mul(K0)); h=mix(h.wrapping_add(K1) ^ w1.wrapping_mul(K1));
    mix(h.wrapping_add(K2) ^ w2.wrapping_mul(K2))
}
fn main() {
    let key=base();
    println!("auto {key}");
    println!("proof {key}");
    println!("rtl {}",key ^ 0x6a09_e667_f3bc_c909);
    println!("byte {}",key ^ 0xbb67_ae85_84ca_a73b ^ 0x510e_527f_ade6_82d1);
}
