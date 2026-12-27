# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/pick.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Choosing the GPU adapter (see the Rust module docs for the order of overrides).

Deviations: the `enumerate` / `request` / `displays` / `software_label` closures and the app
selector callback are the `PickSource` trait (a struct holding the state those closures captured);
adapters are `Int` handles (`A = Int`) into a caller-owned arena; `AppSelector::Callback` carries a
selector id that `PickSource.app_select` evaluates; sysfs `Path` arguments are `String`s; the
diagnostic hook (`rune_core::diagnostic::emit`) is an explicit `DiagnosticLog`; the Windows DXGI
and Linux dmabuf parts, `log`/`gpu_log` printing and `power::preferred` are not ported (no
native instance in this step). `pick_quiet`/`pick`/`pick_software` over an instance live in
`gpu_instance.mojo` (they need the noop `Instance`).
"""

from rune_core.gpu_adapter_info import AdapterInfo, Backend, DeviceType
from rune_gpu.gpu_fallback import (
    AdapterEntry,
    DisplayId,
    Policy,
    backend_rank,
    pick_best_adapter_filtered,
    power_rank,
    same_pci,
)
from rune_gpu.gpu_present_policy import INTEL_VENDOR_ID, is_intel_haswell_device_id, is_nvidia_kepler_nvk
from rune_gpu.gpu_software import is_software_adapter, is_software_info
from rune_gpu.gpu_str import contains_ignore_case, env_var, eq_ignore_ascii_case
from rune_gpu.gpu_types import PowerPreference, RequestAdapterError

comptime WARP_VENDOR_ID: UInt32 = 0x1414
comptime WARP_DEVICE_ID: UInt32 = 0x008C


union Reason(Copyable, Equatable):
    case EnvName()
    case AppAdapter()
    case EnvPower()
    case AppPower(PowerPreference)
    case Compositor()
    case Display()
    case WindowGpu()
    case LowPower()
    case SoftwareFallback()

    def describe(self) -> String:
        match self:
            case Reason.EnvName():
                return "WGPU_ADAPTER_NAME"
            case Reason.AppAdapter():
                return "app adapter selector"
            case Reason.EnvPower():
                return "WGPU_POWER_PREF"
            case Reason.AppPower(p):
                if p == PowerPreference.HighPerformance:
                    return "app power preference (HighPerformance)"
                if p == PowerPreference.LowPower:
                    return "app power preference (LowPower)"
                return "app power preference"
            case Reason.Compositor():
                return "the compositor's GPU"
            case Reason.Display():
                return "the GPU driving the primary display"
            case Reason.WindowGpu():
                return "the GPU a window would get (it drives the primary display)"
            case Reason.LowPower():
                return "lowest power"
            case Reason.SoftwareFallback():
                return "software fallback after repeated device loss"

    def is_from_env(self) -> Bool:
        match self:
            case Reason.EnvName() | Reason.EnvPower():
                return True
            case _:
                return False

    def policy(self) -> Policy:
        match self:
            case Reason.EnvName() | Reason.SoftwareFallback():
                return Policy.Pinned
            case _:
                return Policy.Automatic


@fieldwise_init
struct Pick(Copyable):
    var adapter: Int
    var reason: Reason
    var compositor: Optional[String]

    def from_env(self) -> Bool:
        return self.reason.is_from_env()

    def policy(self) -> Policy:
        return self.reason.policy()

    def on_compositor_device(self, info: AdapterInfo) -> Bool:
        return Bool(self.compositor) and same_pci(self.compositor.value(), info.device_pci_bus_id)

    def shows(self, info: AdapterInfo) -> Bool:
        return shows(self.compositor, info.device_pci_bus_id)


def shows(compositor: Optional[String], pci: String) -> Bool:
    if not compositor:
        return True
    return same_pci(compositor.value(), pci)


@fieldwise_init
struct ExplicitPower(Copyable):
    var power: PowerPreference
    var reason: Reason


def explicit_power(env_power: Optional[PowerPreference], app_power: Optional[PowerPreference]) -> Optional[ExplicitPower]:
    if env_power:
        return Optional[ExplicitPower](ExplicitPower(env_power.value(), Reason.EnvPower()))
    if app_power and app_power.value() != PowerPreference.None_:
        return Optional[ExplicitPower](ExplicitPower(app_power.value(), Reason.AppPower(app_power.value())))
    return None


def is_auto_deferred_info(info: AdapterInfo) -> Bool:
    return is_software_info(info) or is_nvidia_kepler_nvk(info)


union PickError(Copyable, Equatable):
    case NoHardwareAdapter(String)
    case Unavailable(String)
    case ProbeFailed(String)

    def into_message(self) -> String:
        match self:
            case PickError.NoHardwareAdapter(m):
                return m
            case PickError.Unavailable(m):
                return m
            case PickError.ProbeFailed(m):
                return m

    @staticmethod
    def from_request(error: RequestAdapterError) -> PickError:
        var msg = String("no GPU adapter: ") + error.display()
        match error:
            case RequestAdapterError.ProbeFailed(_, _):
                return PickError.ProbeFailed(msg)
            case RequestAdapterError.NotFound(_, _, _, _, _, _):
                return PickError.Unavailable(msg)
            case RequestAdapterError.EnvNotSet():
                return PickError.Unavailable(msg)

    def is_no_hardware(self) -> Bool:
        match self:
            case PickError.NoHardwareAdapter(_):
                return True
            case _:
                return False

    def is_unavailable(self) -> Bool:
        match self:
            case PickError.Unavailable(_):
                return True
            case _:
                return False

    def is_probe_failed(self) -> Bool:
        match self:
            case PickError.ProbeFailed(_):
                return True
            case _:
                return False


union AppSelector(Copyable):
    case None_()
    case Callback(Int)  # selector id, evaluated by PickSource.app_select
    case Preselected(Optional[Int])


struct EnumResult(Copyable):
    """`(Vec<A>, Vec<(AdapterInfo, bool)>)`."""
    var adapters: List[Int]
    var infos: List[AdapterEntry]

    def __init__(out self, var adapters: List[Int], var infos: List[AdapterEntry]):
        self.adapters = adapters^
        self.infos = infos^

    def __init__(out self):
        self.adapters = List[Int]()
        self.infos = List[AdapterEntry]()


struct RequestResult(Copyable):
    """`Result<A, String>`."""
    var adapter: Optional[Int]
    var err: String

    def __init__(out self, adapter: Int):
        self.adapter = Optional[Int](adapter)
        self.err = String("")

    def __init__(out self, err: String):
        self.adapter = None
        self.err = err


trait PickSource:
    def enumerate(mut self) -> EnumResult:
        ...

    def displays(mut self) -> List[DisplayId]:
        ...

    def request(mut self, power: PowerPreference) -> RequestResult:
        ...

    def software_label(mut self, adapter: Int) -> Optional[String]:
        ...

    def app_select(mut self, selector: Int, infos: List[AdapterInfo]) -> Optional[Int]:
        ...


struct PickOutcome(Copyable):
    """`Result<(A, Reason, Option<usize>), PickError>`."""
    var adapter: Int
    var reason: Reason
    var enumerated: Optional[Int]
    var ok: Bool
    var err: PickError

    def __init__(out self, adapter: Int, var reason: Reason, enumerated: Optional[Int]):
        self.adapter = adapter
        self.reason = reason^
        self.enumerated = enumerated
        self.ok = True
        self.err = PickError.Unavailable(String(""))

    def __init__(out self, var err: PickError):
        self.adapter = -1
        self.reason = Reason.LowPower()
        self.enumerated = None
        self.ok = False
        self.err = err^

    def into_message(self) -> String:
        return self.err.into_message()


struct _Cache(Copyable):
    var filled: Bool
    var data: EnumResult

    def __init__(out self):
        self.filled = False
        self.data = EnumResult()


def _fill[S: PickSource](mut cache: _Cache, mut src: S):
    if not cache.filled:
        cache.data = src.enumerate()
        cache.filled = True


def _hardware_count(infos: List[AdapterEntry]) -> Int:
    var n = 0
    for i in range(len(infos)):
        if not is_software_info(infos[i].info):
            n += 1
    return n


def _not_deferred(info: AdapterInfo) -> Bool:
    return not is_auto_deferred_info(info)


def _no_hw_msg(infos: List[AdapterEntry], label: String) -> String:
    for i in range(len(infos)):
        if infos[i].usable and is_nvidia_kepler_nvk(infos[i].info):
            return String("only deferred NVIDIA Kepler NVK GPU adapter available (") + label + ")"
    return String("only software GPU adapter available (") + label + ")"


def _check_hw[S: PickSource](
    adapter: Int, var reason: Reason, power: PowerPreference, count: Optional[Int], hardware_only: Bool,
    mut cache: _Cache, mut src: S,
) -> PickOutcome:
    if hardware_only:
        var label = src.software_label(adapter)
        if label:
            _fill(cache, src)
            var c = Optional[Int](_hardware_count(cache.data.infos))
            var index = pick_best_adapter_filtered(power, cache.data.infos, _not_deferred)
            if index:
                return PickOutcome(cache.data.adapters[index.value()], reason^, c)
            return PickOutcome(PickError.NoHardwareAdapter(_no_hw_msg(cache.data.infos, label.value())))
    return PickOutcome(adapter, reason^, count)


def _try_request[S: PickSource](
    power: PowerPreference, var reason: Reason, count: Optional[Int], hardware_only: Bool,
    mut cache: _Cache, mut src: S,
) -> PickOutcome:
    if hardware_only and cache.filled:
        var any_hw = False
        for i in range(len(cache.data.infos)):
            if cache.data.infos[i].usable and not is_auto_deferred_info(cache.data.infos[i].info):
                any_hw = True
                break
        if not any_hw:
            for i in range(len(cache.data.infos)):
                if cache.data.infos[i].usable:
                    var info = cache.data.infos[i].info.copy()
                    var label = info.name if len(info.name.as_bytes()) != 0 else info.device_type.debug()
                    return PickOutcome(PickError.NoHardwareAdapter(_no_hw_msg(cache.data.infos, label)))
    var r = src.request(power)
    if not r.adapter:
        return PickOutcome(PickError.Unavailable(r.err))
    return _check_hw(r.adapter.value(), reason^, power, count, hardware_only, cache, src)


def pick_with_selector_and_requirement[S: PickSource](
    env_name: Optional[String],
    app_selector: AppSelector,
    env_power: Optional[PowerPreference],
    app_power: Optional[PowerPreference],
    compositor: Optional[String],
    has_surface: Bool,
    presented: Bool,
    hardware_only: Bool,
    mut src: S,
) -> PickOutcome:
    var cache = _Cache()
    var enumerated: Optional[Int] = None
    if env_name:
        var name = env_name.value()
        _fill(cache, src)
        var found = by_name(name, cache.data.infos)
        enumerated = Optional[Int](len(cache.data.infos))
        if not found:
            return PickOutcome(
                PickError.Unavailable(String("no GPU adapter matches WGPU_ADAPTER_NAME=") + _debug_str(name))
            )
        return PickOutcome(cache.data.adapters[found.value()], Reason.EnvName(), enumerated)
    var run_selector = True
    match app_selector:
        case AppSelector.None_():
            run_selector = False
        case AppSelector.Preselected(idx):
            run_selector = Bool(idx)
        case AppSelector.Callback(_):
            pass
    if run_selector:
        _fill(cache, src)
        enumerated = Optional[Int](_hardware_count(cache.data.infos))
        var chosen: Optional[Int] = None
        match app_selector:
            case AppSelector.Callback(sid):
                chosen = by_selector(sid, compositor, cache.data.infos, src)
            case AppSelector.Preselected(idx2):
                chosen = by_selected_index(idx2, compositor, cache.data.infos)
            case AppSelector.None_():
                pass
        if chosen and (not hardware_only or not is_auto_deferred_info(cache.data.infos[chosen.value()].info)):
            return PickOutcome(cache.data.adapters[chosen.value()], Reason.AppAdapter(), enumerated)
    var ep = explicit_power(env_power, app_power)
    if ep:
        var e = ep.value().copy()
        return _try_request(e.power, e.reason.copy(), enumerated, hardware_only, cache, src)
    if compositor:
        _fill(cache, src)
        enumerated = Optional[Int](_hardware_count(cache.data.infos))
        var idx3 = by_pci(compositor.value(), cache.data.infos)
        if idx3 and (not hardware_only or not is_auto_deferred_info(cache.data.infos[idx3.value()].info)):
            return PickOutcome(cache.data.adapters[idx3.value()], Reason.Compositor(), enumerated)
    var displays = src.displays()
    if len(displays) != 0:
        _fill(cache, src)
        enumerated = Optional[Int](_hardware_count(cache.data.infos))
        var found2: Optional[Int] = None
        if hardware_only:
            for d in range(len(displays)):
                for i in range(len(cache.data.infos)):
                    var e2 = cache.data.infos[i].copy()
                    if (
                        e2.usable
                        and not is_auto_deferred_info(e2.info)
                        and e2.info.vendor == displays[d].vendor
                        and e2.info.device == displays[d].device
                    ):
                        found2 = Optional[Int](i)
                        break
                if found2:
                    break
        else:
            found2 = by_display(displays, cache.data.infos)
        if found2:
            if has_surface or presented:
                return PickOutcome(cache.data.adapters[found2.value()], Reason.Display(), enumerated)
            return PickOutcome(cache.data.adapters[found2.value()], Reason.WindowGpu(), enumerated)
    return _try_request(PowerPreference.LowPower, Reason.LowPower(), enumerated, hardware_only, cache, src)


def _debug_str(s: String) -> String:
    """Rust `{:?}` for a `str` (quotes, with `\\`, `"` and control characters escaped)."""
    var out = String('"')
    for b in s.as_bytes():
        if b == 34:
            out += '\\"'
        elif b == 92:
            out += "\\\\"
        elif b == 10:
            out += "\\n"
        elif b == 13:
            out += "\\r"
        elif b == 9:
            out += "\\t"
        else:
            out += chr(Int(b))
    out += '"'
    return out^


def pick_with_requirement[S: PickSource](
    env_name: Optional[String],
    env_power: Optional[PowerPreference],
    app_power: Optional[PowerPreference],
    compositor: Optional[String],
    has_surface: Bool,
    presented: Bool,
    hardware_only: Bool,
    mut src: S,
) -> PickOutcome:
    return pick_with_selector_and_requirement(
        env_name, AppSelector.None_(), env_power, app_power, compositor, has_surface, presented, hardware_only, src
    )


def pick_with[S: PickSource](
    env_name: Optional[String],
    env_power: Optional[PowerPreference],
    app_power: Optional[PowerPreference],
    compositor: Optional[String],
    has_surface: Bool,
    presented: Bool,
    mut src: S,
) -> PickOutcome:
    """`pick_with`: `software_label` is never consulted (hardware_only is false)."""
    return pick_with_selector_and_requirement(
        env_name, AppSelector.None_(), env_power, app_power, compositor, has_surface, presented, False, src
    )


def check_software_device_type(device_type: DeviceType) -> Optional[String]:
    """`Err(message)` as `Some(message)`, `Ok(())` as `None`."""
    if device_type != DeviceType.Cpu:
        return Optional[String](
            String("no software GPU adapter is available (fallback request returned ")
            + device_type.debug()
            + ")"
        )
    return None


def by_selected_index(index: Optional[Int], compositor: Optional[String], adapters: List[AdapterEntry]) -> Optional[Int]:
    if not index:
        return None
    var i = index.value()
    if i < 0 or i >= len(adapters):
        return None
    if adapters[i].usable and shows(compositor, adapters[i].info.device_pci_bus_id):
        return Optional[Int](i)
    return None


def by_selector[S: PickSource](
    selector: Int, compositor: Optional[String], adapters: List[AdapterEntry], mut src: S
) -> Optional[Int]:
    var infos = List[AdapterInfo]()
    for i in range(len(adapters)):
        infos.append(adapters[i].info.copy())
    return by_selected_index(src.app_select(selector, infos), compositor, adapters)


def by_name(name: String, adapters: List[AdapterEntry]) -> Optional[Int]:
    var best: Optional[Int] = None
    var best_rank: UInt8 = 0
    for i in range(len(adapters)):
        if adapters[i].usable and contains_ignore_case(adapters[i].info.name, name):
            var r = backend_rank(adapters[i].info.backend)
            if not best or r < best_rank:
                best = Optional[Int](i)
                best_rank = r
    return best


def by_pci(pci: String, adapters: List[AdapterEntry]) -> Optional[Int]:
    for i in range(len(adapters)):
        if (
            adapters[i].usable
            and same_pci(pci, adapters[i].info.device_pci_bus_id)
            and adapters[i].info.backend == Backend.Vulkan
        ):
            return Optional[Int](i)
    for i in range(len(adapters)):
        if adapters[i].usable and same_pci(pci, adapters[i].info.device_pci_bus_id):
            return Optional[Int](i)
    return None


def by_display(displays: List[DisplayId], adapters: List[AdapterEntry]) -> Optional[Int]:
    for d in range(len(displays)):
        for i in range(len(adapters)):
            if (
                adapters[i].usable
                and not is_software_info(adapters[i].info)
                and adapters[i].info.vendor == displays[d].vendor
                and adapters[i].info.device == displays[d].device
            ):
                return Optional[Int](i)
    return None


def is_hardware_dxgi_adapter(vendor_id: UInt32, device_id: UInt32, software_flag: Bool) -> Bool:
    return (
        not software_flag
        and not (vendor_id == WARP_VENDOR_ID and device_id == WARP_DEVICE_ID)
        and not (vendor_id == INTEL_VENDOR_ID and is_intel_haswell_device_id(device_id))
    )


@fieldwise_init
struct DxgiDesc(Copyable, ImplicitlyCopyable):
    var vendor: UInt32
    var device: UInt32
    var software: Bool


def has_hardware_dxgi_in(adapters: List[DxgiDesc]) -> Bool:
    for a in adapters:
        if is_hardware_dxgi_adapter(a.vendor, a.device, a.software):
            return True
    return False


def policy_for_adapter_name(adapter_name: Optional[String]) -> Policy:
    if adapter_name:
        return Policy.Pinned
    return Policy.Automatic


def env_policy() -> Policy:
    return policy_for_adapter_name(env_var("WGPU_ADAPTER_NAME"))


def power_rank_pick(device: DeviceType) -> UInt8:
    return power_rank(device)


def display_devices() -> List[DisplayId]:
    """Non-Windows: no display devices."""
    return List[DisplayId]()


def _hexval(b: UInt8) -> Int:
    if b >= 48 and b <= 57:
        return Int(b) - 48
    if b >= 65 and b <= 70:
        return Int(b) - 55
    if b >= 97 and b <= 102:
        return Int(b) - 87
    return -1


def _parse_hex_u32(s: String) -> Optional[UInt32]:
    """`u32::from_str_radix(s, 16).ok()` (a single leading `+` is accepted)."""
    var b = s.as_bytes()
    var i = 0
    if len(b) > 0 and b[0] == 43:
        i = 1
    if i >= len(b):
        return None
    var v: UInt64 = 0
    while i < len(b):
        var h = _hexval(b[i])
        if h < 0:
            return None
        v = v * 16 + UInt64(h)
        if v > UInt64(UInt32.max):
            return None
        i += 1
    return Optional[UInt32](UInt32(v))


def _pci_field(rest: String, key: String) -> Optional[UInt32]:
    for part in rest.split("&"):
        var p = String(part)
        var kl = len(key.as_bytes())
        if len(p.as_bytes()) >= kl:
            var head = String(unsafe_from_utf8=p.as_bytes()[:kl])
            if eq_ignore_ascii_case(head, key):
                var tail = String(unsafe_from_utf8=p.as_bytes()[kl:])
                var v = _parse_hex_u32(tail)
                if v:
                    return v
    return None


@fieldwise_init
struct PciIds(Copyable, ImplicitlyCopyable, Equatable):
    var vendor: UInt32
    var device: UInt32


def pci_ids(id: String) -> Optional[PciIds]:
    var b = id.as_bytes()
    if len(b) < 4:
        return None
    var head = String(unsafe_from_utf8=b[:4])
    if not eq_ignore_ascii_case(head, "PCI\\"):
        return None
    var rest = String(unsafe_from_utf8=b[4:])
    var ven = _pci_field(rest, "VEN_")
    if not ven:
        return None
    var dev = _pci_field(rest, "DEV_")
    if not dev:
        return None
    return Optional[PciIds](PciIds(ven.value(), dev.value()))


def _file_name(link: String) -> Optional[String]:
    """`Path::file_name().to_str()`: last normal component, `None` for empty, `/`, `..`."""
    var s = link
    while s.byte_length() > 1 and s.as_bytes()[s.byte_length() - 1] == 47:
        var n = s.byte_length() - 1
        var t = String(s[byte=0:n])
        s = t^
    if len(s.as_bytes()) == 0 or s == "/":
        return None
    var parts = s.split("/")
    var last = String(parts[len(parts) - 1])
    if len(last.as_bytes()) == 0 or last == ".." or last == ".":
        return None
    return Optional[String](last)


def _hex_ok(s: String, length: Int) -> Bool:
    var b = s.as_bytes()
    if len(b) != length:
        return False
    for c in b:
        if _hexval(c) < 0:
            return False
    return True


def pci_address(link: String) -> Optional[String]:
    var name = _file_name(link)
    if not name:
        return None
    var n = name.value()
    var c1 = n.find(":")
    if not c1:
        return None
    var nb = n.as_bytes()
    var p1 = c1.value()
    var domain = String(unsafe_from_utf8=nb[:p1])
    var rest = String(unsafe_from_utf8=nb[p1 + 1 :])
    var c2 = rest.find(":")
    if not c2:
        return None
    var rb = rest.as_bytes()
    var p2 = c2.value()
    var bus = String(unsafe_from_utf8=rb[:p2])
    var rest2 = String(unsafe_from_utf8=rb[p2 + 1 :])
    var d = rest2.find(".")
    if not d:
        return None
    var r2b = rest2.as_bytes()
    var p3 = d.value()
    var device = String(unsafe_from_utf8=r2b[:p3])
    var function = String(unsafe_from_utf8=r2b[p3 + 1 :])
    if _hex_ok(domain, 4) and _hex_ok(bus, 2) and _hex_ok(device, 2) and _hex_ok(function, 1):
        return Optional[String](n.lower())
    return None


def driver_name(link: String) -> Optional[String]:
    var name = _file_name(link)
    if name and len(name.value().as_bytes()) != 0:
        return name
    return None


@fieldwise_init
struct CompositorDevice(Copyable, Equatable):
    var pci: Optional[String]
    var driver: Optional[String]


def compositor_device_from_links(device_link: Optional[String], driver_link: Optional[String]) -> Optional[CompositorDevice]:
    var pci: Optional[String] = None
    if device_link:
        pci = pci_address(device_link.value())
    var driver: Optional[String] = None
    if driver_link:
        driver = driver_name(driver_link.value())
    if pci or driver:
        return Optional[CompositorDevice](CompositorDevice(pci, driver))
    return None


@fieldwise_init
struct DevNumbers(Copyable, ImplicitlyCopyable, Equatable):
    var major: UInt32
    var minor: UInt32


def dev_numbers(bytes: List[UInt8]) -> Optional[DevNumbers]:
    """`dev_t` bytes in native (little-endian) order split into major and minor numbers."""
    var dev: UInt64 = 0
    if len(bytes) == 8:
        for i in range(8):
            dev |= UInt64(bytes[i]) << UInt64(8 * i)
    elif len(bytes) == 4:
        for i in range(4):
            dev |= UInt64(bytes[i]) << UInt64(8 * i)
    else:
        return None
    var major = ((dev >> 32) & 0xFFFFF000) | ((dev >> 8) & 0x0FFF)
    var minor = ((dev >> 12) & 0xFFFFFF00) | (dev & 0xFF)
    return Optional[DevNumbers](DevNumbers(UInt32(major & 0xFFFFFFFF), UInt32(minor & 0xFFFFFFFF)))


def is_missing_adapter_error(error: String) -> Bool:
    return error.startswith("no GPU adapter:")


comptime ALLOW_NO_GPU_ENV = "RUNE_ALLOW_NO_GPU"


def skip_test_without_gpu_with(allow: Bool, error: String) raises -> Bool:
    if allow and is_missing_adapter_error(error):
        print("skipped:", error, "(" + String(ALLOW_NO_GPU_ENV) + "=1)")
        return True
    raise Error(error)


# -- diagnostics (rune_core::diagnostic stand-in) -------------------------------------------
@fieldwise_init
struct Diagnostic(Copyable):
    var subsystem: String  # "Gpu"
    var severity: String  # "Error"
    var code: String  # "GpuNoAdapter"
    var message: String


struct DiagnosticLog(Copyable):
    var items: List[Diagnostic]

    def __init__(out self):
        self.items = List[Diagnostic]()

    def emit(mut self, subsystem: String, severity: String, code: String, message: String):
        self.items.append(Diagnostic(subsystem, severity, code, message))


def report_failure(error: String, mut log: DiagnosticLog):
    var msg = String("no GPU: ") + error
    print("rune:", msg)
    log.emit("Gpu", "Error", "GpuNoAdapter", msg)
