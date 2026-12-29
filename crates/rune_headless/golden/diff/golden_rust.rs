// Golden printer for the Myers diff port (step 132.10). Includes the upstream myers.rs unchanged
// and prints the edit script of 1000 generated line pairs. The generator is a linear congruential
// stream over small alphabets; a third of the pairs are random, the rest are edited copies of the
// first sequence. Output is compared byte for byte with golden.mojo. Built and run by run.sh.

#[path = "../../../../upstream/src/crates/rune-headless/src/diff/myers.rs"]
#[allow(dead_code)]
mod myers;

use myers::{diff, Op};

struct G(u64);

impl G {
    fn n(&mut self) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        self.0
    }
}

fn gen_seq(g: &mut G, cap: u64, k: u64) -> Vec<u8> {
    let len = g.n() % cap;
    let mut v = Vec::new();
    for _ in 0..len {
        let item = (g.n() % k) as u8;
        v.push(item);
    }
    v
}

fn main() {
    let mut g = G(20260102);
    for _ in 0..1000 {
        let k = 1 + g.n() % 6;
        let a = gen_seq(&mut g, 60, k);
        let mode = g.n() % 3;
        let b: Vec<u8> = if mode == 0 {
            gen_seq(&mut g, 60, k)
        } else {
            let mut b = a.clone();
            let m = g.n() % 6;
            for _ in 0..m {
                let op = g.n() % 3;
                let item = (g.n() % k) as u8;
                if op == 0 {
                    let pos = g.n() % (b.len() as u64 + 1);
                    b.insert(pos as usize, item);
                } else if !b.is_empty() {
                    let pos = (g.n() % b.len() as u64) as usize;
                    if op == 1 {
                        b.remove(pos);
                    } else {
                        b[pos] = item;
                    }
                }
            }
            b
        };
        println!("P {} {}", a.len(), b.len());
        for op in diff(&a, &b) {
            match op {
                Op::Equal { old, new, len } => println!("E {} {} {}", old, new, len),
                Op::Delete { old, len } => println!("D {} {}", old, len),
                Op::Insert { new, len } => println!("I {} {}", new, len),
            }
        }
    }
}
