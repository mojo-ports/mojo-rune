# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/health.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""What a page logs of its GPU device's uncaptured errors, plus the lost-device-safe `poll`, the
instance cache helpers and `with_error_scopes` (see the Rust module docs).

Deviations (no closures, no threads): `poll_using`, `cached_instance*` and
`with_error_scopes_using` take a driver struct (a trait) instead of closures; a "panic" is a
raised `Error` and `lost_or_resume` re-raises anything that is not `Error in Device::poll...`;
the cache `Mutex` is the `InstanceCache.locked` flag, which the drivers are told about so a test
can assert a callback ran with the lock released (or held); `K`/`I` of the cache are fixed to a
`CacheKey` pair and an `Int` instance id; `ScopeErrors<E>` is fixed to `E = GpuError`;
`removed`/`Removal`/`instance_is_current` are the non-Windows, non-Linux branches (macOS).
"""

from rune_gpu.gpu_error_hub import ErrorHub
from rune_gpu.gpu_types import ErrorFilter, GpuError, PollError, PollStatus, PollType

comptime DIFFERENT: Int = 4


enum Note(Copyable, ImplicitlyCopyable, Equatable):
    case First
    case New
    case Mute
    case Quiet

    def debug(self) -> String:
        match self:
            case Note.First:
                return "First"
            case Note.New:
                return "New"
            case Note.Mute:
                return "Mute"
            case Note.Quiet:
                return "Quiet"


struct ErrorLog(Copyable):
    var seen: List[String]

    def __init__(out self):
        self.seen = List[String]()

    def note(mut self, message: String) -> Note:
        if len(self.seen) > DIFFERENT:
            return Note.Quiet
        for i in range(len(self.seen)):
            if self.seen[i] == message:
                return Note.Quiet
        self.seen.append(message)
        var n = len(self.seen)
        if n == 1:
            return Note.First
        if n > DIFFERENT:
            return Note.Mute
        return Note.New


union PollFailed(Copyable, Equatable):
    case Lost()
    case Wait(PollError)

    def display(self) -> String:
        match self:
            case PollFailed.Lost():
                return "the GPU device was lost"
            case PollFailed.Wait(e):
                return e.display()


struct PollOutcome(Copyable):
    """`Result<PollStatus, PollError>` from the device's own `poll`."""
    var ok: Bool
    var status: PollStatus
    var err: PollError

    def __init__(out self, status: PollStatus):
        self.ok = True
        self.status = status
        self.err = PollError.Timeout()

    def __init__(out self, var err: PollError):
        self.ok = False
        self.status = PollStatus.Poll
        self.err = err^


struct HealthPoll(Copyable):
    """`Result<PollStatus, PollFailed>`."""
    var ok: Bool
    var status: PollStatus
    var failed: PollFailed

    def __init__(out self, status: PollStatus):
        self.ok = True
        self.status = status
        self.failed = PollFailed.Lost()

    def __init__(out self, var failed: PollFailed):
        self.ok = False
        self.status = PollStatus.Poll
        self.failed = failed^

    def is_lost(self) -> Bool:
        if self.ok:
            return False
        match self.failed:
            case PollFailed.Lost():
                return True
            case _:
                return False


trait PollTarget:
    """What `poll_using` needs: the `is_removed` and `poll` closures."""

    def is_removed(mut self) -> Bool:
        ...

    def do_poll(mut self, kind: PollType) raises -> PollOutcome:
        ...


def removed[D: PollTarget](mut device: D) -> Bool:
    """`removed(device)`: `device.is_lost()` (no `GetDeviceRemovedReason` off Windows)."""
    return device.is_removed()


def poll_using[D: PollTarget](mut target: D, kind: PollType) raises -> HealthPoll:
    if target.is_removed():
        return HealthPoll(PollFailed.Lost())
    try:
        var out = target.do_poll(kind)
        if target.is_removed():
            return HealthPoll(PollFailed.Lost())
        if out.ok:
            return HealthPoll(out.status)
        return HealthPoll(PollFailed.Wait(out.err.copy()))
    except e:
        return lost_or_resume(String(e))


def lost_or_resume(message: String) raises -> HealthPoll:
    if message.startswith("Error in Device::poll"):
        return HealthPoll(PollFailed.Lost())
    raise Error(message)


def poll[D: PollTarget](mut device: D, kind: PollType) raises -> HealthPoll:
    return poll_using(device, kind)


struct Removal(Copyable):
    def __init__(out self):
        pass

    @staticmethod
    def watch() -> Removal:
        return Removal()

    def removed(self) -> Bool:
        return False


