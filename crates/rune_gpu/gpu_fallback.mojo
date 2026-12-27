# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/fallback.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""GPU adapter fallback chain: an explicit state machine and pure policy for moving to the next
adapter when the picked one cannot draw a surface (see the Rust module docs).

Deviations: `Instant`/`Duration` are `UInt64` nanosecond counts (`rune_core::time` is not ported;
`now()` reads `std.time.perf_counter_ns`); `pick_with_lazy_gl` is fixed to `T = AdapterInfo`,
`E = String` and its three closures are the `LazyGlDriver` trait; `pick_best_adapter_filtered`
takes a thin `def(AdapterInfo) -> Bool` pointer; `State` is mutated in place only on handled
transitions (Rust replaced it with `Done` and put it back); `pick_linux_ranked` (needs a real
instance) belongs to the Linux native backend and is not ported.
"""

from rune_core.machine import Effects
from rune_core.gpu_adapter_info import AdapterInfo, Backend, DeviceType
from rune_gpu.gpu_present_policy import is_nvidia_kepler_nvk
from rune_gpu.gpu_software import (
    is_software_adapter,
    is_software_adapter_fields,
    is_software_info,
)
from rune_gpu.gpu_types import PowerPreference

comptime Instant = UInt64
"""Monotonic nanoseconds."""
comptime Duration = UInt64
"""Nanoseconds."""
comptime NANOS_PER_SEC: UInt64 = 1_000_000_000


def now() -> Instant:
    from std.time import perf_counter_ns

    return UInt64(perf_counter_ns())


def duration_from_secs(s: UInt64) -> Duration:
    return s * NANOS_PER_SEC


def duration_from_millis(ms: UInt64) -> Duration:
    return ms * 1_000_000


def saturating_duration_since(later: Instant, earlier: Instant) -> Duration:
    if later >= earlier:
        return later - earlier
    return 0


enum Policy(Copyable, ImplicitlyCopyable, Equatable):
    case Automatic
    case Pinned

    def debug(self) -> String:
        match self:
            case Policy.Automatic:
                return "Automatic"
            case Policy.Pinned:
                return "Pinned"


enum Failure(Copyable, ImplicitlyCopyable, Equatable):
    case DeviceCreate
    case SurfaceUnsupported
    case SurfaceRefused
    case ShaderRejected
    case OutOfMemory
    case DeviceLost
    case RepeatedDeviceLost
    case SurfaceCreate

    def debug(self) -> String:
        match self:
            case Failure.DeviceCreate:
                return "DeviceCreate"
            case Failure.SurfaceUnsupported:
                return "SurfaceUnsupported"
            case Failure.SurfaceRefused:
                return "SurfaceRefused"
            case Failure.ShaderRejected:
                return "ShaderRejected"
            case Failure.OutOfMemory:
                return "OutOfMemory"
            case Failure.DeviceLost:
                return "DeviceLost"
            case Failure.RepeatedDeviceLost:
                return "RepeatedDeviceLost"
            case Failure.SurfaceCreate:
                return "SurfaceCreate"


enum Decision(Copyable, ImplicitlyCopyable, Equatable):
    case MoveOn
    case Stop

    def debug(self) -> String:
        match self:
            case Decision.MoveOn:
                return "MoveOn"
            case Decision.Stop:
                return "Stop"


def decide(policy: Policy, failure: Failure) -> Decision:
    match policy:
        case Policy.Pinned:
            return Decision.Stop
        case Policy.Automatic:
            match failure:
                case (
                    Failure.DeviceCreate
                    | Failure.SurfaceUnsupported
                    | Failure.SurfaceRefused
                    | Failure.ShaderRejected
                    | Failure.RepeatedDeviceLost
                ):
                    return Decision.MoveOn
                case Failure.OutOfMemory | Failure.DeviceLost | Failure.SurfaceCreate:
                    return Decision.Stop


def power_rank(device: DeviceType) -> UInt8:
    match device:
        case DeviceType.IntegratedGpu:
            return 0
        case DeviceType.DiscreteGpu:
            return 1
        case DeviceType.VirtualGpu:
            return 2
        case DeviceType.Other:
            return 3
        case DeviceType.Cpu:
            return 4


def backend_rank(backend: Backend) -> UInt8:
    match backend:
        case Backend.Vulkan | Backend.Metal | Backend.Dx12 | Backend.BrowserWebGpu:
            return 0
        case Backend.Gl:
            return 1
        case Backend.Noop:
            return 2


@fieldwise_init
struct RankKey(Copyable, ImplicitlyCopyable, Equatable):
    """`(bool, u8, u8, usize)`."""
    var is_software: Bool
    var backend: UInt8
    var device: UInt8
    var index: Int


def adapter_rank_key(info: AdapterInfo, power: PowerPreference, index: Int) -> RankKey:
    var is_software = adapter_tier(info) != 0
    var backend = backend_rank(info.backend)
    var device: UInt8
    match power:
        case PowerPreference.LowPower:
            device = power_rank(info.device_type)
        case PowerPreference.HighPerformance:
            match info.device_type:
                case DeviceType.DiscreteGpu:
                    device = 0
                case DeviceType.IntegratedGpu:
                    device = 1
                case DeviceType.VirtualGpu:
                    device = 2
                case DeviceType.Other:
                    device = 3
                case DeviceType.Cpu:
                    device = 4
        case PowerPreference.None_:
            device = 0
    return RankKey(is_software, backend, device, index)


def adapter_tier(info: AdapterInfo) -> UInt8:
    if is_software_info(info):
        return 2
    if is_nvidia_kepler_nvk(info):
        return 1
    return 0


@fieldwise_init
struct AdapterEntry(Copyable):
    """`(AdapterInfo, bool)`: the info and whether the adapter is usable for the surface."""
    var info: AdapterInfo
    var usable: Bool


def _key_less(a0: UInt8, a1: UInt8, a2: UInt8, a3: Int, b0: UInt8, b1: UInt8, b2: UInt8, b3: Int) -> Bool:
    if a0 != b0:
        return a0 < b0
    if a1 != b1:
        return a1 < b1
    if a2 != b2:
        return a2 < b2
    return a3 < b3


def pick_best_adapter_filtered(
    power: PowerPreference, adapters: List[AdapterEntry], allow: def(AdapterInfo) thin -> Bool
) -> Optional[Int]:
    var best = -1
    var bt: UInt8 = 0
    var bb: UInt8 = 0
    var bd: UInt8 = 0
    var bi = 0
    for index in range(len(adapters)):
        if not adapters[index].usable or not allow(adapters[index].info):
            continue
        var rk = adapter_rank_key(adapters[index].info, power, index)
        var tier = adapter_tier(adapters[index].info)
        if best < 0 or _key_less(tier, rk.backend, rk.device, rk.index, bt, bb, bd, bi):
            best = index
            bt = tier
            bb = rk.backend
            bd = rk.device
            bi = rk.index
    if best < 0:
        return None
    return Optional[Int](best)


def _allow_all(info: AdapterInfo) -> Bool:
    return True


def pick_best_adapter(power: PowerPreference, adapters: List[AdapterEntry]) -> Optional[Int]:
    return pick_best_adapter_filtered(power, adapters, _allow_all)


enum LazyGlKind(Copyable, ImplicitlyCopyable, Equatable):
    case Primary
    case Gl


@fieldwise_init
struct LazyGlChoice(Copyable):
    """`LazyGlChoice<AdapterInfo>`: `kind` is `Primary` or `Gl`."""
    var kind: LazyGlKind
    var value: AdapterInfo


struct AdapterResult(Copyable):
    """`Result<AdapterInfo, String>`."""
    var ok: Optional[AdapterInfo]
    var err: String

    def __init__(out self, info: AdapterInfo):
        self.ok = Optional[AdapterInfo](info.copy())
        self.err = String("")

    def __init__(out self, err: String):
        self.ok = None
        self.err = err

    def is_ok(self) -> Bool:
        return Bool(self.ok)


@fieldwise_init
struct LazyGlOutcome(Copyable):
    """`Result<LazyGlChoice, String>`."""
    var choice: Optional[LazyGlChoice]
    var err: String

    def is_ok(self) -> Bool:
        return Bool(self.choice)


trait LazyGlDriver:
    def is_pinned(self, info: AdapterInfo) -> Bool:
        ...

    def is_software(self, info: AdapterInfo) -> Bool:
        ...

    def probe_gl(mut self) -> AdapterResult:
        ...


def pick_with_lazy_gl[D: LazyGlDriver](
    primary: AdapterResult, allow_gl: Bool, allow_software_gl: Bool, mut driver: D
) -> LazyGlOutcome:
    if primary.is_ok():
        var vk = primary.ok.value().copy()
        if driver.is_pinned(vk) or not driver.is_software(vk):
            return LazyGlOutcome(Optional[LazyGlChoice](LazyGlChoice(LazyGlKind.Primary, vk^)), String(""))
        if not allow_gl:
            return LazyGlOutcome(Optional[LazyGlChoice](LazyGlChoice(LazyGlKind.Primary, vk^)), String(""))
        var gl = driver.probe_gl()
        if gl.is_ok() and not driver.is_software(gl.ok.value()):
            return LazyGlOutcome(Optional[LazyGlChoice](LazyGlChoice(LazyGlKind.Gl, gl.ok.value().copy())), String(""))
        return LazyGlOutcome(Optional[LazyGlChoice](LazyGlChoice(LazyGlKind.Primary, vk^)), String(""))
    if not allow_gl:
        return LazyGlOutcome(None, primary.err)
    var gl2 = driver.probe_gl()
    if gl2.is_ok() and (allow_software_gl or not driver.is_software(gl2.ok.value())):
        return LazyGlOutcome(Optional[LazyGlChoice](LazyGlChoice(LazyGlKind.Gl, gl2.ok.value().copy())), String(""))
    return LazyGlOutcome(None, primary.err)


@fieldwise_init
struct Candidate(Copyable, Equatable):
    var index: Int
    var name: String
    var backend: Backend
    var device_type: DeviceType
    var vendor: UInt32
    var device: UInt32
    var pci: String
    var surface_supported: Bool
    var translucent: Bool

    @staticmethod
    def from_info(index: Int, info: AdapterInfo, surface_supported: Bool, translucent: Bool) -> Candidate:
        return Candidate(
            index, info.name, info.backend, info.device_type, info.vendor, info.device,
            info.device_pci_bus_id, surface_supported, translucent,
        )

    def same_adapter(self, other: Candidate) -> Bool:
        from rune_gpu.gpu_str import eq_ignore_ascii_case

        return (
            self.backend == other.backend
            and self.vendor == other.vendor
            and self.device == other.device
            and self.device_type == other.device_type
            and self.name == other.name
            and eq_ignore_ascii_case(self.pci, other.pci)
        )

    def is_software(self) -> Bool:
        return is_software_adapter_fields(self.backend, self.device_type, self.name)


def same_pci(a: String, b: String) -> Bool:
    from rune_gpu.gpu_str import eq_ignore_ascii_case

    return len(a.as_bytes()) != 0 and eq_ignore_ascii_case(a, b)


@fieldwise_init
struct DisplayId(Copyable, ImplicitlyCopyable, Equatable):
    """`(vendor, device)` of a GPU driving a display."""
    var vendor: UInt32
    var device: UInt32


struct _OrderKey(Copyable):
    var is_cpu: Bool
    var not_compositor: Bool
    var display_rank: Int
    var lacks_translucent: Bool
    var backend: UInt8
    var power: UInt8
    var index: Int

    def __init__(
        out self, is_cpu: Bool, not_compositor: Bool, display_rank: Int, lacks_translucent: Bool,
        backend: UInt8, power: UInt8, index: Int,
    ):
        self.is_cpu = is_cpu
        self.not_compositor = not_compositor
        self.display_rank = display_rank
        self.lacks_translucent = lacks_translucent
        self.backend = backend
        self.power = power
        self.index = index

    def less(self, o: _OrderKey) -> Bool:
        if self.is_cpu != o.is_cpu:
            return not self.is_cpu
        if self.not_compositor != o.not_compositor:
            return not self.not_compositor
        if self.display_rank != o.display_rank:
            return self.display_rank < o.display_rank
        if self.lacks_translucent != o.lacks_translucent:
            return not self.lacks_translucent
        if self.backend != o.backend:
            return self.backend < o.backend
        if self.power != o.power:
            return self.power < o.power
        return self.index < o.index


def order_fallbacks(
    tried: List[Candidate],
    candidates: List[Candidate],
    displays: List[DisplayId],
    compositor_pci: Optional[String],
    want_translucent: Bool,
) -> List[Int]:
    var keyed = List[_OrderKey]()
    for ci in range(len(candidates)):
        ref candidate = candidates[ci]
        if not candidate.surface_supported:
            continue
        var seen_any = False
        for t in range(len(tried)):
            if tried[t].same_adapter(candidate):
                seen_any = True
                break
        if seen_any:
            continue
        var is_cpu = candidate.is_software()
        var not_compositor = False
        if compositor_pci:
            not_compositor = not same_pci(compositor_pci.value(), candidate.pci)
        var display_rank = Int.max
        if not is_cpu:
            for p in range(len(displays)):
                if displays[p].vendor == candidate.vendor and displays[p].device == candidate.device:
                    display_rank = p
                    break
        var lacks_translucent = want_translucent and not candidate.translucent
        keyed.append(
            _OrderKey(
                is_cpu, not_compositor, display_rank, lacks_translucent,
                backend_rank(candidate.backend), power_rank(candidate.device_type), candidate.index,
            )
        )
    # insertion sort (the key ends in the unique index, so it is a total order)
    for i in range(1, len(keyed)):
        var j = i
        while j > 0 and keyed[j].less(keyed[j - 1]):
            var tmp = keyed[j].copy()
            keyed[j] = keyed[j - 1].copy()
            keyed[j - 1] = tmp^
            j -= 1
    var out = List[Int]()
    for k in range(len(keyed)):
        out.append(keyed[k].index)
    return out^


union State(Copyable, Equatable):
    case First(Policy)
    case NeedFallbacks(String)
    case Trying(Int, List[Int], String)  # current, remaining stack (back tried next), first_error
    case Done()
    case Exhausted(String)

    @staticmethod
    def first(policy: Policy) -> State:
        return State.First(policy)

    @staticmethod
    def need_fallbacks(first_error: String) -> State:
        return State.NeedFallbacks(first_error)

    def first_error(self) -> Optional[String]:
        match self:
            case State.NeedFallbacks(e):
                return Optional[String](e)
            case State.Trying(_, _, e):
                return Optional[String](e)
            case State.First(_) | State.Done() | State.Exhausted(_):
                return None


union Event(Copyable, Equatable):
    case Succeeded()
    case Failed(Failure, String)
    case Candidates(List[Int])


union Effect(Copyable, Equatable):
    case EnumerateFallbacks()
    case TryCandidate(Int)
    case FinishOk(Bool)  # fell_back
    case FinishErr(String)


def step(mut state: State, var event: Event) -> Effects[Effect]:
    var current = state.copy()
    match current:
        case State.First(policy):
            match event:
                case Event.Succeeded():
                    state = State.Done()
                    return Effects[Effect].one(Effect.FinishOk(False))
                case Event.Failed(kind, error):
                    match decide(policy, kind):
                        case Decision.MoveOn:
                            state = State.NeedFallbacks(error)
                            return Effects[Effect].one(Effect.EnumerateFallbacks())
                        case Decision.Stop:
                            state = State.Exhausted(error)
                            return Effects[Effect].one(Effect.FinishErr(error))
                case _:
                    return Effects[Effect].none()
        case State.NeedFallbacks(first_error):
            match event:
                case Event.Candidates(cands):
                    var candidates = cands.copy()
                    candidates.reverse()
                    if len(candidates) > 0:
                        var next = candidates.pop()
                        state = State.Trying(next, candidates^, first_error)
                        return Effects[Effect].one(Effect.TryCandidate(next))
                    state = State.Exhausted(first_error)
                    return Effects[Effect].one(Effect.FinishErr(first_error))
                case _:
                    return Effects[Effect].none()
        case State.Trying(_, rem, first_error):
            match event:
                case Event.Succeeded():
                    state = State.Done()
                    return Effects[Effect].one(Effect.FinishOk(True))
                case Event.Failed(kind, error):
                    match decide(Policy.Automatic, kind):
                        case Decision.MoveOn:
                            var remaining = rem.copy()
                            if len(remaining) > 0:
                                var next = remaining.pop()
                                state = State.Trying(next, remaining^, first_error)
                                return Effects[Effect].one(Effect.TryCandidate(next))
                            state = State.Exhausted(first_error)
                            return Effects[Effect].one(Effect.FinishErr(first_error))
                        case Decision.Stop:
                            state = State.Exhausted(error)
                            return Effects[Effect].one(Effect.FinishErr(error))
                case _:
                    return Effects[Effect].none()
        case _:
            return Effects[Effect].none()


comptime LOSS_LIMIT: UInt8 = 3
comptime FORGIVE_LOSS: Duration = 5 * 60 * NANOS_PER_SEC


def software_fallback_available() -> Bool:
    from std.sys.info import CompilationTarget

    return not CompilationTarget.is_macos()


enum GpuMode(Copyable, ImplicitlyCopyable, Equatable):
    case Hardware
    case Software

    def debug(self) -> String:
        match self:
            case GpuMode.Hardware:
                return "Hardware"
            case GpuMode.Software:
                return "Software"


union LossState(Copyable, Equatable):
    case Clean(GpuMode)
    case Counting(GpuMode, UInt8, Instant)
    case GivenUp()

    @staticmethod
    def default() -> LossState:
        return LossState.Clean(GpuMode.Hardware)

    @staticmethod
    def for_mode(mode: GpuMode) -> LossState:
        return LossState.Clean(mode)

    def mode(self) -> Optional[GpuMode]:
        match self:
            case LossState.Clean(m):
                return Optional[GpuMode](m)
            case LossState.Counting(m, _, _):
                return Optional[GpuMode](m)
            case LossState.GivenUp():
                return None

    def effective_losses(self, now: Instant) -> UInt8:
        match self:
            case LossState.Clean(_):
                return 0
            case LossState.Counting(_, losses, last_loss):
                var elapsed = saturating_duration_since(now, last_loss)
                var forgiven = min(elapsed // NANOS_PER_SEC // (FORGIVE_LOSS // NANOS_PER_SEC), UInt64(losses))
                return losses - UInt8(forgiven)
            case LossState.GivenUp():
                return LOSS_LIMIT

    def next_backoff(self, now: Instant, policy: Policy, software_available: Bool, base: Duration) -> Optional[Instant]:
        match self:
            case LossState.GivenUp():
                return None
            case LossState.Clean(_):
                return Optional[Instant](now + base)
            case LossState.Counting(mode, _, _):
                var remaining = self.effective_losses(now)
                var can_fallback = (
                    mode == GpuMode.Hardware
                    and software_available
                    and decide(policy, Failure.RepeatedDeviceLost) == Decision.MoveOn
                )
                var sat = UInt16(remaining) + 1
                if sat >= UInt16(LOSS_LIMIT) and not can_fallback:
                    return None
                return Optional[Instant](now + base * UInt64(max(remaining, UInt8(1))))


union LossEvent(Copyable, Equatable):
    case Replace(Instant, Policy, Bool)  # now, policy, software_available
    case ReplaceFailed(Instant)
    case OnSoftware()
    case NoSoftwareAdapter()


union LossEffect(Copyable, Equatable):
    case Replace(GpuMode, Bool)  # mode, switched_to_software
    case GiveUp()


def step_loss(mut state: LossState, event: LossEvent) -> Effects[LossEffect]:
    var cur = state.copy()
    match event:
        case LossEvent.Replace(now, policy, software_available):
            var mode_opt = cur.mode()
            if not mode_opt:
                return Effects[LossEffect].one(LossEffect.GiveUp())
            var mode = mode_opt.value()
            var count = state.effective_losses(now)
            if count < 255:
                count += 1
            if count < LOSS_LIMIT:
                state = LossState.Counting(mode, count, now)
                return Effects[LossEffect].one(LossEffect.Replace(mode, False))
            elif (
                mode == GpuMode.Hardware
                and software_available
                and decide(policy, Failure.RepeatedDeviceLost) == Decision.MoveOn
            ):
                state = LossState.Clean(GpuMode.Software)
                return Effects[LossEffect].one(LossEffect.Replace(GpuMode.Software, True))
            else:
                state = LossState.GivenUp()
                return Effects[LossEffect].one(LossEffect.GiveUp())
        case LossEvent.ReplaceFailed(now):
            match cur:
                case LossState.Clean(m):
                    if m == GpuMode.Software:
                        state = LossState.Counting(GpuMode.Software, 1, now)
                case _:
                    pass
            return Effects[LossEffect].none()
        case LossEvent.OnSoftware():
            match cur:
                case LossState.Clean(m):
                    if m == GpuMode.Hardware:
                        state = LossState.Clean(GpuMode.Software)
                case LossState.Counting(m, _, _):
                    if m == GpuMode.Hardware:
                        state = LossState.Clean(GpuMode.Software)
                case _:
                    pass
            return Effects[LossEffect].none()
        case LossEvent.NoSoftwareAdapter():
            state = LossState.GivenUp()
            return Effects[LossEffect].none()
