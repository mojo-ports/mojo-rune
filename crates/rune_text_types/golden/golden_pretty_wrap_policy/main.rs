use std::sync::atomic::{AtomicBool, Ordering};

static PRETTY: AtomicBool = AtomicBool::new(false);
fn set_pretty_wrap(on: bool) { PRETTY.store(on, Ordering::Relaxed); }
fn pretty_wrap() -> bool { PRETTY.load(Ordering::Relaxed) }

fn main() {
    println!("{}", pretty_wrap() as u8);
    set_pretty_wrap(true);
    println!("{}", pretty_wrap() as u8);
    set_pretty_wrap(true);
    println!("{}", pretty_wrap() as u8);
    set_pretty_wrap(false);
    println!("{}", pretty_wrap() as u8);
}
