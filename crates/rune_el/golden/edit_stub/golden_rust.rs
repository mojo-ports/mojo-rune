// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/edit_stub/mod.rs, types.rs, text_edit.rs
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Golden printer for the edit_stub public API: the same lines as golden.mojo, calling rune-el directly.
// Each line of the cases file is one call; strings are hex (UTF-8), "-" is the empty string and "~" is None.
use std::io::Read;

use rune_core::keys::KeySide;
use rune_el::edit::{
    Caret, DirChord, DisplayMap, EditOutcome, HtmlImage, HtmlPill, InputBudget, LengthUnit, Mark,
    QuoteStyle, RichStyle, TextEdit, TextReplacement, TextSubstitutions, Modifier,
    IMAGE_FALLBACK_LABEL,
};
use rune_el::edit::{step_dir_chord};
use rune_core::color::Color;
use rune_text_types::Flow;

fn hexs(s: &str) -> String {
    if s.is_empty() {
        return "-".to_string();
    }
    s.bytes().map(|b| format!("{:02x}", b)).collect()
}

fn opt_s(s: Option<&str>) -> String {
    match s {
        Some(v) => hexs(v),
        None => "~".to_string(),
    }
}

fn bits(v: f32) -> String {
    format!("{:08x}", v.to_bits())
}

fn color(c: Color) -> String {
    format!("{},{},{},{}", bits(c.r), bits(c.g), bits(c.b), bits(c.a))
}

fn b(v: bool) -> &'static str {
    if v { "1" } else { "0" }
}

fn decode(tok: &str) -> String {
    if tok == "-" {
        return String::new();
    }
    let raw: Vec<u8> = (0..tok.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&tok[i..i + 2], 16).unwrap())
        .collect();
    String::from_utf8(raw).unwrap()
}

fn decode_opt(tok: &str) -> Option<String> {
    if tok == "~" { None } else { Some(decode(tok)) }
}

fn masking_name(e: &TextEdit) -> &'static str {
    let m = format!("{:?}", e.masking());
    if m == "Plain" {
        "plain"
    } else if m == "Shown" {
        "shown"
    } else if m == "Hidden { multiline: false }" {
        "hidden_single"
    } else {
        "hidden_multi"
    }
}

fn edit_line(args: &[&str]) -> String {
    let text = decode(args[1]);
    let secure = args[2] == "1";
    let revealed = args[3] == "1";
    let line = args[4].parse::<i64>().unwrap();
    let anchor: usize = args[5].parse().unwrap();
    let focus: usize = args[6].parse().unwrap();
    let action = args[7];
    let arg2 = decode(args[8]);
    let mut e = TextEdit::new(text).secure();
    e.set_secure(secure);
    e.set_revealed(revealed);
    if line >= 0 {
        e.set_single_line(line == 1);
    }
    e.set_selection(anchor, focus);
    let mut outcome = String::from("-");
    match action {
        "1" => e.conceal(),
        "2" => e.replace_text(arg2),
        "3" => e.clear(),
        "4" => {
            let o: EditOutcome = e.paste(&arg2);
            outcome = format!(
                "{},{},{}",
                b(o.submit),
                opt_s(o.copy.as_deref()),
                b(o.blur)
            );
        }
        _ => {}
    }
    let (ra, rb) = e.range();
    let (c_a, c_f) = (e.carets()[0].anchor, e.carets()[0].focus);
    format!(
        "masking={} masked={} single={} secure={} revealed={} hidden_ml={} range={},{} sel={} display={} plain={} pristine={} any_sel={} is_plain={} direct={} composing={} history={} rev={} carets={} first={},{} outcome={}",
        masking_name(&e),
        b(e.is_masked()),
        b(e.is_single_line()),
        b(e.is_secure()),
        b(e.is_revealed()),
        b(e.is_hidden_multiline()),
        ra,
        rb,
        hexs(e.selected()),
        hexs(&e.display().0),
        hexs(&e.display_plain()),
        b(e.is_pristine()),
        b(e.has_any_selection()),
        b(e.is_plain()),
        b(e.is_direct_display()),
        b(e.is_composing()),
        b(e.has_history()),
        e.content_revision(),
        e.carets().len(),
        c_a,
        c_f,
        outcome
    )
}

