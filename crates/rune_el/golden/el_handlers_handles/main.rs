// Reference for crates/rune_el/el/help.mojo and crates/rune_el/el/handlers/handles.mojo (step 86.16).
// Logic copied from upstream/src/crates/rune-el/src/el/help.rs (help_words, TextHelp) and
// upstream/src/crates/rune-el/src/el/handlers/handles.rs (new/any and call). StateAccess is modelled as
// `&mut dyn Any`; a state type mismatch panics upstream and raises in the Mojo port (not traced here).
use std::any::Any;
use std::rc::Rc;

const HELP_KEY: char = '\u{1f}';
const HELP_ROW: char = '\u{1e}';

fn help_words(help: &str) -> String {
    if !help.contains([HELP_KEY, HELP_ROW]) {
        return help.to_string();
    }
    let mut out = String::with_capacity(help.len());
    for (ri, row) in help.split(HELP_ROW).enumerate() {
        if ri > 0 {
            out.push('\n');
        }
        let mut parts = row.split(HELP_KEY);
        let words = parts.next().unwrap_or_default();
        out.push_str(words);
        let mut wrote = !words.is_empty();
        for key in parts {
            if key.is_empty() {
                continue;
            }
            if wrote {
                out.push(' ');
            }
            out.push_str(key);
            wrote = true;
        }
    }
    out
}

#[derive(Clone, Debug, PartialEq)]
struct TextHelp {
    start: u32,
    end: u32,
    text: String,
    delay: Option<f64>,
}

impl TextHelp {
    fn new(range: std::ops::Range<usize>, text: &str) -> Self {
        Self {
            start: range.start.min(u32::MAX as usize) as u32,
            end: range.end.min(u32::MAX as usize) as u32,
            text: text.to_string(),
            delay: None,
        }
    }
    fn delay(mut self, secs: f64) -> Self {
        self.delay = Some(if secs.is_finite() && secs > 0.0 { secs } else { 0.0 });
        self
    }
}

#[derive(Default)]
struct Counter {
    n: i64,
    last_bool: bool,
    last_step: i32,
    last_value: f64,
}

#[derive(Default)]
struct Tx {
    _unused: u8,
}

struct Drag {
    data: f64,
}

struct KeyEvent {
    text: &'static str,
}

type TxFn = Rc<dyn Fn(&mut dyn Any, &mut Tx)>;
type BoolFn = Rc<dyn Fn(&mut dyn Any, bool, &mut Tx)>;
type StepFn = Rc<dyn Fn(&mut dyn Any, i32, &mut Tx)>;
type ValueFn = Rc<dyn Fn(&mut dyn Any, f64, &mut Tx)>;
type KeyFn = Rc<dyn Fn(&mut dyn Any, &KeyEvent, &mut Tx) -> bool>;
type DragFn = Rc<dyn Fn(&mut dyn Any, &mut Drag, &mut Tx)>;

fn tx_new<S: 'static>(f: impl Fn(&mut S, &mut Tx) + 'static) -> TxFn {
    Rc::new(move |s, tx| f(s.downcast_mut::<S>().expect("handler registered for a different state type"), tx))
}
fn tx_any(f: impl Fn(&mut Tx) + 'static) -> TxFn {
    Rc::new(move |_, tx| f(tx))
}
fn bool_new<S: 'static>(f: impl Fn(&mut S, bool, &mut Tx) + 'static) -> BoolFn {
    Rc::new(move |s, v, tx| f(s.downcast_mut::<S>().expect("handler registered for a different state type"), v, tx))
}
fn step_new<S: 'static>(f: impl Fn(&mut S, i32, &mut Tx) + 'static) -> StepFn {
    Rc::new(move |s, d, tx| f(s.downcast_mut::<S>().expect("handler registered for a different state type"), d, tx))
}
fn value_new<S: 'static>(f: impl Fn(&mut S, f64, &mut Tx) + 'static) -> ValueFn {
    Rc::new(move |s, v, tx| f(s.downcast_mut::<S>().expect("handler registered for a different state type"), v, tx))
}
fn key_new<S: 'static>(f: impl Fn(&mut S, &KeyEvent, &mut Tx) -> bool + 'static) -> KeyFn {
    Rc::new(move |s, e, tx| f(s.downcast_mut::<S>().expect("handler registered for a different state type"), e, tx))
}
fn drag_new<S: 'static>(f: impl Fn(&mut S, &mut Drag, &mut Tx) + 'static) -> DragFn {
    Rc::new(move |s, d, tx| f(s.downcast_mut::<S>().expect("handler registered for a different state type"), d, tx))
}

