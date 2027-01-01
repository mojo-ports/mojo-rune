// Golden printer for rune_el el/tx wakes (upstream rune-el).
// Bodies are copied verbatim from upstream with their line numbers, except for the Tx fields the
// wake code reads: `Tx` here holds only clock, wakes and cold (keyed_wakes, wall_wakes).
// Prints the same lines as el_tx_golden.mojo; floats are printed as their u64 bit patterns.
#![allow(dead_code, unused)]

use std::time::Duration;

// wake.rs 5
const MAX_WAKE_SECS: f64 = 31_536_000.0;

// wake.rs 15-27
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct WakeKey(u64);

impl WakeKey {
    pub const fn new(id: u64) -> Self {
        Self(id)
    }

    pub const fn raw(self) -> u64 {
        self.0
    }
}

// wake.rs 31-43
#[derive(Clone, Copy, Debug, PartialEq)]
#[doc(hidden)]
pub enum KeyedWakeOp {
    At(f64),
    After(std::time::Duration),
    AtWall(i128),
    Cancel,
}

// wake.rs 45-49
#[derive(Clone, Copy, Debug, PartialEq)]
#[doc(hidden)]
pub struct KeyedWake {
    pub key: WakeKey,
    #[doc(hidden)]
    pub op: KeyedWakeOp,
}

// wake.rs 60-74
#[inline]
#[doc(hidden)]
pub fn normalize_wake_deadline(due: f64, clock: f64) -> Option<f64> {
    if !due.is_finite() {
        return None;
    }
    if due <= 0.0 {
        return Some(0.0);
    }
    let base = if clock.is_finite() { clock.max(0.0) } else { 0.0 };
    if std::time::Duration::try_from_secs_f64(due).is_ok()
        && std::time::Duration::try_from_secs_f64((due - base).max(0.0)).is_ok()
    {
        Some(due)
    } else {
        Some(base + MAX_WAKE_SECS)
    }
}

// Tx fields used by the wake code (tx.rs, tx/cold.rs). Only the wake state is modelled.
#[derive(Default)]
pub struct TxCold {
    pub keyed_wakes: Vec<KeyedWake>,
    pub wall_wakes: Vec<i128>,
}

#[derive(Default)]
pub struct Tx {
    pub clock: f64,
    pub wakes: Vec<Duration>,
    pub cold: Option<Box<TxCold>>,
}

impl Tx {
    // tx.rs 569-572
    #[doc(hidden)]
    pub fn wake_delay(due: f64, clock: f64) -> Option<std::time::Duration> {
        if !due.is_finite() { return None; }
        Some(std::time::Duration::try_from_secs_f64((due - clock).max(0.0)).unwrap_or(std::time::Duration::from_secs(31_536_000)))
    }

    // tx.rs 224-226
    #[doc(hidden)]
    pub fn cold(&self) -> Option<&TxCold> {
        self.cold.as_deref()
    }

    // tx.rs 229-231
    #[doc(hidden)]
    pub fn cold_mut(&mut self) -> &mut TxCold {
        self.cold.get_or_insert_with(Box::default)
    }

    // tx.rs 579-586
    pub fn wake_at(&mut self, due: f64) {
        let Some(wake) = Tx::wake_delay(due, self.clock) else { return };
        self.wakes.push(wake);
    }

    // cold/custom.rs 120-126
    #[doc(hidden)]
    pub fn set_keyed_wake(cold: &mut TxCold, key: WakeKey, op: KeyedWakeOp) {
        if let Some(entry) = cold.keyed_wakes.iter_mut().find(|entry| entry.key == key) {
            entry.op = op;
        } else {
            cold.keyed_wakes.push(KeyedWake { key, op });
        }
    }

    // wake.rs 89-107 (the #[cfg(feature = "frame-profile")] lines are dropped)
    pub fn wake_at_key(&mut self, key: WakeKey, due: f64) {
        match normalize_wake_deadline(due, self.clock) {
            Some(deadline) => {
                let cold = self.cold_mut();
                Tx::set_keyed_wake(cold, key, KeyedWakeOp::At(deadline));
            }
            None => self.cancel_wake(key),
        }
    }

    // wake.rs 109-112
    pub fn wake_after_key(&mut self, key: WakeKey, duration: std::time::Duration) {
        let cold = self.cold_mut();
        Tx::set_keyed_wake(cold, key, KeyedWakeOp::After(duration));
    }

    // wake.rs 159-161
    pub fn cancel_wake(&mut self, key: WakeKey) {
        let cold = self.cold_mut();
        Tx::set_keyed_wake(cold, key, KeyedWakeOp::Cancel);
    }

