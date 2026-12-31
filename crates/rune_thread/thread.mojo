# Port runtime crate (no upstream file). Raw pthread spawn/join helpers.
# Imports only std.
#
# Rules (see the thread rules in the port plan):
# - Thread bodies are `def(Int) thin abi("C") -> Int` trampolines; they cannot raise.
# - pthread_t is a pointer on macOS and an unsigned long on Linux: it is carried as an Int.
# - Storage for attr/tid comes from libc calloc, never from the Mojo allocator.

from std.ffi import external_call

comptime ThreadFn = def(Int) thin abi("C") -> Int


def addr_of[P: ImplicitlyCopyable](p: P) -> Int:
    """The raw bits of a pointer-sized value (a function pointer, for instance)."""
    return Pointer(to=p).unsafe_bitcast[Int]()[]


def read_int(address: Int) -> Int:
    return Pointer[Int, MutUntrackedOrigin](unsafe_from_address=address)[]


def write_int(address: Int, value: Int):
    Pointer[Int, MutUntrackedOrigin](unsafe_from_address=address)[] = value


def spawn_raw(entry: Int, arg: Int, stack_bytes: Int = 0) raises -> Int:
    """pthread_create with `entry` (the address of a `ThreadFn`) and `arg`. Returns the pthread_t.

    `stack_bytes` > 0 sets the stack size through pthread_attr_setstacksize."""
    var tid_box = external_call["calloc", Int](1, 16)
    var attr = 0
    if stack_bytes > 0:
        attr = external_call["calloc", Int](1, 128)
        _ = external_call["pthread_attr_init", Int32](attr)
        if external_call["pthread_attr_setstacksize", Int32](attr, stack_bytes) != 0:
            _ = external_call["pthread_attr_destroy", Int32](attr)
            external_call["free", NoneType](attr)
            external_call["free", NoneType](tid_box)
            raise Error("pthread_attr_setstacksize failed")
    var rc = external_call["pthread_create", Int32](tid_box, attr, entry, arg)
    var tid = read_int(tid_box)
    external_call["free", NoneType](tid_box)
    if attr != 0:
        _ = external_call["pthread_attr_destroy", Int32](attr)
        external_call["free", NoneType](attr)
    if rc != 0:
        raise Error("pthread_create failed")
    return tid


def join_raw(tid: Int) -> Int:
    """pthread_join; returns the thread function's return value."""
    var out = external_call["calloc", Int](1, 8)
    _ = external_call["pthread_join", Int32](tid, out)
    var r = read_int(out)
    external_call["free", NoneType](out)
    return r


def current_id() -> Int:
    """pthread_self() as an Int (compare for equality only)."""
    return external_call["pthread_self", Int]()
