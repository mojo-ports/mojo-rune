# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/block.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Minimal Clang block ABI (`Block_layout`, `Block_descriptor_1/2`) with `ConcreteBlock`
(caller-owned "stack" literal) and `RcBlock` (heap block from `_Block_copy`).

A block is `invoke` (a Mojo `abi("C")` function whose first parameter is the block pointer)
plus up to 8 captured `Int` words; the invoke function reads them with `block_capture`.

Layout of every block built here (bytes):
    0 isa | 8 flags, reserved | 16 invoke | 24 descriptor
    32 descriptor copy: reserved, size, copy_helper, dispose_helper (32 bytes)
    64 user dispose fn (or 0) | 72 captures (8 bytes each)
The descriptor lives inside the block. `_Block_copy` memmoves the literal and then calls the
copy helper, which points the copy's `descriptor` at the copy's own embedded descriptor, so a
heap block never refers to the literal it came from.

Deviations from upstream (step 101):
- Rust closures become an invoke function plus `Int` captures (Mojo has no closures); a
  capture that owns something passes `dispose` (`def(Int) abi("C")`, called with the block
  pointer) instead of a Rust `Drop` impl.
- `ConcreteBlock` lives in `malloc` memory with the `_NSConcreteStackBlock` isa, not on the
  Mojo stack, so it may be moved. Its destructor runs `dispose` like Rust dropping its closure;
  `RcBlock.new` moves the captures to the heap copy without running it (upstream `ManuallyDrop`).
