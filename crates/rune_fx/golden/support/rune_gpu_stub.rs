// Scratch stand-in for the rune-gpu crate: only the `Limits` field that rune-fx's support.rs reads.
#[derive(Clone, Copy, Debug, Default)]
pub struct Limits {
    pub max_storage_buffers_per_shader_stage: u32,
}
