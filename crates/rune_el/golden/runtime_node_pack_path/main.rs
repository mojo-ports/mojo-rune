// Golden printer for upstream rune-el runtime/node_pack/path.rs and pool.rs.
// Reads cases.txt (argv[1]). Each line is a script of ops separated by ';' over 8 path slots
// (all start empty) and one retired batch slot. Each op prints nothing unless noted:
//   N i hex        slot i = NodePath::from(decoded utf-8)   (old value dropped)
//   C d s          slot d = slot s.clone()                  (old value dropped)
//   D i            slot i = empty                           (old value dropped)
//   DS i           as D, inside without_retired_tracking
//   Q i            "Q i count= len= fx= hex="  (strong count, byte length, fx hash, hex bytes)
//   E i j          "E i j eq= cmp= same="      (PartialEq, Ord as -1/0/1, ptr_addr equal)
//   T              batch = take_retired(); "T len= overflowed=", then per record
//                  "R hex owner=k" (k = first slot holding the record's bytes, or -1)
//   R              recycle_retired_batch(batch) if a batch is held
//   K              clear_retired()
// Block addresses differ between the two languages (and a retired address can be reused), so
// addresses are never printed: "same" compares live slots, and "owner" compares bytes.
// Build: see run.sh, which puts path.rs and pool.rs (symlinks) under node_pack/.
#![allow(dead_code, unused_imports)]

mod node_pack;

use node_pack::pool::RetiredPathBatch;
use node_pack::NodePath;

const SLOTS: usize = 8;

fn unhex(s: &str) -> Vec<u8> {
    let b = s.as_bytes();
    let v = |c: u8| match c {
        b'0'..=b'9' => c - b'0',
        b'a'..=b'f' => c - b'a' + 10,
        _ => panic!("bad hex"),
    };
    b.chunks(2).map(|p| v(p[0]) * 16 + v(p[1])).collect()
}

fn hex(b: &[u8]) -> String {
    if b.is_empty() {
        return "-".to_string();
    }
    b.iter().map(|x| format!("{:02x}", x)).collect()
}

fn idx(tok: Option<&str>) -> usize {
    tok.expect("slot").parse::<usize>().expect("slot index")
}

fn owner(slots: &[NodePath], bytes: &str) -> i64 {
    match slots.iter().position(|s| s.as_bytes() == bytes.as_bytes()) {
        Some(k) => k as i64,
        None => -1,
    }
}

fn run_case(line: &str, out: &mut String) {
    NodePath::clear_retired();
    let mut slots: Vec<NodePath> = (0..SLOTS).map(|_| NodePath::empty()).collect();
    let mut batch: Option<RetiredPathBatch> = None;
    for op in line.split(';') {
        let mut it = op.split(' ');
        match it.next().unwrap() {
            "N" => {
                let i = idx(it.next());
                let s = String::from_utf8(unhex(it.next().unwrap_or(""))).unwrap();
                slots[i] = NodePath::from(s.as_str());
            }
            "C" => {
                let d = idx(it.next());
                let s = idx(it.next());
                let c = slots[s].clone();
                slots[d] = c;
            }
            "D" => {
                let i = idx(it.next());
                slots[i] = NodePath::empty();
            }
            "DS" => {
                let i = idx(it.next());
                NodePath::without_retired_tracking(|| {
                    slots[i] = NodePath::empty();
                });
            }
            "Q" => {
                let i = idx(it.next());
                let p = &slots[i];
                let bytes = p.as_bytes();
                out.push_str(&format!(
                    "Q {} count={} len={} fx={} hex={}\n",
                    i,
                    p.strong_count(),
                    bytes.len(),
                    p.fx_hash(),
                    hex(bytes)
                ));
            }
            "E" => {
                let i = idx(it.next());
                let j = idx(it.next());
                let (a, b) = (&slots[i], &slots[j]);
                let cmp = match a.cmp(b) {
                    std::cmp::Ordering::Less => -1,
                    std::cmp::Ordering::Equal => 0,
                    std::cmp::Ordering::Greater => 1,
                };
                out.push_str(&format!(
                    "E {} {} eq={} cmp={} same={}\n",
                    i,
                    j,
                    (a == b) as u8,
                    cmp,
                    (a.ptr_addr() == b.ptr_addr()) as u8
                ));
            }
            "T" => {
                let b = NodePath::take_retired();
                out.push_str(&format!("T len={} overflowed={}\n", b.len(), b.overflowed as u8));
                for (s, _addr) in b.iter() {
                    out.push_str(&format!("R {} owner={}\n", hex(s.as_bytes()), owner(&slots, s)));
                }
                batch = Some(b);
            }
            "R" => {
                if let Some(b) = batch.take() {
                    NodePath::recycle_retired_batch(b);
                }
            }
            "K" => NodePath::clear_retired(),
            other => panic!("unknown op {other}"),
        }
    }
}

fn main() {
    let path = std::env::args().nth(1).expect("cases file");
    let text = std::fs::read_to_string(path).expect("read cases");
    let mut out = String::new();
    for line in text.lines() {
        run_case(line, &mut out);
    }
    print!("{out}");
}