fn budget_line(args: &[&str]) -> String {
    let max: usize = args[2].parse().unwrap();
    let text = decode(args[3]);
    let budget = match args[1] {
        "chars" => InputBudget::chars(max),
        "utf16" => InputBudget::utf16(max),
        _ => InputBudget::utf16_user(max),
    };
    let unit = match budget.unit() {
        LengthUnit::Chars => "chars",
        LengthUnit::Utf16 => "utf16",
    };
    let scope = match budget.scope() {
        rune_el::edit::BudgetScope::AllEdits => "all",
        rune_el::edit::BudgetScope::UserInputOnly => "user",
    };
    format!("max={} unit={} scope={} measure={}", budget.max(), unit, scope, budget.measure(&text))
}

fn caret_line(args: &[&str]) -> String {
    let a: usize = args[1].parse().unwrap();
    let f: usize = args[2].parse().unwrap();
    let at: usize = args[3].parse().unwrap();
    let s = Caret::selection(a, f);
    let c = Caret::caret(at);
    let (sa, sb) = s.range();
    let (ca, cb) = c.range();
    format!(
        "sel_range={},{} sel_empty={} caret_range={},{} caret_empty={}",
        sa,
        sb,
        b(s.is_empty()),
        ca,
        cb,
        b(c.is_empty())
    )
}

fn dmap_line(args: &[&str]) -> String {
    let len: usize = args[1].parse().unwrap();
    let start: usize = args[2].parse().unwrap();
    let end: usize = args[3].parse().unwrap();
    let m = DisplayMap::identity(len);
    let pairs: Vec<String> = m.map_range(start, end).iter().map(|(a, b)| format!("{}:{}", a, b)).collect();
    let pairs = if pairs.is_empty() { "-".to_string() } else { pairs.join("|") };
    format!(
        "model_len={} display_len={} identity={} spans={} m2d={} d2m={} repl={} map={}",
        m.model_len(),
        m.display_len(),
        b(m.is_identity()),
        m.spans().len(),
        m.model_to_display(start),
        m.display_to_model(start),
        "~",
        pairs
    )
}

fn quote_line(args: &[&str]) -> String {
    let q = QuoteStyle::from_quad([decode(args[1]), decode(args[2]), decode(args[3]), decode(args[4])]);
    format!(
        "do={} dc={} so={} sc={} dq_open={} dq_close={} sq_open={} sq_close={}",
        hexs(&q.double_open),
        hexs(&q.double_close),
        hexs(&q.single_open),
        hexs(&q.single_close),
        hexs(q.double_quote(true)),
        hexs(q.double_quote(false)),
        hexs(q.single_quote(true)),
        hexs(q.single_quote(false))
    )
}

fn subst_line(args: &[&str]) -> String {
    let bits: u32 = args[1].parse().unwrap();
    let s = TextSubstitutions::NONE
        .with_smart_quotes(bits & 1 != 0)
        .with_smart_dashes(bits & 2 != 0)
        .with_text_replacement(bits & 4 != 0)
        .with_smart_period(bits & 8 != 0);
    format!(
        "quotes={} dashes={} repl={} period={} any={}",
        b(s.smart_quotes),
        b(s.smart_dashes),
        b(s.text_replacement),
        b(s.smart_period),
        b(s.any())
    )
}

fn mark_line(args: &[&str]) -> String {
    let kind: u32 = args[1].parse().unwrap();
    let payload = decode(args[2]);
    let m = match kind {
        0 => Mark::Bold,
        1 => Mark::Italic,
        2 => Mark::Underline,
        3 => Mark::Strike,
        4 => Mark::Code,
        5 => Mark::Link(payload),
        6 => Mark::Pill(payload),
        _ => Mark::Color(payload),
    };
    let same = [
        Mark::Bold,
        Mark::Italic,
        Mark::Underline,
        Mark::Strike,
        Mark::Code,
        Mark::Link(String::new()),
        Mark::Pill(String::new()),
        Mark::Color(String::new()),
    ]
    .iter()
    .map(|x| b(m.same_kind(x)))
    .collect::<Vec<_>>()
    .concat();
    format!(
        "link={} pill={} color={} same={}",
        opt_s(m.link_url()),
        opt_s(m.pill_id()),
        opt_s(m.color_hex()),
        same
    )
}

fn rich_line() -> String {
    let s = RichStyle::default();
    format!(
        "code_fg={} code_bg={} code_block_bg={} link={} quote_bar={} marker={}",
        match s.code_fg {
            Some(c) => color(c),
            None => "~".to_string(),
        },
        color(s.code_bg),
        color(s.code_block_bg),
        color(s.link),
        color(s.quote_bar),
        match s.marker {
            Some(c) => color(c),
            None => "~".to_string(),
        }
    )
}

