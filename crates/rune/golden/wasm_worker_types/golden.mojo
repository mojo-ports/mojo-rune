# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/platform/web_math/wasm_worker.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the same lines as golden_rust.rs (WasmWorker shared types, H5)."""
from rune.platform.web_math.wasm_worker import (
    DEFAULT_FETCH_TIMEOUT_MS,
    DEFAULT_INIT_DEADLINE_MS,
    DEFAULT_MAX_BACKOFF_MS,
    DEFAULT_MAX_INPUT_BYTES,
    DEFAULT_MAX_OUTPUT_BYTES,
    DEFAULT_MAX_QUEUED,
    DEFAULT_MAX_WASM_BYTES,
    DEFAULT_REQUEST_DEADLINE_MS,
    MIN_WASM_BYTES,
    RW_ABI_EXPORT,
    RW_ABI_VERSION,
    WIRE_HEADER_BYTES,
    WIRE_VERSION,
    WasmWorkerConfig,
    WasmWorkerError,
    WasmWorkerExports,
    WasmWorkerStatus,
    WireError,
)


def main():
    print("const WIRE_VERSION = " + String(WIRE_VERSION))
    print("const WIRE_HEADER_BYTES = " + String(WIRE_HEADER_BYTES))
    print("const MIN_WASM_BYTES = " + String(MIN_WASM_BYTES))
    print("const RW_ABI_VERSION = " + String(RW_ABI_VERSION))
    print("const RW_ABI_EXPORT = " + String(RW_ABI_EXPORT))
    print("const DEFAULT_MAX_WASM_BYTES = " + String(DEFAULT_MAX_WASM_BYTES))
    print("const DEFAULT_MAX_INPUT_BYTES = " + String(DEFAULT_MAX_INPUT_BYTES))
    print("const DEFAULT_MAX_OUTPUT_BYTES = " + String(DEFAULT_MAX_OUTPUT_BYTES))
    print("const DEFAULT_MAX_QUEUED = " + String(DEFAULT_MAX_QUEUED))
    print("const DEFAULT_FETCH_TIMEOUT_MS = " + String(DEFAULT_FETCH_TIMEOUT_MS))
    print("const DEFAULT_INIT_DEADLINE_MS = " + String(DEFAULT_INIT_DEADLINE_MS))
    print("const DEFAULT_REQUEST_DEADLINE_MS = " + String(DEFAULT_REQUEST_DEADLINE_MS))
    print("const DEFAULT_MAX_BACKOFF_MS = " + String(DEFAULT_MAX_BACKOFF_MS))

    var wire = List[WireError]()
    wire.append(WireError.too_short())
    wire.append(WireError.bad_magic())
    wire.append(WireError.unsupported_version(2))
    wire.append(WireError.invalid_kind(9))
    wire.append(WireError.non_zero_reserved(0x00FF))
    wire.append(WireError.zero_request_id())
    wire.append(WireError.length_mismatch(10, 12))
    wire.append(WireError.input_too_large(100, 64))
    wire.append(WireError.output_too_large(300, 256))
    for e in wire:
        print("wire display: " + e.display())
        print("wire debug: " + e.debug_text())

    var errors = List[WasmWorkerError]()
    errors.append(WasmWorkerError.invalid_config("max_wasm_bytes out of valid range"))
    errors.append(WasmWorkerError.invalid_module("wasm module must not declare imports"))
    errors.append(WasmWorkerError.fetch_failed())
    errors.append(WasmWorkerError.integrity())
    errors.append(WasmWorkerError.input_too_large(70000, 65536))
    errors.append(WasmWorkerError.output_too_large(2000000, 1048576))
    errors.append(WasmWorkerError.queue_full(4))
    errors.append(WasmWorkerError.init_failed())
    errors.append(WasmWorkerError.init_timed_out())
    errors.append(WasmWorkerError.request_timed_out())
    errors.append(WasmWorkerError.worker_crashed())
    errors.append(WasmWorkerError.guest_failed())
    errors.append(WasmWorkerError.from_wire(WireError.length_mismatch(3, 5)))
    errors.append(WasmWorkerError.unsupported())
    errors.append(WasmWorkerError.disposed())
    for e in errors:
        print("error display: " + e.display())
        print("error debug: " + e.debug_text())

    for tag in range(9):
        print("status debug: " + WasmWorkerStatus(tag).debug_text())

    print("exports default: " + WasmWorkerExports.default().debug_text())
    print("exports math: " + WasmWorkerExports.math_compat().debug_text())

    print("config default: " + WasmWorkerConfig.default().debug_text())
    var digest = List[UInt8]()
    for i in range(32):
        digest.append(UInt8(i * 7))
    var config = (
        WasmWorkerConfig.default()
        .with_max_wasm_bytes(1024)
        .with_max_input_bytes(128)
        .with_max_output_bytes(256)
        .with_max_queued(4)
        .with_fetch_timeout_ms(1500)
        .with_init_deadline_ms(2500)
        .with_request_deadline_ms(75)
        .with_max_backoff_ms(900)
        .with_exports(WasmWorkerExports.math_compat())
        .blake3(digest^)
        .expected_size(512)
    )
    print("config built: " + config.debug_text())
