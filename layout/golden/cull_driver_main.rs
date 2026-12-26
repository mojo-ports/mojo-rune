use rune_layout::prelude::*;
use std::collections::HashMap;

fn len_dim(s: &str) -> Dimension {
    match s {
        "auto" => Dimension::AUTO,
        "min" => Dimension::MIN_CONTENT,
        "max" => Dimension::MAX_CONTENT,
        "fit" => Dimension::FIT_CONTENT,
        "stretch" => Dimension::STRETCH,
        _ => {
            if let Some(p) = s.strip_suffix('%') {
                Dimension::percent(p.parse::<f32>().unwrap() / 100.0)
            } else {
                Dimension::length(s.parse().unwrap())
            }
        }
    }
}
fn len_lpa(s: &str) -> LengthPercentageAuto {
    match s {
        "auto" => LengthPercentageAuto::AUTO,
        _ => {
            if let Some(p) = s.strip_suffix('%') {
                LengthPercentageAuto::percent(p.parse::<f32>().unwrap() / 100.0)
            } else {
                LengthPercentageAuto::length(s.parse().unwrap())
            }
        }
    }
}
fn avail(s: &str) -> AvailableSpace {
    match s {
        "max" => AvailableSpace::MaxContent,
        "min" => AvailableSpace::MinContent,
        _ => AvailableSpace::Definite(s.parse().unwrap()),
    }
}
fn ai(s: &str) -> AlignItems {
    AlignItems::new(match s {
        "normal" => AlignItemsKeyword::Normal,
        "start" => AlignItemsKeyword::Start,
        "end" => AlignItemsKeyword::End,
        "flexstart" => AlignItemsKeyword::FlexStart,
        "flexend" => AlignItemsKeyword::FlexEnd,
        "center" => AlignItemsKeyword::Center,
        "baseline" => AlignItemsKeyword::Baseline,
        "stretch" => AlignItemsKeyword::Stretch,
        _ => panic!("ai {s}"),
    })
}
fn ac(s: &str) -> AlignContent {
    AlignContent::new(match s {
        "normal" => AlignContentKeyword::Normal,
        "start" => AlignContentKeyword::Start,
        "end" => AlignContentKeyword::End,
        "flexstart" => AlignContentKeyword::FlexStart,
        "flexend" => AlignContentKeyword::FlexEnd,
        "center" => AlignContentKeyword::Center,
        "stretch" => AlignContentKeyword::Stretch,
        "spacebetween" => AlignContentKeyword::SpaceBetween,
        "spaceevenly" => AlignContentKeyword::SpaceEvenly,
        "spacearound" => AlignContentKeyword::SpaceAround,
        _ => panic!("ac {s}"),
    })
}
fn ov(s: &str) -> Overflow {
    match s {
        "visible" => Overflow::Visible,
        "hidden" => Overflow::Hidden,
        "scroll" => Overflow::Scroll,
        "clip" => Overflow::Clip,
        _ => panic!(),
    }
}
fn pairs(s: &str) -> Vec<(f32, f32)> {
    s.split(',')
        .map(|t| {
            let mut it = t.split(':');
            let a: f32 = it.next().unwrap().parse().unwrap();
            let b: f32 = it.next().map(|x| x.parse().unwrap()).unwrap_or(0.0);
            (a, b)
        })
        .collect()
}
fn gp(s: &str) -> Line<GridPlacement> {
    // "start,span" lines: start line index (1-based), span count
    let v: Vec<i16> = s.split(',').map(|x| x.parse().unwrap()).collect();
    Line { start: line(v[0]), end: span(v[1] as u16) }
}


