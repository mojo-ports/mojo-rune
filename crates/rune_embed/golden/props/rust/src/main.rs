// Golden driver (Rust side) for props.rs / types.rs. The upstream files are included by path
// (read-only reference), not copied. Output is diffed against golden.mojo's output (mojo_out.txt).
// Floats are printed as IEEE bits (hex) so the comparison is exact.
#![allow(dead_code, unused_imports)]

#[path = "../../../../../../upstream/src/crates/rune-embed/src/types.rs"]
mod types;
#[path = "../../../../../../upstream/src/crates/rune-embed/src/props.rs"]
mod props;
#[path = "../../../../../../upstream/src/crates/rune-embed/src/events.rs"]
mod events;

use props::{NodeProps, PropChange, PropsPatch, apply_props_patch, sanitize_props, validate_props, validate_props_patch};
use types::{ClipMode, ColorSpec, CursorKind, InputModeKind, ItemsAlign, Justify, Limits, PatchError, RoleKind, ScrollMode, TextAlign};

fn fo(v: Option<f32>) -> String {
    v.map_or("-".to_string(), |x| format!("{:08x}", x.to_bits()))
}
fn fb(v: bool) -> String {
    if v { "1".to_string() } else { "0".to_string() }
}
fn ob(v: Option<bool>) -> String {
    v.map_or("-".to_string(), fb)
}
fn so(v: &Option<String>) -> String {
    v.as_ref().map_or("-".to_string(), |s| format!("s{s}"))
}
fn ou(v: Option<usize>) -> String {
    v.map_or("-".to_string(), |x| x.to_string())
}
fn ou64(v: Option<u64>) -> String {
    v.map_or("-".to_string(), |x| x.to_string())
}
fn oe<T: std::fmt::Debug>(v: &Option<T>) -> String {
    v.as_ref().map_or("-".to_string(), |x| format!("{x:?}"))
}
fn ocol(v: &Option<ColorSpec>) -> String {
    match v {
        None => "-".to_string(),
        Some(ColorSpec::Hex(s)) => format!("H{s}"),
        Some(ColorSpec::Srgba([r, g, b, a])) => {
            format!("C{:08x}:{:08x}:{:08x}:{:08x}", r.to_bits(), g.to_bits(), b.to_bits(), a.to_bits())
        }
    }
}
fn ocl(v: &Option<ClipMode>) -> String {
    match v {
        None => "-".to_string(),
        Some(ClipMode::Rounded { radius }) => format!("R{:08x}", radius.to_bits()),
        Some(ClipMode::Soft { fade }) => format!("S{:08x}", fade.to_bits()),
        Some(ClipMode::X) => "X".to_string(),
        Some(ClipMode::Y) => "Y".to_string(),
    }
}
fn opair(v: Option<[f32; 2]>) -> String {
    v.map_or("-".to_string(), |p| format!("{:08x}:{:08x}", p[0].to_bits(), p[1].to_bits()))
}
fn oquad(v: Option<[f32; 4]>) -> String {
    v.map_or("-".to_string(), |p| {
        format!("{:08x}:{:08x}:{:08x}:{:08x}", p[0].to_bits(), p[1].to_bits(), p[2].to_bits(), p[3].to_bits())
    })
}

