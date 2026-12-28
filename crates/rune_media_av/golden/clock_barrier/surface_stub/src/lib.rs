// Golden stub: compiles upstream rune-media-surface clock/mod.rs and rational.rs unmodified (via
// #[path]) so rune-media-av's clock/mod.rs can name `rune_media_surface::clock` without building
// the rest of the GPU crate graph.
#[path = "../../../../../../upstream/src/crates/rune-media-surface/src/clock/mod.rs"]
pub mod clock;