fn dir_line(args: &[&str]) -> String {
    let state = match args[1] {
        "idle" => DirChord::Idle,
        "ctrl" => DirChord::Ctrl,
        "armed_left" => DirChord::Armed(KeySide::Left),
        _ => DirChord::Armed(KeySide::Right),
    };
    let modifier = match args[2] {
        "ShiftLeft" => Modifier::ShiftLeft,
        "ShiftRight" => Modifier::ShiftRight,
        "ControlLeft" => Modifier::ControlLeft,
        "ControlRight" => Modifier::ControlRight,
        _ => Modifier::AltLeft,
    };
    let (next, flow) = step_dir_chord(state, modifier, args[3] == "1", args[4] == "1", args[5] == "1");
    let st = match next {
        DirChord::Idle => "idle".to_string(),
        DirChord::Ctrl => "ctrl".to_string(),
        DirChord::Armed(KeySide::Left) => "armed_left".to_string(),
        DirChord::Armed(KeySide::Right) => "armed_right".to_string(),
    };
    let fl = match flow {
        None => "~",
        Some(Flow::Ltr) => "ltr",
        Some(Flow::Rtl) => "rtl",
    };
    format!("state={} flow={}", st, fl)
}

fn defaults_line(args: &[&str]) -> String {
    let e = TextEdit::new(decode(args[1]));
    format!(
        "composing={} preedit={} history={} hist_cap={} hist_len={},{} rev={} model_id={} any_subst={} repl={} quote={} line_home_end={} newline={} forced_dir={} extra_carets={} concealed={} has_repl={} display_transforms={} rich={} soft_breaks={} byte_order={} extra_caret_sel={} direct={}",
        b(e.is_composing()),
        opt_s(e.preedit().map(|(t, _)| t)),
        b(e.has_history()),
        e.history_capacity(),
        e.history_len().0,
        e.history_len().1,
        e.content_revision(),
        e.model_id(),
        b(e.substitutions().any()),
        e.text_replacements().len(),
        b(e.quote_style().is_some()),
        b(e.line_home_end()),
        b(e.return_inserts_newline()),
        b(e.forced_dir().is_some()),
        b(e.has_extra_carets()),
        b(e.has_concealed()),
        b(e.has_replacements()),
        b(e.has_display_transforms()),
        b(e.is_rich()),
        e.soft_breaks().len(),
        b(e.is_byte_order()),
        b(e.has_any_selection()),
        b(e.is_direct_display())
    )
}

fn main() {
    let path = std::env::args().nth(1).expect("cases path");
    let mut text = String::new();
    std::fs::File::open(&path).unwrap().read_to_string(&mut text).unwrap();
    for line in text.lines() {
        let args: Vec<&str> = line.split(' ').collect();
        let out = match args[0] {
            "edit" => edit_line(&args),
            "budget" => budget_line(&args),
            "units" => {
                let t = decode(args[1]);
                format!("chars={} utf16={}", LengthUnit::Chars.measure(&t), LengthUnit::Utf16.measure(&t))
            }
            "capacity" => {
                let len: usize = args[1].parse().unwrap();
                format!("cap={}", TextEdit::editing_capacity(len))
            }
            "caret" => caret_line(&args),
            "dmap" => dmap_line(&args),
            "quote" => quote_line(&args),
            "quote_default" => {
                let q = QuoteStyle::default();
                format!("do={} dc={} so={} sc={}", hexs(&q.double_open), hexs(&q.double_close), hexs(&q.single_open), hexs(&q.single_close))
            }
            "subst" => subst_line(&args),
            "repl" => {
                let r = TextReplacement::new(decode(args[1]), decode(args[2]));
                format!("replace={} with={}", hexs(&r.replace), hexs(&r.with))
            }
            "pillnew" => {
                let p = HtmlPill::new(decode(args[1]), decode(args[2]));
                format!("id={} label={}", hexs(p.id()), hexs(p.label()))
            }
            "pill" => {
                let p = HtmlPill::from_alt(decode(args[1]), decode_opt(args[2]).as_deref());
                format!("id={} label={}", hexs(p.id()), hexs(p.label()))
            }
            "himg" => {
                let mut h = HtmlImage::new(decode(args[1]));
                if let Some(alt) = decode_opt(args[2]) {
                    h = h.alt(alt);
                }
                let label = decode(args[3]);
                let h = h.pill_alt(&label);
                format!("src={} alt={}", hexs(h.src()), opt_s(h.alt_text()))
            }
            "mark" => mark_line(&args),
            "rich" => rich_line(),
            "dirchord" => dir_line(&args),
            "defaults" => defaults_line(&args),
            "fallback" => format!("label={}", hexs(IMAGE_FALLBACK_LABEL)),
            other => panic!("unknown op {}", other),
        };
        println!("{}", out);
    }
}
