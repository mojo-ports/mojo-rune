const SEED:u64=0x243f_6a88_85a3_08d3; const K0:u64=0x9e37_79b9_7f4a_7c15; const K1:u64=0xbf58_476d_1ce4_e5b9; const K2:u64=0x94d0_49bb_1331_11eb; const H0:u64=0xa076_1d64_78bd_642f; const H1:u64=0xe703_7ed1_a0b4_28db;
fn fm(a:u64,b:u64)->u64{let p=(a as u128)*(b as u128);p as u64^(p>>64)as u64}
fn mix(mut x:u64)->u64{x^=x>>30;x=x.wrapping_mul(K1);x^=x>>27;x=x.wrapping_mul(K2);x^(x>>31)}
fn write_bytes(s:u64,b:&[u8])->u64{let n=b.len();let(a,c)=if n>=8{(u64::from_le_bytes(b[..8].try_into().unwrap()),u64::from_le_bytes(b[n-8..].try_into().unwrap()))}else if n>=4{(u32::from_le_bytes(b[..4].try_into().unwrap())as u64,u32::from_le_bytes(b[n-4..].try_into().unwrap())as u64)}else if n>0{(((b[0]as u64)<<16)|((b[n>>1]as u64)<<8)|b[n-1]as u64,0)}else{(0,0)};fm(s^a^H0,c.wrapping_add(H1)^(n as u64))^s.rotate_left(27).wrapping_add(a.wrapping_add(c.rotate_left(13)))}
fn u64_hash(s:u64,w:u64)->u64{mix(s.wrapping_add(SEED)^w)}
fn main(){
 let mut raw=write_bytes(0,b"abc");let w0=12.0f32.to_bits()as u64|((400.0f32.to_bits()as u64)<<32);let w1=0u64;let w2=1.0f32.to_bits()as u64;
 raw=mix(raw.wrapping_add(K0)^(w0.wrapping_mul(K0)));raw=mix(raw.wrapping_add(K1)^(w1.wrapping_mul(K1)));raw=mix(raw.wrapping_add(K2)^(w2.wrapping_mul(K2)));
 let mut shape=u64_hash(0,raw);shape=u64_hash(shape,0x1234);
 let width=20.0f32.to_bits()as u64|(1u64<<32);let br=u64_hash(shape,width);
 println!("keys {raw} {shape} {br}");
}
