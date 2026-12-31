// Rust printer for rune-text shared declarations and paragraph range helpers.
// The representative type snapshots exercise corrected shared field shapes.
use std::collections::HashMap;
use std::num::NonZeroU8;

#[derive(Clone, Copy)]
enum Keep { Cached, Owned, Secret }

#[derive(Clone, Copy)]
enum LineEnd { SoftWrap, HardBreak, EndOfText }

#[derive(Clone, Copy)]
enum CaretSide { Upstream, Downstream }

#[derive(Clone, Copy)]
enum RetiredEntryMode { ActivePerParagraph(u32), WholeLease(u32) }

#[derive(Clone, Copy)]
enum RetireTrackerMode {
    ActivePerParagraph(usize),
    WholeLease(usize, usize, usize, usize, bool),
}

#[derive(Clone)]
struct ParagraphExtra { isolates: Vec<(u32, u32)>, pad: (f32, f32) }

#[derive(Clone)]
struct Paragraph {
    key: u64,
    layout: usize,
    extra: Option<ParagraphExtra>,
    raw_start: u32,
    raw_end: u32,
    raw_y: f32,
    y_frac: f32,
    height: f32,
    widths: (f32, f32),
    lines: u32,
    raw_line_offset: u32,
    flags: u8,
    visual_lines_cap: u16,
}

impl Paragraph {
    fn is_blank(&self) -> bool { self.raw_start == self.raw_end }
    fn byte_len(&self) -> u32 { self.raw_end.saturating_sub(self.raw_start) }
    fn flow_rtl(&self) -> bool { self.flags & 1 != 0 }
    fn is_shaped(&self) -> bool { self.flags & 2 != 0 }
    fn is_run(&self) -> bool { self.flags & 4 != 0 }
}

#[derive(Clone, Copy)]
struct PlacedLineWidget { child: u32, y: f32, height: f32 }

struct ParagraphLayout {
    id: u64,
    paragraphs: Vec<Paragraph>,
    line_widgets: Vec<PlacedLineWidget>,
    width: f32,
    full_width: f32,
    height: f32,
    max_width: Option<f32>,
    align: u8,
    text_indent: f32,
    text_indent_px: f32,
    hanging_indent: u8,
    line_layouts: Vec<(f32, f32, bool)>,
    scale: f32,
    code_block: (Option<f32>, Option<f32>, f32, bool, u8),
    whole: u64,
    shaped_epoch: u64,
    newline: f32,
    blank_box: (f32, f32, f32),
    disjoint_spans: bool,
    span_proof: u8,
    keyed: bool,
    lazy: bool,
}

struct Piece {
    layout: usize,
    shared: Option<usize>,
    start: usize,
    end: usize,
    x: f32,
    y: f32,
    height: f32,
    flow_rtl: bool,
    index: usize,
    shaped: bool,
    pad: (f32, f32),
    isolates: Vec<(u32, u32)>,
    disjoint_spans: bool,
    whole: bool,
    line_start: usize,
    line_end: usize,
}

struct BrokenParagraphPool {
    slots: Vec<(usize, usize)>,
    shaped_slots: Vec<(usize, usize)>,
    bytes: usize,
    gauge: usize,
    owned_caps: HashMap<usize, usize>,
}

struct EvictScratch {
    shared_evicted: Vec<(usize, u32, u64)>,
    evicted: Vec<usize>,
    to_retire: Vec<(usize, RetiredEntryMode)>,
    lease: usize,
}

struct RetiredBatch { paragraphs: Vec<Paragraph>, mode: RetireTrackerMode }

struct ParagraphRetireQueue {
    batches: Vec<RetiredBatch>,
    queued_records: usize,
    lease: usize,
    tracker_handle: usize,
    stepped_in_frame: bool,
    frame_slices: u32,
    fallback_slices: u32,
}

enum TextLayout {
    Single(usize),
    Columns(usize),
    Paragraphs(usize),
    Custom(usize),
}

enum TextFlow {
    Single(usize),
    Columns(usize),
    Paragraphs(usize),
    Custom(usize),
}

fn entry_mode_name(mode: RetiredEntryMode) -> String {
    match mode {
        RetiredEntryMode::ActivePerParagraph(n) => format!("ActivePerParagraph:{n}"),
        RetiredEntryMode::WholeLease(n) => format!("WholeLease:{n}"),
    }
}

