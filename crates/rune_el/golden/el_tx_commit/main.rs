// Golden printer for rune_el el/tx/commit (upstream rune-el el/tx/commit.rs).
// The Commit and MotionSource bodies below are copied verbatim from upstream. rune_motion is
// stubbed with the same field shapes and conversions; only the values the printer reads are used.
// Prints the same lines as el_tx_commit_golden.mojo.
#![allow(dead_code, unused)]

//! What a change does with motion: [`Commit`], from `Tx::instant`, `Tx::animated` and
//! `Tx::settle`, and the [`MotionSource`] its layout moves on.

use rune_motion::{Anim, Spring};

/// What a change does with motion, from `Tx::instant`, `Tx::animated` and `Tx::settle`, where
/// the last call in a handler wins. Two facts live in it so neither can disagree with the
/// other: whether this change's own layout applies at once, and whether it lands every running
/// track. `settle` then `animated` keeps the second without the first.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
#[doc(hidden)] pub enum Commit {
    /// Animate this change; motion an earlier change set going keeps running.
    #[default]
    Animate,
    /// Only the lack of an input cause made this commit instant. An explicit instant wins
    /// even over a request to animate a list's tail.
    Unprompted,
    /// Apply this change at once; motion an earlier change set going keeps running.
    Instant,
    /// Apply this change at once and land every running track, pinning stick-to-bottom viewports
    /// to their end (`Tx::settle` / `Runtime::settle_all`).
    Settle,
    /// Apply this change at once and land every running track without re-pinning scrolled-up
    /// stick-to-bottom viewports (a window uncovering, unhiding or restoring).
    SettleKeepScroll,
    /// Land every running track, and still animate this change's own layout: `settle` then
    /// `animated`.
    SettleAnimated,
}

impl Commit {
    #[doc(hidden)] pub fn trace_name(self, unprompted: bool) -> &'static str {
        match (self, unprompted) {
            (Self::Unprompted, _) | (Self::Animate, true) => "unprompted",
            (Self::Animate, false) => "animate",
            (Self::Instant, _) => "instant",
            (Self::Settle, _) => "settle",
            (Self::SettleKeepScroll, _) => "settle-keep-scroll",
            (Self::SettleAnimated, _) => "settle-animated",
        }
    }

    #[doc(hidden)] pub fn without_input(self) -> Self {
        if self == Self::Animate { Self::Unprompted } else { self.instant() }
    }

    /// The two facts as one intent.
    #[doc(hidden)] pub fn new(snaps: bool, lands: bool) -> Commit {
        match (snaps, lands) {
            (false, false) => Commit::Animate,
            (true, false) => Commit::Instant,
            (true, true) => Commit::Settle,
            (false, true) => Commit::SettleAnimated,
        }
    }

    /// This change's own layout applies at once instead of moving on its spring.
    #[doc(hidden)] pub fn snaps(self) -> bool {
        matches!(self, Commit::Unprompted | Commit::Instant | Commit::Settle | Commit::SettleKeepScroll)
    }

    /// This change lands every running track: growth, reveals and motion.
    #[doc(hidden)] pub fn lands(self) -> bool {
        matches!(self, Commit::Settle | Commit::SettleKeepScroll | Commit::SettleAnimated)
    }

    /// This change also re-pins stick-to-bottom viewports to their end (`Tx::settle` /
    /// `Runtime::settle_all`). A window reveal settle (`Commit::SettleKeepScroll`) lands motion
    /// without throwing away a reader's scrolled-up position.
    #[doc(hidden)] pub fn pins_bottom(self) -> bool {
        matches!(self, Commit::Settle | Commit::SettleAnimated)
    }

    /// Set or clear the snap, keeping whether running tracks land.
    #[doc(hidden)] pub fn snap(self, snaps: bool) -> Commit {
        if self == Commit::SettleKeepScroll && snaps {
            return Commit::SettleKeepScroll;
        }
        Commit::new(snaps, self.lands())
    }

    /// `Tx::instant`: this change applies at once.
    #[doc(hidden)] pub fn instant(self) -> Commit {
        self.snap(true)
    }

    /// `Tx::animated`: this change animates, while running tracks still land if they were asked
    /// to, and a later `instant` in the same change wins.
    #[doc(hidden)] pub fn animated(self) -> Commit {
        self.snap(false)
    }

    /// Two handlers' asks for one commit: either may snap, land, or pin stick-to-bottom viewports.
    #[doc(hidden)] pub fn merge(self, one: Commit) -> Commit {
        let snaps = self.snaps() || one.snaps();
        let lands = self.lands() || one.lands();
        let pins = self.pins_bottom() || one.pins_bottom();
        match (snaps, lands, pins) {
            (false, false, _) => Commit::Animate,
            (true, false, _) => Commit::Instant,
            (true, true, true) => Commit::Settle,
            (true, true, false) => Commit::SettleKeepScroll,
            (false, true, _) => Commit::SettleAnimated,
        }
    }
}