// Field order matches the NodeProps struct declaration order.
fn dump(p: &NodeProps) -> String {
    let parts: Vec<String> = vec![
        format!("w={}", fo(p.w)), format!("h={}", fo(p.h)),
        format!("wfull={}", fb(p.w_full)), format!("hfull={}", fb(p.h_full)),
        format!("wfit={}", fb(p.w_fit)), format!("hfit={}", fb(p.h_fit)),
        format!("wfrac={}", fo(p.w_frac)), format!("hfrac={}", fo(p.h_frac)),
        format!("minw={}", fo(p.min_w)), format!("maxw={}", fo(p.max_w)),
        format!("minh={}", fo(p.min_h)), format!("maxh={}", fo(p.max_h)),
        format!("grow={}", fo(p.grow)), format!("shrink={}", fo(p.shrink)),
        format!("aspect={}", fo(p.aspect_ratio)), format!("pad={}", fo(p.pad)),
        format!("px={}", fo(p.px)), format!("py={}", fo(p.py)),
        format!("pt={}", fo(p.pt)), format!("pr={}", fo(p.pr)),
        format!("pb={}", fo(p.pb)), format!("pl={}", fo(p.pl)),
        format!("mt={}", fo(p.mt)), format!("mr={}", fo(p.mr)),
        format!("mb={}", fo(p.mb)), format!("ml={}", fo(p.ml)),
        format!("gap={}", fo(p.gap)), format!("flexwrap={}", fb(p.flex_wrap)),
        format!("alignitems={}", oe::<ItemsAlign>(&p.align_items)),
        format!("justify={}", oe::<Justify>(&p.justify)),
        format!("absolute={}", opair(p.absolute)),
        format!("fill={}", ocol(&p.fill)), format!("radius={}", fo(p.radius)),
        format!("corners={}", oquad(p.corners)), format!("bw={}", fo(p.border_width)),
        format!("bcolor={}", ocol(&p.border_color)), format!("opacity={}", fo(p.opacity)),
        format!("clip={}", ocl(&p.clip)), format!("cursor={}", oe::<CursorKind>(&p.cursor)),
        format!("scroll={}", oe::<ScrollMode>(&p.scroll)),
        format!("text={}", so(&p.text)), format!("fsize={}", fo(p.font_size)),
        format!("fweight={}", fo(p.font_weight)), format!("lh={}", fo(p.line_height)),
        format!("tracking={}", fo(p.tracking)), format!("mono={}", fb(p.mono)),
        format!("italic={}", fb(p.italic)), format!("color={}", ocol(&p.color)),
        format!("talign={}", oe::<TextAlign>(&p.text_align)), format!("wrap={}", fb(p.wrap_text)),
        format!("truncate={}", fb(p.truncate)), format!("maxlines={}", ou(p.max_lines)),
        format!("selectable={}", fb(p.selectable)),
        format!("value={}", so(&p.value)), format!("ackseq={}", ou64(p.ack_seq)),
        format!("placeholder={}", so(&p.placeholder)),
        format!("phcolor={}", ocol(&p.placeholder_color)),
        format!("caret={}", ocol(&p.caret_color)), format!("selcolor={}", ocol(&p.selection_color)),
        format!("single={}", fb(p.single_line)), format!("secure={}", fb(p.secure)),
        format!("readonly={}", fb(p.read_only)), format!("maxlen={}", ou(p.max_len)),
        format!("inputmode={}", oe::<InputModeKind>(&p.input_mode)),
        format!("onpress={}", fb(p.on_press)), format!("ondouble={}", fb(p.on_double_press)),
        format!("oninput={}", fb(p.on_input)), format!("onsubmit={}", fb(p.on_submit)),
        format!("onfocus={}", fb(p.on_focus)), format!("onhover={}", fb(p.on_hover)),
        format!("wantrect={}", fb(p.want_rect)), format!("focusable={}", ob(p.focusable)),
        format!("disabled={}", fb(p.disabled)),
        format!("label={}", so(&p.label)), format!("role={}", oe::<RoleKind>(&p.role)),
        format!("testid={}", so(&p.test_id)),
    ];
    parts.join(" ")
}

fn show(e: &PatchError) -> String {
    match e {
        PatchError::InvalidColor(s) if s.starts_with("non-finite") => "InvalidColor non-finite".to_string(),
        other => format!("{other}"),
    }
}

fn res_unit(r: Result<(), PatchError>) -> String {
    match r {
        Ok(()) => "ok".to_string(),
        Err(e) => format!("err {}", show(&e)),
    }
}

