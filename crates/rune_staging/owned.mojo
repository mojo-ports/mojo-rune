# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-staging/src/owned.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Deviations (single-threaded port, no GPU in this slice):
# - `OwnedTexture` and `OwnedBuffer` hold a size-only stand-in handle (`TextureHandle`,
#   `BufferHandle`) instead of `rune_gpu::Texture` and `rune_gpu::Buffer`, the same stand-in rule
#   as buffer.mojo and ring.mojo. `into_inner` consumes the wrapper; `clone_handle` copies the
#   stand-in. Rust's `Option<handle>` is not needed because nothing is taken out on native.
# - The wasm32 deferral path is not ported. Mojo targets native macOS, where Rust's `Drop` is a
#   plain drop and `retire_*`, `track_encoder` and `flush_retired_for_encoder` do nothing, so
#   they are omitted rather than stubbed. The `DeferRegistry` is ported in full, because its
#   semantics are what owned_tests.rs checks.
# - `DeferRegistry<R>` is not generic. Its resources are `UInt64` ids (the caller keeps the
#   handle table), since Mojo 1.3 has no trait objects or closures.
# - Rust `Arc<AtomicBool>` tokens become indexes into `tokens: List[Bool]` (settled flags), owned by
#   the registry. Single-threaded, so no atomics.
# - Rust `EncoderCallback::External` is `active_token[i] >= 0`; `Guarded` is `-1`.
# - Rust `Vec::swap_remove` is reproduced by hand (`_swap_remove`) so that the order of ready
#   resources matches upstream.
# - Not ported: `OwnedEncoder` and `encoder_key` (both need a rune_gpu `CommandEncoder`, and
#   `OwnedEncoder` has no caller outside tests). The GPU lifecycle test is deferred to slice 5.
"""Sole-ownership stand-ins for GPU textures and buffers, plus the encoder deferral registry."""


struct BufferHandle(Copyable, ImplicitlyCopyable):
    """Size-only stand-in for `rune_gpu::Buffer`. `id` identifies the allocation."""
    var id: UInt64
    var size: UInt64

    def __init__(out self, id: UInt64, size: UInt64):
        self.id = id
        self.size = size


struct TextureHandle(Copyable, ImplicitlyCopyable):
    """Size-only stand-in for `rune_gpu::Texture`. `id` identifies the allocation."""
    var id: UInt64
    var width: UInt32
    var height: UInt32

    def __init__(out self, id: UInt64, width: UInt32, height: UInt32):
        self.id = id
        self.width = width
        self.height = height


struct OwnedBuffer(Copyable, Movable):
    """Sole-ownership wrapper around a `BufferHandle` (Rust `OwnedBuffer`)."""
    var handle: BufferHandle

    def __init__(out self, handle: BufferHandle):
        self.handle = handle

    def size(self) -> UInt64:
        return self.handle.size

    def clone_handle(self) -> BufferHandle:
        return self.handle

    def into_inner(var self) -> BufferHandle:
        return self.handle


struct OwnedTexture(Copyable, Movable):
    """Sole-ownership wrapper around a `TextureHandle` (Rust `OwnedTexture`)."""
    var handle: TextureHandle

    def __init__(out self, handle: TextureHandle):
        self.handle = handle

    def width(self) -> UInt32:
        return self.handle.width

    def height(self) -> UInt32:
        return self.handle.height

    def clone_handle(self) -> TextureHandle:
        return self.handle

    def into_inner(var self) -> TextureHandle:
        return self.handle


def _swap_remove_u64(mut v: List[UInt64], i: Int) -> UInt64:
    """Rust `Vec::swap_remove` for `List[UInt64]`."""
    var last = len(v) - 1
    var out = v[i]
    v[i] = v[last]
    _ = v.pop()
    return out


def _swap_remove_waiting(mut v: List[List[UInt64]], i: Int):
    """Rust `Vec::swap_remove` for the parked waiting sets (value discarded)."""
    var last = len(v) - 1
    v[i] = v[last].copy()
    _ = v.pop()


struct DeferRegistry(Copyable, Movable):
    """Per-encoder deferral registry (Rust `DeferRegistry`).

    `retire` returns the resource when no encoder is open (destroy now), or parks it on the set of
    currently open encoders. `finish_encoder` and `end_encoder_token` return the parked resources
    whose every open-at-drop encoder has now closed.
    """
    var active_keys: List[UInt64]
    var active_token: List[Int]
    var tokens: List[Bool]
    var parked_ids: List[UInt64]
    var parked_waiting: List[List[UInt64]]

    def __init__(out self):
        self.active_keys = List[UInt64]()
        self.active_token = List[Int]()
        self.tokens = List[Bool]()
        self.parked_ids = List[UInt64]()
        self.parked_waiting = List[List[UInt64]]()

    def retire(mut self, resource: UInt64) -> Optional[UInt64]:
        """Returns `resource` to destroy now when no encoder is open; otherwise parks it."""
        if len(self.active_keys) == 0:
            return Optional[UInt64](resource)
        var waiting = List[UInt64]()
        for k in self.active_keys:
            waiting.append(k)
        self.parked_ids.append(resource)
        self.parked_waiting.append(waiting^)
        return None

    def begin_guarded_encoder(mut self, key: UInt64) -> Bool:
        """Registers a guarded encoder. False when `key` is already tracked."""
        for k in self.active_keys:
            if k == key:
                return False
        self.active_keys.append(key)
        self.active_token.append(-1)
        return True

    def begin_external_encoder(mut self, key: UInt64) -> Optional[Int]:
        """Registers an external encoder and returns its settle token, or None when `key` is
        already tracked."""
        for k in self.active_keys:
            if k == key:
                return None
        var idx = len(self.tokens)
        self.tokens.append(False)
        self.active_keys.append(key)
        self.active_token.append(idx)
        return Optional[Int](idx)

    def finish_encoder(mut self, key: UInt64) -> List[UInt64]:
        """Settles `key` (submitted or dropped unsubmitted) and returns the ready resources."""
        var pos = -1
        for i in range(len(self.active_keys)):
            if self.active_keys[i] == key:
                pos = i
                break
        var ready = List[UInt64]()
        if pos < 0:
            return ready^
        var token = _swap_remove_i(self.active_token, pos)
        _ = _swap_remove_u64(self.active_keys, pos)
        if token >= 0:
            self.tokens[token] = True
        var i = 0
        while i < len(self.parked_ids):
            var kept = List[UInt64]()
            for k in self.parked_waiting[i]:
                if k != key:
                    kept.append(k)
            self.parked_waiting[i] = kept^
            if len(self.parked_waiting[i]) == 0:
                ready.append(_swap_remove_u64(self.parked_ids, i))
                _swap_remove_waiting(self.parked_waiting, i)
            else:
                i += 1
        return ready^

    def end_encoder_token(mut self, key: UInt64, token: Int) -> List[UInt64]:
        """Settles an external encoder through its token. A repeat call is a no-op."""
        if self.tokens[token]:
            return List[UInt64]()
        self.tokens[token] = True
        return self.finish_encoder(key)

    def active_encoders(self) -> Int:
        return len(self.active_keys)

    def retired_len(self) -> Int:
        return len(self.parked_ids)

    def armed_callbacks(self) -> Int:
        var n = 0
        for t in self.active_token:
            if t >= 0:
                n += 1
        return n


def _swap_remove_i(mut v: List[Int], i: Int) -> Int:
    """Rust `Vec::swap_remove` for `List[Int]`."""
    var last = len(v) - 1
    var out = v[i]
    v[i] = v[last]
    _ = v.pop()
    return out
