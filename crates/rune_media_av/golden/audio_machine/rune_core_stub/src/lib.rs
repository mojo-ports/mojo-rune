// Stand-in for the rune-core items that upstream audio/machine.rs and audio/machine/rewind.rs
// import: `rune_core::time::Instant` (a plain nanosecond counter) and
// `rune_core::machine::Effects` (an ordered list). Behaviour matches the upstream types for the
// methods the machine calls.
#![allow(dead_code)]

pub mod time {
    use std::time::Duration;

    #[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
    pub struct Instant(pub u64);

    impl Instant {
        pub fn saturating_duration_since(self, earlier: Instant) -> Duration {
            Duration::from_nanos(self.0.saturating_sub(earlier.0))
        }
    }
}

pub mod machine {
    #[derive(Clone, Debug, PartialEq, Eq)]
    pub struct Effects<E>(pub Vec<E>);

    impl<E> Effects<E> {
        pub fn none() -> Self {
            Effects(Vec::new())
        }
        pub fn one(e: E) -> Self {
            Effects(vec![e])
        }
        pub fn two(a: E, b: E) -> Self {
            Effects(vec![a, b])
        }
        pub fn push(&mut self, e: E) {
            self.0.push(e);
        }
        pub fn is_empty(&self) -> bool {
            self.0.is_empty()
        }
    }
}
