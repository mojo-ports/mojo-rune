# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/rest_hooks.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Rest/trim hook registries, hash capacity helper and monotonic window request order.

Upstream keeps the hook lists thread-local and mutex-guarded globals. This port is single-threaded:
one `RestHooks` value owned by the host holds all four lists. Upstream dedupes by function pointer;
Mojo 1.3 cannot compare function values, so each registration carries a `name` key that dedupes
instead (same effect when names are unique per hook).
"""


def _no_hook():
    pass


struct HookList(Movable):
    """Ordered, name-deduplicated list of parameterless callbacks."""

    var names: List[String]
    var fns: List[def() thin]

    def __init__(out self):
        self.names = List[String]()
        self.fns = List[def() thin]()

    def register(mut self, name: String, hook: def() thin):
        for existing in self.names:
            if existing == name:
                return
        self.names.append(name)
        self.fns.append(hook)

    def run(self):
        """Run every hook in registration order (hooks registered during the run also run)."""
        var i = 0
        while i < len(self.fns):
            var f = self.fns[i]
            f()
            i += 1


struct RestHooks(Movable):
    var thread_rest: HookList
    var thread_trim: HookList
    var global_rest: HookList
    var global_trim: HookList
    var in_trim_hooks: Bool

    def __init__(out self):
        self.thread_rest = HookList()
        self.thread_trim = HookList()
        self.global_rest = HookList()
        self.global_trim = HookList()
        self.in_trim_hooks = False

    def register_global_rest_hook(mut self, name: String, hook: def() thin):
        self.global_rest.register(name, hook)

    def register_global_trim_hook(mut self, name: String, hook: def() thin):
        self.global_trim.register(name, hook)

    def register_thread_rest_hook(mut self, name: String, hook: def() thin):
        """Fires only once every live runtime rests."""
        self.thread_rest.register(name, hook)

    def run_thread_rest_hooks(self):
        self.thread_rest.run()
        self.global_rest.run()

    def register_thread_trim_hook(mut self, name: String, hook: def() thin):
        self.thread_trim.register(name, hook)

    def run_thread_trim_hooks(mut self):
        """Runs trim hooks once; a nested call while running is a no-op (re-entry guard)."""
        if self.in_trim_hooks:
            return
        self.in_trim_hooks = True
        self.thread_trim.run()
        self.global_trim.run()
        self.in_trim_hooks = False


def hash_usable_cap(cap: Int) -> Int:
    """Usable element capacity hashbrown allocates for `shrink_to(cap)` (16-byte groups, 7/8 load)."""
    if cap == 0:
        return 0
    if cap <= 14:
        return 14
    comptime MAX_INT: Int = 0x7FFF_FFFF_FFFF_FFFF
    if cap > MAX_INT // 8:
        return MAX_INT
    var scaled = cap * 8
    var x = scaled // 7
    var buckets = 1
    while buckets < x:
        if buckets > (MAX_INT // 2):
            return MAX_INT
        buckets *= 2
    return (buckets // 8) * 7


struct WindowRequestOrder(Movable):
    """Monotonic counter (starts at 1) used to order UI-thread calls against queued window requests."""

    var next_value: UInt64

    def __init__(out self):
        self.next_value = 1

    def take(mut self) -> UInt64:
        var v = self.next_value
        self.next_value += 1
        return v
