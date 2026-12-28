# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-staging/src/oversized.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Deviations: none in logic. Rust `u64::saturating_mul` is written out by hand (no wrapping or
# saturating operators in Mojo 1.3 are used).
"""Explicit state machine for the bounded oversized (> KEEP_CHUNK_MAX) staging chunk pool.

One-shot large uploads are unmapped and dropped on encode without remapping, retaining 0 bytes.
Only recurring oversized uploads enter the pool, which is bounded to OVERSIZED_KEEP_CHUNKS
entries / OVERSIZED_KEEP_BYTES total bytes and evicted after OVERSIZED_IDLE_FLUSHES consecutive
flushes without an oversized write, or on trim.
"""

comptime OVERSIZED_ALIGN: UInt64 = 64 << 10
comptime OVERSIZED_KEEP_CHUNKS: Int = 2
comptime OVERSIZED_KEEP_BYTES: UInt64 = 20 << 20
comptime OVERSIZED_IDLE_FLUSHES: UInt32 = 12


union State(Copyable, ImplicitlyCopyable):
    """Lifecycle state of the oversized staging pool."""
    case Cold()
    case SeenOnce(UInt32)
    case Pooled()
    case IdleCounting(UInt32)

    def is_active(self) -> Bool:
        match self:
            case State.Cold():
                return False
            case _:
                return True

    def accepts_returns(self) -> Bool:
        match self:
            case State.Pooled():
                return True
            case State.IdleCounting(_):
                return True
            case _:
                return False


union Event(Copyable, ImplicitlyCopyable):
    """Inputs to the oversized-pool state machine."""
    case OversizedWrite(Bool)
    case Flush(Bool)
    case Trim()


enum Disposition(Copyable, ImplicitlyCopyable, Equatable):
    """How an oversized chunk is handled in stage/encode."""
    case OneShot
    case Recycle


union Effect(Copyable, ImplicitlyCopyable):
    """Side effects the caller applies after a transition."""
    case Chunk(Disposition)
    case Evict()


def alloc_size(size: UInt64) -> UInt64:
    """Exact 64 KiB-aligned allocation size for an oversized write."""
    return (size + OVERSIZED_ALIGN - 1) // OVERSIZED_ALIGN * OVERSIZED_ALIGN


def fits_reusable(chunk_size: UInt64, write_size: UInt64) -> Bool:
    """Whether a free chunk of `chunk_size` bytes can serve a `write_size` write with at most 2x slack."""
    if chunk_size < write_size:
        return False
    # Saturating 2 * write_size.
    var cap: UInt64 = 0xFFFFFFFFFFFFFFFF
    if write_size <= 0x7FFFFFFFFFFFFFFF:
        cap = write_size * 2
    return chunk_size <= cap


def step(mut state: State, event: Event) -> Optional[Effect]:
    """Pure transition function for the oversized staging pool."""
    match event:
        case Event.OversizedWrite(poolable):
            if not poolable:
                return Effect.Chunk(Disposition.OneShot)
            match state:
                case State.Cold():
                    state = State.SeenOnce(0)
                    return Effect.Chunk(Disposition.OneShot)
                case _:
                    state = State.Pooled()
                    return Effect.Chunk(Disposition.Recycle)
        case Event.Flush(had_oversized):
            if had_oversized:
                match state:
                    case State.Cold():
                        return None
                    case State.SeenOnce(_):
                        state = State.SeenOnce(0)
                        return None
                    case _:
                        state = State.Pooled()
                        return None
            match state:
                case State.Cold():
                    return None
                case State.SeenOnce(idle_flushes):
                    var next = idle_flushes + 1
                    if next >= OVERSIZED_IDLE_FLUSHES:
                        state = State.Cold()
                    else:
                        state = State.SeenOnce(next)
                    return None
                case State.Pooled():
                    state = State.IdleCounting(1)
                    return None
                case State.IdleCounting(idle_flushes):
                    var next = idle_flushes + 1
                    if next >= OVERSIZED_IDLE_FLUSHES:
                        state = State.Cold()
                        return Effect.Evict()
                    state = State.IdleCounting(next)
                    return None
        case Event.Trim():
            match state:
                case State.Cold():
                    return None
                case _:
                    state = State.Cold()
                    return Effect.Evict()