fn bump(c: &mut Counter, tx: &mut Tx) {
    let _ = tx;
    c.n += 1;
}
fn set_bool(c: &mut Counter, v: bool, tx: &mut Tx) {
    let _ = tx;
    c.last_bool = v;
}
fn set_step(c: &mut Counter, d: i32, tx: &mut Tx) {
    let _ = tx;
    c.last_step = d;
}
fn set_value(c: &mut Counter, v: f64, tx: &mut Tx) {
    let _ = tx;
    c.last_value = v;
}
fn consume_key(c: &mut Counter, e: &KeyEvent, tx: &mut Tx) -> bool {
    let _ = (c, e, tx);
    true
}
fn touch_drag(c: &mut Counter, d: &mut Drag, tx: &mut Tx) {
    let _ = (c, tx);
    d.data = 7.0;
}

fn show(s: &str) -> String {
    s.replace('\n', "\\n").replace('\u{1f}', "<K>").replace('\u{1e}', "<R>")
}

fn main() {
    let words = [
        "",
        "abc",
        "a\u{1f}b",
        "a\u{1f}\u{1f}b",
        "\u{1f}k1\u{1f}k2",
        "row1\u{1e}K\u{1f}x\u{1e}R3",
        "\u{1e}",
        "x\u{1e}",
        "\u{1f}",
        "a\u{1f}b\u{1f}c",
    ];
    for w in words {
        println!("words \"{}\" -> \"{}\"", show(w), show(&help_words(w)));
    }

    let tip = TextHelp::new(2..5, "tip");
    println!("tip {} {} {} none", tip.start, tip.end, tip.text);
    let neg = TextHelp::new(0..0, "").delay(-1.0);
    println!("neg {} {} {:?}", neg.start, neg.end, neg.delay);
    let fifteen = TextHelp::new(1..4, "x").delay(0.15);
    println!("fifteen {} {} {:?}", fifteen.start, fifteen.end, fifteen.delay);
    let inf = TextHelp::new(1..4, "x").delay(f64::INFINITY);
    println!("inf {:?}", inf.delay);
    let nan = TextHelp::new(1..4, "x").delay(f64::NAN);
    println!("nan {:?}", nan.delay);

    let mut st = Counter::default();
    let mut tx = Tx::default();
    let h = tx_new::<Counter>(bump);
    h(&mut st, &mut tx);
    println!("tx_new n={}", st.n);
    let h = tx_any(|_| {});
    h(&mut st, &mut tx);
    println!("tx_any n={}", st.n);
    let h = bool_new::<Counter>(set_bool);
    h(&mut st, true, &mut tx);
    println!("bool last={}", st.last_bool);
    let h = step_new::<Counter>(set_step);
    h(&mut st, -3, &mut tx);
    println!("step last={}", st.last_step);
    let h = value_new::<Counter>(set_value);
    h(&mut st, 2.5, &mut tx);
    println!("value last={:?}", st.last_value);
    let h = key_new::<Counter>(consume_key);
    let ev = KeyEvent { text: "x" };
    println!("key consumed={} text={}", h(&mut st, &ev, &mut tx), ev.text);
    let h = drag_new::<Counter>(touch_drag);
    let mut d = Drag { data: 1.0 };
    h(&mut st, &mut d, &mut tx);
    println!("drag data={:?}", d.data);
}