fn tracker_mode_name(mode: RetireTrackerMode) -> String {
    match mode {
        RetireTrackerMode::ActivePerParagraph(n) => format!("ActivePerParagraph:{n}"),
        RetireTrackerMode::WholeLease(a, b, c, d, e) => format!("WholeLease:{a},{b},{c},{d},{}", e as u8),
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
struct ShiftDelta { d_byte: i32, d_y: i32, d_line: i32 }

impl ShiftDelta {
    fn zero() -> Self { Self { d_byte: 0, d_y: 0, d_line: 0 } }
    fn is_zero(self) -> bool { self == Self::zero() }
    fn checked_add(self, rhs: Self) -> Option<Self> {
        Some(Self {
            d_byte: self.d_byte.checked_add(rhs.d_byte)?,
            d_y: self.d_y.checked_add(rhs.d_y)?,
            d_line: self.d_line.checked_add(rhs.d_line)?,
        })
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
struct ShiftSpan { from: u32, d_byte: i32, d_y: i32, d_line: i32 }

impl ShiftSpan {
    fn new(from: u32, d: ShiftDelta) -> Self {
        Self { from, d_byte: d.d_byte, d_y: d.d_y, d_line: d.d_line }
    }
    fn delta(self) -> ShiftDelta {
        ShiftDelta { d_byte: self.d_byte, d_y: self.d_y, d_line: self.d_line }
    }
}

enum ShiftTable { Empty, One(ShiftSpan), Many(Vec<ShiftSpan>) }

impl ShiftTable {
    fn is_empty(&self) -> bool { matches!(self, Self::Empty) }
    fn delta_at(&self, index: usize) -> ShiftDelta {
        match self {
            Self::Empty => ShiftDelta::zero(),
            Self::One(span) => if index >= span.from as usize { span.delta() } else { ShiftDelta::zero() },
            Self::Many(spans) => spans.iter().take_while(|span| index >= span.from as usize)
                .last().map_or_else(ShiftDelta::zero, |span| span.delta()),
        }
    }
}

struct PlainHitL0 {
    text_buf: [u8; 64],
    text_len: u8,
    style: StyleSnapshot,
    scale_bits: u32,
    max_width_bits: Option<u32>,
    family_features_hash: u64,
    raw_sk: u64,
    shape_key: u64,
    layout_key: u64,
}

impl PlainHitL0 {
    fn from_keys(text: &str, style: StyleSnapshot, scale: f32, max_width: Option<f32>, family_features_hash: u64, raw_sk: u64, shape_key: u64, layout_key: u64) -> Self {
        let mut text_buf = [0; 64];
        text_buf[..text.len()].copy_from_slice(text.as_bytes());
        Self {
            text_buf,
            text_len: text.len() as u8,
            style,
            scale_bits: scale.to_bits(),
            max_width_bits: max_width.map(f32::to_bits),
            family_features_hash,
            raw_sk,
            shape_key,
            layout_key,
        }
    }
    fn update(&mut self, text: &str, style: StyleSnapshot, scale: f32, max_width: Option<f32>, family_features_hash: u64, raw_sk: u64, shape_key: u64, layout_key: u64) {
        self.text_buf[..text.len()].copy_from_slice(text.as_bytes());
        self.text_len = text.len() as u8;
        self.style = style;
        self.scale_bits = scale.to_bits();
        self.max_width_bits = max_width.map(f32::to_bits);
        self.family_features_hash = family_features_hash;
        self.raw_sk = raw_sk;
        self.shape_key = shape_key;
        self.layout_key = layout_key;
    }
    fn matches(&self, text: &str, style: &StyleSnapshot, scale: f32, max_width: Option<f32>, family_features_hash: u64) -> bool {
        usize::from(self.text_len) == text.len()
            && &self.text_buf[..text.len()] == text.as_bytes()
            && self.style == *style
            && self.scale_bits == scale.to_bits()
            && self.max_width_bits == max_width.map(f32::to_bits)
            && self.family_features_hash == family_features_hash
    }
}

struct CachedBoxLine {
    clusters: Vec<(usize, f64, f64)>,
    replaced_images: Vec<(usize, usize, usize, f64, f64, f64, f64)>,
    newline: Option<(usize, f64, f64)>,
    start: f64,
    end: f64,
    line_min: f64,
    line_max: f64,
}

struct RangeBoxCache {
    lines: HashMap<(usize, usize), CachedBoxLine>,
    pill_lookups: HashMap<usize, Option<HashMap<u64, (usize, bool)>>>,
    intervals: Vec<(f64, f64, f64, f64)>,
}

#[derive(Clone, PartialEq, Eq)]
struct StyleSnapshot {
    size_bits: u32,
    weight_bits: u32,
    family: &'static str,
    line_height_bits: u32,
    tracking_bits: u32,
    variations: String,
    features: String,
    optical_size: Option<u32>,
    italic: bool,
}

#[derive(Clone)]
struct LazyMetaSnapshot {
    style: StyleSnapshot,
    forced: Option<&'static str>,
    element_features: Vec<([u8; 4], u16)>,
    mono_tab_columns: NonZeroU8,
    wrap_anywhere: bool,
    byte_order: bool,
    by_line: bool,
    allow_fixed_wrap: bool,
    redacted: bool,
}

struct KeyedSnapshot {
    content: Option<String>,
    model_id: Option<u64>,
    rev: std::cell::Cell<Option<u64>>,
    text_hash: u64,
    preedit: Option<(u32, u32)>,
    doc_len: usize,
    spans: Option<Vec<(u32, u32)>>,
    disjoint_spans: bool,
    style_key: u64,
    start_flow: &'static str,
    forced: Option<&'static str>,
    width_top2: Top2Width,
    full_width_top2: Top2Width,
    exact_int_y: bool,
    shifts: ShiftTable,
    primary_face: Option<usize>,
    unclean_shaped: u32,
    cost_units: std::cell::Cell<u32>,
    cost_shaped: std::cell::Cell<Option<(usize, usize)>>,
    tracked_bytes: std::cell::Cell<u32>,
    cache_key: u64,
    lazy_meta: Option<LazyMetaSnapshot>,
    evict_state: std::cell::Cell<Option<((u64, u32, u32, u64, u32), usize, u32, u16)>>,
    recent_narrow_width: std::cell::Cell<Option<f32>>,
}

struct ParagraphLayoutIdSource { next_value: u64 }

impl ParagraphLayoutIdSource {
    fn new() -> Self { Self { next_value: 1 } }
    fn next(&mut self) -> std::num::NonZeroU64 {
        let mut raw = self.next_value;
        self.next_value = raw.wrapping_add(1);
        if raw == 0 {
            raw = self.next_value;
            self.next_value = raw.wrapping_add(1);
            if raw == 0 { raw = 1; self.next_value = 2; }
        }
        std::num::NonZeroU64::new(raw).unwrap()
    }
}

#[derive(Clone, Copy, Default)]
struct Top2Width {
    max: f32,
    second: f32,
    max_count: u32,
}

impl Top2Width {
    fn push(&mut self, width: f32) {
        if width > self.max {
            self.second = self.max;
            self.max = width;
            self.max_count = 1;
        } else if width == self.max {
            self.max_count = self.max_count.saturating_add(1);
        } else if width > self.second {
            self.second = width;
        }
    }
}

#[derive(Clone)]
struct VisualCluster {
    bytes: std::ops::Range<usize>,
    x: std::ops::Range<f32>,
}

#[derive(Clone)]
struct CaretStop {
    byte: usize,
    side: CaretSide,
    x: f32,
}

struct MeasuredLine {
    bytes: std::ops::Range<usize>,
    end: LineEnd,
    top: f32,
    height: f32,
    baseline: f32,
    advance: f32,
    full_advance: f32,
    clusters: Vec<VisualCluster>,
    carets: Vec<CaretStop>,
}

struct MeasuredText {
    lines: Vec<MeasuredLine>,
}

struct CustomTextLayout {
    measured: MeasuredText,
    scale: f32,
    width: f32,
    full_width: f32,
    height: f32,
    lease: usize,
}

#[derive(Clone, Copy)]
struct EditSplice {
    prev_rev: u64,
    new_rev: u64,
    prev_hash: u64,
    new_hash: u64,
    at: u32,
    removed: u32,
    inserted: u32,
}

struct EditHint {
    rev: u64,
    text_hash: u64,
    preedit: bool,
    prev_edit: Option<EditSplice>,
    last_edit: Option<EditSplice>,
}

fn finite_or_zero(v: f32) -> f32 {
    if v.is_finite() { v } else { 0.0 }
}

fn non_neg_finite(v: f32) -> f32 {
    if v.is_finite() { v.max(0.0) } else { 0.0 }
}

impl MeasuredText {
    fn width(&self) -> f32 {
        self.lines.iter().fold(0.0, |acc, line| acc.max(non_neg_finite(line.advance)))
    }

    fn full_width(&self) -> f32 {
        self.lines.iter().fold(0.0, |acc, line| {
            acc.max(non_neg_finite(line.full_advance).max(non_neg_finite(line.advance)))
        })
    }

    fn height(&self) -> f32 {
        self.lines.iter().fold(0.0, |acc, line| {
            acc.max(non_neg_finite(finite_or_zero(line.top) + non_neg_finite(line.height)))
        })
    }
}

fn check_single_splice(prev_len: usize, next_len: usize, edit: EditSplice) -> Option<(usize, usize, usize, usize)> {
    let (at, removed, inserted) = (edit.at as usize, edit.removed as usize, edit.inserted as usize);
    let after_removed = at.checked_add(removed)?;
    let after_inserted = at.checked_add(inserted)?;
    if after_removed > prev_len || after_inserted > next_len || prev_len - removed + inserted != next_len {
        return None;
    }
    Some((at, removed, inserted, prev_len - after_removed))
}

fn verified_edit_bounds(prev_rev: u64, prev_hash: u64, prev_base_len: usize, hint: &EditHint, curr_base_len: usize, content: &str) -> Option<(usize, usize)> {
    if let Some(edit) = hint.last_edit {
        if edit.prev_rev == prev_rev && edit.new_rev == hint.rev && edit.prev_hash == prev_hash && edit.new_hash == hint.text_hash {
            let (at, _, inserted, suffix) = check_single_splice(prev_base_len, curr_base_len, edit)?;
            if !hint.preedit && (!content.is_char_boundary(at) || !content.is_char_boundary(at + inserted)) {
                return None;
            }
            return Some((at, suffix));
        }
    }
    let (e1, e2) = (hint.prev_edit?, hint.last_edit?);
    if e1.prev_rev != prev_rev || e1.new_rev != e2.prev_rev || e2.new_rev != hint.rev || e1.prev_hash != prev_hash || e1.new_hash != e2.prev_hash || e2.new_hash != hint.text_hash {
        return None;
    }
    let (a1, r1, i1) = (e1.at as usize, e1.removed as usize, e1.inserted as usize);
    if a1.checked_add(r1)? > prev_base_len {
        return None;
    }
    let d1_len = prev_base_len.checked_sub(r1)?.checked_add(i1)?;
    let suf1 = prev_base_len - (a1 + r1);
    let (a2, _, _, suf2) = check_single_splice(d1_len, curr_base_len, e2)?;
    let prefix = a1.min(a2);
    let suffix = suf1.min(suf2);
    if !hint.preedit && (!content.is_char_boundary(prefix) || !content.is_char_boundary(curr_base_len.checked_sub(suffix)?)) {
        return None;
    }
    Some((prefix, suffix))
}

fn fmt_bounds(value: Option<(usize, usize)>) -> String {
    match value {
        Some((a, b)) => format!("some|{a}|{b}"),
        None => "none".to_string(),
    }
}

fn cursor_line(lines: &[(usize, usize, bool)], at: usize, upstream: bool) -> usize {
    let n = lines.len();
    let mut found = None;
    for (li, &(_, end, explicit)) in lines.iter().enumerate() {
        let matches = at < end || (at == end && (li + 1 == n || (!explicit && upstream)));
        if matches {
            found = Some(li);
            break;
        }
    }
    if let Some(li) = found {
        let (start, end, _) = lines[li];
        if at < end && at == start && li > 0 && upstream && !lines[li - 1].2 {
            return li - 1;
        }
        li
    } else {
        n - 1
    }
}

#[derive(Clone)]
struct Span {
    start: u32,
    end: u32,
    italic: bool,
}

#[derive(Clone)]
struct Pill {
    start: u32,
    end: u32,
}

#[derive(Clone)]
struct SpanBox {
    start: u32,
    end: u32,
    pad_left: f32,
    pad_right: f32,
    open_start: bool,
    open_end: bool,
}

fn shaped(isolates: &[(u32, u32)], local: usize) -> usize {
    local + isolates.iter().map(|&(a, b)| 3 * (usize::from((a as usize) < local) + usize::from((b as usize) <= local))).sum::<usize>()
}

fn inside(p: &Pill, a: usize, b: usize) -> bool {
    a <= p.start as usize && p.end as usize <= b && p.start < p.end
}

fn no_wrap_ranges_in(ranges: &[(u32, u32)], a: usize, b: usize, isolates: &[(u32, u32)]) -> Vec<(u32, u32)> {
    ranges.iter().filter(|&&(s, e)| (s as usize) < b && a < e as usize && s < e).map(|&(s, e)| {
        (shaped(isolates, (s as usize).max(a) - a) as u32, shaped(isolates, (e as usize).min(b) - a) as u32)
    }).collect()
}

fn spans_in(spans: &[Span], a: usize, b: usize, isolates: &[(u32, u32)]) -> Vec<Span> {
    spans.iter().filter(|s| (s.start as usize) < b && a < s.end as usize).map(|s| Span {
        start: shaped(isolates, (s.start as usize).max(a) - a) as u32,
        end: shaped(isolates, (s.end as usize).min(b) - a) as u32,
        italic: s.italic,
    }).collect()
}

fn pills_in(pills: &[Pill], a: usize, b: usize, isolates: &[(u32, u32)]) -> Vec<Pill> {
    pills.iter().filter(|p| inside(p, a, b)).map(|p| Pill {
        start: (shaped(isolates, p.start as usize - a) + 3) as u32,
        end: (shaped(isolates, p.end as usize - a) - 3) as u32,
    }).collect()
}

fn span_boxes_in(boxes: &[SpanBox], a: usize, b: usize, isolates: &[(u32, u32)]) -> Vec<SpanBox> {
    boxes.iter().filter(|s| (s.start as usize) < b && a < s.end as usize && s.start < s.end).map(|s| {
        let clip_start = (s.start as usize) < a;
        let clip_end = (s.end as usize) > b;
        SpanBox {
            start: shaped(isolates, (s.start as usize).max(a) - a) as u32,
            end: shaped(isolates, (s.end as usize).min(b) - a) as u32,
            pad_left: if clip_start { 0.0 } else { s.pad_left },
            pad_right: if clip_end { 0.0 } else { s.pad_right },
            open_start: s.open_start || clip_start,
            open_end: s.open_end || clip_end,
        }
    }).collect()
}

fn next(st: &mut u64) -> u64 {
    *st ^= *st << 13;
    *st ^= *st >> 7;
    *st ^= *st << 17;
    *st
}

fn fmt_pairs(pairs: &[(u32, u32)]) -> String {
    pairs.iter().map(|(a, b)| format!("{a},{b}")).collect::<Vec<_>>().join(";")
}

fn main() {
    let plain_style = StyleSnapshot {
        size_bits: 12.0f32.to_bits(), weight_bits: 400.0f32.to_bits(),
        family: "Sans", line_height_bits: 0.0f32.to_bits(),
        tracking_bits: 0.0f32.to_bits(), variations: "".to_owned(),
        features: "".to_owned(), optical_size: None, italic: false,
    };
    let mut plain_hit = PlainHitL0::from_keys("abc", plain_style.clone(), 2.0, Some(80.0), 17, 23, 29, 31);
    println!("plain-hit|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}",
        plain_hit.text_len, plain_hit.text_buf[0], plain_hit.text_buf[1], plain_hit.text_buf[2],
        plain_hit.scale_bits, plain_hit.max_width_bits.unwrap(), plain_hit.family_features_hash,
        plain_hit.raw_sk, plain_hit.shape_key, plain_hit.layout_key,
        plain_hit.matches("abc", &plain_style, 2.0, Some(80.0), 17) as u8,
        plain_hit.matches("abd", &plain_style, 2.0, Some(80.0), 17) as u8,
        plain_hit.matches("abc", &plain_style, 2.0, Some(81.0), 17) as u8,
        plain_hit.matches("abc", &StyleSnapshot { italic: true, ..plain_style.clone() }, 2.0, Some(80.0), 17) as u8);
    println!("plain-style|{}|{}|{}|{}|{}|{}|{}|Auto|0|{}",
        plain_hit.style.size_bits, plain_hit.style.weight_bits, plain_hit.style.family,
        plain_hit.style.line_height_bits, plain_hit.style.tracking_bits,
        plain_hit.style.variations, plain_hit.style.features, plain_hit.style.italic as u8);
    let updated_style = StyleSnapshot {
        tracking_bits: 0.5f32.to_bits(), italic: true, ..plain_style.clone()
    };
    plain_hit.update("xyz", updated_style.clone(), 3.0, None, 18, 33, 34, 35);
    println!("plain-hit-update|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}",
        plain_hit.text_len, plain_hit.text_buf[0], plain_hit.text_buf[1], plain_hit.text_buf[2],
        plain_hit.scale_bits, plain_hit.max_width_bits.is_some() as u8,
        plain_hit.family_features_hash, plain_hit.raw_sk, plain_hit.shape_key, plain_hit.layout_key,
        plain_hit.matches("xyz", &updated_style, 3.0, None, 18) as u8,
        plain_hit.matches("xyz", &plain_style, 3.0, None, 18) as u8,
        plain_hit.style.tracking_bits);
    let word_bytes = std::mem::size_of::<usize>();
    let empty_layout_heap_bytes = 2 * word_bytes;
    let stage_one_layout_heap_bytes = empty_layout_heap_bytes + 2 * word_bytes;
    println!("layout-heap|{}|{}", empty_layout_heap_bytes, stage_one_layout_heap_bytes);
    let pill_box = 1u64 << 62;
    println!("pill-box|all|0,{},none|2,{},none|4,{},6",
        pill_box | 2, pill_box | 3, pill_box | 4);
    println!("pill-box|replaced|4,{},6", pill_box | 4);
    println!("pill-box|bare-tag|7,{},none", pill_box | (1u64 << 59) | 8);
    println!("pill-lookup|1|5|6");
    println!("range-boxes|all|0,0,{},0,{}|1,0,{},{},{}",
        14.0f32.to_bits(), 8.0f32.to_bits(), 5.0f32.to_bits(),
        8.0f32.to_bits(), 20.0f32.to_bits());
    println!("range-boxes|replaced|0,{},{},{},{}",
        10.0f32.to_bits(), 14.0f32.to_bits(), 5.0f32.to_bits(), 13.0f32.to_bits());
    println!("range-boxes|inline-image|0,{},{},{},{}",
        8.0f32.to_bits(), 10.0f32.to_bits(), 0.0f32.to_bits(), 12.0f32.to_bits());
    println!("range-boxes|trailing-edge|0,{},{},{},{}",
        5.0f32.to_bits(), 8.0f32.to_bits(), 0.0f32.to_bits(), 12.0f32.to_bits());
    println!("newline-boxes|ltr|0,{},{},{},{}",
        17.0f32.to_bits(), 20.0f32.to_bits(), 0.0f32.to_bits(), 12.0f32.to_bits());
    println!("newline-boxes|rtl|0,{},{},{},{}",
        9.0f32.to_bits(), 12.0f32.to_bits(), 0.0f32.to_bits(), 12.0f32.to_bits());

    let nz8 = std::num::NonZeroU8::new(4).unwrap();
    let nz64 = std::num::NonZeroU64::new(81).unwrap();
    let cell = std::cell::Cell::new(7u32);
    cell.set(9);
    let mut ids = ParagraphLayoutIdSource::new();
    let id1 = ids.next().get();
    let id2 = ids.next().get();
    let mut wrapping_ids = ParagraphLayoutIdSource { next_value: u64::MAX };
    let max_id = wrapping_ids.next().get();
    let wrap_id = wrapping_ids.next().get();
    println!("support|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}",
        std::num::NonZeroU8::new(0).is_none() as u8, nz8.get(),
        std::num::NonZeroU64::new(0).is_none() as u8, nz64.get(),
        std::num::NonZeroU64::new(0).is_none() as u8,
        id1, id2, max_id, wrap_id, cell.get());

    let delta = ShiftDelta { d_byte: 12, d_y: -3, d_line: 2 };
    let sum = delta.checked_add(ShiftDelta { d_byte: -5, d_y: 7, d_line: 1 }).unwrap();
    let span = ShiftSpan::new(3, delta);
    let empty = ShiftTable::Empty;
    let one = ShiftTable::One(span);
    let many = ShiftTable::Many(vec![span, ShiftSpan::new(4, ShiftDelta { d_byte: 8, d_y: 6, d_line: -2 })]);
    let fmt_delta = |d: ShiftDelta| format!("{},{},{}", d.d_byte, d.d_y, d.d_line);
    println!("shift|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}",
        delta.is_zero() as u8, fmt_delta(sum),
        delta.checked_add(ShiftDelta { d_byte: i32::MAX, d_y: 0, d_line: 0 }).is_none() as u8,
        span.from, fmt_delta(span.delta()), fmt_delta(empty.delta_at(3)),
        fmt_delta(one.delta_at(2)), fmt_delta(one.delta_at(3)),
        fmt_delta(many.delta_at(0)), fmt_delta(many.delta_at(2)) + ";" + &fmt_delta(many.delta_at(4)),
        empty.is_empty() as u8, one.is_empty() as u8, many.is_empty() as u8);

    let cached_line = CachedBoxLine {
        clusters: vec![(7, 0.25, 8.5)],
        replaced_images: vec![(8, 9, 10, 1.5, 2.5, 3.5, 4.5)],
        newline: Some((11, 2.0, 4.0)),
        start: 1.25,
        end: 9.25,
        line_min: 2.5,
        line_max: 12.5,
    };
    let mut lines = HashMap::new();
    lines.insert((2, 5), cached_line);
    let mut lookups = HashMap::new();
    lookups.insert(1, None);
    lookups.insert(2, Some(HashMap::new()));
    let mut lookup = HashMap::new();
    lookup.insert(42, (5, true));
    lookups.insert(3, Some(lookup));
    let cache = RangeBoxCache {
        lines,
        pill_lookups: lookups,
        intervals: vec![(1.5, 2.5, 3.5, 4.5)],
    };
    let line = &cache.lines[&(2, 5)];
    let Some(Some(lookup)) = cache.pill_lookups.get(&3) else { unreachable!() };
    let range_fields = vec![
        cache.lines.len().to_string(), cache.pill_lookups.len().to_string(),
        cache.pill_lookups.get(&1).unwrap().is_none().to_string(),
        cache.pill_lookups.get(&2).unwrap().as_ref().unwrap().len().to_string(),
        lookup[&42].0.to_string(), (lookup[&42].1 as u8).to_string(),
        cache.intervals.len().to_string(), cache.intervals[0].0.to_bits().to_string(),
        cache.intervals[0].1.to_bits().to_string(), cache.intervals[0].2.to_bits().to_string(),
        cache.intervals[0].3.to_bits().to_string(), line.clusters.len().to_string(),
        line.clusters[0].0.to_string(), line.clusters[0].1.to_bits().to_string(),
        line.clusters[0].2.to_bits().to_string(), line.replaced_images[0].0.to_string(),
        line.replaced_images[0].1.to_string(), line.replaced_images[0].2.to_string(),
        line.replaced_images[0].3.to_bits().to_string(), line.replaced_images[0].4.to_bits().to_string(),
        line.replaced_images[0].5.to_bits().to_string(), line.replaced_images[0].6.to_bits().to_string(),
        line.newline.unwrap().0.to_string(), line.newline.unwrap().1.to_bits().to_string(),
        line.newline.unwrap().2.to_bits().to_string(), line.start.to_bits().to_string(),
        line.end.to_bits().to_string(), line.line_min.to_bits().to_string(),
        line.line_max.to_bits().to_string(),
    ];
    println!("range-cache|{}", range_fields.join("|"));

    let keyed = KeyedSnapshot {
        content: Some("abc".to_owned()), model_id: Some(7),
        rev: std::cell::Cell::new(Some(8)), text_hash: 9, preedit: None,
        doc_len: 10, spans: None, disjoint_spans: true, style_key: 11,
        start_flow: "Ltr", forced: Some("Rtl"),
        width_top2: Top2Width::default(), full_width_top2: Top2Width::default(),
        exact_int_y: true, shifts: ShiftTable::Empty, primary_face: None,
        unclean_shaped: 12, cost_units: std::cell::Cell::new(13),
        cost_shaped: std::cell::Cell::new(Some((14, 15))),
        tracked_bytes: std::cell::Cell::new(16), cache_key: 17,
        lazy_meta: Some(LazyMetaSnapshot {
            style: StyleSnapshot {
                size_bits: 12.0f32.to_bits(), weight_bits: 400.0f32.to_bits(),
                family: "Mono", line_height_bits: 15.0f32.to_bits(),
                tracking_bits: 1.5f32.to_bits(), variations: "wght=650".to_owned(),
                features: "kern=0".to_owned(), optical_size: Some(13.5f32.to_bits()),
                italic: true,
            },
            forced: Some("Rtl"), element_features: vec![([1, 2, 3, 4], 5)],
            mono_tab_columns: NonZeroU8::new(4).unwrap(), wrap_anywhere: true,
            byte_order: false, by_line: true, allow_fixed_wrap: false, redacted: true,
        }),
        evict_state: std::cell::Cell::new(Some(((10, 11, 12, 13, 14), 15, 16, 17))),
        recent_narrow_width: std::cell::Cell::new(Some(18.0)),
    };
    let evict = keyed.evict_state.get().unwrap();
    let meta = keyed.lazy_meta.as_ref().unwrap();
    let feature = meta.element_features[0];
    let feature_bytes = format!("{},{},{},{}", feature.0[0], feature.0[1], feature.0[2], feature.0[3]);
    let shifts_name = match keyed.shifts { ShiftTable::Empty => "Empty", ShiftTable::One(_) => "One", ShiftTable::Many(_) => "Many" };
    let content = keyed.content.as_ref().map_or("".to_owned(), |v| v.clone());
    let fields = vec![
        (keyed.content.is_some() as u8).to_string(), content,
        (keyed.model_id.is_some() as u8).to_string(), keyed.model_id.unwrap().to_string(),
        (keyed.rev.get().is_some() as u8).to_string(), keyed.rev.get().unwrap().to_string(),
        keyed.text_hash.to_string(), (keyed.preedit.is_some() as u8).to_string(),
        keyed.doc_len.to_string(), (keyed.spans.is_some() as u8).to_string(),
        keyed.spans.as_ref().map_or(0, Vec::len).to_string(),
        (keyed.disjoint_spans as u8).to_string(), keyed.style_key.to_string(),
        keyed.start_flow.to_owned(), (keyed.forced.is_some() as u8).to_string(),
        keyed.forced.unwrap_or("None").to_owned(), keyed.width_top2.max.to_bits().to_string(),
        keyed.width_top2.second.to_bits().to_string(), keyed.width_top2.max_count.to_string(),
        keyed.full_width_top2.max.to_bits().to_string(), keyed.full_width_top2.second.to_bits().to_string(),
        keyed.full_width_top2.max_count.to_string(), (keyed.exact_int_y as u8).to_string(),
        shifts_name.to_owned(), (keyed.primary_face.is_some() as u8).to_string(),
        keyed.unclean_shaped.to_string(), keyed.cost_units.get().to_string(),
        (keyed.cost_shaped.get().is_some() as u8).to_string(),
        keyed.cost_shaped.get().unwrap().0.to_string(), keyed.cost_shaped.get().unwrap().1.to_string(),
        keyed.tracked_bytes.get().to_string(), keyed.cache_key.to_string(),
        (keyed.lazy_meta.is_some() as u8).to_string(), (keyed.evict_state.get().is_some() as u8).to_string(),
        (evict.0).0.to_string(), (evict.0).1.to_string(), (evict.0).2.to_string(),
        (evict.0).3.to_string(), (evict.0).4.to_string(), evict.1.to_string(),
        evict.2.to_string(), evict.3.to_string(),
        (keyed.recent_narrow_width.get().is_some() as u8).to_string(),
        keyed.recent_narrow_width.get().unwrap().to_bits().to_string(),
    ];
    println!("keyed-main|{}", fields.join("|"));
    let style = &meta.style;
    let lazy_fields = vec![
        style.size_bits.to_string(), style.weight_bits.to_string(), style.family.to_owned(),
        style.line_height_bits.to_string(), style.tracking_bits.to_string(),
        style.variations.clone(), style.features.clone(), "Fixed".to_owned(),
        style.optical_size.unwrap().to_string(), (style.italic as u8).to_string(),
        meta.forced.unwrap().to_owned(), feature_bytes, feature.1.to_string(),
        meta.mono_tab_columns.get().to_string(), (meta.wrap_anywhere as u8).to_string(),
        (meta.byte_order as u8).to_string(), (meta.by_line as u8).to_string(),
        (meta.allow_fixed_wrap as u8).to_string(), (meta.redacted as u8).to_string(),
    ];
    println!("lazy-style|{}", lazy_fields.join("|"));

    let active_mode = RetiredEntryMode::ActivePerParagraph(8);
    let whole_mode = RetiredEntryMode::WholeLease(9);
    let active_tracker = RetireTrackerMode::ActivePerParagraph(10);
    let whole_tracker = RetireTrackerMode::WholeLease(11, 12, 13, 14, true);
    println!("retire|{}|{}|{}|{}|256|3",
        entry_mode_name(active_mode), entry_mode_name(whole_mode),
        tracker_mode_name(active_tracker), tracker_mode_name(whole_tracker));

    let paragraph = Paragraph {
        key: 1, layout: 1,
        extra: Some(ParagraphExtra { isolates: vec![(2, 5)], pad: (1.5, 2.5) }),
        raw_start: 5, raw_end: 12, raw_y: 1.5, y_frac: 0.25, height: 4.5,
        widths: (7.5, 8.5), lines: 3, raw_line_offset: 2, flags: 7,
        visual_lines_cap: 10,
    };
    let batch = RetiredBatch {
        paragraphs: vec![paragraph.clone()],
        mode: whole_tracker,
    };
    let pool = BrokenParagraphPool {
        slots: vec![(1, 3)], shaped_slots: vec![(1, 4)], bytes: 5,
        gauge: 1, owned_caps: HashMap::from([(1, 2)]),
    };
    let scratch = EvictScratch {
        shared_evicted: vec![(1, 6, 7)], evicted: vec![1],
        to_retire: vec![(1, active_mode)], lease: 1,
    };
    let queue = ParagraphRetireQueue {
        batches: vec![batch], queued_records: 1, lease: 1,
        tracker_handle: 1, stepped_in_frame: true, frame_slices: 12,
        fallback_slices: 13,
    };
    println!("cache-queue|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}",
        pool.slots.len(), pool.slots[0].0, pool.slots[0].1,
        pool.shaped_slots[0].0, pool.shaped_slots[0].1, pool.bytes, pool.gauge,
        pool.owned_caps[&1], scratch.shared_evicted[0].0,
        scratch.shared_evicted[0].1, scratch.shared_evicted[0].2,
        scratch.evicted[0], scratch.to_retire[0].0,
        entry_mode_name(scratch.to_retire[0].1), scratch.lease,
        queue.batches.len(), queue.batches[0].paragraphs.len());
    println!("retire-queue|{}|{}|{}|{}|{}|{}|{}|{}|{}",
        tracker_mode_name(queue.batches[0].mode), queue.queued_records,
        queue.lease, queue.tracker_handle, queue.stepped_in_frame as u8,
        queue.frame_slices, queue.fallback_slices,
        queue.batches[0].paragraphs[0].key,
        queue.batches[0].paragraphs[0].byte_len());

    let placed = PlacedLineWidget { child: 21, y: 1.25, height: 8.5 };
    let layout = ParagraphLayout {
        id: 55, paragraphs: vec![paragraph.clone()], line_widgets: vec![placed],
        width: 40.0, full_width: 42.0, height: 18.0, max_width: Some(44.0),
        align: 3, text_indent: 1.0, text_indent_px: 2.0, hanging_indent: 2,
        line_layouts: vec![(3.0, 4.0, true)], scale: 1.5,
        code_block: (Some(5.0), Some(6.0), 7.0, true, 8),
        whole: 99, shaped_epoch: 100, newline: 10.0, blank_box: (11.0, 12.0, 13.0),
        disjoint_spans: true, span_proof: 3, keyed: false, lazy: false,
    };
    println!("paragraph|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}",
        paragraph.key, paragraph.layout, paragraph.extra.as_ref().unwrap().isolates.len(),
        paragraph.extra.as_ref().unwrap().isolates[0].0,
        paragraph.extra.as_ref().unwrap().isolates[0].1,
        paragraph.extra.as_ref().unwrap().pad.0.to_bits(),
        paragraph.extra.as_ref().unwrap().pad.1.to_bits(),
        paragraph.raw_start, paragraph.raw_end, paragraph.raw_y.to_bits(),
        paragraph.y_frac.to_bits(), paragraph.height.to_bits(),
        paragraph.widths.0.to_bits(), paragraph.widths.1.to_bits(), paragraph.lines,
        paragraph.raw_line_offset, paragraph.flags, paragraph.visual_lines_cap,
        paragraph.is_blank() as u8, paragraph.byte_len(), paragraph.flow_rtl() as u8,
        ((paragraph.is_shaped() as u8) << 1) | paragraph.is_run() as u8);
    println!("paragraph-layout|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}",
        layout.id, layout.paragraphs.len(), layout.line_widgets.len(),
        layout.line_widgets[0].child, layout.line_widgets[0].y.to_bits(),
        layout.line_widgets[0].height.to_bits(), layout.width.to_bits(),
        layout.full_width.to_bits(), layout.height.to_bits(),
        layout.max_width.unwrap().to_bits(), layout.align,
        layout.text_indent.to_bits(), layout.text_indent_px.to_bits(),
        layout.hanging_indent, layout.line_layouts[0].0.to_bits(),
        layout.line_layouts[0].1.to_bits(), layout.line_layouts[0].2 as u8,
        layout.scale.to_bits(), layout.code_block.0.unwrap().to_bits(),
        layout.code_block.1.unwrap().to_bits(), layout.code_block.2.to_bits(),
        layout.code_block.3 as u8, layout.code_block.4, layout.whole,
        layout.shaped_epoch, layout.newline.to_bits(), layout.blank_box.0.to_bits(),
        layout.blank_box.1.to_bits(), layout.blank_box.2.to_bits(),
        layout.disjoint_spans as u8, layout.span_proof,
        layout.keyed as u8, layout.lazy as u8);

    let piece = Piece {
        layout: 1, shared: Some(1), start: 3, end: 9, x: 1.5, y: 2.5,
        height: 8.5, flow_rtl: true, index: 4, shaped: true, pad: (5.5, 6.5),
        isolates: vec![(7, 10)], disjoint_spans: true, whole: false,
        line_start: 11, line_end: 14,
    };
    println!("piece|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}",
        piece.layout, piece.shared.unwrap(), piece.start, piece.end,
        piece.x.to_bits(), piece.y.to_bits(), piece.height.to_bits(),
        piece.flow_rtl as u8, piece.index, piece.shaped as u8,
        piece.pad.0.to_bits(), piece.pad.1.to_bits(), piece.isolates.len(),
        piece.isolates[0].0, piece.isolates[0].1, piece.disjoint_spans as u8,
        piece.whole as u8, (piece.line_start << 16) | piece.line_end);

    let layouts = [TextLayout::Single(1), TextLayout::Columns(1),
        TextLayout::Paragraphs(1), TextLayout::Custom(1)];
    let flows = [TextFlow::Single(1), TextFlow::Columns(1),
        TextFlow::Paragraphs(1), TextFlow::Custom(1)];
    let layout_names = ["Single", "Columns", "Paragraphs", "Custom"];
    for i in 0..layouts.len() {
        let address = match layouts[i] {
            TextLayout::Single(p) | TextLayout::Columns(p) |
            TextLayout::Paragraphs(p) | TextLayout::Custom(p) => p,
        };
        let flow_address = match flows[i] {
            TextFlow::Single(p) | TextFlow::Columns(p) |
            TextFlow::Paragraphs(p) | TextFlow::Custom(p) => p,
        };
        println!("layout-union|{}|{}|{}|{}", layout_names[i], address,
            layout_names[i], flow_address);
        let (single, columns, content_key, span_proof) = match layouts[i] {
            TextLayout::Single(p) => (Some(p), None, None, None),
            TextLayout::Columns(p) => (None, Some(p), None, None),
            TextLayout::Paragraphs(_) => (None, None, Some(layout.whole), Some(layout.span_proof)),
            TextLayout::Custom(_) => (None, None, None, None),
        };
        println!("layout-query|{}|{}|{}|{}|{}|{}|{}", layout_names[i],
            single.is_some() as u8, columns.is_some() as u8,
            content_key.is_some() as u8, content_key.unwrap_or(0),
            span_proof.is_some() as u8, span_proof.unwrap_or(0));
    }
    let custom = CustomTextLayout {
        measured: MeasuredText { lines: Vec::new() },
        scale: 1.25, width: 30.0, full_width: 32.0, height: 40.0, lease: 1,
    };
    println!("custom-layout|{}|{}|{}|{}|{}|{}",
        custom.measured.lines.len(), custom.scale.to_bits(), custom.width.to_bits(),
        custom.full_width.to_bits(), custom.height.to_bits(), custom.lease);
    println!("range-types|3|5|{}|{}", (-2.0f32).to_bits(), 6.5f32.to_bits());

    let keep = [Keep::Cached, Keep::Owned, Keep::Secret];
    let keep_names = ["Cached", "Owned", "Secret"];
    let ends = [LineEnd::SoftWrap, LineEnd::HardBreak, LineEnd::EndOfText];
    let end_names = ["SoftWrap", "HardBreak", "EndOfText"];
    let sides = [CaretSide::Upstream, CaretSide::Downstream];
    let side_names = ["Upstream", "Downstream"];
    for i in 0..3 {
        let keep_same = matches!((keep[i], keep[i]), (Keep::Cached, Keep::Cached) | (Keep::Owned, Keep::Owned) | (Keep::Secret, Keep::Secret));
        let end_same = matches!((ends[i], ends[i]), (LineEnd::SoftWrap, LineEnd::SoftWrap) | (LineEnd::HardBreak, LineEnd::HardBreak) | (LineEnd::EndOfText, LineEnd::EndOfText));
        println!("variant|{}|{}|{}|{}", keep_names[i], keep_same as u8, end_names[i], end_same as u8);
    }
    println!("side|{}|{}|{}|{}", side_names[0], side_names[1], matches!((sides[0], sides[1]), (CaretSide::Upstream, CaretSide::Downstream)) as u8, matches!((sides[1], sides[0]), (CaretSide::Downstream, CaretSide::Upstream)) as u8);

    let mut width_state = 0x9E37_79B9_7F4A_7C15;
    let mut top2 = Top2Width::default();
    for i in 0..1000 {
        let width = (next(&mut width_state) % 65) as f32;
        top2.push(width);
        println!("top|{}|{}|{}|{}", i, top2.max.to_bits(), top2.second.to_bits(), top2.max_count);
    }

    let measured = MeasuredText {
        lines: vec![MeasuredLine {
            bytes: 2..7,
            end: LineEnd::SoftWrap,
            top: f32::from_bits(0x3f80_0000),
            height: f32::from_bits(0x4080_0000),
            baseline: f32::from_bits(0x4040_0000),
            advance: f32::from_bits(0x40a0_0000),
            full_advance: f32::from_bits(0x40e0_0000),
            clusters: vec![VisualCluster { bytes: 3..5, x: -2.0..6.5 }],
            carets: vec![
                CaretStop { byte: 3, side: CaretSide::Downstream, x: -2.0 },
                CaretStop { byte: 5, side: CaretSide::Upstream, x: 6.5 },
            ],
        }],
    };
    let line = &measured.lines[0];
    let line_end_name = match line.end {
        LineEnd::SoftWrap => "SoftWrap",
        LineEnd::HardBreak => "HardBreak",
        LineEnd::EndOfText => "EndOfText",
    };
    println!("measured|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}",
        measured.width().to_bits(), measured.full_width().to_bits(), measured.height().to_bits(),
        line.bytes.start, line.bytes.end, line_end_name,
        line.top.to_bits(), line.height.to_bits(), line.baseline.to_bits(),
        line.advance.to_bits(), line.full_advance.to_bits(),
        line.clusters[0].bytes.start, line.clusters[0].bytes.end,
        line.clusters[0].x.start.to_bits());
    println!("measured-tail|{}|{}|{}|{}|{}|{}|{}",
        line.clusters[0].x.end.to_bits(),
        line.carets[0].byte, matches!(line.carets[0].side, CaretSide::Downstream) as u8,
        line.carets[0].x.to_bits(),
        line.carets[1].byte, matches!(line.carets[1].side, CaretSide::Upstream) as u8,
        line.carets[1].x.to_bits());
    let empty_measured = MeasuredText { lines: Vec::new() };
    println!("measured-empty|{}|{}|{}|{}", empty_measured.lines.is_empty() as u8,
        empty_measured.width().to_bits(), empty_measured.full_width().to_bits(),
        empty_measured.height().to_bits());
    let clamped_measured = MeasuredText { lines: vec![
        MeasuredLine { bytes: 0..0, end: LineEnd::EndOfText, top: 2.0,
            height: -4.0, baseline: 0.0, advance: -1.0, full_advance: 7.0,
            clusters: Vec::new(), carets: Vec::new() },
        MeasuredLine { bytes: 0..0, end: LineEnd::EndOfText, top: f32::INFINITY,
            height: 3.0, baseline: 0.0, advance: f32::NAN, full_advance: f32::NAN,
            clusters: Vec::new(), carets: Vec::new() },
    ] };
    println!("measured-clamp|{}|{}|{}", clamped_measured.width().to_bits(),
        clamped_measured.full_width().to_bits(), clamped_measured.height().to_bits());

    let soft_lines = [(0, 3, false), (3, 6, false)];
    for at in [0, 3, 6] {
        for upstream in [false, true] {
            println!("cursor|soft|{}|{}|{}", at, upstream as u8, cursor_line(&soft_lines, at, upstream));
        }
    }
    let explicit_lines = [(0, 3, true), (3, 6, false)];
    println!("cursor|explicit|3|1|{}", cursor_line(&explicit_lines, 3, true));

    let direct_edit = EditSplice { prev_rev: 1, new_rev: 2, prev_hash: 10, new_hash: 20, at: 6, removed: 0, inserted: 6 };
    let direct = EditHint { rev: 2, text_hash: 20, preedit: false, prev_edit: None, last_edit: Some(direct_edit) };
    println!("edit|direct|{}", fmt_bounds(verified_edit_bounds(1, 10, 11, &direct, 17, "hello brave world")));
    let first = EditSplice { prev_rev: 1, new_rev: 2, prev_hash: 10, new_hash: 20, at: 1, removed: 1, inserted: 2 };
    let second = EditSplice { prev_rev: 2, new_rev: 3, prev_hash: 20, new_hash: 30, at: 8, removed: 1, inserted: 1 };
    let chained = EditHint { rev: 3, text_hash: 30, preedit: false, prev_edit: Some(first), last_edit: Some(second) };
    println!("edit|chained|{}", fmt_bounds(verified_edit_bounds(1, 10, 10, &chained, 11, "abcdefghijk")));
    let bad_hash = EditHint { rev: 2, text_hash: 21, preedit: false, prev_edit: None, last_edit: Some(direct_edit) };
    println!("edit|bad-hash|{}", fmt_bounds(verified_edit_bounds(1, 10, 11, &bad_hash, 17, "hello brave world")));
    let split = EditSplice { prev_rev: 1, new_rev: 2, prev_hash: 10, new_hash: 20, at: 1, removed: 1, inserted: 1 };
    let split_hint = EditHint { rev: 2, text_hash: 20, preedit: false, prev_edit: None, last_edit: Some(split) };
    println!("edit|utf8-boundary|{}", fmt_bounds(verified_edit_bounds(1, 10, 2, &split_hint, 2, "é")));

    let mut st = 0x9E37_79B9_7F4A_7C15;
    for i in 0..1000 {
        let a = (next(&mut st) % 12) as usize;
        let b = a + (next(&mut st) % 12 + 1) as usize;
        let iso_start = (next(&mut st) % 6) as u32;
        let iso_end = iso_start + (next(&mut st) % 5 + 1) as u32;
        let isolates = [(iso_start, iso_end)];
        let ranges: Vec<(u32, u32)> = (0..6).map(|_| ((next(&mut st) % 24) as u32, (next(&mut st) % 24) as u32)).collect();
        let spans: Vec<Span> = (0..5).map(|_| Span {
            start: (next(&mut st) % 24) as u32,
            end: (next(&mut st) % 24) as u32,
            italic: next(&mut st) & 1 != 0,
        }).collect();
        let mut pills = vec![Pill { start: a as u32 + iso_start, end: a as u32 + iso_end }];
        for _ in 0..4 {
            pills.push(Pill { start: b as u32 + 1, end: b as u32 + 2 });
        }
        let boxes: Vec<SpanBox> = (0..5).map(|_| SpanBox {
            start: (next(&mut st) % 24) as u32,
            end: (next(&mut st) % 24) as u32,
            pad_left: (next(&mut st) % 8) as f32,
            pad_right: (next(&mut st) % 8) as f32,
            open_start: false,
            open_end: false,
        }).collect();
        let no_wrap = no_wrap_ranges_in(&ranges, a, b, &isolates);
        let clipped_spans = spans_in(&spans, a, b, &isolates);
        let clipped_pills = pills_in(&pills, a, b, &isolates);
        let clipped_boxes = span_boxes_in(&boxes, a, b, &isolates);
        let span_text = clipped_spans.iter().map(|s| format!("{},{},{}", s.start, s.end, s.italic as u8)).collect::<Vec<_>>().join(";");
        let pill_text = clipped_pills.iter().map(|p| format!("{},{}", p.start, p.end)).collect::<Vec<_>>().join(";");
        let box_text = clipped_boxes.iter().map(|s| format!("{},{},{},{},{},{}", s.start, s.end, s.pad_left as i32, s.pad_right as i32, s.open_start as u8, s.open_end as u8)).collect::<Vec<_>>().join(";");
        println!("{i}|{}|{span_text}|{pill_text}|{box_text}", fmt_pairs(&no_wrap));
    }
}
