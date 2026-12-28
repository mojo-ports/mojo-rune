// Printer for silk math helpers (included inside silk::math::golden by the generated main.rs).
use crate::rng::Lcg;

pub fn run() {
    let mut g = Lcg(1);
    for _ in 0..1000 {
        let a = g.i32full();
        let b = g.i32full();
        let c = g.i32full();
        let s = g.range(0, 31) as i32;
        let q = g.range(1, 31) as i32;
        let a16 = g.range(-32768, 32767) as i32;
        let b16 = g.range(-32768, 32767) as i32;
        let a64 = ((g.i32full() as i64) << 16) ^ (g.i32full() as i64);
        println!("clz32 {} = {}", a, clz32(a));
        let (m, f) = clz_frac(a);
        println!("clz_frac {} = {} {}", a, m, f);
        println!("shl {} {} = {}", a, s, shl(a, s));
        println!("rshift_round {} {} = {}", a, s, rshift_round(a, s));
        println!("rshift_round64 {} {} = {}", a64, s, rshift_round64(a64, s));
        println!("sat16 {} = {}", a, sat16(a));
        println!("lshift_sat32 {} {} = {}", a, s, lshift_sat32(a, s));
        println!("smultt {} {} = {}", a16, b16, smultt(a, b));
        println!("smulbb {} {} = {}", a, b, smulbb(a, b));
        println!("smlabb {} {} {} = {}", c, a, b, smlabb(c, a, b));
        println!("smulwb {} {} = {}", a, b, smulwb(a, b));
        println!("smlawb {} {} {} = {}", c, a, b, smlawb(c, a, b));
        println!("smulww {} {} = {}", a, b, smulww(a, b));
        println!("smlaww {} {} {} = {}", c, a, b, smlaww(c, a, b));
        println!("smmul {} {} = {}", a, b, smmul(a, b));
        println!("next_rand {} = {}", a, next_rand(a));
        println!("inverse32_varq {} {} = {}", b, q, inverse32_varq(b, q));
        println!("div32_varq {} {} {} = {}", a, b, q, div32_varq(a, b, q));
        println!("sqrt_approx {} = {}", a & 0x7FFF_FFFF, sqrt_approx(a & 0x7FFF_FFFF));
        println!("log2lin {} = {}", a, log2lin(a));
        let n = g.range(1, 64) as usize;
        let xs: Vec<i16> = (0..n).map(|_| g.range(-32768, 32767) as i16).collect();
        let (x1, x2) = sum_sqr_shift(&xs);
        println!("sum_sqr_shift {} = {} {}", n, x1, x2);
    }
}
