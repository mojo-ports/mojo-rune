// Golden reference for crates/rune_knobs/lens.mojo (step 150.3).
// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/lens.rs
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
//
// lens.rs is pub(crate) and needs the whole rune facade, so this file copies its KnobsLens
// verbatim over minimal stand-ins (StateAccess = &mut dyn Any, handlers = Rc<dyn Fn>) and
// prints a trace of accessor calls, Rc counts and the Knobs fields each handler changes.
use std::any::Any;
use std::rc::Rc;

struct Tx;
struct Knobs { open: bool, hover: String, kbd: bool, width: f32, cursor: i64, edit: String }
struct Host { knobs: Knobs, lens_calls: usize }
type StateAccess<'a> = &'a mut dyn Any;
fn downcast<'a, S: 'static>(s: StateAccess<'a>) -> &'a mut S {
    s.downcast_mut::<S>().expect("handler registered for a different state type than the app's")
}

trait KnobsLensOps: 'static {
    fn assert_state(&self, state: &mut dyn Any);
    fn get_mut<'a>(&self, state: StateAccess<'a>) -> &'a mut Knobs;
}
struct TypedKnobsLens<S: 'static>(fn(&mut S) -> &mut Knobs);
impl<S: 'static> KnobsLensOps for TypedKnobsLens<S> {
    fn assert_state(&self, state: &mut dyn Any) { downcast::<S>(state); }
    fn get_mut<'a>(&self, state: StateAccess<'a>) -> &'a mut Knobs { (self.0)(downcast::<S>(state)) }
}
#[derive(Clone)]
struct KnobsLens(Rc<dyn KnobsLensOps>);
type TxHandler = Rc<dyn Fn(&mut dyn Any, &mut Tx)>;
type BoolHandler = Rc<dyn Fn(&mut dyn Any, bool, &mut Tx)>;
type KeyHandler = Rc<dyn Fn(&mut dyn Any, &str, &mut Tx) -> bool>;
type DragHandler = Rc<dyn Fn(&mut dyn Any, &mut f32, &mut Tx)>;
type PointerHandler = Rc<dyn Fn(&mut dyn Any, f32, &mut Tx)>;
type EditLens = Rc<dyn for<'a> Fn(&'a mut dyn Any) -> &'a mut String>;
impl KnobsLens {
    fn new<S: 'static>(lens: fn(&mut S) -> &mut Knobs) -> Self { KnobsLens(Rc::new(TypedKnobsLens(lens))) }
    fn assert_state(&self, s: &mut dyn Any) { self.0.assert_state(s) }
    fn get_mut<'a>(&self, s: StateAccess<'a>) -> &'a mut Knobs { self.0.get_mut(s) }
    fn press(&self, f: impl Fn(&mut Knobs, &mut Tx) + 'static) -> TxHandler {
        let lens = self.clone(); Rc::new(move |s, tx| f(lens.get_mut(s), tx))
    }
    fn hover(&self, f: impl Fn(&mut Knobs, bool, &mut Tx) + 'static) -> BoolHandler {
        let lens = self.clone(); Rc::new(move |s, b, tx| f(lens.get_mut(s), b, tx))
    }
    fn key(&self, f: impl Fn(&mut Knobs, &str, &mut Tx) -> bool + 'static) -> KeyHandler {
        let lens = self.clone(); Rc::new(move |s, ev, tx| f(lens.get_mut(s), ev, tx))
    }
    fn drag(&self, f: impl Fn(&mut Knobs, &mut f32, &mut Tx) + 'static) -> DragHandler {
        let lens = self.clone(); Rc::new(move |s, d, tx| f(lens.get_mut(s), d, tx))
    }
    fn pointer(&self, f: impl Fn(&mut Knobs, f32, &mut Tx) + 'static) -> PointerHandler {
        let lens = self.clone(); Rc::new(move |s, x, tx| f(lens.get_mut(s), x, tx))
    }
    fn edit(&self, f: fn(&mut Knobs) -> &mut String) -> EditLens {
        let lens = self.clone(); Rc::new(move |s| f(lens.get_mut(s)))
    }
}

fn counted_lens(s: &mut Host) -> &mut Knobs { s.lens_calls += 1; &mut s.knobs }

fn main() {
    let mut h = Host { knobs: Knobs { open: false, hover: String::new(), kbd: false, width: 0.0, cursor: 0, edit: String::new() }, lens_calls: 0 };
    let mut tx = Tx;
    let lens = KnobsLens::new::<Host>(counted_lens);
    println!("rc {}", Rc::strong_count(&lens.0));
    lens.assert_state(&mut h);
    println!("assert_state calls {}", h.lens_calls);
    lens.get_mut(&mut h).open = false;
    println!("get_mut calls {}", h.lens_calls);
    let press = lens.press(|k, _| k.open = true);
    let hover = lens.hover(|k, inside, _| k.hover = if inside { "in".into() } else { "out".into() });
    let key = lens.key(|k, _, _| { k.kbd = true; true });
    let drag = lens.drag(|k, d, _| { k.width = *d; *d = 7.0; });
    let pointer = lens.pointer(|k, x, _| k.cursor = x as i64);
    let edit = lens.edit(|k| &mut k.edit);
    println!("rc {}", Rc::strong_count(&lens.0));
    press(&mut h, &mut tx);
    println!("press open {} calls {}", h.knobs.open, h.lens_calls);
    hover(&mut h, true, &mut tx);
    println!("hover {} calls {}", h.knobs.hover, h.lens_calls);
    hover(&mut h, false, &mut tx);
    println!("hover {} calls {}", h.knobs.hover, h.lens_calls);
    let used = key(&mut h, "x", &mut tx);
    println!("key {} kbd {} calls {}", used, h.knobs.kbd, h.lens_calls);
    let mut d = 30.0f32;
    drag(&mut h, &mut d, &mut tx);
    println!("drag width {} data {} calls {}", h.knobs.width, d, h.lens_calls);
    pointer(&mut h, 12.0, &mut tx);
    println!("pointer cursor {} calls {}", h.knobs.cursor, h.lens_calls);
    *edit(&mut h) = "gap".to_string();
    println!("edit {} calls {}", h.knobs.edit, h.lens_calls);
    drop((press, hover, key, drag, pointer, edit));
    println!("rc {}", Rc::strong_count(&lens.0));
}