fn fixtures() -> Vec<NodeProps> {
    let mut out = Vec::new();

    // P0: default.
    out.push(NodeProps::default());

    // P1: non-finite and negative numbers, sanitize edge cases.
    let mut p = NodeProps::default();
    p.w = Some(-0.0);
    p.h = Some(f32::NAN);
    p.min_w = Some(f32::INFINITY);
    p.max_w = Some(f32::NEG_INFINITY);
    p.pad = Some(3.5);
    p.px = Some(-2.25);
    p.grow = Some(-1.0);
    p.radius = Some(-4.0);
    p.font_size = Some(f32::NEG_INFINITY);
    p.font_weight = Some(0.0);
    p.line_height = Some(-0.0);
    p.tracking = Some(1.5);
    p.opacity = Some(1.7);
    p.corners = Some([1.0, f32::NAN, 2.0, 3.0]);
    p.absolute = Some([-0.0, 4.0]);
    p.clip = Some(ClipMode::Rounded { radius: -2.0 });
    p.text = Some("hi".to_string());
    p.fill = Some(ColorSpec::Hex("#abc".to_string()));
    p.border_color = Some(ColorSpec::Srgba([0.5, 1.5, -1.0, 0.25]));
    out.push(p);

    // P2: enums, flags, strings, colours and clip variants.
    let mut p = NodeProps::default();
    p.opacity = Some(-0.5);
    p.clip = Some(ClipMode::Soft { fade: f32::NAN });
    p.corners = Some([0.5, 0.25, -0.0, 1.0]);
    p.absolute = Some([f32::NAN, 1.0]);
    p.aspect_ratio = Some(2.0);
    p.gap = Some(8.0);
    p.flex_wrap = true;
    p.align_items = Some(ItemsAlign::Baseline);
    p.justify = Some(Justify::Evenly);
    p.cursor = Some(CursorKind::Pointer);
    p.scroll = Some(ScrollMode::VerticalStickBottom);
    p.text_align = Some(TextAlign::Center);
    p.input_mode = Some(InputModeKind::Email);
    p.max_lines = Some(3);
    p.max_len = Some(64);
    p.ack_seq = Some(7);
    p.focusable = Some(false);
    p.role = Some(RoleKind::Button);
    p.text = Some("hi".to_string());
    p.value = Some("v".to_string());
    p.label = Some("L".to_string());
    p.test_id = Some("t1".to_string());
    p.fill = Some(ColorSpec::Hex("#abc".to_string()));
    p.color = Some(ColorSpec::Hex("#zzzzzz".to_string()));
    p.placeholder = Some("ph".to_string());
    p.placeholder_color = Some(ColorSpec::Hex("#112233".to_string()));
    p.caret_color = Some(ColorSpec::Srgba([f32::NAN, 0.0, 0.0, 1.0]));
    p.selection_color = Some(ColorSpec::Hex("#11223344".to_string()));
    p.on_press = true;
    p.want_rect = true;
    p.disabled = true;
    p.selectable = true;
    p.single_line = true;
    p.secure = true;
    p.read_only = true;
    p.mono = true;
    p.italic = true;
    p.wrap_text = true;
    p.truncate = true;
    out.push(p);

    // P3: clip X with a bounded-size string value.
    let mut p = NodeProps::default();
    p.clip = Some(ClipMode::X);
    p.opacity = Some(0.75);
    p.text = Some("hello world".to_string());
    out.push(p);

    // P4: clip Y, soft fade in range, colour with out-of-range channels.
    let mut p = NodeProps::default();
    p.clip = Some(ClipMode::Y);
    p.radius = Some(f32::INFINITY);
    p.border_width = Some(2.0);
    p.border_color = Some(ColorSpec::Hex("#abcdef".to_string()));
    p.placeholder = Some("p".to_string());
    out.push(p);

    out
}