    // wake.rs 174-187 (wall_ns is passed as 0 and wall_wakes stays empty in this golden)
    #[doc(hidden)] pub fn has_immediate_wake_at(&self, clock: f64, wall_ns: i128) -> bool {
        self.wakes.iter().any(std::time::Duration::is_zero)
            || self.cold().is_some_and(|cold| {
                cold.wall_wakes.iter().any(|&due_ns| due_ns <= wall_ns)
                    || cold.keyed_wakes.iter().any(|w| match w.op {
                        KeyedWakeOp::After(d) => d.is_zero(),
                        KeyedWakeOp::At(due) => due <= clock,
                        KeyedWakeOp::AtWall(due_ns) => due_ns <= wall_ns,
                        KeyedWakeOp::Cancel => false,
                    })
            })
    }

    // wake.rs 259-268
    pub fn has_arming_wakes(&self) -> bool {
        !self.wakes.is_empty()
            || self.cold().is_some_and(|cold| {
                !cold.wall_wakes.is_empty()
                    || cold
                        .keyed_wakes
                        .iter()
                        .any(|w| !matches!(w.op, KeyedWakeOp::Cancel))
            })
    }
}

// ---- golden inputs (identical generator in el_tx_golden.mojo) ----

struct Lcg(u64);

impl Lcg {
    fn nxt(&mut self) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        self.0
    }
}

const TWO64: f64 = 18446744073709551616.0;

fn due_value(r: u64) -> f64 {
    let kind = r % 12;
    match kind {
        0 => f64::INFINITY,
        1 => f64::NEG_INFINITY,
        2 => f64::NAN,
        3 => -0.0,
        4 => 0.0,
        5 => TWO64,
        6 => 18446744073709549568.0,
        7 => 1.0e300,
        8 => 31536000.0,
        9 => 10000000000.0,
        _ => {
            let k = (r / 12) % (1u64 << 40);
            (k as f64 - (1u64 << 38) as f64) / 8.0
        }
    }
}

fn clock_value(r: u64) -> f64 {
    match r % 9 {
        0 => 0.0,
        1 => 1.5,
        2 => -3.0,
        3 => 5.0,
        4 => f64::INFINITY,
        5 => f64::NAN,
        6 => 1.0e300,
        7 => 18446744073709549568.0,
        _ => 31536000.0,
    }
}

fn after_value(r: u64) -> f64 {
    let k = (r / 15) % (1u64 << 20);
    k as f64 / 8.0
}

fn bits(x: f64) -> u64 {
    x.to_bits()
}

fn opt_bits(x: Option<f64>) -> String {
    match x {
        None => "none".to_string(),
        Some(v) => format!("{}", bits(v)),
    }
}

fn entries(tx: &Tx) -> String {
    let mut out = Vec::new();
    if let Some(cold) = tx.cold() {
        for w in &cold.keyed_wakes {
            let op = match w.op {
                KeyedWakeOp::At(d) => format!("A{}", bits(d)),
                KeyedWakeOp::After(d) => format!("F{}", bits(d.as_secs_f64())),
                KeyedWakeOp::AtWall(_) => "W".to_string(),
                KeyedWakeOp::Cancel => "C".to_string(),
            };
            out.push(format!("{}:{}", w.key.raw(), op));
        }
    }
    out.join(",")
}

fn wakes(tx: &Tx) -> String {
    tx.wakes.iter().map(|d| format!("{}", bits(d.as_secs_f64()))).collect::<Vec<_>>().join(",")
}

fn main() {
    let mut rng = Lcg(12345);

    for i in 0..2000 {
        let clock = clock_value(rng.nxt());
        let due = due_value(rng.nxt());
        let mut tx = Tx { clock, ..Tx::default() };
        tx.wake_at(due);
        println!("W {} c={} d={} wakes=[{}]", i, bits(clock), bits(due), wakes(&tx));
    }

    for i in 0..2000 {
        let clock = clock_value(rng.nxt());
        let due = due_value(rng.nxt());
        let r = normalize_wake_deadline(due, clock);
        println!("N {} c={} d={} r={}", i, bits(clock), bits(due), opt_bits(r));
    }

    for i in 0..800 {
        let clock = clock_value(rng.nxt());
        let mut tx = Tx { clock, ..Tx::default() };
        let steps = 1 + rng.nxt() % 8;
        for _ in 0..steps {
            let r = rng.nxt();
            let key = WakeKey::new((r / 5) % 3);
            match r % 5 {
                0 => tx.wake_at_key(key, due_value(rng.nxt())),
                1 => tx.wake_after_key(key, Duration::from_secs_f64(after_value(rng.nxt()))),
                2 => tx.cancel_wake(key),
                3 => tx.wake_at(due_value(rng.nxt())),
                _ => {
                    let d = after_value(rng.nxt());
                    tx.wake_at_key(key, d);
                }
            }
        }
        let arm = tx.has_arming_wakes();
        let imm = tx.has_immediate_wake_at(clock, 0);
        println!(
            "K {} c={} keys=[{}] wakes=[{}] arm={} imm={}",
            i, bits(clock), entries(&tx), wakes(&tx), arm as u8, imm as u8
        );
    }
}
