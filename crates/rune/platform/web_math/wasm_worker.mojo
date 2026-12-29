# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/platform/web_math/wasm_worker.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared types of the WasmWorker host: wire errors, limit config, export names, errors and status.

Deviations:
- Enums with data (`WireError`, `WasmWorkerError`) are structs with a kind tag. `WireError` keeps its
  payload in `a` and `b`. `WasmWorkerError` keeps a message in `msg` and a nested wire error in `wire`.
  Rust `Display` is `display()`, and derived `Debug` is `debug_text()`.
- The unit-only `WasmWorkerStatus` is a struct over an Int tag (`STATUS_*`).
- `Option<usize>` and `Option<[u8; 32]>` in `WasmWorkerConfig` are a flag plus a value. The digest is a
  `List[UInt8]`, and it must hold 32 bytes.
- Not in this file: the frame codecs, the `.wasm` validator, the URL check and the config validation. Those
  come with the rest of the module.
"""


comptime WIRE_MAGIC = "RW01"
comptime WIRE_VERSION = 1
comptime WIRE_HEADER_BYTES = 16
comptime MIN_WASM_BYTES = 8
comptime RW_ABI_EXPORT = "rw_abi"
comptime RW_ABI_VERSION = 1
comptime DEFAULT_MAX_WASM_BYTES = 4 * 1024 * 1024
comptime DEFAULT_MAX_INPUT_BYTES = 64 * 1024
comptime DEFAULT_MAX_OUTPUT_BYTES = 1024 * 1024
comptime DEFAULT_MAX_QUEUED = 64
comptime DEFAULT_FETCH_TIMEOUT_MS = 30000
comptime DEFAULT_INIT_DEADLINE_MS = 5000
comptime DEFAULT_REQUEST_DEADLINE_MS = 250
comptime DEFAULT_MAX_BACKOFF_MS = 8000

comptime WIRE_ERR_TOO_SHORT = 0
comptime WIRE_ERR_BAD_MAGIC = 1
comptime WIRE_ERR_UNSUPPORTED_VERSION = 2
comptime WIRE_ERR_INVALID_KIND = 3
comptime WIRE_ERR_NON_ZERO_RESERVED = 4
comptime WIRE_ERR_ZERO_REQUEST_ID = 5
comptime WIRE_ERR_LENGTH_MISMATCH = 6
comptime WIRE_ERR_INPUT_TOO_LARGE = 7
comptime WIRE_ERR_OUTPUT_TOO_LARGE = 8

comptime WASM_ERR_INVALID_CONFIG = 0
comptime WASM_ERR_INVALID_MODULE = 1
comptime WASM_ERR_FETCH_FAILED = 2
comptime WASM_ERR_INTEGRITY = 3
comptime WASM_ERR_INPUT_TOO_LARGE = 4
comptime WASM_ERR_OUTPUT_TOO_LARGE = 5
comptime WASM_ERR_QUEUE_FULL = 6
comptime WASM_ERR_INIT_FAILED = 7
comptime WASM_ERR_INIT_TIMED_OUT = 8
comptime WASM_ERR_REQUEST_TIMED_OUT = 9
comptime WASM_ERR_WORKER_CRASHED = 10
comptime WASM_ERR_GUEST_FAILED = 11
comptime WASM_ERR_WIRE = 12
comptime WASM_ERR_UNSUPPORTED = 13
comptime WASM_ERR_DISPOSED = 14

comptime STATUS_UNLOADED = 0
comptime STATUS_LOADING = 1
comptime STATUS_IDLE = 2
comptime STATUS_STARTING = 3
comptime STATUS_READY = 4
comptime STATUS_BUSY = 5
comptime STATUS_BACKOFF = 6
comptime STATUS_FAILED = 7
comptime STATUS_DISPOSED = 8


def hex4(value: Int) -> String:
    """Lowercase four-digit hex, as Rust `{:04x}`."""
    var digits = String("0123456789abcdef")
    var out = String("")
    for i in range(4):
        var shift = 12 - 4 * i
        var d = (value >> shift) & 15
        out += String(digits[byte=d])
    return out


struct WireError(Copyable):
    """Errors from encoding or validating a binary RW01 wire frame."""

    var kind: Int
    var a: Int
    var b: Int

    def __init__(out self, kind: Int, a: Int = 0, b: Int = 0):
        self.kind = kind
        self.a = a
        self.b = b

    @staticmethod
    def too_short() -> WireError:
        return WireError(WIRE_ERR_TOO_SHORT)

    @staticmethod
    def bad_magic() -> WireError:
        return WireError(WIRE_ERR_BAD_MAGIC)

    @staticmethod
    def unsupported_version(version: Int) -> WireError:
        return WireError(WIRE_ERR_UNSUPPORTED_VERSION, version)

    @staticmethod
    def invalid_kind(kind: Int) -> WireError:
        return WireError(WIRE_ERR_INVALID_KIND, kind)

    @staticmethod
    def non_zero_reserved(flags: Int) -> WireError:
        return WireError(WIRE_ERR_NON_ZERO_RESERVED, flags)

    @staticmethod
    def zero_request_id() -> WireError:
        return WireError(WIRE_ERR_ZERO_REQUEST_ID)

    @staticmethod
    def length_mismatch(declared: Int, actual: Int) -> WireError:
        return WireError(WIRE_ERR_LENGTH_MISMATCH, declared, actual)

    @staticmethod
    def input_too_large(len: Int, max: Int) -> WireError:
        return WireError(WIRE_ERR_INPUT_TOO_LARGE, len, max)

    @staticmethod
    def output_too_large(len: Int, max: Int) -> WireError:
        return WireError(WIRE_ERR_OUTPUT_TOO_LARGE, len, max)

    def display(self) -> String:
        """Rust `Display`."""
        if self.kind == WIRE_ERR_TOO_SHORT:
            return "wire frame shorter than 16-byte header"
        if self.kind == WIRE_ERR_BAD_MAGIC:
            return "wire frame magic mismatch"
        if self.kind == WIRE_ERR_UNSUPPORTED_VERSION:
            return "unsupported wire version " + String(self.a)
        if self.kind == WIRE_ERR_INVALID_KIND:
            return "invalid wire message kind " + String(self.a)
        if self.kind == WIRE_ERR_NON_ZERO_RESERVED:
            return "non-zero reserved wire flags 0x" + hex4(self.a)
        if self.kind == WIRE_ERR_ZERO_REQUEST_ID:
            return "wire request id must be non-zero"
        if self.kind == WIRE_ERR_LENGTH_MISMATCH:
            return (
                "wire payload length mismatch: declared "
                + String(self.a)
                + ", actual "
                + String(self.b)
            )
        if self.kind == WIRE_ERR_INPUT_TOO_LARGE:
            return (
                "request payload " + String(self.a) + " B exceeds max input cap " + String(self.b) + " B"
            )
        return (
            "reply payload " + String(self.a) + " B exceeds max output cap " + String(self.b) + " B"
        )

    def debug_text(self) -> String:
        """Rust derived `Debug`."""
        if self.kind == WIRE_ERR_TOO_SHORT:
            return "TooShort"
        if self.kind == WIRE_ERR_BAD_MAGIC:
            return "BadMagic"
        if self.kind == WIRE_ERR_UNSUPPORTED_VERSION:
            return "UnsupportedVersion(" + String(self.a) + ")"
        if self.kind == WIRE_ERR_INVALID_KIND:
            return "InvalidKind(" + String(self.a) + ")"
        if self.kind == WIRE_ERR_NON_ZERO_RESERVED:
            return "NonZeroReserved(" + String(self.a) + ")"
        if self.kind == WIRE_ERR_ZERO_REQUEST_ID:
            return "ZeroRequestId"
        if self.kind == WIRE_ERR_LENGTH_MISMATCH:
            return (
                "LengthMismatch { declared: " + String(self.a) + ", actual: " + String(self.b) + " }"
            )
        if self.kind == WIRE_ERR_INPUT_TOO_LARGE:
            return "InputTooLarge { len: " + String(self.a) + ", max: " + String(self.b) + " }"
        return "OutputTooLarge { len: " + String(self.a) + ", max: " + String(self.b) + " }"


struct WasmWorkerExports(Copyable):
    """Export names of a guest `.wasm` module (Rust `WasmWorkerExports`)."""

    var alloc: String
    var call: String
    var out_ptr: String
    var memory: String

    def __init__(out self):
        self.alloc = "alloc_input"
        self.call = "run"
        self.out_ptr = "out_ptr"
        self.memory = "memory"

    @staticmethod
    def default() -> WasmWorkerExports:
        return WasmWorkerExports()

    @staticmethod
    def math_compat() -> WasmWorkerExports:
        """Export layout of the `ratex-math.wasm` guest: `render_tex` as the call export."""
        var exports = WasmWorkerExports()
        exports.call = "render_tex"
        return exports^

    def debug_text(self) -> String:
        """Rust derived `Debug`."""
        return (
            'WasmWorkerExports { alloc: "'
            + self.alloc
            + '", call: "'
            + self.call
            + '", out_ptr: "'
            + self.out_ptr
            + '", memory: "'
            + self.memory
            + '" }'
        )


struct WasmWorkerConfig(Copyable):
    """Limits, deadlines and export names for a WasmWorker (Rust `WasmWorkerConfig`)."""

    var max_wasm_bytes: Int
    var max_input_bytes: Int
    var max_output_bytes: Int
    var max_queued: Int
    var fetch_timeout_ms: Int
    var init_deadline_ms: Int
    var request_deadline_ms: Int
    var max_backoff_ms: Int
    var exports: WasmWorkerExports
    var has_blake3: Bool
    var digest: List[UInt8]
    var has_expected_size: Bool
    var expected_bytes: Int

    def __init__(out self):
        self.max_wasm_bytes = DEFAULT_MAX_WASM_BYTES
        self.max_input_bytes = DEFAULT_MAX_INPUT_BYTES
        self.max_output_bytes = DEFAULT_MAX_OUTPUT_BYTES
        self.max_queued = DEFAULT_MAX_QUEUED
        self.fetch_timeout_ms = DEFAULT_FETCH_TIMEOUT_MS
        self.init_deadline_ms = DEFAULT_INIT_DEADLINE_MS
        self.request_deadline_ms = DEFAULT_REQUEST_DEADLINE_MS
        self.max_backoff_ms = DEFAULT_MAX_BACKOFF_MS
        self.exports = WasmWorkerExports()
        self.has_blake3 = False
        self.digest = List[UInt8]()
        self.has_expected_size = False
        self.expected_bytes = 0

    @staticmethod
    def default() -> WasmWorkerConfig:
        return WasmWorkerConfig()

    def with_max_wasm_bytes(var self, bytes: Int) -> WasmWorkerConfig:
        self.max_wasm_bytes = bytes
        return self^

    def with_max_input_bytes(var self, bytes: Int) -> WasmWorkerConfig:
        self.max_input_bytes = bytes
        return self^

    def with_max_output_bytes(var self, bytes: Int) -> WasmWorkerConfig:
        self.max_output_bytes = bytes
        return self^

    def with_max_queued(var self, count: Int) -> WasmWorkerConfig:
        self.max_queued = count
        return self^

    def with_fetch_timeout_ms(var self, ms: Int) -> WasmWorkerConfig:
        self.fetch_timeout_ms = ms
        return self^

    def with_init_deadline_ms(var self, ms: Int) -> WasmWorkerConfig:
        self.init_deadline_ms = ms
        return self^

    def with_request_deadline_ms(var self, ms: Int) -> WasmWorkerConfig:
        self.request_deadline_ms = ms
        return self^

    def with_max_backoff_ms(var self, ms: Int) -> WasmWorkerConfig:
        self.max_backoff_ms = ms
        return self^

    def with_exports(var self, var exports: WasmWorkerExports) -> WasmWorkerConfig:
        self.exports = exports^
        return self^

    def blake3(var self, var digest: List[UInt8]) -> WasmWorkerConfig:
        """Pins the expected 32-byte BLAKE3 digest of the module."""
        self.has_blake3 = True
        self.digest = digest^
        return self^

    def expected_size(var self, bytes: Int) -> WasmWorkerConfig:
        """Pins the exact byte length of the module."""
        self.has_expected_size = True
        self.expected_bytes = bytes
        return self^

    def debug_text(self) -> String:
        """Rust derived `Debug`."""
        var blake = String("None")
        if self.has_blake3:
            var parts = String("")
            for i in range(len(self.digest)):
                if i > 0:
                    parts += ", "
                parts += String(Int(self.digest[i]))
            blake = "Some([" + parts + "])"
        var size = String("None")
        if self.has_expected_size:
            size = "Some(" + String(self.expected_bytes) + ")"
        return (
            "WasmWorkerConfig { max_wasm_bytes: "
            + String(self.max_wasm_bytes)
            + ", max_input_bytes: "
            + String(self.max_input_bytes)
            + ", max_output_bytes: "
            + String(self.max_output_bytes)
            + ", max_queued: "
            + String(self.max_queued)
            + ", fetch_timeout_ms: "
            + String(self.fetch_timeout_ms)
            + ", init_deadline_ms: "
            + String(self.init_deadline_ms)
            + ", request_deadline_ms: "
            + String(self.request_deadline_ms)
            + ", max_backoff_ms: "
            + String(self.max_backoff_ms)
            + ", exports: "
            + self.exports.debug_text()
            + ", blake3: "
            + blake
            + ", expected_size: "
            + size
            + " }"
        )


struct WasmWorkerError(Copyable):
    """Errors from WasmWorker operations and lifecycle transitions (Rust `WasmWorkerError`)."""

    var kind: Int
    var msg: String
    var a: Int
    var b: Int
    var wire: WireError

    def __init__(
        out self,
        kind: Int,
        var msg: String = "",
        a: Int = 0,
        b: Int = 0,
        var wire: WireError = WireError.too_short(),
    ):
        self.kind = kind
        self.msg = msg^
        self.a = a
        self.b = b
        self.wire = wire^

    @staticmethod
    def invalid_config(var msg: String) -> WasmWorkerError:
        return WasmWorkerError(WASM_ERR_INVALID_CONFIG, msg^)

    @staticmethod
    def invalid_module(var msg: String) -> WasmWorkerError:
        return WasmWorkerError(WASM_ERR_INVALID_MODULE, msg^)

    @staticmethod
    def fetch_failed() -> WasmWorkerError:
        return WasmWorkerError(WASM_ERR_FETCH_FAILED)

    @staticmethod
    def integrity() -> WasmWorkerError:
        return WasmWorkerError(WASM_ERR_INTEGRITY)

    @staticmethod
    def input_too_large(len: Int, max: Int) -> WasmWorkerError:
        return WasmWorkerError(WASM_ERR_INPUT_TOO_LARGE, "", len, max)

    @staticmethod
    def output_too_large(len: Int, max: Int) -> WasmWorkerError:
        return WasmWorkerError(WASM_ERR_OUTPUT_TOO_LARGE, "", len, max)

    @staticmethod
    def queue_full(capacity: Int) -> WasmWorkerError:
        return WasmWorkerError(WASM_ERR_QUEUE_FULL, "", capacity, 0)

    @staticmethod
    def init_failed() -> WasmWorkerError:
        return WasmWorkerError(WASM_ERR_INIT_FAILED)

    @staticmethod
    def init_timed_out() -> WasmWorkerError:
        return WasmWorkerError(WASM_ERR_INIT_TIMED_OUT)

    @staticmethod
    def request_timed_out() -> WasmWorkerError:
        return WasmWorkerError(WASM_ERR_REQUEST_TIMED_OUT)

    @staticmethod
    def worker_crashed() -> WasmWorkerError:
        return WasmWorkerError(WASM_ERR_WORKER_CRASHED)

    @staticmethod
    def guest_failed() -> WasmWorkerError:
        return WasmWorkerError(WASM_ERR_GUEST_FAILED)

    @staticmethod
    def from_wire(var err: WireError) -> WasmWorkerError:
        return WasmWorkerError(WASM_ERR_WIRE, wire=err^)

    @staticmethod
    def unsupported() -> WasmWorkerError:
        return WasmWorkerError(WASM_ERR_UNSUPPORTED)

    @staticmethod
    def disposed() -> WasmWorkerError:
        return WasmWorkerError(WASM_ERR_DISPOSED)

    def display(self) -> String:
        """Rust `Display`."""
        if self.kind == WASM_ERR_INVALID_CONFIG:
            return "invalid wasm worker config: " + self.msg
        if self.kind == WASM_ERR_INVALID_MODULE:
            return "invalid wasm module: " + self.msg
        if self.kind == WASM_ERR_FETCH_FAILED:
            return "failed to fetch wasm module"
        if self.kind == WASM_ERR_INTEGRITY:
            return "wasm module integrity verification failed"
        if self.kind == WASM_ERR_INPUT_TOO_LARGE:
            return "request input " + String(self.a) + " B exceeds max cap " + String(self.b) + " B"
        if self.kind == WASM_ERR_OUTPUT_TOO_LARGE:
            return "worker output " + String(self.a) + " B exceeds max cap " + String(self.b) + " B"
        if self.kind == WASM_ERR_QUEUE_FULL:
            return "wasm worker request queue is full (capacity " + String(self.a) + ")"
        if self.kind == WASM_ERR_INIT_FAILED:
            return "wasm worker failed to initialize module"
        if self.kind == WASM_ERR_INIT_TIMED_OUT:
            return "wasm worker timed out during initialization"
        if self.kind == WASM_ERR_REQUEST_TIMED_OUT:
            return "wasm worker request timed out"
        if self.kind == WASM_ERR_WORKER_CRASHED:
            return "wasm worker crashed"
        if self.kind == WASM_ERR_GUEST_FAILED:
            return "wasm guest reported an error"
        if self.kind == WASM_ERR_WIRE:
            return "wasm worker wire error: " + self.wire.display()
        if self.kind == WASM_ERR_UNSUPPORTED:
            return "compute module backend is unsupported on this target"
        return "wasm worker has been terminated"

    def debug_text(self) -> String:
        """Rust derived `Debug`."""
        if self.kind == WASM_ERR_INVALID_CONFIG:
            return 'InvalidConfig("' + self.msg + '")'
        if self.kind == WASM_ERR_INVALID_MODULE:
            return 'InvalidModule("' + self.msg + '")'
        if self.kind == WASM_ERR_FETCH_FAILED:
            return "FetchFailed"
        if self.kind == WASM_ERR_INTEGRITY:
            return "Integrity"
        if self.kind == WASM_ERR_INPUT_TOO_LARGE:
            return "InputTooLarge { len: " + String(self.a) + ", max: " + String(self.b) + " }"
        if self.kind == WASM_ERR_OUTPUT_TOO_LARGE:
            return "OutputTooLarge { len: " + String(self.a) + ", max: " + String(self.b) + " }"
        if self.kind == WASM_ERR_QUEUE_FULL:
            return "QueueFull { capacity: " + String(self.a) + " }"
        if self.kind == WASM_ERR_INIT_FAILED:
            return "InitFailed"
        if self.kind == WASM_ERR_INIT_TIMED_OUT:
            return "InitTimedOut"
        if self.kind == WASM_ERR_REQUEST_TIMED_OUT:
            return "RequestTimedOut"
        if self.kind == WASM_ERR_WORKER_CRASHED:
            return "WorkerCrashed"
        if self.kind == WASM_ERR_GUEST_FAILED:
            return "GuestFailed"
        if self.kind == WASM_ERR_WIRE:
            return "Wire(" + self.wire.debug_text() + ")"
        if self.kind == WASM_ERR_UNSUPPORTED:
            return "Unsupported"
        return "Disposed"


struct WasmWorkerStatus(Copyable):
    """High-level observable status of a WasmWorker (Rust `WasmWorkerStatus`, Debug only)."""

    var tag: Int

    def __init__(out self, tag: Int):
        self.tag = tag

    def debug_text(self) -> String:
        """Rust derived `Debug`."""
        var names = List[String]()
        names.append("Unloaded")
        names.append("Loading")
        names.append("Idle")
        names.append("Starting")
        names.append("Ready")
        names.append("Busy")
        names.append("Backoff")
        names.append("Failed")
        names.append("Disposed")
        return names[self.tag]