fn patches() -> Vec<PropsPatch> {
    let mut out = Vec::new();

    // Q0: empty patch (everything Keep / None).
    out.push(PropsPatch::default());

    // Q1: broad set / clear / keep mix.
    let mut q = PropsPatch::default();
    q.w = PropChange::Set(-0.0);
    q.h = PropChange::Clear;
    q.w_full = Some(true);
    q.text = PropChange::Set("new".to_string());
    q.fill = PropChange::Set(ColorSpec::Hex("#fff".to_string()));
    q.opacity = PropChange::Set(2.0);
    q.clip = PropChange::Set(ClipMode::Soft { fade: -1.0 });
    q.max_lines = PropChange::Set(5);
    q.value = PropChange::Set("typed".to_string());
    q.ack_seq = PropChange::Set(9);
    q.focusable = PropChange::Set(true);
    q.label = PropChange::Clear;
    q.align_items = PropChange::Set(ItemsAlign::Center);
    q.absolute = PropChange::Set([1.0, 2.0]);
    q.mono = Some(true);
    out.push(q);

    // Q2: invalid colour in a patch (rejected by validation before apply).
    let mut q = PropsPatch::default();
    q.fill = PropChange::Set(ColorSpec::Hex("#zzz".to_string()));
    q.text = PropChange::Set("x".to_string());
    out.push(q);

    // Q3: non-finite and clearing values, plus a flag clear via Some(false).
    let mut q = PropsPatch::default();
    q.w = PropChange::Set(f32::NAN);
    q.opacity = PropChange::Set(f32::INFINITY);
    q.corners = PropChange::Set([1.0, 2.0, f32::NAN, 4.0]);
    q.disabled = Some(false);
    q.on_press = Some(true);
    q.role = PropChange::Clear;
    q.placeholder = PropChange::Set("ph".to_string());
    out.push(q);

    // Q4: over-length string value (rejected under small limits).
    let mut q = PropsPatch::default();
    q.text = PropChange::Set("toolong".to_string());
    q.border_color = PropChange::Set(ColorSpec::Srgba([0.0, 0.5, 1.0, 1.0]));
    out.push(q);

    out
}

fn bits_color(c: &types::ColorSpec) -> String {
    match c.to_color() {
        Ok(col) => format!("ok {:08x} {:08x} {:08x} {:08x}", col.r.to_bits(), col.g.to_bits(), col.b.to_bits(), col.a.to_bits()),
        Err(e) => format!("err {}", show(&e)),
    }
}

fn main() {
    let fx = fixtures();
    let small = Limits { max_string_bytes: 4, ..Limits::default() };

    // Section A: sanitize_props over each fixture.
    for (i, p) in fx.iter().enumerate() {
        println!("sanitize {i} {}", dump(&sanitize_props(p)));
    }

    // Section B: validate_props under default and small limits.
    for (i, p) in fx.iter().enumerate() {
        println!("validate {i} default {}", res_unit(validate_props(p, Limits::default())));
        println!("validate {i} small {}", res_unit(validate_props(p, small)));
    }

    // Section C: validate_props_patch and apply_props_patch (both apply_value modes).
    let qs = patches();
    for (i, q) in qs.iter().enumerate() {
        println!("patchvalidate {i} default {}", res_unit(validate_props_patch(q, Limits::default())));
        println!("patchvalidate {i} small {}", res_unit(validate_props_patch(q, small)));
        for apply_value in [true, false] {
            let mut dst = fx[2].clone();
            let changed = apply_props_patch(&mut dst, q, apply_value);
            println!("apply {i} value={} changed={} {}", fb(apply_value), fb(changed), dump(&dst));
        }
    }

    // Section D: PropChange::apply_to over Option<f32> slots.
    let slots: [Option<f32>; 2] = [None, Some(1.0)];
    let changes: [(&str, PropChange<f32>); 4] = [
        ("keep", PropChange::Keep),
        ("clear", PropChange::Clear),
        ("set1", PropChange::Set(1.0)),
        ("set2", PropChange::Set(2.0)),
    ];
    for (name, ch) in changes.iter() {
        for s in slots.iter() {
            let mut slot = *s;
            let changed = ch.apply_to(&mut slot);
            println!("change {name} slot={} changed={} out={}", fo(*s), fb(changed), fo(slot));
        }
        println!("change {name} is_keep={}", fb(ch.is_keep()));
    }

    // Section E: colour specs.
    let colors = [
        ColorSpec::Hex("#abc".to_string()),
        ColorSpec::Hex("#11223344".to_string()),
        ColorSpec::Hex("#102030".to_string()),
        ColorSpec::Hex("#12".to_string()),
        ColorSpec::Hex("abc".to_string()),
        ColorSpec::Hex("#zzz".to_string()),
        ColorSpec::Srgba([0.0, 0.5, 1.0, 0.5]),
        ColorSpec::Srgba([2.0, -1.0, 0.5, 1.5]),
        ColorSpec::Srgba([f32::NAN, 0.0, 0.0, 0.0]),
    ];
    for (i, c) in colors.iter().enumerate() {
        println!("color {i} {}", bits_color(c));
    }
}