fn simple_track(s: &str) -> GridTrack {
    match s {
        "auto" => GridTrack::AUTO,
        "min" => GridTrack::MIN_CONTENT,
        "max" => GridTrack::MAX_CONTENT,
        _ => {
            if let Some(p) = s.strip_suffix("fr") { GridTrack::fr(p.parse().unwrap()) }
            else if let Some(p) = s.strip_suffix('%') { GridTrack::percent(p.parse::<f32>().unwrap() / 100.0) }
            else { GridTrack::fixed(s.parse().unwrap()) }
        }
    }
}
fn track_tok(s: &str) -> GridTrack {
    if let Some(rest) = s.strip_prefix("mm:") {
        let (a, b) = rest.split_once(':').unwrap();
        return minmax(simple_track(a), simple_track(b));
    }
    if let Some(p) = s.strip_prefix("fit:") { return GridTrack::fit_content_px(p.parse().unwrap()); }
    if let Some(p) = s.strip_prefix("fitp:") { return GridTrack::fit_content_percent(p.parse::<f32>().unwrap() / 100.0); }
    simple_track(s)
}
fn tracks(s: &str) -> Vec<GridTrack> { s.split('/').map(track_tok).collect() }
fn placement(s: &str) -> GridPlacement {
    if s == "auto" { GridPlacement::Auto }
    else if let Some(n) = s.strip_prefix('l') { line(n.parse().unwrap()) }
    else if let Some(n) = s.strip_prefix('s') { span(n.parse().unwrap()) }
    else { panic!("placement {s}") }
}
fn place_line(s: &str) -> Line<GridPlacement> {
    let (a, b) = s.split_once(':').unwrap();
    Line { start: placement(a), end: placement(b) }
}

struct N {
    parent: i64,
    style: LayoutStyle,
    msz: Option<(f32, f32)>,
    kids: Vec<usize>,
}

