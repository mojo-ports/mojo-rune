# Port runtime crate (no upstream file). Per-thread slots (thread_local! storage) and sleep.
# Imports only std and this package.

from std.ffi import external_call
from std.memory.alloc import unsafe_alloc
from std.sys import CompilationTarget
from rune_thread.thread import addr_of, read_int, write_int


def _dtor[T: Movable & Deinitable](value: Int) abi("C") -> None:
    var p = Pointer[T, MutUntrackedOrigin](unsafe_from_address=value)
    p.unsafe_deinit_pointee()
    p.unsafe_free()


struct ThreadKey[T: Movable & Deinitable](Movable):
    """A pthread key holding one boxed `T` per thread. The value is dropped on the owning thread
    when it exits (the C destructor) or on `set`. Each thread starts empty."""

    var _key: Int

    def __init__(out self) raises:
        var box = external_call["calloc", Int](1, 8)
        var dtor: def(Int) thin abi("C") -> None = _dtor[Self.T]
        if external_call["pthread_key_create", Int32](box, addr_of(dtor)) != 0:
            external_call["free", NoneType](box)
            raise Error("pthread_key_create failed")
        var k = read_int(box)
        external_call["free", NoneType](box)
        # pthread_key_t is 8 bytes on macOS and 4 on Linux: keep the low 32 bits on Linux.
        comptime if not CompilationTarget.is_macos():
            k = k & 0xFFFFFFFF
        self._key = k

    def __init__(out self, *, deinit move: Self):
        self._key = move._key

    def __deinit__(deinit self):
        _ = external_call["pthread_key_delete", Int32](self._key)

    def _raw(self) -> Int:
        return external_call["pthread_getspecific", Int](self._key)

    def is_set(self) -> Bool:
        return self._raw() != 0

    def get(self) -> Optional[Pointer[Self.T, MutUntrackedOrigin]]:
        var r = self._raw()
        if r == 0:
            return None
        return Pointer[Self.T, MutUntrackedOrigin](unsafe_from_address=r)

    def set(self, var value: Self.T):
        var old = self._raw()
        var p = unsafe_alloc[Self.T](1)
        p.unsafe_write(value^)
        _ = external_call["pthread_setspecific", Int32](self._key, Int(p))
        if old != 0:
            _dtor[Self.T](old)


def sleep_ns(ns: Int):
    """Sleep the calling thread for about `ns` nanoseconds (std `nanosleep` signature)."""
    var ts = Pointer[Int64, MutUntrackedOrigin](unsafe_from_address=external_call["calloc", Int](2, 8))
    ts[unsafe_offset=0] = Int64(ns // 1_000_000_000)
    ts[unsafe_offset=1] = Int64(ns % 1_000_000_000)
    _ = external_call["nanosleep", Int32](ts, ts)
    external_call["free", NoneType](Int(ts))