- `call` takes the argument and result types as parameters (no `BlockFn` trait).
"""

from std.os import abort

from rune_objc.runtime.mod import as_fn, expect, fn_addr, free, malloc, peek, poke, sym

comptime BLOCK_HAS_COPY_DISPOSE = Int32(1 << 25)
comptime BLOCK_HAS_CTOR = Int32(1 << 26)
comptime BLOCK_IS_GLOBAL = Int32(1 << 28)
comptime BLOCK_HAS_STRET = Int32(1 << 29)
comptime BLOCK_HAS_SIGNATURE = Int32(1 << 30)

comptime MAX_CAPTURES = 8
comptime _HEADER = 32
comptime _DISPOSE = 64
comptime _CAPTURES = 72
comptime BLOCK_SIZE = _CAPTURES + 8 * MAX_CAPTURES

comptime T = ImplicitlyCopyable & Deinitable


def block_capture(block: Int, index: Int) -> Int:
    """Captured word `index` of a block built by this module (for invoke functions)."""
    return peek[Int](block + _CAPTURES + 8 * index)


def set_block_capture(block: Int, index: Int, value: Int):
    poke[Int](block + _CAPTURES + 8 * index, value)


def block_invoke(block: Int) -> Int:
    return peek[Int](block + 16)


def _copy_helper(dst: Int, src: Int) abi("C"):
    poke[Int](dst + 24, dst + _HEADER)


def _dispose_helper(block: Int) abi("C"):
    var f = peek[Int](block + _DISPOSE)
    if f != 0:
        as_fn[def(Int) thin abi("C") -> None](f)(block)


def _Block_copy(block: Int) -> Int:
    return as_fn[def(Int) thin abi("C") -> Int](sym("_Block_copy"))(block)


def _Block_release(block: Int):
    as_fn[def(Int) thin abi("C") -> None](sym("_Block_release"))(block)


def _build_literal(invoke: Int, captures: List[Int], dispose: Int) -> Int:
    if len(captures) > MAX_CAPTURES:
        abort("rune_objc block: at most 8 captures")
    var b = malloc(BLOCK_SIZE)
    poke[Int](b, sym("_NSConcreteStackBlock"))
    poke[Int32](b + 8, BLOCK_HAS_COPY_DISPOSE)
    poke[Int32](b + 12, 0)
    poke[Int](b + 16, invoke)
    poke[Int](b + 24, b + _HEADER)
    poke[Int](b + _HEADER, 0)
    poke[Int](b + _HEADER + 8, BLOCK_SIZE)
    var copy_f: def(Int, Int) thin abi("C") -> None = _copy_helper
    var dispose_f: def(Int) thin abi("C") -> None = _dispose_helper
    poke[Int](b + _HEADER + 16, fn_addr(copy_f))
    poke[Int](b + _HEADER + 24, fn_addr(dispose_f))
    poke[Int](b + _DISPOSE, dispose)
    for i in range(MAX_CAPTURES):
        set_block_capture(b, i, captures[i] if i < len(captures) else 0)
    return b


struct ConcreteBlock(Movable):
    """A block literal owned by the caller (upstream stack `ConcreteBlock`)."""

    var ptr: Int

    def __init__(out self, invoke: Int, captures: List[Int] = [], dispose: Int = 0):
        """`invoke` is `fn_addr` of a `def(block: Int, args...) abi("C") -> R` function."""
        self.ptr = _build_literal(invoke, captures, dispose)

    def __deinit__(deinit self):
        _dispose_helper(self.ptr)
        free(self.ptr)

    def as_ptr(self) -> Int:
        return self.ptr

    def copy(self) -> RcBlock:
        """`_Block_copy` onto the heap (the copy owns its own capture words)."""
        return expect(RcBlock.copy_raw(self.ptr), "_Block_copy result")

    def call[R: T](self) -> R:
        return as_fn[def(Int) thin abi("C") -> R](block_invoke(self.ptr))(self.ptr)

    def call[R: T, A0: T](self, a0: A0) -> R:
        return as_fn[def(Int, A0) thin abi("C") -> R](block_invoke(self.ptr))(self.ptr, a0)

    def call[R: T, A0: T, A1: T](self, a0: A0, a1: A1) -> R:
        return as_fn[def(Int, A0, A1) thin abi("C") -> R](block_invoke(self.ptr))(self.ptr, a0, a1)

    def call[R: T, A0: T, A1: T, A2: T](self, a0: A0, a1: A1, a2: A2) -> R:
        return as_fn[def(Int, A0, A1, A2) thin abi("C") -> R](block_invoke(self.ptr))(self.ptr, a0, a1, a2)

    def call[R: T, A0: T, A1: T, A2: T, A3: T](self, a0: A0, a1: A1, a2: A2, a3: A3) -> R:
        return as_fn[def(Int, A0, A1, A2, A3) thin abi("C") -> R](block_invoke(self.ptr))(
            self.ptr, a0, a1, a2, a3
        )


struct RcBlock(Copyable, Movable):
    """A heap block; copy is `_Block_copy` (retain), destruction is `_Block_release`."""

    var ptr: Int

    def __init__(out self, *, unsafe_heap: Int):
        self.ptr = unsafe_heap

    def __init__(out self, *, copy: Self):
        self.ptr = _Block_copy(copy.ptr)
        if self.ptr == 0:
            abort("_Block_copy returned NULL")

    def __deinit__(deinit self):
        _Block_release(self.ptr)

    @staticmethod
    def new(invoke: Int, captures: List[Int] = [], dispose: Int = 0) -> RcBlock:
        """Build a literal, copy it to the heap and free the literal (captures move)."""
        var lit = _build_literal(invoke, captures, dispose)
        var heap = _Block_copy(lit)
        free(lit)
        if heap == 0:
            abort("_Block_copy returned NULL")
        return RcBlock(unsafe_heap=heap)

    @staticmethod
    def from_raw(ptr: Int) -> Optional[RcBlock]:
        """Adopt a `+1` heap block pointer."""
        if ptr == 0:
            return None
        return RcBlock(unsafe_heap=ptr)

    @staticmethod
    def copy_raw(ptr: Int) -> Optional[RcBlock]:
        """Upstream `RcBlock::copy(ptr)` (renamed: `copy()` is Mojo's `Copyable` copy). `_Block_copy(ptr)`: heap-copies a stack block or retains a heap block."""
        if ptr == 0:
            return None
        var c = _Block_copy(ptr)
        if c == 0:
            return None
        return RcBlock(unsafe_heap=c)

    def as_ptr(self) -> Int:
        return self.ptr

    def into_raw(deinit self) -> Int:
        return self.ptr

    def call[R: T](self) -> R:
        return as_fn[def(Int) thin abi("C") -> R](block_invoke(self.ptr))(self.ptr)

    def call[R: T, A0: T](self, a0: A0) -> R:
        return as_fn[def(Int, A0) thin abi("C") -> R](block_invoke(self.ptr))(self.ptr, a0)

    def call[R: T, A0: T, A1: T](self, a0: A0, a1: A1) -> R:
        return as_fn[def(Int, A0, A1) thin abi("C") -> R](block_invoke(self.ptr))(self.ptr, a0, a1)

    def call[R: T, A0: T, A1: T, A2: T](self, a0: A0, a1: A1, a2: A2) -> R:
        return as_fn[def(Int, A0, A1, A2) thin abi("C") -> R](block_invoke(self.ptr))(self.ptr, a0, a1, a2)

    def call[R: T, A0: T, A1: T, A2: T, A3: T](self, a0: A0, a1: A1, a2: A2, a3: A3) -> R:
        return as_fn[def(Int, A0, A1, A2, A3) thin abi("C") -> R](block_invoke(self.ptr))(
            self.ptr, a0, a1, a2, a3
        )
