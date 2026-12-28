const STYLE_K0: u64 = 0x9e37_79b9_7f4a_7c15;
const STYLE_K1: u64 = 0xbf58_476d_1ce4_e5b9;
const STYLE_K2: u64 = 0x94d0_49bb_1331_11eb;
const HASH_K0: u64 = 0xa076_1d64_78bd_642f;
const HASH_K1: u64 = 0xe703_7ed1_a0b4_28db;
const HASH_K2: u64 = 0x8ebc_6af0_9c88_c6e3;
const HASH_K3: u64 = 0x5899_65cc_7537_4cc3;
const SEED: u64 = 0x243f_6a88_85a3_08d3;

fn mix64(mut x: u64) -> u64 {
    x ^= x >> 30;
    x = x.wrapping_mul(STYLE_K1);
    x ^= x >> 27;
    x = x.wrapping_mul(STYLE_K2);
    x ^ (x >> 31)
}
fn fm(a: u64, b: u64) -> u64 { let p = (a as u128) * (b as u128); p as u64 ^ (p >> 64) as u64 }
fn rot(x: u64, n: u32) -> u64 { x.rotate_left(n) }
fn lane(s: u64, a: u64, b: u64, k: u64, sr: u32, wr: u32) -> u64 {
    fm(a ^ s, b.wrapping_add(k)) ^ rot(s, sr).wrapping_add(a.wrapping_add(rot(b, wr)))
}
#[derive(Clone, Copy)] struct H(u64);
impl H {
    fn new() -> Self { Self(0) }
    fn from(s: u64) -> Self { Self(s) }
    fn u64(&mut self, x: u64) { self.0 = mix64(self.0.wrapping_add(SEED) ^ x); }
    fn bytes(&mut self, b: &[u8]) {
        let n = b.len();
        if n <= 16 {
            let (a, c) = if n >= 8 { (u64::from_le_bytes(b[..8].try_into().unwrap()), u64::from_le_bytes(b[n-8..].try_into().unwrap())) }
                else if n >= 4 { (u32::from_le_bytes(b[..4].try_into().unwrap()) as u64, u32::from_le_bytes(b[n-4..].try_into().unwrap()) as u64) }
                else if n > 0 { (((b[0] as u64)<<16)|((b[n>>1] as u64)<<8)|b[n-1] as u64, 0) } else {(0,0)};
            let s = self.0;
            self.0 = fm(s ^ a ^ HASH_K0, c.wrapping_add(HASH_K1) ^ n as u64) ^ rot(s,27).wrapping_add(a.wrapping_add(rot(c,13)));
            return;
        }
        let mut s0 = self.0 ^ HASH_K0;
        let mut s1 = self.0.wrapping_add(HASH_K1);
        let mut at = 0;
        while n-at >= 32 {
            let w0=u64::from_le_bytes(b[at..at+8].try_into().unwrap()); let w1=u64::from_le_bytes(b[at+8..at+16].try_into().unwrap());
            let w2=u64::from_le_bytes(b[at+16..at+24].try_into().unwrap()); let w3=u64::from_le_bytes(b[at+24..at+32].try_into().unwrap());
            s0=lane(s0,w0,w1,HASH_K2,27,13); s1=lane(s1,w2,w3,HASH_K3,31,17); at+=32;
        }
        let r=n-at;
        if r>=17 {
            let w0=u64::from_le_bytes(b[at..at+8].try_into().unwrap()); let w1=u64::from_le_bytes(b[at+8..at+16].try_into().unwrap());
            let w2=u64::from_le_bytes(b[n-16..n-8].try_into().unwrap()); let w3=u64::from_le_bytes(b[n-8..].try_into().unwrap());
            s0=lane(s0,w0,w1,HASH_K2,27,13); s1=lane(s1,w2,w3,HASH_K3,31,17);
        } else if r>0 {
            let t0=u64::from_le_bytes(b[n-16..n-8].try_into().unwrap()); let t1=u64::from_le_bytes(b[n-8..].try_into().unwrap());
            s0=fm(s0^t0,HASH_K2)^rot(s0,27).wrapping_add(t0); s1=fm(s1^t1,HASH_K3)^rot(s1,31).wrapping_add(t1);
        }
        self.0=fm(s0 ^ n as u64,HASH_K2)^fm(s1^HASH_K1,HASH_K3)^rot(s0,19).wrapping_add(s1);
    }
}
fn hash(text: &str, span: Option<(u32,u32,u64,u32,u32)>, width: Option<f32>) -> u64 {
    let mut h=H::new(); h.bytes(text.as_bytes());
    if let Some((start,end,flags,weight,sizepad))=span {
        h.u64(0x7370_616e_7300_0001);
        h.u64(start as u64 | ((end as u64)<<32)); h.u64(flags | ((weight as u64)<<32)); h.u64(sizepad as u64);
    }
    let w0=12.0f32.to_bits() as u64 | ((400.0f32.to_bits() as u64)<<32);
    let w1=0u64;
    let w2=1.0f32.to_bits() as u64 | ((width.is_some() as u64)<<32);
    let mut a=h.0;
    a=mix64(a.wrapping_add(STYLE_K0) ^ w0.wrapping_mul(STYLE_K0));
    a=mix64(a.wrapping_add(STYLE_K1) ^ w1.wrapping_mul(STYLE_K1));
    a=mix64(a.wrapping_add(STYLE_K2) ^ w2.wrapping_mul(STYLE_K2));
    h=H::from(a); if let Some(w)=width { h.u64(w.to_bits() as u64); } h.0
}
fn shape(key: u64, wrap: bool, pill: Option<(u32,u32,Option<f32>)>) -> u64 {
    if !wrap && pill.is_none() { return key; }
    let mut h=H::new(); h.u64(key); h.u64(wrap as u64);
    if let Some((start,end,pad))=pill {
        h.u64(start as u64); h.u64(end as u64); h.u64(0);
        match pad { Some(v) => { h.u64(1); let bits=if v.is_finite() && v>0.0 {v.to_bits()} else {0}; h.u64(bits as u64); }, None => h.u64(0) }
        h.u64(0); h.u64(0);
    }
    h.0
}
fn main() {
    println!("plain {}", hash("abc",None,None));
    println!("paint {}", hash("abc",None,None));
    println!("bold {}", hash("abc",Some((0,3,1<<4,600.0f32.to_bits(),0)),None));
    println!("width {}", hash("abc",None,Some(20.0)));
    let base=hash("abc",None,None);
    println!("shape {}", shape(base,false,None));
    println!("wrap {}", shape(base,true,None));
    println!("pill {}", shape(base,false,Some((0,3,Some(4.0)))));
    println!("cert_paint {}", hash("abc",None,None));
    println!("cert_bold {}", hash("abc",Some((0,3,1<<4,600.0f32.to_bits(),0)),None));
    println!("shape_cert {}", shape(base,false,Some((0,3,Some(4.0)))));
}
