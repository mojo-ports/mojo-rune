// Printer for the SILK resampler (included inside silk::resample::golden by the generated main.rs).
use crate::rng::Lcg;

pub fn run() {
    let mut g = Lcg(7);
    for fs in [8usize, 12, 16] {
        let mut r = Resampler::new();
        r.init(fs);
        println!("resample init {} delay {} ratio {}", fs, r.input_delay, r.inv_ratio_q16);
        for blk in 0..200 {
            let len = if blk % 2 == 0 { 10 * fs } else { 20 * fs };
            let input: Vec<i16> = (0..len).map(|_| g.range(-32768, 32767) as i16).collect();
            let mut out = vec![0i16; 48 * len / fs];
            r.process(&mut out, &input);
            let s: Vec<String> = out.iter().map(|x| x.to_string()).collect();
            println!("resample {} {} = {}", fs, len, s.join(" "));
        }
    }
}