/// The motion a change's layout moves on: `Tx::motion`'s spring, or a whole curve from
/// `Tx::motion_curve`. Read as one source, so the curve and the spring stand-in that only
/// spring-taking motion uses can never disagree.
#[derive(Clone, Copy, Debug, PartialEq)]
#[doc(hidden)] pub enum MotionSource {
    /// A spring, as Rune's layout springs normally are.
    Spring(Spring),
    /// A curve, with the zero-bounce spring of its duration for what the layout moves but only
    /// takes a spring (matched flights). Scroll requests aren't one: they glide on the spring
    /// they name.
    Curve { anim: Anim, spring: Spring },
}

impl MotionSource {
    /// `Tx::motion_curve`'s source: the curve, and its stand-in spring.
    #[doc(hidden)] pub fn curve(anim: Anim) -> MotionSource {
        let spring = match anim.curve {
            rune_motion::Curve::Spring(s) => s,
            c => Spring::new(c.logical_duration().max(0.01), 0.0),
        };
        MotionSource::Curve { anim, spring }
    }

    /// The spring this change's layout moves on.
    #[doc(hidden)] pub fn spring(self) -> Spring {
        match self {
            MotionSource::Spring(spring) | MotionSource::Curve { spring, .. } => spring,
        }
    }

    /// The curve this change's layout moves on, for what draws progress rather than stepping a
    /// spring.
    #[doc(hidden)] pub fn anim(self) -> Anim {
        match self {
            MotionSource::Spring(spring) => spring.into(),
            MotionSource::Curve { anim, .. } => anim,
        }
    }
}

// Stub for rune_motion: Spring, Curve and Anim with the fields and conversions commit.rs reads.
mod rune_motion {
    #[derive(Clone, Copy, Debug, PartialEq)]
    pub struct Spring {
        pub duration: f32,
        pub bounce: f32,
    }

    impl Spring {
        pub fn new(duration: f32, bounce: f32) -> Self {
            Spring { duration, bounce }
        }
    }

    #[derive(Clone, Copy, Debug, PartialEq)]
    pub enum Curve {
        Spring(Spring),
        Linear(f32),
    }

    impl Curve {
        pub fn logical_duration(self) -> f32 {
            match self {
                Curve::Spring(s) => s.duration,
                Curve::Linear(d) => d,
            }
        }
    }

    #[derive(Clone, Copy, Debug, PartialEq)]
    pub struct Anim {
        pub curve: Curve,
    }

    impl From<Spring> for Anim {
        fn from(s: Spring) -> Anim {
            Anim { curve: Curve::Spring(s) }
        }
    }
}

// Printer. Commit labels: A Animate, U Unprompted, I Instant, S Settle, K SettleKeepScroll,
// L SettleAnimated. Floats are printed as thousandths, truncated toward zero.
fn lab(c: Commit) -> &'static str {
    match c {
        Commit::Animate => "A",
        Commit::Unprompted => "U",
        Commit::Instant => "I",
        Commit::Settle => "S",
        Commit::SettleKeepScroll => "K",
        Commit::SettleAnimated => "L",
    }
}

fn b(x: bool) -> u8 {
    x as u8
}

fn q(x: f32) -> i64 {
    (x * 1000.0) as i64
}

fn all() -> [Commit; 6] {
    [
        Commit::Animate,
        Commit::Unprompted,
        Commit::Instant,
        Commit::Settle,
        Commit::SettleKeepScroll,
        Commit::SettleAnimated,
    ]
}

fn main() {
    for a in all() {
        for u in [false, true] {
            println!("T {} {} {}", lab(a), b(u), a.trace_name(u));
        }
        println!("W {} {}", lab(a), lab(a.without_input()));
        println!("I {} {}", lab(a), lab(a.instant()));
        println!("N {} {}", lab(a), lab(a.animated()));
        println!("P {} {} {} {}", lab(a), b(a.snaps()), b(a.lands()), b(a.pins_bottom()));
        for s in [false, true] {
            println!("X {} {} {}", lab(a), b(s), lab(a.snap(s)));
        }
        for o in all() {
            println!("M {} {} {}", lab(a), lab(o), lab(a.merge(o)));
        }
    }
    for s in [false, true] {
        for l in [false, true] {
            println!("C {} {} {}", b(s), b(l), lab(Commit::new(s, l)));
        }
    }
    for (d, bo) in [(0.25f32, 0.0f32), (1.0, 0.5), (2.0, -0.5)] {
        let m = MotionSource::Spring(Spring::new(d, bo));
        println!("S {} {}", q(m.spring().duration), q(m.spring().bounce));
    }
    for d in [0.0f32, 0.001, 0.25, 3.0] {
        let m = MotionSource::curve(Anim { curve: rune_motion::Curve::Linear(d) });
        println!(
            "V {} {} {}",
            q(m.spring().duration),
            q(m.spring().bounce),
            q(m.anim().curve.logical_duration())
        );
    }
    let m = MotionSource::curve(Anim { curve: rune_motion::Curve::Spring(Spring::new(1.0, 0.5)) });
    println!("Vs {} {}", q(m.spring().duration), q(m.spring().bounce));
}
