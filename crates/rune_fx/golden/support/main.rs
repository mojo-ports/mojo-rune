// Golden driver: runs the real upstream rune-fx support.rs (symlinked next to this file) over a stub rune-gpu.
// Prints one line per storage-buffer limit so the output can be compared with the Mojo driver.
#[path = "support.rs"]
mod support;

fn main() {
    for allowed in 0..=5u32 {
        let limits = rune_gpu::Limits { max_storage_buffers_per_shader_stage: allowed };
        match support::fx_support(&limits) {
            Ok(()) => println!("ok allowed={allowed}"),
            Err(e) => println!("err allowed={allowed} msg={e}"),
        }
    }
}
