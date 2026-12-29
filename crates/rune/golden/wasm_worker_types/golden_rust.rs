// Rust printer for the WasmWorker shared types (step 129.6 part, H5). Compared line by line with golden.mojo.
// The upstream module is included by path, so only its types and constants are built.
#[path = "../../../../upstream/src/crates/rune/src/platform/web_math/wasm_worker.rs"]
#[allow(dead_code)]
mod wasm_worker;

use wasm_worker::{
    DEFAULT_FETCH_TIMEOUT_MS, DEFAULT_INIT_DEADLINE_MS, DEFAULT_MAX_BACKOFF_MS, DEFAULT_MAX_INPUT_BYTES,
    DEFAULT_MAX_OUTPUT_BYTES, DEFAULT_MAX_QUEUED, DEFAULT_MAX_WASM_BYTES, DEFAULT_REQUEST_DEADLINE_MS,
    MIN_WASM_BYTES, RW_ABI_EXPORT, RW_ABI_VERSION, WIRE_HEADER_BYTES, WIRE_VERSION, WasmWorkerConfig,
    WasmWorkerError, WasmWorkerExports, WasmWorkerStatus, WireError,
};

fn main() {
    println!("const WIRE_VERSION = {}", WIRE_VERSION);
    println!("const WIRE_HEADER_BYTES = {}", WIRE_HEADER_BYTES);
    println!("const MIN_WASM_BYTES = {}", MIN_WASM_BYTES);
    println!("const RW_ABI_VERSION = {}", RW_ABI_VERSION);
    println!("const RW_ABI_EXPORT = {}", RW_ABI_EXPORT);
    println!("const DEFAULT_MAX_WASM_BYTES = {}", DEFAULT_MAX_WASM_BYTES);
    println!("const DEFAULT_MAX_INPUT_BYTES = {}", DEFAULT_MAX_INPUT_BYTES);
    println!("const DEFAULT_MAX_OUTPUT_BYTES = {}", DEFAULT_MAX_OUTPUT_BYTES);
    println!("const DEFAULT_MAX_QUEUED = {}", DEFAULT_MAX_QUEUED);
    println!("const DEFAULT_FETCH_TIMEOUT_MS = {}", DEFAULT_FETCH_TIMEOUT_MS);
    println!("const DEFAULT_INIT_DEADLINE_MS = {}", DEFAULT_INIT_DEADLINE_MS);
    println!("const DEFAULT_REQUEST_DEADLINE_MS = {}", DEFAULT_REQUEST_DEADLINE_MS);
    println!("const DEFAULT_MAX_BACKOFF_MS = {}", DEFAULT_MAX_BACKOFF_MS);

    let wire = [
        WireError::TooShort,
        WireError::BadMagic,
        WireError::UnsupportedVersion(2),
        WireError::InvalidKind(9),
        WireError::NonZeroReserved(0x00ff),
        WireError::ZeroRequestId,
        WireError::LengthMismatch { declared: 10, actual: 12 },
        WireError::InputTooLarge { len: 100, max: 64 },
        WireError::OutputTooLarge { len: 300, max: 256 },
    ];
    for e in wire.iter() {
        println!("wire display: {}", e);
        println!("wire debug: {:?}", e);
    }

    let errors = [
        WasmWorkerError::InvalidConfig("max_wasm_bytes out of valid range"),
        WasmWorkerError::InvalidModule("wasm module must not declare imports"),
        WasmWorkerError::FetchFailed,
        WasmWorkerError::Integrity,
        WasmWorkerError::InputTooLarge { len: 70000, max: 65536 },
        WasmWorkerError::OutputTooLarge { len: 2000000, max: 1048576 },
        WasmWorkerError::QueueFull { capacity: 4 },
        WasmWorkerError::InitFailed,
        WasmWorkerError::InitTimedOut,
        WasmWorkerError::RequestTimedOut,
        WasmWorkerError::WorkerCrashed,
        WasmWorkerError::GuestFailed,
        WasmWorkerError::Wire(WireError::LengthMismatch { declared: 3, actual: 5 }),
        WasmWorkerError::Unsupported,
        WasmWorkerError::Disposed,
    ];
    for e in errors.iter() {
        println!("error display: {}", e);
        println!("error debug: {:?}", e);
    }

    let statuses = [
        WasmWorkerStatus::Unloaded,
        WasmWorkerStatus::Loading,
        WasmWorkerStatus::Idle,
        WasmWorkerStatus::Starting,
        WasmWorkerStatus::Ready,
        WasmWorkerStatus::Busy,
        WasmWorkerStatus::Backoff,
        WasmWorkerStatus::Failed,
        WasmWorkerStatus::Disposed,
    ];
    for s in statuses.iter() {
        println!("status debug: {:?}", s);
    }

    println!("exports default: {:?}", WasmWorkerExports::default());
    println!("exports math: {:?}", WasmWorkerExports::math_compat());

    println!("config default: {:?}", WasmWorkerConfig::default());
    let mut digest = [0u8; 32];
    for (i, b) in digest.iter_mut().enumerate() {
        *b = (i as u8) * 7;
    }
    let config = WasmWorkerConfig::default()
        .with_max_wasm_bytes(1024)
        .with_max_input_bytes(128)
        .with_max_output_bytes(256)
        .with_max_queued(4)
        .with_fetch_timeout_ms(1500)
        .with_init_deadline_ms(2500)
        .with_request_deadline_ms(75)
        .with_max_backoff_ms(900)
        .with_exports(WasmWorkerExports::math_compat())
        .blake3(digest)
        .expected_size(512);
    println!("config built: {:?}", config);
}