fn build_style(props: &[&str]) -> (LayoutStyle, Option<(f32, f32)>) {
    let mut dir = FlexDirection::Row;
    let mut base_default = false;
    for p in props {
        if let Some((k, v)) = p.split_once('=') {
            if k == "dir" {
                dir = match v { "row" => FlexDirection::Row, "col" => FlexDirection::Column, "rowrev" => FlexDirection::RowReverse, "colrev" => FlexDirection::ColumnReverse, _ => panic!() };
            }
            if k == "base" && v == "default" { base_default = true; }
        }
    }
    let mut s = if base_default { LayoutStyle::default() } else { LayoutStyle::rune_base(dir) };
    if base_default { s.set_flex_direction(dir); }
    let mut msz = None;
    let mut mar = [LengthPercentageAuto::ZERO; 4]; // l r t b
    let mut mar_set = false;
    for p in props {
        let Some((k, v)) = p.split_once('=') else { continue };
        match k {
            "dir" | "base" => {}
            "disp" => s.set_display(match v { "flex" => Display::Flex, "block" => Display::Block, "grid" => Display::Grid, "flowroot" => Display::FlowRoot, "none" => Display::None, _ => panic!() }),
            "w" => s.set_width(len_dim(v)),
            "h" => s.set_height(len_dim(v)),
            "minw" => s.set_min_width(len_lpa(v)),
            "minh" => s.set_min_height(len_lpa(v)),
            "maxw" => s.set_max_width(len_lpa(v)),
            "maxh" => s.set_max_height(len_lpa(v)),
            "pad" => s.set_padding_all(v.parse().unwrap()),
            "padl" => s.set_pad_left(v.parse().unwrap()),
            "padr" => s.set_pad_right(v.parse().unwrap()),
            "padt" => s.set_pad_top(v.parse().unwrap()),
            "padb" => s.set_pad_bottom(v.parse().unwrap()),
            "marl" => { mar[0] = len_lpa(v); mar_set = true; }
            "marr" => { mar[1] = len_lpa(v); mar_set = true; }
            "mart" => { mar[2] = len_lpa(v); mar_set = true; }
            "marb" => { mar[3] = len_lpa(v); mar_set = true; }
            "mar" => { let m = len_lpa(v); mar = [m; 4]; mar_set = true; }
            "gap" => { let (a, b) = v.split_once(',').unwrap(); s.set_gap(a.parse().unwrap(), b.parse().unwrap()); }
            "grow" => s.set_flex_grow(v.parse().unwrap()),
            "flex" => s.set_grow(v.parse().unwrap()),
            "shrink" => s.set_flex_shrink(v.parse().unwrap()),
            "basis" => s.set_flex_basis(len_dim(v)),
            "wrap" => s.set_flex_wrap(match v { "wrap" => FlexWrap::Wrap, "rev" => FlexWrap::WrapReverse, _ => panic!() }),
            "ai" => s.set_align_items(ai(v)),
            "as" => s.set_align_self(Some(ai(v))),
            "jc" => s.set_justify_content(ac(v)),
            "ac" => s.set_align_content(ac(v)),
            "ji" => s.set_justify_items(ai(v)),
            "js" => s.set_justify_self(Some(ai(v))),
            "border" => { let t: Vec<f32> = v.split(',').map(|x| x.parse().unwrap()).collect(); s.set_border([t[0], t[1], t[2], t[3]]); }
            "box" => s.set_box_sizing(BoxSizing::ContentBox),
            "ar" => s.set_aspect_ratio(Some(v.parse().unwrap())),
            "ord" => s.set_order(v.parse().unwrap()),
            "ovx" => { let o = s.overflow(); s.set_overflow(ov(v), o.y); }
            "ovy" => { let o = s.overflow(); s.set_overflow(o.x, ov(v)); }
            "rtl" => s.set_direction(Direction::Rtl),
            "ta" => s.set_text_align(match v { "center" => TextAlign::LegacyCenter, "right" => TextAlign::LegacyRight, "left" => TextAlign::LegacyLeft, _ => TextAlign::Auto }),
            "msz" => { let (a, b) = v.split_once(',').unwrap(); msz = Some((a.parse().unwrap(), b.parse().unwrap())); }
            "cols" => s.set_grid_columns(&pairs(v)),
            "rows" => s.set_grid_rows(&pairs(v)),
            "eqcols" => s.set_equal_columns(v.parse().unwrap()),
            "eqrows" => s.set_equal_rows(v.parse().unwrap()),
            "autofit" => s.set_auto_fit_columns(v.parse().unwrap()),
            "autofill" => s.set_auto_fill_columns(v.parse().unwrap()),
            "gcol" => s.set_grid_column(gp(v)),
            "grow_" => {}
            "grow2" => {}
            "place" => { let t: Vec<usize> = v.split(',').map(|x| x.parse().unwrap()).collect(); s.set_grid_place(t[0], t[1], t[2], t[3]); }
            "autocols" => { let t: Vec<GridTrack> = v.split(',').map(|x| GridTrack::fixed(x.parse().unwrap())).collect(); s.set_grid_auto_columns(&t); }
            "autorows" => { let t: Vec<GridTrack> = v.split(',').map(|x| GridTrack::fixed(x.parse().unwrap())).collect(); s.set_grid_auto_rows(&t); }
            "tcols" => s.set_grid_column_tracks(&tracks(v)),
            "trows" => s.set_grid_row_tracks(&tracks(v)),
            "tautocols" => s.set_grid_auto_columns(&tracks(v)),
            "tautorows" => s.set_grid_auto_rows(&tracks(v)),
            "gcolx" => s.set_grid_column(place_line(v)),
            "growx" => s.set_grid_row(place_line(v)),
            "pos" => s.set_position(match v { "abs" => Position::Absolute, "fixed" => Position::Fixed, "rel" => Position::Relative, "sticky" => Position::Sticky, _ => Position::Static }),
            "inset" => { let t: Vec<LengthPercentageAuto> = v.split(',').map(len_lpa).collect(); s.set_inset(Rect { left: t[0], right: t[1], top: t[2], bottom: t[3] }); }
            "wholerows" => s.set_whole_rows(),
            "sbw" => s.set_scrollbar_width(v.parse().unwrap()),
            "contain" => s.set_contain(match v { "layout" => Contain::LAYOUT, "paint" => Contain::PAINT, "size" => Contain::SIZE, "content" => Contain::CONTENT, "strict" => Contain::STRICT, _ => Contain::NONE }),
            "flow" => s.set_grid_auto_flow(match v { "row" => GridAutoFlow::Row, "col" => GridAutoFlow::Column, "rowdense" => GridAutoFlow::RowDense, "coldense" => GridAutoFlow::ColumnDense, _ => panic!() }),
            _ => panic!("unknown prop {k}"),
        }
    }
    if mar_set {
        s.set_margin(Rect { left: mar[0], right: mar[1], top: mar[2], bottom: mar[3] });
    }
    (s, msz)
}

