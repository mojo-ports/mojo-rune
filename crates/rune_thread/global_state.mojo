# Port runtime crate (no upstream file). Process-wide state (`static` / `OnceLock`).
# Imports only std.

from std.ffi import _get_global
from std.memory.alloc import unsafe_alloc


def _init[T: Defaultable & Movable & Deinitable]() -> Optional[Pointer[NoneType, MutUntrackedOrigin]]:
    var p = unsafe_alloc[T](1)
    p.unsafe_write(T())
    return p.unsafe_bitcast[NoneType]()


def _destroy[T: Defaultable & Movable & Deinitable](p: Optional[Pointer[NoneType, MutUntrackedOrigin]]):
    var tp = p.value().unsafe_bitcast[T]()
    tp.unsafe_deinit_pointee()
    tp.unsafe_free()


struct Global[name: StaticString, T: Defaultable & Movable & Deinitable]:
    """One `T` per process, keyed by `name`, over `std.ffi._get_global`.

    RULE G1: `_get_global` may run the init more than once when several threads touch the global
    for the first time at once (the losing copies are destroyed). Therefore the init (`T()`) must
    only allocate and have no other side effect, AND the global must be touched first on the main
    thread (`Global[...].get()`) before any thread is spawned. Never first-touch from workers.
    """

    @staticmethod
    def get() -> Pointer[Self.T, MutUntrackedOrigin]:
        return _get_global[Self.name, _init[Self.T], _destroy[Self.T]]().value().unsafe_bitcast[Self.T]()