def instance_is_current(instance: Int) -> Bool:
    _ = instance
    return True


# -- instance cache ----------------------------------------------------------------------------
@fieldwise_init
struct CacheKey(Copyable, ImplicitlyCopyable, Equatable):
    var a: Int
    var b: Int


@fieldwise_init
struct CacheEntry(Copyable):
    var key: CacheKey
    var is_direct: Bool
    var instance: Int


struct Created(Copyable):
    """`(I, bool)` made by `create`."""
    var instance: Int
    var is_direct: Bool

    def __init__(out self, instance: Int, is_direct: Bool):
        self.instance = instance
        self.is_direct = is_direct


struct InstanceCache(Copyable):
    var entries: List[CacheEntry]
    var locked: Bool

    def __init__(out self):
        self.entries = List[CacheEntry]()
        self.locked = False


trait CacheDriver:
    def is_current(mut self, instance: Int) -> Bool:
        ...

    def create(mut self, mut cache: InstanceCache) -> Created:
        ...

    def current_gen(mut self, mut cache: InstanceCache) -> UInt64:
        ...

    def release(mut self, mut cache: InstanceCache, instance: Int):
        """Drop of a retired or redundant instance (runs with `cache.locked == False`)."""
        ...


def cached_instance[D: CacheDriver](
    mut cache: InstanceCache, key: CacheKey, require_non_direct: Bool, mut driver: D
) -> Int:
    for index in range(len(cache.entries)):
        if cache.entries[index].key == key and (not require_non_direct or not cache.entries[index].is_direct):
            if driver.is_current(cache.entries[index].instance):
                return cache.entries[index].instance
            var fresh = driver.create(cache)
            cache.entries[index] = CacheEntry(key, fresh.is_direct, fresh.instance)
            return fresh.instance
    var fresh2 = driver.create(cache)
    cache.entries.append(CacheEntry(key, fresh2.is_direct, fresh2.instance))
    return fresh2.instance


def cached_instance_unlocked[D: CacheDriver](
    mut cache: InstanceCache,
    key: CacheKey,
    require_non_direct: Bool,
    expected_gen: UInt64,
    mut driver: D,
) -> Int:
    cache.locked = True
    for i in range(len(cache.entries)):
        if cache.entries[i].key == key and (not require_non_direct or not cache.entries[i].is_direct):
            if driver.is_current(cache.entries[i].instance):
                var hit = cache.entries[i].instance
                cache.locked = False
                return hit
            break
    cache.locked = False

    var fresh = driver.create(cache)

    cache.locked = True
    var chosen: Int
    var retired = Optional[Int]()
    if driver.current_gen(cache) != expected_gen:
        chosen = fresh.instance
    else:
        var found = -1
        for i in range(len(cache.entries)):
            if cache.entries[i].key == key and (not require_non_direct or not cache.entries[i].is_direct):
                found = i
                break
        if found >= 0:
            if driver.is_current(cache.entries[found].instance):
                chosen = cache.entries[found].instance
                retired = Optional[Int](fresh.instance)
            else:
                var prev = cache.entries[found].instance
                cache.entries[found] = CacheEntry(key, fresh.is_direct, fresh.instance)
                chosen = fresh.instance
                retired = Optional[Int](prev)
        else:
            cache.entries.append(CacheEntry(key, fresh.is_direct, fresh.instance))
            chosen = fresh.instance
    cache.locked = False
    if retired:
        driver.release(cache, retired.value())
    return chosen


# -- error scopes ---------------------------------------------------------------------------
struct ScopeErrors(Copyable):
    var memory: Optional[GpuError]
    var internal: Optional[GpuError]
    var validation: Optional[GpuError]

    def __init__(out self):
        self.memory = None
        self.internal = None
        self.validation = None


trait ScopeDriver:
    def push(mut self, filter: ErrorFilter) -> UInt64:
        ...

    def run_op(mut self):
        ...

    def pop(mut self, scope_id: UInt64) -> Optional[GpuError]:
        ...


def with_error_scopes_using[D: ScopeDriver](mut driver: D) -> ScopeErrors:
    """Pushes Validation, OutOfMemory, Internal, runs the op, pops Internal, OutOfMemory,
    Validation (strict reverse order, never short-circuiting)."""
    var validation = driver.push(ErrorFilter.Validation)
    var memory = driver.push(ErrorFilter.OutOfMemory)
    var internal = driver.push(ErrorFilter.Internal)
    driver.run_op()
    var out = ScopeErrors()
    out.internal = driver.pop(internal)
    out.memory = driver.pop(memory)
    out.validation = driver.pop(validation)
    return out^