fn parse_cull(l: &str) -> rune_layout::ScrollCullTarget {
    // cull LIST VP SCROLLY OVERSCAN PINBOTTOM PINS(a,b,c|-)
    let t: Vec<&str> = l.split_whitespace().collect();
    let pins: Vec<u32> = if t[6] == "-" { vec![] } else { t[6].split(',').map(|x| x.parse().unwrap()).collect() };
    (t[1].parse::<u32>().unwrap(), t[2].parse::<u32>().unwrap(), t[3].parse::<f32>().unwrap(), t[4].parse::<f32>().unwrap(), t[5] == "1", pins)
        .into_target()
}
trait IntoTarget { fn into_target(self) -> rune_layout::ScrollCullTarget; }
impl IntoTarget for (u32, u32, f32, f32, bool, Vec<u32>) {
    fn into_target(self) -> rune_layout::ScrollCullTarget {
        rune_layout::ScrollCullTarget::new(SlotId(self.0), SlotId(self.1), self.2, self.3, self.4, self.5)
    }
}

fn run(name: &str, aw: &str, ah: &str, lines0: &[String]) {
    let mut nodes: Vec<N> = Vec::new();
    let mut cull1: Option<String> = None;
    let mut cull2: Option<String> = None;
    let mut lines: Vec<String> = Vec::new();
    for l in lines0 {
        if l.starts_with("cull2 ") { cull2 = Some(l.clone()); }
        else if l.starts_with("cull ") { cull1 = Some(l.clone()); }
        else { lines.push(l.clone()); }
    }
    for l in &lines {
        let toks: Vec<&str> = l.split_whitespace().collect();
        let id: usize = toks[1].parse().unwrap();
        let parent: i64 = toks[2].parse().unwrap();
        assert_eq!(id, nodes.len());
        let (style, msz) = build_style(&toks[3..]);
        nodes.push(N { parent, style, msz, kids: vec![] });
    }
    for i in 0..nodes.len() {
        let p = nodes[i].parent;
        if p >= 0 { nodes[p as usize].kids.push(i); }
    }
    let mut store = LayoutStore::new();
    store.begin_commit();
    let mut slots: Vec<Option<SlotId>> = vec![None; nodes.len()];
    // post-order
    fn rec(i: usize, nodes: &Vec<N>, store: &mut LayoutStore, slots: &mut Vec<Option<SlotId>>) {
        for &k in &nodes[i].kids { rec(k, nodes, store, slots); }
        let m = store.begin_children();
        for &k in &nodes[i].kids { store.push_child(slots[k].unwrap()); }
        let meas = nodes[i].msz.map(|_| 1u64);
        let (s, _) = store.sync_node((i + 1) as u64, i as u32, nodes[i].style.clone(), meas, false, m, false);
        slots[i] = Some(s);
    }
    rec(0, &nodes, &mut store, &mut slots);
    store.finish_flatten();
    let root = slots[0].unwrap();
    let msz: Vec<Option<(f32, f32)>> = nodes.iter().map(|n| n.msz).collect();
    let sz = Size::new(avail(aw), avail(ah));
    let t0 = std::time::Instant::now();
    let slot_ids: Vec<u32> = slots.iter().map(|s| s.unwrap().0).collect();
    let remap = |l: &str| -> rune_layout::ScrollCullTarget {
        let t: Vec<&str> = l.split_whitespace().collect();
        let mut tg = parse_cull(l);
        tg.list_slot = SlotId(slot_ids[t[1].parse::<usize>().unwrap()]);
        tg.vp_slot = SlotId(slot_ids[t[2].parse::<usize>().unwrap()]);
        tg
    };
    if let Some(c) = &cull1 { store.set_scroll_cull_targets(vec![remap(c)]); }
    store.compute_layout(root, sz, |inp, ctx, st| {
        let table = &msz;
        rune_layout::compute_leaf_layout(inp, st, |_, _| {
            match ctx.and_then(|c| table[c]) { Some((w, h)) => Size { width: w, height: h }, None => Size::ZERO }
        })
    });
    if name.starts_with("bench") { eprintln!("bench_ns {} {}", name, t0.elapsed().as_nanos()); }
    let dump = |store: &LayoutStore, tag: &str| {
        println!("scene {name}{tag}");
        for i in 0..nodes.len() {
            let b = store.box_layout(slots[i].unwrap());
            let cs = store.content_size(slots[i].unwrap());
            let fb = store.first_baseline(slots[i].unwrap()).unwrap_or(-9999.0);
            println!("{} {:08x} {:08x} {:08x} {:08x} {:08x} {:08x} {:08x}", i, b.x.to_bits(), b.y.to_bits(), b.w.to_bits(), b.h.to_bits(), cs.width.to_bits(), cs.height.to_bits(), fb.to_bits());
        }
        match store.scroll_cull_targets().first().and_then(|t| t.result) {
            Some(r) => println!("cullres {:08x} {:08x} {:08x} {:08x} {:08x} {:08x} {} {} {}", r.viewport_h.to_bits(), r.list_top.to_bits(), r.content_h.to_bits(), r.scroll_y.to_bits(), r.mat_y0.to_bits(), r.mat_y1.to_bits(), r.active_start, r.active_end, r.culled_count),
            None => println!("cullres -1 -1 -1 -1 -1 -1 -1 -1 -1"),
        }
    };
    dump(&store, "");
    if let Some(c) = &cull2 {
        store.set_scroll_cull_targets(vec![remap(c)]);
        {
            let li: usize = c.split_whitespace().nth(1).unwrap().parse().unwrap();
            let mut anc: Vec<SlotId> = Vec::new();
            let mut cur = nodes[li].parent;
            while cur >= 0 { anc.push(slots[cur as usize].unwrap()); cur = nodes[cur as usize].parent; }
            store.mark_dirty_and_ancestors(slots[li].unwrap(), anc);
        }
        store.compute_layout(root, sz, |inp, ctx, st| {
            let table = &msz;
            rune_layout::compute_leaf_layout(inp, st, |_, _| {
                match ctx.and_then(|c| table[c]) { Some((w, h)) => Size { width: w, height: h }, None => Size::ZERO }
            })
        });
        dump(&store, "#2");
    }
}

fn main() {
    rune_layout::register_block_layout();
    rune_layout::register_css_grid_layout();
    let path = std::env::args().nth(1).unwrap();
    let text = std::fs::read_to_string(path).unwrap();
    let mut cur: Option<(String, String, String, Vec<String>)> = None;
    let _ = HashMap::<u8, u8>::new();
    for l in text.lines() {
        let l = l.trim();
        if l.is_empty() || l.starts_with('#') { continue; }
        if l.starts_with("scene ") {
            let t: Vec<&str> = l.split_whitespace().collect();
            cur = Some((t[1].to_string(), t[2].to_string(), t[3].to_string(), vec![]));
        } else if l == "end" {
            let (n, a, b, ls) = cur.take().unwrap();
            run(&n, &a, &b, &ls);
        } else if let Some(c) = cur.as_mut() {
            c.3.push(l.to_string());
        }
    }
}
