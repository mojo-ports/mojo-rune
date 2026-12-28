use std::hash::{Hash, Hasher};
const K:u64=0xf135_7aea_2e62_a9c5; const S0:u64=0x243f_6a88_85a3_08d3; const S1:u64=0x1319_8a2e_0370_7344; const P:u64=0xa409_3822_299f_31d0;
#[derive(Default)] struct Fx(u64);
impl Fx {
 fn add(&mut self,n:u64){self.0=self.0.wrapping_add(n).wrapping_mul(K)}
 fn mul(a:u64,b:u64)->u64{let p=(a as u128).wrapping_mul(b as u128);p as u64^(p>>64)as u64}
 fn bytes(b:&[u8])->u64{let n=b.len();let(mut a,mut c)=(S0,S1);if n<=16 {if n>=8 {a^=u64::from_le_bytes(b[..8].try_into().unwrap());c^=u64::from_le_bytes(b[n-8..].try_into().unwrap())}else if n>=4{a^=u32::from_le_bytes(b[..4].try_into().unwrap())as u64;c^=u32::from_le_bytes(b[n-4..].try_into().unwrap())as u64}else if n>0{a^=b[0]as u64;c^=((b[n-1]as u64)<<8)|b[n/2]as u64}}else{let mut i=0;while n-1-i>=16{let x=u64::from_le_bytes(b[i..i+8].try_into().unwrap());let y=u64::from_le_bytes(b[i+8..i+16].try_into().unwrap());let z=Self::mul(a^x,P^y);a=c;c=z;i+=16}a^=u64::from_le_bytes(b[n-16..n-8].try_into().unwrap());c^=u64::from_le_bytes(b[n-8..].try_into().unwrap())}Self::mul(a,c)^n as u64}
}
impl Hasher for Fx { fn finish(&self)->u64{self.0.rotate_left(26)} fn write(&mut self,b:&[u8]){self.add(Self::bytes(b))} fn write_u8(&mut self,n:u8){self.add(n as u64)} fn write_u32(&mut self,n:u32){self.add(n as u64)} }
fn canonical(v:f32)->u32{if v==0.0{0}else if v.is_nan(){f32::NAN.to_bits()}else{v.to_bits()}}
fn hash(name:&str,view:f32,body:&str)->u64{let mut h=Fx::default();name.hash(&mut h);canonical(view).hash(&mut h);body.hash(&mut h);h.finish()}
fn bytes(name:&str,body:&str)->usize{56usize.saturating_add(name.len()).saturating_add(body.len())}
fn main(){
 let h=hash("star",24.0,"<path/>");println!("value 9 24.0 {h} {}",bytes("star","<path/>"));println!("name star");println!("body <path/>");
 println!("compare 0 1");println!("zero 1");let s=hash("raw",0.0,"<svg/>");println!("svg 33 0.0 {s} {}",bytes("raw","<svg/>"));
}
