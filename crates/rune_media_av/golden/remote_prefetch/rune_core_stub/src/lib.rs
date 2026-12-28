// Stand-in for the rune-core items that upstream remote/state.rs imports (Attempt, Seq, Instant,
// now). The semantics mirror rune-core: Seq issues 1, 2, 3, ... and Attempt is a fencing token.
pub mod machine {
    #[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
    pub struct Attempt(pub u32);

    #[derive(Clone, Debug, PartialEq, Eq, Default)]
    pub struct Seq(u32);

    impl Seq {
        pub fn next(&mut self) -> Attempt {
            self.0 = self.0.wrapping_add(1);
            Attempt(self.0)
        }
    }
}

pub mod time {
    pub use std::time::Instant;

    pub fn now() -> Instant {
        Instant::now()
    }
}
