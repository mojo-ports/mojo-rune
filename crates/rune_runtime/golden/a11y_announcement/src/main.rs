// Golden printer: drives upstream announcement.rs (Announcement) with a fixed LCG and a fake clock.
// The upstream file is included inside module `announcement`, with the crate-root items it names
// (`crate::LiveRegion`, `crate::time`, `rune_core::fx`, `rune_core::sort`, `rune_motion::NodeId`)
// stubbed here. run.sh writes the upstream file to RA_SRC with its leading `//!` turned into `//`.
#![allow(dead_code, unused)]

use std::cell::Cell;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LiveRegion {
    Off,
    Polite,
    Assertive,
}

pub mod time {
    use std::cell::Cell;
    use std::time::Duration;
    thread_local! { static CLOCK: Cell<u64> = const { Cell::new(0) }; }
    pub fn set(ms: u64) { CLOCK.with(|c| c.set(ms)); }
    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    pub struct Instant(u64);
    pub fn now() -> Instant { Instant(CLOCK.with(|c| c.get())) }
    impl Instant {
        pub fn elapsed(&self) -> Duration {
            Duration::from_millis(CLOCK.with(|c| c.get()) - self.0)
        }
    }
}

pub mod rune_motion {
    #[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
    pub struct NodeId(pub u64);
}

pub mod rune_core {
    pub mod fx {
        pub type FxHashMap<K, V> = std::collections::HashMap<K, V>;
    }
    pub mod sort {
        pub fn small_sort_unstable_by<T, F: FnMut(&T, &T) -> bool>(v: &mut Vec<T>, mut less: F) {
            v.sort_by(|a, b| {
                if less(a, b) {
                    std::cmp::Ordering::Less
                } else if less(b, a) {
                    std::cmp::Ordering::Greater
                } else {
                    std::cmp::Ordering::Equal
                }
            });
        }
    }
}

mod announcement {
    #![allow(unused_imports)]
    use super::*;
    include!(env!("RA_SRC"));

    // Read-only probe for the golden printer: the settled-region map size.
    impl Announcement {
        pub fn settled_len(&self) -> usize {
            self.settled_regions.len()
        }
    }
}

use announcement::Announcement;
use rune_motion::NodeId;

struct Rng(i64);
impl Rng {
    fn next(&mut self) -> i64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        self.0 >> 16
    }
}

const TEXTS: [&str; 6] = ["", " ", "a", "saved", "hello world", "x"];

fn how_str(h: LiveRegion) -> &'static str {
    match h {
        LiveRegion::Off => "Off",
        LiveRegion::Polite => "Polite",
        LiveRegion::Assertive => "Assertive",
    }
}

fn how_of(r: i64) -> LiveRegion {
    match r % 3 {
        0 => LiveRegion::Off,
        1 => LiveRegion::Polite,
        _ => LiveRegion::Assertive,
    }
}

fn words_str(a: &Announcement) -> String {
    match a.words() {
        None => "None".to_string(),
        Some((t, h)) => format!("Some({}|{})", t, how_str(h)),
    }
}

fn state_line(a: &Announcement) -> String {
    format!(
        "S said={} queued={} words={} settled={}",
        a.said(),
        a.has_queued(),
        words_str(a),
        a.settled_len(),
    )
}

fn main() {
    let mut rng = Rng(12345);
    let mut clock: u64 = 0;
    let mut a = Announcement::default();
    for op in 0..4000 {
        clock += (rng.next() % 700) as u64;
        time::set(clock);
        let kind = rng.next() % 10;
        let line = match kind {
            0 | 1 => {
                let text = TEXTS[(rng.next() % TEXTS.len() as i64) as usize];
                let how = how_of(rng.next());
                let consumer = rng.next() % 2 == 0;
                a.say(text.to_string(), how, consumer);
                format!("say {:?} {} {}", text, how_str(how), consumer)
            }
            2 => {
                a.mark_delivered();
                "delivered".to_string()
            }
            3 => {
                a.seal_frame();
                "seal".to_string()
            }
            4 => {
                let adv = a.advance_if_delivered();
                format!("advance {}", adv)
            }
            5 => {
                let items: Vec<String> = a
                    .take_all()
                    .into_iter()
                    .map(|(t, h)| format!("{}|{}", t, how_str(h)))
                    .collect();
                format!("take [{}]", items.join(", "))
            }
            6 => format!("recent {}", a.recent()),
            7 => {
                let id = (rng.next() % 300) as u64;
                let attempt = (rng.next() % 3) as u64;
                let text = TEXTS[(rng.next() % TEXTS.len() as i64) as usize];
                let how = how_of(rng.next());
                let initial = rng.next() % 4 == 0;
                let consumer = rng.next() % 2 == 0;
                a.begin_region_settle_pass();
                a.note_region_settle(NodeId(id), attempt, text, how, initial, consumer);
                format!("settle {} {} {:?} {} {} {}", id, attempt, text, how_str(how), initial, consumer)
            }
            8 => {
                let id = (rng.next() % 300) as u64;
                a.begin_region_settle_pass();
                a.touch_settled_region(NodeId(id));
                format!("touch {}", id)
            }
            _ => {
                a.prune_settled_regions();
                "prune".to_string()
            }
        };
        println!("{op} {line}");
        println!("{}", state_line(&a));
    }
}
