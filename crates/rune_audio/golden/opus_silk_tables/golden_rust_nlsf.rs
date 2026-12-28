// Printer for NLSF/LPC helpers (included inside silk::nlsf_lpc::golden by the generated main.rs).
use crate::rng::Lcg;
use crate::silk::tables::{NLSF_CB_NB_MB, NLSF_CB_WB};

fn show16(label: &str, v: &[i16]) {
    let s: Vec<String> = v.iter().map(|x| x.to_string()).collect();
    println!("{} {}", label, s.join(" "));
}

pub fn run() {
    let mut g = Lcg(11);
    for it in 0..1000 {
        let wb = it % 2 == 1;
        let cb = if wb { &NLSF_CB_WB } else { &NLSF_CB_NB_MB };
        let order = cb.order;
        let cb1 = g.range(0, cb.n_vectors as i64 - 1) as i8;
        let mut idx = [0i8; 17];
        idx[0] = cb1;
        for i in 1..=order {
            idx[i] = g.range(-4, 4) as i8;
        }
        let mut q15 = [0i16; 16];
        nlsf_decode(&mut q15, &idx, cb);
        show16(&format!("nlsf_decode {} {} {:?}", wb as u8, order, &idx[..order + 1]), &q15);

        let mut ec = [0usize; 16];
        let mut pred = [0u8; 16];
        nlsf_unpack(&mut ec, &mut pred, cb, cb1 as usize);
        let ecs: Vec<String> = ec.iter().map(|x| x.to_string()).collect();
        let preds: Vec<String> = pred.iter().map(|x| x.to_string()).collect();
        println!("nlsf_unpack {} {} ec {} pred {}", wb as u8, cb1, ecs.join(" "), preds.join(" "));

        // Strictly increasing NLSF vector in (0, 32768).
        let mut v: Vec<i16> = (0..order).map(|_| g.range(1, 32767) as i16).collect();
        v.sort();
        for i in 1..order {
            if v[i] <= v[i - 1] { v[i] = v[i - 1].saturating_add(1); }
        }
        let mut nl = [0i16; 16];
        nl[..order].copy_from_slice(&v);
        let mut a = [0i16; 16];
        nlsf_to_a(&mut a, &nl, order);
        show16(&format!("nlsf_to_a {} {}", wb as u8, order), &a);
        println!("lpc_inverse_pred_gain {} {}", order, lpc_inverse_pred_gain(&a, order));

        let chirp = g.range(0, 65536) as i32;
        let mut bw = a;
        bwexpander(&mut bw[..order], chirp);
        show16(&format!("bwexpander {} {}", order, chirp), &bw);

        let mut bw32 = [0i32; 16];
        for i in 0..16 { bw32[i] = a[i] as i32 * 3; }
        bwexpander_32(&mut bw32[..order], chirp);
        let s: Vec<String> = bw32.iter().map(|x| x.to_string()).collect();
        println!("bwexpander_32 {} {} {}", order, chirp, s.join(" "));

        let ilen = g.range(order as i64, 80) as usize;
        let input: Vec<i16> = (0..ilen).map(|_| g.range(-8000, 8000) as i16).collect();
        let b: Vec<i16> = (0..16).map(|_| g.range(-4000, 4000) as i16).collect();
        let mut out = vec![0i16; ilen];
        lpc_analysis_filter(&mut out, &input, &b, order);
        show16(&format!("lpc_analysis_filter {} {}", order, ilen), &out);

        let mut lw = vec![0i16; order];
        laroia_weights(&mut lw, &nl[..order]);
        show16(&format!("laroia_weights {}", order), &lw);

        let mut st = nl;
        let dm: Vec<i16> = cb.delta_min_q15.to_vec();
        nlsf_stabilize(&mut st[..order], &dm);
        show16(&format!("nlsf_stabilize {}", order), &st);

        let mut fp = vec![0i32; order + 2];
        let cl: Vec<i32> = (0..=order).map(|_| g.range(-65536, 65536) as i32).collect();
        find_poly(&mut fp, &cl, order / 2);
        let s: Vec<String> = fp.iter().map(|x| x.to_string()).collect();
        println!("find_poly {} {}", order, s.join(" "));
    }
}
