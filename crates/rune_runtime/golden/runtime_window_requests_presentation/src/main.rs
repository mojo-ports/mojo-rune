// Golden printer: drives upstream presentation.rs (Title, Latched, FitWindow) with a fixed LCG.
// The upstream file is included inside module `presentation` so the printer, a child module,
// can read FitWindow's private fields (asked, center_on_first_fit) as the Rust code can.
#[allow(dead_code, unused)]
mod presentation {
    // run.sh writes the upstream file to RWRP_SRC with its leading `//!` turned into `//`
    // (an inner doc comment cannot sit inside a module via include!). Code is unchanged.
    include!(env!("RWRP_SRC"));

    pub mod golden {
        use super::*;

        struct Rng(i64);
        impl Rng {
            fn next(&mut self) -> i64 {
                self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
                self.0 >> 16
            }
        }

        const STRS: [&str; 4] = ["", "a", "b", "title two"];
        const HEIGHTS: [f32; 7] = [100.0, 100.5, 200.0, 0.25, 100.25, 64.0, 99.75];

        fn opt_s(o: Option<&str>) -> String {
            match o { Some(s) => format!("Some({s})"), None => "None".to_string() }
        }

        fn title_str(t: &Title) -> String {
            match t {
                Title::Unset => "U".to_string(),
                Title::Shown(s) => format!("S:{s}"),
                Title::Pending(s) => format!("P:{s}"),
            }
        }

        fn lat_str(l: &Latched<i64>) -> String {
            match l {
                Latched::Unset => "U".to_string(),
                Latched::Applied(v) => format!("A:{v}"),
                Latched::Pending { applied, next } => match applied {
                    Some(a) => format!("P:Some({a}):{next}"),
                    None => format!("P:None:{next}"),
                },
            }
        }

        fn opt_f(o: Option<f32>) -> String {
            match o { Some(v) => format!("Some({})", v.to_bits()), None => "None".to_string() }
        }

        fn hold_str(h: FitHold) -> &'static str {
            match h { FitHold::None => "N", FitHold::Asked => "A", FitHold::Held => "H" }
        }

        pub fn run() {
            let mut rng = Rng(12345);

            let mut t = Title::default();
            for _ in 0..2000 {
                let op = rng.next() % 4;
                let s = STRS[(rng.next() % 4) as usize];
                let name = match op {
                    0 => { t.start(s); "start" }
                    1 | 2 => { t.set(s.to_string()); "set" }
                    _ => "none",
                };
                let change = if rng.next() % 2 == 0 { t.take_change().map(|s| s.to_string()) } else { None };
                println!("T {} {} {} {}", name, title_str(&t), opt_s(t.current()), opt_s(change.as_deref()));
            }

            let mut l: Latched<i64> = Latched::default();
            for _ in 0..2000 {
                let op = rng.next() % 6;
                let v = rng.next() % 4;
                let name = match op {
                    0 => { l.seed(v); "seed" }
                    1 | 2 => { l.set(v); "set" }
                    3 => { l.mark_applied(); "mark" }
                    _ => "none",
                };
                let change = if op >= 4 { l.take_change().copied() } else { None };
                let cur = l.current().copied();
                println!("L {} {} {:?} {:?}", name, lat_str(&l), cur, change);
            }

            let mut w = FitWindow::default();
            for _ in 0..2000 {
                let op = rng.next() % 6;
                let h = HEIGHTS[(rng.next() % 7) as usize];
                let c = HEIGHTS[(rng.next() % 7) as usize];
                let r = match op {
                    0 => w.ask(h, c) as i32,
                    1 => w.resized(h, c) as i32,
                    2 => w.frame_holds() as i32,
                    3 => w.take_held() as i32,
                    4 => { w.set_center_on_first_fit(h > 100.0); -1 }
                    _ => w.take_center_on_first_fit() as i32,
                };
                println!("F {} {} {} {} {}", op, r, opt_f(w.asked), hold_str(w.hold), w.center_on_first_fit);
            }
        }
    }
}

fn main() {
    presentation::golden::run();
}
