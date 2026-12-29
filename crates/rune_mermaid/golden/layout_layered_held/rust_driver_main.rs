#![allow(dead_code, unused)]
// Golden printer for the streaming held branches of layout::layered on cluster-free graphs.
// Each `G` line is preceded by an `H` line that sets the memo the layout is held to, as the
// steady wrapper would hand it over during a streaming build (`H 0`: no memo).
// Build: rustc -O -o <bin> rust_driver_main.rs  (see run.sh). Run: <bin> <corpus>.
// The upstream files are compiled in place through #[path]. Two stand-ins replace code this
// part does not own: `steady` (`layout` places with the memo the driver set in HELD and records
// nothing) and `canvas` (the three helpers curve.rs imports, copied verbatim).
extern crate alloc;

#[path = "../../../../upstream/src/crates/rune-alloc/src/sort.rs"]
mod sort;

mod canvas {
    pub(crate) fn dist(a: [f32; 2], b: [f32; 2]) -> f32 {
        let (dx, dy) = (b[0] - a[0], b[1] - a[1]);
        (dx * dx + dy * dy).sqrt()
    }
    pub(crate) fn lerp(a: [f32; 2], b: [f32; 2], t: f32) -> [f32; 2] {
        [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]
    }
    pub(crate) fn bezier(a: [f32; 2], c1: [f32; 2], c2: [f32; 2], b: [f32; 2], t: f32) -> [f32; 2] {
        let u = 1.0 - t;
        let (k0, k1, k2, k3) = (u * u * u, 3.0 * u * u * t, 3.0 * u * t * t, t * t * t);
        [k0 * a[0] + k1 * c1[0] + k2 * c2[0] + k3 * b[0], k0 * a[1] + k1 * c1[1] + k2 * c2[1] + k3 * b[1]]
    }
}

mod layout {
    pub(crate) mod steady {
        use std::cell::RefCell;
        #[derive(Default, Clone)]
        pub(crate) struct Memo {
            pub rank: Vec<usize>,
            pub along: Vec<Option<f32>>,
            pub depth: Vec<f32>,
        }
        thread_local! {
            // The memo the driver holds the next layout to (None: no streaming build).
            pub(crate) static HELD: RefCell<Option<Memo>> = const { RefCell::new(None) };
        }
        pub(crate) fn layout<T>(_ids: &[String], f: impl FnOnce(Option<&Memo>) -> Option<(T, Memo)>) -> Option<T> {
            let held = HELD.with_borrow(|h| h.clone());
            f(held.as_ref()).map(|(t, _)| t)
        }
    }
    #[path = "../../../../upstream/src/crates/rune-mermaid/src/layout/order.rs"]
    pub(crate) mod order;
    #[path = "@STAGE@/layered.rs"]
    pub(crate) mod layered;
}

#[path = "../../../../upstream/src/crates/rune-mermaid/src/layout/route/curve.rs"]
mod curve;

use layout::layered::{self, Graph, GCluster, GEdge, Spacing, LoopSide};

