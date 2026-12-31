// Stand-in for upstream audio/mod.rs: only the items audio/machine.rs imports via `super::`.
// run.sh copies this file to src/audio/mod.rs next to the unmodified upstream audio/types.rs,
// audio/machine.rs and audio/machine/rewind.rs.
pub mod machine;
pub mod types;

pub use crate::clock::AudioPosition;
pub use types::{AudioEvent, AudioOutputState};
