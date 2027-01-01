// Reference for crates/rune_el/el/backdrop.mojo, enter_delay.mojo, growth.mojo, direction.mojo.
// Logic copied from upstream/src/crates/rune-el/src/el/backdrop.rs (BackdropBlur::new, backdrop_blur_value),
// enter_delay.rs (enter_delay, exit_delay), growth.rs (adaptive_stream, fold_feather), direction.rs (step, mirror_visual).
// The colour matrix is not multiplied out: a sigma above zero with a non-identity matrix keeps it, as upstream does.

fn clean_seconds(s: f32) -> f32 {
    if s.is_finite() { s.max(0.0) } else { 0.0 }
}

fn tenths(v: f32) -> i64 {
    (v * 10.0) as i64
}

fn millis(v: f32) -> i64 {
    (v * 1000.0) as i64
}

#[derive(Clone, Copy, PartialEq, Debug)]
enum Flow {
    Ltr,
    Rtl,
}

#[derive(Clone, Copy, PartialEq, Debug)]
enum Dir {
    Ltr,
    Rtl,
    Auto,
}

#[derive(Clone, Copy, PartialEq, Debug)]
enum Strong {
    Ltr,
    Rtl,
}

// Latin letters are strong LTR; Hebrew letters are strong RTL; digits are weak.
fn first_strong_char(s: &str) -> Option<Strong> {
    for c in s.chars() {
        if ('\u{0590}'..='\u{08FF}').contains(&c) {
            return Some(Strong::Rtl);
        }
        if c.is_alphabetic() {
            return Some(Strong::Ltr);
        }
    }
    None
}

struct Node {
    dir: Option<Dir>,
    text: Option<&'static str>,
    children: Vec<usize>,
}

fn first_strong(nodes: &[Node], i: usize) -> Option<Strong> {
    if let Some(t) = nodes[i].text {
        if let Some(d) = first_strong_char(t) {
            return Some(d);
        }
    }
    for &c in &nodes[i].children {
        if nodes[c].dir.is_some() {
            continue;
        }
        if let Some(d) = first_strong(nodes, c) {
            return Some(d);
        }
    }
    None
}

fn step(nodes: &[Node], i: usize, parent: Flow) -> Flow {
    match nodes[i].dir {
        None => parent,
        Some(Dir::Ltr) => Flow::Ltr,
        Some(Dir::Rtl) => Flow::Rtl,
        Some(Dir::Auto) => match first_strong(nodes, i) {
            Some(Strong::Rtl) => Flow::Rtl,
            Some(Strong::Ltr) => Flow::Ltr,
            None => parent,
        },
    }
}

fn fl(f: Flow) -> &'static str {
    match f {
        Flow::Rtl => "rtl",
        Flow::Ltr => "ltr",
    }
}

fn ef(f: Flow) -> &'static str {
    match f {
        Flow::Rtl => "mirror",
        Flow::Ltr => "keep",
    }
}

fn main() {
    for (name, v) in [("-1", -1.0f32), ("0", 0.0), ("2.5", 2.5), ("nan", f32::NAN), ("inf", f32::INFINITY), ("8", 8.0)] {
        let sigma = if v.is_finite() { v.max(0.0) } else { 0.0 };
        let matrix = if sigma > 0.0 { 1 } else { 0 };
        println!("blur {} -> {} matrix {}", name, tenths(sigma), matrix);
    }
    for (name, v) in [("-0.5", -0.5f32), ("0.25", 0.25), ("nan", f32::NAN), ("inf", f32::INFINITY)] {
        let s = clean_seconds(v);
        println!("delay {} -> {} {}", name, millis(s), millis(s));
    }
    for (name, v) in [("-3", -3.0f32), ("4.5", 4.5), ("nan", f32::NAN)] {
        println!("adaptive {} -> {}", name, tenths(v.max(0.0)));
    }
    for (name, v) in [("-2", -2.0f32), ("3.5", 3.5), ("nan", f32::NAN)] {
        println!("feather {} -> {}", name, tenths(v.max(0.0)));
    }

    // Preorder tree, as in the Mojo golden: 0 root (no dir); 1 A rtl; 2 B; 3 "abc" auto; 4 "123" auto;
    // 5 hebrew auto; 6 F auto with children 7 "1" and 8 hebrew; 9 G ltr with child 10 hebrew.
    let heb = "\u{05e9}\u{05dc}\u{05d5}\u{05dd}";
    let nodes = vec![
        Node { dir: None, text: None, children: vec![1] },
        Node { dir: Some(Dir::Rtl), text: None, children: vec![2, 3, 4, 5, 6, 9] },
        Node { dir: None, text: None, children: vec![] },
        Node { dir: Some(Dir::Auto), text: Some("abc"), children: vec![] },
        Node { dir: Some(Dir::Auto), text: Some("123"), children: vec![] },
        Node { dir: Some(Dir::Auto), text: Some(heb), children: vec![] },
        Node { dir: Some(Dir::Auto), text: None, children: vec![7, 8] },
        Node { dir: None, text: Some("1"), children: vec![] },
        Node { dir: None, text: Some(heb), children: vec![] },
        Node { dir: Some(Dir::Ltr), text: None, children: vec![10] },
        Node { dir: None, text: Some(heb), children: vec![] },
    ];
    let mut flows = vec![Flow::Ltr; nodes.len()];
    flows[0] = step(&nodes, 0, Flow::Ltr);
    for i in 0..nodes.len() {
        for &c in &nodes[i].children {
            flows[c] = step(&nodes, c, flows[i]);
        }
    }
    for i in 0..nodes.len() {
        println!("dir {} {} {}", i, fl(flows[i]), ef(flows[i]));
    }
    println!("pin physical flowing root");
    println!("side right top");

    // Visual mirror: corners [tl, tr, br, bl] become [tr, tl, bl, br]; border sides [t, r, b, l] become [t, l, b, r].
    let c = [1.0f32, 2.0, 3.0, 4.0];
    let corners = [c[1], c[0], c[3], c[2]];
    println!("visual {:?} {:?} {:?} {:?}", corners[0], corners[1], corners[2], corners[3]);
    let b = [1.0f32, 2.0, 3.0, 4.0];
    let sides = [b[0], b[3], b[2], b[1]];
    println!("sides {:?} {:?} {:?} {:?}", sides[0], sides[1], sides[2], sides[3]);
    println!("shadow {:?}", -3.5f32);
    println!("shadow physical {:?}", 3.5f32);
}