fn hx(v: f32) -> String {
    format!("{:08x}", v.to_bits())
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let text = std::fs::read_to_string(&args[1]).unwrap();
    let mut out = String::new();
    for (idx, line) in text.lines().enumerate() {
        let mut it = line.split_whitespace();
        let kind = it.next().unwrap();
        let mut next = || it.next().unwrap();
        let hexf = |s: &str| f32::from_bits(u32::from_str_radix(s, 16).unwrap());
        let num = |s: &str| s.parse::<i64>().unwrap();
        if kind == "H" {
            let held = if num(next()) == 0 {
                None
            } else {
                let nr = num(next()) as usize;
                let mut rank = Vec::new();
                for _ in 0..nr {
                    rank.push(num(next()) as usize);
                }
                let na = num(next()) as usize;
                let mut along = Vec::new();
                for _ in 0..na {
                    let has = num(next()) != 0;
                    let v = hexf(next());
                    along.push(if has { Some(v) } else { None });
                }
                let nd = num(next()) as usize;
                let mut depth = Vec::new();
                for _ in 0..nd {
                    depth.push(hexf(next()));
                }
                Some(layout::steady::Memo { rank, along, depth })
            };
            layout::steady::HELD.with_borrow_mut(|h| *h = held);
        } else if kind == "G" {
            let n = num(next()) as usize;
            let across = num(next()) != 0;
            let flip = num(next()) != 0;
            let turned = num(next()) != 0;
            let mut sizes = Vec::new();
            let mut node_cluster = Vec::new();
            for _ in 0..n {
                let w = hexf(next());
                let h = hexf(next());
                sizes.push([w, h]);
                let c = num(next());
                node_cluster.push(if c < 0 { None } else { Some(c as usize) });
            }
            let k = num(next()) as usize;
            let mut clusters = Vec::new();
            for _ in 0..k {
                let p = num(next());
                let l0 = hexf(next());
                let l1 = hexf(next());
                let m0 = hexf(next());
                let m1 = hexf(next());
                clusters.push(GCluster {
                    parent: if p < 0 { None } else { Some(p as usize) },
                    lead: [l0, l1],
                    min_span: [m0, m1],
                });
            }
            let sp = Spacing { node: hexf(next()), rank: hexf(next()), cluster: hexf(next()) };
            let e = num(next()) as usize;
            let mut edges = Vec::new();
            for _ in 0..e {
                let from = num(next()) as usize;
                let to = num(next()) as usize;
                let has_label = num(next()) != 0;
                let lw = hexf(next());
                let lh = hexf(next());
                let minlen = num(next()) as usize;
                let invisible = num(next()) != 0;
                let on0 = num(next()) != 0;
                let on1 = num(next()) != 0;
                edges.push(GEdge {
                    from,
                    to,
                    label: if has_label { Some([lw, lh]) } else { None },
                    minlen,
                    invisible,
                    on_cluster: [on0, on1],
                });
            }
            let g = Graph {
                sizes,
                edges,
                node_cluster,
                clusters,
                ids: Vec::new(),
                across,
                flip,
                turned,
            };
            out.push_str(&format!("G {idx}\n"));
            match layered::layout(&g, &sp) {
                None => out.push_str("NONE\n"),
                Some(p) => {
                    out.push_str("C");
                    for c in &p.centers {
                        out.push_str(&format!(" {} {}", hx(c[0]), hx(c[1])));
                    }
                    out.push('\n');
                    for (i, path) in p.paths.iter().enumerate() {
                        out.push_str(&format!("P {i} {}", path.len()));
                        for q in path {
                            out.push_str(&format!(" {} {}", hx(q[0]), hx(q[1])));
                        }
                        out.push('\n');
                    }
                    for (i, l) in p.labels.iter().enumerate() {
                        match l {
                            Some(q) => out.push_str(&format!("L {i} 1 {} {}\n", hx(q[0]), hx(q[1]))),
                            None => out.push_str(&format!("L {i} 0\n")),
                        }
                    }
                    for (i, l) in p.loops.iter().enumerate() {
                        match l {
                            Some(s) => {
                                let side = match s.side {
                                    LoopSide::Right => 0,
                                    LoopSide::Left => 1,
                                    LoopSide::Top => 2,
                                    LoopSide::Bottom => 3,
                                };
                                out.push_str(&format!("O {i} 1 {side} {} {}\n", hx(s.offset), hx(s.rail)));
                            }
                            None => out.push_str(&format!("O {i} 0\n")),
                        }
                    }
                    for (i, b) in p.clusters.iter().enumerate() {
                        out.push_str(&format!("B {i} {} {} {} {}\n", hx(b[0]), hx(b[1]), hx(b[2]), hx(b[3])));
                    }
                }
            }
        } else if kind == "C" {
            let k = num(next()) as usize;
            let mut anchors = Vec::new();
            for _ in 0..k {
                let x = hexf(next());
                let y = hexf(next());
                anchors.push([x, y]);
            }
            let slopes = curve::anchor_slopes(&anchors);
            out.push_str("S");
            for s in &slopes {
                out.push_str(&format!(" {}", hx(*s)));
            }
            out.push('\n');
            let pts = curve::curve_with_slopes(&anchors, &slopes);
            out.push_str("K");
            for q in &pts {
                out.push_str(&format!(" {} {}", hx(q[0]), hx(q[1])));
            }
            out.push('\n');
            let yq = hexf(next());
            match curve::along(&pts, yq) {
                Some(x) => out.push_str(&format!("A 1 {}\n", hx(x))),
                None => out.push_str("A 0\n"),
            }
            let mut r = [0f32; 4];
            for v in r.iter_mut() {
                *v = hexf(next());
            }
            let mut c = [0f32; 4];
            for v in c.iter_mut() {
                *v = hexf(next());
            }
            out.push_str(&format!("T {}\n", curve::straddles(r, c) as u8));
            let p = [hexf(next()), hexf(next())];
            let a = [hexf(next()), hexf(next())];
            let b = [hexf(next()), hexf(next())];
            out.push_str(&format!("D {}\n", hx(curve::seg_dist(p, a, b))));
            let m0 = hexf(next());
            let m1 = hexf(next());
            let mut seen = Vec::new();
            let ok = curve::samples_ok(anchors[0], anchors[k - 1], m0, m1, |q| {
                seen.push(q);
                true
            });
            out.push_str(&format!("M {}", ok as u8));
            for q in &seen {
                out.push_str(&format!(" {} {}", hx(q[0]), hx(q[1])));
            }
            out.push('\n');
        }
    }
    print!("{out}");
}
