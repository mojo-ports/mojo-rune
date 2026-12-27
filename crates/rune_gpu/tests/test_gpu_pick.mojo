# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/pick_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Not ported: `dxgi_pick_uses_instance_factory_snapshot_and_rejects_unknown_luid` (Windows only).
# The `enumerate` / `request` / `displays` / `software_label` closures of the Rust tests are the
# fields of `TSrc`, which implements `PickSource`; adapters are indices into `TSrc.pool`.
from std.testing import assert_equal, assert_true, assert_false, TestSuite

from rune_core.gpu_adapter_info import AdapterInfo, Backend, DeviceType
from rune_gpu.gpu_fallback import AdapterEntry, DisplayId, Policy, pick_best_adapter
from rune_gpu.gpu_flags import Backends
from rune_gpu.gpu_instance import pick, pick_quiet, pick_software, pick_software_quiet
from rune_gpu.gpu_noop import NoopInstance
from rune_gpu.gpu_pick import *
from rune_gpu.gpu_software import is_software_info
from rune_gpu.gpu_types import (
    DeviceKeySource,
    InstanceDescriptor,
    PowerPreference,
    RequestAdapterError,
)


def adapter(name: String, backend: Backend, pci: String) -> AdapterEntry:
    var i = AdapterInfo(DeviceType.Other, backend)
    i.name = name
    i.device_pci_bus_id = pci
    return AdapterEntry(i^, True)


def gpu(name: String, device_type: DeviceType, vendor: UInt32, device: UInt32) -> AdapterInfo:
    var i = AdapterInfo(device_type, Backend.Dx12)
    i.name = name
    i.vendor = vendor
    i.device = device
    return i^


def info(name: String, backend: Backend, device_type: DeviceType) -> AdapterInfo:
    var i = AdapterInfo(device_type, backend)
    i.name = name
    return i^


def entries(*items: AdapterEntry) -> List[AdapterEntry]:
    var l = List[AdapterEntry]()
    for e in items:
        l.append(e.copy())
    return l^


def e(i: AdapterInfo, usable: Bool = True) -> AdapterEntry:
    return AdapterEntry(i.copy(), usable)


def opt_eq(a: Optional[Int], b: Int) -> Bool:
    return Bool(a) and a.value() == b


def opt_str_eq(a: Optional[String], b: String) -> Bool:
    return Bool(a) and a.value() == b


def makedev(major: UInt64, minor: UInt64) -> UInt64:
    return ((major & 0xFFFFF000) << 32) | ((major & 0x0FFF) << 8) | ((minor & 0xFFFFFF00) << 12) | (minor & 0xFF)


def le_bytes(v: UInt64, n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(n):
        out.append(UInt8((v >> UInt64(8 * i)) & 0xFF))
    return out^


def is_dev(r: Optional[DevNumbers], major: UInt32, minor: UInt32) -> Bool:
    return Bool(r) and r.value() == DevNumbers(major, minor)


def test_dev_t_bytes_split_into_major_and_minor() raises:
    assert_true(is_dev(dev_numbers(le_bytes(makedev(226, 128), 8)), 226, 128))
    assert_true(is_dev(dev_numbers(le_bytes(makedev(226, 1), 8)), 226, 1))
    assert_true(is_dev(dev_numbers(le_bytes(makedev(0x12345, 0x6789A), 8)), 0x12345, 0x6789A))
    assert_true(is_dev(dev_numbers(le_bytes((UInt64(226) << 8) | 128, 4)), 226, 128))
    var three = List[UInt8]()
    three.append(1)
    three.append(2)
    three.append(3)
    assert_false(Bool(dev_numbers(three)))


def test_drm_device_links_give_their_pci_address() raises:
    assert_true(opt_str_eq(pci_address("../../../0000:01:00.0"), "0000:01:00.0"))
    assert_true(opt_str_eq(pci_address("../../../0000:C5:00.0"), "0000:c5:00.0"))
    assert_false(Bool(pci_address("../../../simple-framebuffer.0")))
    assert_false(Bool(pci_address("../../../fd4ab000.gpu")))


def test_drm_driver_links_give_their_kernel_driver_name() raises:
    assert_true(opt_str_eq(driver_name("../../../../bus/pci/drivers/i915"), "i915"))
    assert_true(opt_str_eq(driver_name("../../../../bus/pci/drivers/xe"), "xe"))
    assert_true(opt_str_eq(driver_name("../../../../bus/pci/drivers/amdgpu"), "amdgpu"))
    assert_true(opt_str_eq(driver_name("../../../../bus/platform/drivers/panthor"), "panthor"))
    assert_true(opt_str_eq(driver_name("../../../../bus/platform/drivers/v3d"), "v3d"))
    assert_true(opt_str_eq(driver_name("../../../../bus/virtio/drivers/virtio_gpu"), "virtio_gpu"))
    assert_false(Bool(driver_name("")))
    assert_false(Bool(driver_name("/")))


def test_compositor_device_from_links_handles_pci_soc_and_missing_targets() raises:
    var a = compositor_device_from_links(
        Optional[String]("../../../0000:01:00.0"), Optional[String]("../../../../bus/pci/drivers/amdgpu")
    )
    assert_true(Bool(a) and a.value() == CompositorDevice(Optional[String]("0000:01:00.0"), Optional[String]("amdgpu")))
    var b = compositor_device_from_links(
        Optional[String]("../../../1002000000.v3d"), Optional[String]("../../../../bus/platform/drivers/v3d")
    )
    assert_true(Bool(b) and b.value() == CompositorDevice(None, Optional[String]("v3d")))
    var c = compositor_device_from_links(Optional[String]("../../../0000:00:02.0"), None)
    assert_true(Bool(c) and c.value() == CompositorDevice(Optional[String]("0000:00:02.0"), None))
    assert_false(Bool(compositor_device_from_links(None, None)))
    assert_false(Bool(compositor_device_from_links(Optional[String]("../../../simple-framebuffer.0"), Optional[String]("/"))))


def test_the_compositor_device_picks_the_adapter_on_it() raises:
    var adapters = entries(
        adapter("AMD Radeon Graphics (RADV RAPHAEL_MENDOCINO)", Backend.Vulkan, "0000:0f:00.0"),
        adapter("NVIDIA GeForce RTX 5070", Backend.Gl, "0000:01:00.0"),
        adapter("NVIDIA GeForce RTX 5070", Backend.Vulkan, "0000:01:00.0"),
        adapter("llvmpipe", Backend.Vulkan, ""),
    )
    assert_true(opt_eq(by_pci("0000:01:00.0", adapters), 2))
    assert_true(opt_eq(by_pci("0000:0F:00.0", adapters), 0))
    assert_false(Bool(by_pci("0000:02:00.0", adapters)))
    assert_false(Bool(by_pci("", adapters)))


def test_an_adapter_that_cant_present_is_skipped() raises:
    var a0 = adapter("NVIDIA GeForce RTX 5070", Backend.Vulkan, "0000:01:00.0")
    a0.usable = False
    var adapters = entries(a0, adapter("AMD Radeon Graphics", Backend.Vulkan, "0000:0f:00.0"))
    assert_false(Bool(by_pci("0000:01:00.0", adapters)))
    assert_false(Bool(by_name("nvidia", adapters)))
    assert_true(opt_eq(by_name("RADEON", adapters), 1))


def test_only_the_compositors_gpu_shows_once_it_named_one() raises:
    assert_true(shows(Optional[String]("0000:01:00.0"), "0000:01:00.0"))
    assert_false(shows(Optional[String]("0000:01:00.0"), "0000:7c:00.0"))
    assert_false(shows(Optional[String]("0000:01:00.0"), ""))
    assert_true(shows(None, "0000:7c:00.0"))
    assert_true(shows(None, ""))


def test_low_power_order_puts_integrated_first_and_software_last() raises:
    var order = List[DeviceType]()
    order.append(DeviceType.IntegratedGpu)
    order.append(DeviceType.DiscreteGpu)
    order.append(DeviceType.VirtualGpu)
    order.append(DeviceType.Other)
    order.append(DeviceType.Cpu)
    for i in range(1, 5):
        assert_true(power_rank_pick(order[i - 1]) < power_rank_pick(order[i]))


def test_a_pci_hardware_id_gives_its_vendor_and_device() raises:
    var a = pci_ids("PCI\\VEN_10DE&DEV_2C05&SUBSYS_205E1458&REV_A1")
    assert_true(Bool(a) and a.value() == PciIds(0x10DE, 0x2C05))
    var b = pci_ids("pci\\ven_1002&dev_13c0&subsys_d0001458&rev_c9")
    assert_true(Bool(b) and b.value() == PciIds(0x1002, 0x13C0))
    assert_false(Bool(pci_ids("SWD\\RemoteDisplayEnum")))
    assert_false(Bool(pci_ids("PCI\\VEN_10DE")))
    assert_false(Bool(pci_ids("")))


def u32s(*v: Int) -> List[UInt32]:
    var l = List[UInt32]()
    for x in v:
        l.append(UInt32(x))
    return l^


def prefs(*v: PowerPreference) -> List[PowerPreference]:
    var l = List[PowerPreference]()
    for x in v:
        l.append(x)
    return l^


def did(v: UInt32, d: UInt32) -> DisplayId:
    return DisplayId(v, d)


def displays(*d: DisplayId) -> List[DisplayId]:
    var l = List[DisplayId]()
    for x in d:
        l.append(x)
    return l^


def test_the_gpu_driving_the_primary_display_is_picked() raises:
    var adapters = entries(
        e(gpu("NVIDIA GeForce RTX 5070 Ti", DeviceType.DiscreteGpu, 0x10DE, 0x2C05)),
        e(gpu("AMD Radeon(TM) Graphics", DeviceType.IntegratedGpu, 0x1002, 0x13C0)),
        e(gpu("Microsoft Basic Render Driver", DeviceType.Cpu, 0x1414, 0x8C)),
    )
    assert_true(opt_eq(by_display(displays(did(0x10DE, 0x2C05)), adapters), 0))
    assert_true(opt_eq(by_display(displays(did(0x10DE, 0x2C05), did(0x1002, 0x13C0)), adapters), 0))
    assert_true(opt_eq(by_display(displays(did(0x1002, 0x13C0), did(0x10DE, 0x2C05)), adapters), 1))
    assert_true(opt_eq(by_display(displays(did(0x8086, 0x56A0), did(0x10DE, 0x2C05)), adapters), 0))
    assert_true(opt_eq(by_display(displays(did(0x1002, 0x13C0)), adapters), 1))
    assert_false(Bool(by_display(displays(did(0x1414, 0x8C)), adapters)))
    assert_false(Bool(by_display(displays(did(0x8086, 0x56A0)), adapters)))
    var cant = entries(e(adapters[0].info, False), adapters[1])
    assert_false(Bool(by_display(displays(did(0x10DE, 0x2C05)), cant)))


def dx(v: UInt32, d: UInt32, sw: Bool) -> DxgiDesc:
    return DxgiDesc(v, d, sw)


def dxs(*x: DxgiDesc) -> List[DxgiDesc]:
    var l = List[DxgiDesc]()
    for i in x:
        l.append(i)
    return l^


def test_dxgi_hardware_classifier_excludes_flagged_software_and_headless_warp() raises:
    assert_true(is_hardware_dxgi_adapter(0x10DE, 0x2C05, False))
    assert_true(is_hardware_dxgi_adapter(0x1002, 0x13C0, False))
    assert_true(is_hardware_dxgi_adapter(0x8086, 0x56A0, False))
    assert_true(is_hardware_dxgi_adapter(0x1AB8, 0x4005, False))
    assert_false(is_hardware_dxgi_adapter(WARP_VENDOR_ID, WARP_DEVICE_ID, True))
    assert_false(is_hardware_dxgi_adapter(WARP_VENDOR_ID, WARP_DEVICE_ID, False))
    assert_false(is_hardware_dxgi_adapter(0x1234, 0x5678, True))
    for hsw in u32s(0x0412, 0x0416, 0x0A16, 0x0D26):
        assert_false(is_hardware_dxgi_adapter(INTEL_VENDOR_ID, hsw, False))
    assert_true(is_hardware_dxgi_adapter(INTEL_VENDOR_ID, 0x1912, False))
    assert_true(is_hardware_dxgi_adapter(INTEL_VENDOR_ID, 0x9A49, False))
    assert_true(is_hardware_dxgi_adapter(0x10DE, 0x0412, False))

    assert_false(has_hardware_dxgi_in(dxs()))
    assert_false(has_hardware_dxgi_in(dxs(dx(WARP_VENDOR_ID, WARP_DEVICE_ID, True))))
    assert_false(has_hardware_dxgi_in(dxs(dx(WARP_VENDOR_ID, WARP_DEVICE_ID, False), dx(WARP_VENDOR_ID, WARP_DEVICE_ID, True))))
    assert_false(has_hardware_dxgi_in(dxs(dx(INTEL_VENDOR_ID, 0x0412, False), dx(WARP_VENDOR_ID, WARP_DEVICE_ID, True))))
    assert_false(has_hardware_dxgi_in(dxs(dx(INTEL_VENDOR_ID, 0x0416, False), dx(WARP_VENDOR_ID, WARP_DEVICE_ID, True))))
    assert_true(has_hardware_dxgi_in(dxs(
        dx(INTEL_VENDOR_ID, 0x0416, False), dx(0x10DE, 0x2C05, False), dx(WARP_VENDOR_ID, WARP_DEVICE_ID, True)
    )))
    assert_true(has_hardware_dxgi_in(dxs(dx(0x10DE, 0x2C05, False), dx(WARP_VENDOR_ID, WARP_DEVICE_ID, True))))
    assert_true(has_hardware_dxgi_in(dxs(dx(0x1AB8, 0x4005, False), dx(WARP_VENDOR_ID, WARP_DEVICE_ID, True))))


def test_adapter_name_pins_fallback_policy() raises:
    assert_true(policy_for_adapter_name(None) == Policy.Automatic)
    assert_true(policy_for_adapter_name(Optional[String]("AMD Radeon(TM) Graphics")) == Policy.Pinned)
    assert_true(policy_for_adapter_name(Optional[String]("Microsoft Basic Render Driver")) == Policy.Pinned)


def raises_skip(allow: Bool, error: String) -> Bool:
    try:
        _ = skip_test_without_gpu_with(allow, error)
        return False
    except:
        return True


def test_skip_test_without_gpu_skips_only_missing_adapter_when_opted_in() raises:
    assert_true(is_missing_adapter_error("no GPU adapter: No suitable graphics adapter found"))
    assert_false(is_missing_adapter_error('no GPU adapter matches WGPU_ADAPTER_NAME="foo"'))
    assert_false(is_missing_adapter_error("no GPU device: OutOfMemory"))
    assert_false(is_missing_adapter_error("GPU rejected Rune's shader"))
    assert_true(skip_test_without_gpu_with(True, "no GPU adapter: No suitable graphics adapter found"))
    assert_true(raises_skip(False, "no GPU adapter: No suitable graphics adapter found"))
    assert_true(raises_skip(True, 'no GPU adapter matches WGPU_ADAPTER_NAME="foo"'))
    assert_true(raises_skip(True, "no GPU device: OutOfMemory"))
    assert_true(raises_skip(True, "GPU rejected Rune's shader"))


# -- the test source ---------------------------------------------------------------------------
struct TSrc(Copyable, PickSource):
    """Stands in for the `enumerate`/`request`/`displays`/`software_label` closures."""
    var pool: List[AdapterInfo]
    var enum_ids: List[Int]
    var enum_usable: List[Bool]
    var disp: List[DisplayId]
    var req_id: Int  # negative: the request fails with `req_err`
    var req_err: String
    var label_mode: Int  # 0 none, 1 software, 2 auto-deferred
    var selector_mode: Int  # 1 first discrete, 2 none, 3 out of bounds, 4 first cpu
    var enum_calls: Int
    var display_calls: Int
    var request_calls: Int
    var last_power: PowerPreference
    var forbid_enum: Bool
    var forbid_disp: Bool
    var forbid_req: Bool
    var violations: Int

    def __init__(out self):
        self.pool = List[AdapterInfo]()
        self.enum_ids = List[Int]()
        self.enum_usable = List[Bool]()
        self.disp = List[DisplayId]()
        self.req_id = -1
        self.req_err = String("unexpected")
        self.label_mode = 0
        self.selector_mode = 0
        self.enum_calls = 0
        self.display_calls = 0
        self.request_calls = 0
        self.last_power = PowerPreference.None_
        self.forbid_enum = False
        self.forbid_disp = False
        self.forbid_req = False
        self.violations = 0

    def add(mut self, i: AdapterInfo, usable: Bool = True) -> Int:
        self.pool.append(i.copy())
        self.enum_ids.append(len(self.pool) - 1)
        self.enum_usable.append(usable)
        return len(self.pool) - 1

    def add_pool(mut self, i: AdapterInfo) -> Int:
        self.pool.append(i.copy())
        return len(self.pool) - 1

    def enumerate(mut self) -> EnumResult:
        self.enum_calls += 1
        if self.forbid_enum:
            self.violations += 1
        var infos = List[AdapterEntry]()
        for k in range(len(self.enum_ids)):
            infos.append(AdapterEntry(self.pool[self.enum_ids[k]].copy(), self.enum_usable[k]))
        return EnumResult(self.enum_ids.copy(), infos^)

    def displays(mut self) -> List[DisplayId]:
        self.display_calls += 1
        if self.forbid_disp:
            self.violations += 1
        return self.disp.copy()

    def request(mut self, power: PowerPreference) -> RequestResult:
        self.request_calls += 1
        self.last_power = power
        if self.forbid_req:
            self.violations += 1
        if self.req_id < 0:
            return RequestResult(self.req_err)
        return RequestResult(self.req_id)

    def software_label(mut self, adapter: Int) -> Optional[String]:
        ref i = self.pool[adapter]
        if self.label_mode == 1 and is_software_info(i):
            return Optional[String](i.name)
        if self.label_mode == 2 and is_auto_deferred_info(i):
            return Optional[String](i.name)
        return None

    def app_select(mut self, selector: Int, infos: List[AdapterInfo]) -> Optional[Int]:
        if selector == 1:
            for k in range(len(infos)):
                if infos[k].device_type == DeviceType.DiscreteGpu:
                    return Optional[Int](k)
            return None
        if selector == 2:
            return None
        if selector == 3:
            return Optional[Int](99)
        for k in range(len(infos)):
            if infos[k].device_type == DeviceType.Cpu:
                return Optional[Int](k)
        return None

    def name_of(self, o: PickOutcome) -> String:
        return self.pool[o.adapter].name


def vk(name: String, dt: DeviceType, vendor: UInt32, device: UInt32, pci: String) -> AdapterInfo:
    var i = gpu(name, dt, vendor, device)
    i.backend = Backend.Vulkan
    i.device_pci_bus_id = pci
    return i^


def make_list(mut s: TSrc, with_cpu: Bool = True):
    _ = s.add(vk("NVIDIA RTX", DeviceType.DiscreteGpu, 0x10DE, 0x2C05, "0000:01:00.0"))
    _ = s.add(vk("AMD iGPU", DeviceType.IntegratedGpu, 0x1002, 0x13C0, "0000:0f:00.0"))
    if with_cpu:
        _ = s.add(gpu("llvmpipe", DeviceType.Cpu, 0, 0))


def reason_is(o: PickOutcome, r: Reason) -> Bool:
    return o.ok and o.reason == r


def test_pick_with_enumerates_at_most_once_across_compositor_miss_and_display_probe() raises:
    # 1. compositor misses, display hits: one enumeration.
    var s1 = TSrc()
    make_list(s1)
    s1.disp = displays(did(0x1002, 0x13C0))
    var o1 = pick_with(None, None, None, Optional[String]("0000:99:00.0"), True, False, s1)
    assert_true(o1.ok)
    assert_equal(s1.enum_calls, 1)
    assert_equal(s1.name_of(o1), "AMD iGPU")
    assert_true(o1.reason == Reason.Display())
    assert_true(opt_eq(o1.enumerated, 2))

    # 2. compositor matches: displays are never asked for.
    var s2 = TSrc()
    make_list(s2)
    s2.disp = displays(did(0x1002, 0x13C0))
    var o2 = pick_with(None, None, None, Optional[String]("0000:01:00.0"), True, False, s2)
    assert_true(o2.ok)
    assert_equal(s2.enum_calls, 1)
    assert_equal(s2.display_calls, 0)
    assert_equal(s2.name_of(o2), "NVIDIA RTX")
    assert_true(o2.reason == Reason.Compositor())
    assert_true(opt_eq(o2.enumerated, 2))

    # 3. explicit WGPU_POWER_PREF skips enumeration completely.
    var s3 = TSrc()
    make_list(s3)
    s3.forbid_disp = True
    s3.req_id = s3.add_pool(gpu("perf", DeviceType.Other, 0, 0))
    var o3 = pick_with(
        None, Optional[PowerPreference](PowerPreference.HighPerformance), None, Optional[String]("0000:01:00.0"),
        False, False, s3,
    )
    assert_true(o3.ok)
    assert_equal(s3.violations, 0)
    assert_equal(s3.enum_calls, 0)
    assert_true(s3.last_power == PowerPreference.HighPerformance)
    assert_equal(s3.name_of(o3), "perf")
    assert_true(o3.reason == Reason.EnvPower())
    assert_false(Bool(o3.enumerated))


def test_app_power_preference_sits_between_env_and_compositor_or_display() raises:
    var hp = PowerPreference.HighPerformance
    var lp = PowerPreference.LowPower
    var np = PowerPreference.None_
    assert_false(Bool(explicit_power(None, None)))
    assert_false(Bool(explicit_power(None, Optional[PowerPreference](np))))
    var a = explicit_power(None, Optional[PowerPreference](hp))
    assert_true(Bool(a) and a.value().power == hp and a.value().reason == Reason.AppPower(hp))
    var b = explicit_power(None, Optional[PowerPreference](lp))
    assert_true(Bool(b) and b.value().power == lp and b.value().reason == Reason.AppPower(lp))
    var c = explicit_power(Optional[PowerPreference](lp), Optional[PowerPreference](hp))
    assert_true(Bool(c) and c.value().power == lp and c.value().reason == Reason.EnvPower())
    var d = explicit_power(Optional[PowerPreference](np), Optional[PowerPreference](hp))
    assert_true(Bool(d) and d.value().power == np and d.value().reason == Reason.EnvPower())

    # 1. WGPU_ADAPTER_NAME beats WGPU_POWER_PREF and app preference.
    var s1 = TSrc()
    make_list(s1, False)
    s1.forbid_req = True
    var o1 = pick_with(
        Optional[String]("igpu"), Optional[PowerPreference](hp), Optional[PowerPreference](hp),
        Optional[String]("0000:01:00.0"), True, False, s1,
    )
    assert_true(o1.ok and s1.name_of(o1) == "AMD iGPU" and o1.reason == Reason.EnvName() and opt_eq(o1.enumerated, 2))
    assert_equal(s1.violations, 0)

    # 2. WGPU_POWER_PREF beats app preference.
    var s2 = TSrc()
    s2.forbid_enum = True
    s2.forbid_disp = True
    s2.req_id = s2.add_pool(gpu("env-low", DeviceType.Other, 0, 0))
    var o2 = pick_with(
        None, Optional[PowerPreference](lp), Optional[PowerPreference](hp), Optional[String]("0000:01:00.0"),
        True, False, s2,
    )
    assert_true(o2.ok and s2.name_of(o2) == "env-low" and o2.reason == Reason.EnvPower() and not o2.enumerated)
    assert_true(s2.last_power == lp)
    assert_equal(s2.violations, 0)

    # 3. App preference beats compositor, display and default LowPower.
    for pref in prefs(hp, lp):
        var s3 = TSrc()
        make_list(s3, False)
        s3.forbid_disp = True
        s3.forbid_enum = True
        s3.req_id = s3.add_pool(gpu("app-pref", DeviceType.Other, 0, 0))
        var o3 = pick_with(
            None, None, Optional[PowerPreference](pref), Optional[String]("0000:0f:00.0"), True, False, s3
        )
        assert_true(o3.ok and s3.name_of(o3) == "app-pref" and o3.reason == Reason.AppPower(pref) and not o3.enumerated)
        assert_true(s3.last_power == pref)
        assert_equal(s3.violations, 0)

    # 4. Some(None) behaves like no preference.
    var s4 = TSrc()
    make_list(s4, False)
    s4.disp = displays(did(0x10DE, 0x2C05))
    var o4 = pick_with(None, None, Optional[PowerPreference](np), Optional[String]("0000:0f:00.0"), True, False, s4)
    assert_true(o4.ok and s4.name_of(o4) == "AMD iGPU" and o4.reason == Reason.Compositor())

    # 5. Default remains LowPower.
    var s5 = TSrc()
    s5.forbid_enum = True
    s5.req_id = s5.add_pool(gpu("default-low", DeviceType.Other, 0, 0))
    var o5 = pick_with(None, None, None, None, False, False, s5)
    assert_true(o5.ok and s5.name_of(o5) == "default-low" and o5.reason == Reason.LowPower() and not o5.enumerated)
    assert_true(s5.last_power == PowerPreference.LowPower)
    assert_equal(s5.violations, 0)


def test_app_power_reason_is_not_from_env_keeps_automatic_policy_and_describes_preference() raises:
    assert_true(Reason.EnvName().is_from_env())
    assert_true(Reason.EnvName().policy() == Policy.Pinned)
    assert_true(Reason.EnvPower().is_from_env())
    assert_true(Reason.EnvPower().policy() == Policy.Automatic)
    for pref in prefs(PowerPreference.HighPerformance, PowerPreference.LowPower, PowerPreference.None_):
        var reason = Reason.AppPower(pref)
        assert_false(reason.is_from_env())
        assert_true(reason.policy() == Policy.Automatic)
    assert_equal(Reason.AppPower(PowerPreference.HighPerformance).describe(), "app power preference (HighPerformance)")
    assert_equal(Reason.AppPower(PowerPreference.LowPower).describe(), "app power preference (LowPower)")


def test_log_failure_emits_gpu_no_adapter_diagnostic() raises:
    var log = DiagnosticLog()
    report_failure('no GPU adapter matches WGPU_ADAPTER_NAME="Missing"', log)
    assert_equal(len(log.items), 1)
    assert_equal(log.items[0].subsystem, "Gpu")
    assert_equal(log.items[0].severity, "Error")
    assert_equal(log.items[0].code, "GpuNoAdapter")
    assert_true("no GPU: no GPU adapter matches" in log.items[0].message)


def empty_instance(mut keys: DeviceKeySource) -> NoopInstance:
    var desc = InstanceDescriptor.new_without_display_handle()
    desc.backends = Backends.empty()
    return NoopInstance(keys, desc)


def test_pick_and_pick_software_emit_gpu_no_adapter_on_ordinary_request_adapter_failure() raises:
    var keys = DeviceKeySource()
    var instance = empty_instance(keys)
    var log = DiagnosticLog()
    assert_false(pick(instance, False, log).ok)
    assert_false(pick_software(instance, log).ok)
    assert_equal(len(log.items), 2)
    for k in range(2):
        assert_equal(log.items[k].subsystem, "Gpu")
        assert_equal(log.items[k].severity, "Error")
        assert_equal(log.items[k].code, "GpuNoAdapter")
    if not env_var("WGPU_ADAPTER_NAME"):
        assert_true("no GPU: no GPU adapter:" in log.items[0].message)
        assert_true("no GPU: no software GPU adapter:" in log.items[1].message)


def test_pick_quiet_defers_diagnostic_and_pick_with_propagates_ordinary_request_errors() raises:
    var keys = DeviceKeySource()
    var instance = empty_instance(keys)
    assert_false(pick_quiet(instance, False).ok)
    assert_false(pick_software_quiet(instance).ok)
    var s1 = TSrc()
    assert_false(pick_with(Optional[String]("Missing"), None, None, None, False, False, s1).ok)
    var s2 = TSrc()
    s2.req_err = "no GPU adapter: none"
    assert_false(pick_with(None, Optional[PowerPreference](PowerPreference.HighPerformance), None, None, False, False, s2).ok)
    var s3 = TSrc()
    s3.req_err = "no GPU adapter: none"
    assert_false(pick_with(None, None, None, None, False, False, s3).ok)
    assert_true(Bool(check_software_device_type(DeviceType.DiscreteGpu)))
    assert_false(Bool(check_software_device_type(DeviceType.Cpu)))


def test_linux_adapter_ranking_prefers_hardware_vulkan_then_hardware_gl_then_software() raises:
    var lp = PowerPreference.LowPower
    var hp = PowerPreference.HighPerformance
    var np = PowerPreference.None_
    var mixed = entries(
        e(info("Mesa Intel(R) HD Graphics 4000", Backend.Gl, DeviceType.IntegratedGpu)),
        e(info("NVIDIA GeForce RTX 5070", Backend.Vulkan, DeviceType.DiscreteGpu)),
        e(info("llvmpipe", Backend.Vulkan, DeviceType.Cpu)),
        e(info("llvmpipe", Backend.Gl, DeviceType.Cpu)),
    )
    assert_true(opt_eq(pick_best_adapter(lp, mixed), 1))
    assert_true(opt_eq(pick_best_adapter(hp, mixed), 1))
    assert_true(opt_eq(pick_best_adapter(np, mixed), 1))
    var vm_vulkan = entries(
        e(info("virgl", Backend.Gl, DeviceType.Other)),
        e(info("Virtio-GPU Venus", Backend.Vulkan, DeviceType.VirtualGpu)),
        e(info("llvmpipe", Backend.Vulkan, DeviceType.Cpu)),
    )
    assert_true(opt_eq(pick_best_adapter(lp, vm_vulkan), 1))
    var fermi = entries(
        e(info("llvmpipe (LLVM 19.1.0, 256 bits)", Backend.Vulkan, DeviceType.Cpu)),
        e(info("llvmpipe (LLVM 19.1.0, 256 bits)", Backend.Gl, DeviceType.Cpu)),
        e(info("NVIDIA GeForce GT 520", Backend.Gl, DeviceType.Other)),
    )
    assert_true(opt_eq(pick_best_adapter(lp, fermi), 2))
    assert_true(opt_eq(pick_best_adapter(hp, fermi), 2))
    var vm_gl_only = entries(
        e(info("llvmpipe", Backend.Vulkan, DeviceType.Cpu)),
        e(info("SVGA3D; build: RELEASE; LLVM;", Backend.Gl, DeviceType.Other)),
    )
    assert_true(opt_eq(pick_best_adapter(lp, vm_gl_only), 1))
    var unusable_vk = entries(
        e(info("Broken Vulkan", Backend.Vulkan, DeviceType.DiscreteGpu), False),
        e(info("llvmpipe", Backend.Vulkan, DeviceType.Cpu)),
        e(info("virgl", Backend.Gl, DeviceType.Other)),
    )
    assert_true(opt_eq(pick_best_adapter(lp, unusable_vk), 2))
    var sw_only = entries(
        e(info("softpipe", Backend.Gl, DeviceType.Other)),
        e(info("Gallium 0.4 on swrast", Backend.Gl, DeviceType.Other)),
        e(info("llvmpipe", Backend.Gl, DeviceType.Cpu)),
        e(info("llvmpipe", Backend.Vulkan, DeviceType.Cpu)),
    )
    assert_true(opt_eq(pick_best_adapter(lp, sw_only), 3))
    assert_true(opt_eq(pick_best_adapter(lp, entries(e(info("llvmpipe", Backend.Gl, DeviceType.Cpu)))), 0))
    var dual_vk = entries(
        e(info("NVIDIA RTX", Backend.Vulkan, DeviceType.DiscreteGpu)),
        e(info("AMD iGPU", Backend.Vulkan, DeviceType.IntegratedGpu)),
    )
    assert_true(opt_eq(pick_best_adapter(lp, dual_vk), 1))
    assert_true(opt_eq(pick_best_adapter(hp, dual_vk), 0))


def test_by_name_prefers_vulkan_over_gl_for_matching_adapter() raises:
    var adapters = entries(
        adapter("NVIDIA GeForce RTX 5070", Backend.Gl, ""),
        adapter("NVIDIA GeForce RTX 5070", Backend.Vulkan, "0000:01:00.0"),
    )
    assert_true(opt_eq(by_name("nvidia", adapters), 1))


def single(i: AdapterInfo, label_mode: Int, request_ok: Bool = True) -> TSrc:
    var s = TSrc()
    var id = s.add(i)
    s.label_mode = label_mode
    if request_ok:
        s.req_id = id
    return s^


def test_hardware_only_pick_rejects_software_and_preserves_hardware_and_pinned_overrides() raises:
    var lavapipe = info("llvmpipe (LLVM 19.1.0, 256 bits)", Backend.Vulkan, DeviceType.Cpu)
    var mis = info("Mesa CPU", Backend.Vulkan, DeviceType.Other)
    mis.driver = "lavapipe"
    var warp = info("Basic", Backend.Dx12, DeviceType.Other)
    warp.vendor = WARP_VENDOR_ID
    warp.device = WARP_DEVICE_ID
    var venus = info("Virtio-GPU Venus", Backend.Vulkan, DeviceType.VirtualGpu)
    var svga = info("SVGA3D; build: RELEASE; LLVM;", Backend.Gl, DeviceType.Other)
    var radeon = info("AMD Radeon RX 7900", Backend.Vulkan, DeviceType.DiscreteGpu)
    assert_true(is_software_info(lavapipe) and is_software_info(mis) and is_software_info(warp))
    assert_true(not is_software_info(venus) and not is_software_info(svga) and not is_software_info(radeon))

    var s1 = single(lavapipe, 1)
    var o1 = pick_with_requirement(None, None, None, None, False, True, True, s1)
    assert_true((not o1.ok) and o1.err.is_no_hardware())

    var s2 = TSrc()
    s2.label_mode = 1
    s2.req_err = "no GPU adapter: none"
    var o2 = pick_with_requirement(None, None, None, None, False, True, True, s2)
    assert_true((not o2.ok) and o2.err.is_unavailable())

    var s3 = single(radeon, 1)
    var o3 = pick_with_requirement(None, None, None, None, False, True, True, s3)
    assert_true(o3.ok and s3.name_of(o3) == "AMD Radeon RX 7900" and o3.reason == Reason.LowPower())

    var s4 = single(lavapipe, 1, False)
    s4.forbid_req = True
    var o4 = pick_with_requirement(Optional[String]("llvmpipe"), None, None, None, False, True, True, s4)
    assert_true(o4.ok and s4.name_of(o4) == lavapipe.name and o4.reason == Reason.EnvName())
    assert_equal(s4.violations, 0)

    var s5 = single(lavapipe, 1)
    var o5 = pick_with_requirement(None, None, None, None, False, True, False, s5)
    assert_true(o5.ok and s5.name_of(o5) == lavapipe.name and o5.reason == Reason.LowPower())


def sel_src(u0: Bool, u1: Bool) -> TSrc:
    var s = TSrc()
    var igpu = info("Intel Iris Xe", Backend.Vulkan, DeviceType.IntegratedGpu)
    igpu.device_pci_bus_id = "0000:00:02.0"
    igpu.vendor = 0x8086
    igpu.device = 0x9A49
    var dgpu = info("NVIDIA GeForce RTX 5070", Backend.Vulkan, DeviceType.DiscreteGpu)
    dgpu.device_pci_bus_id = "0000:01:00.0"
    dgpu.vendor = 0x10DE
    dgpu.device = 0x2C05
    _ = s.add(igpu, u0)
    _ = s.add(dgpu, u1)
    _ = s.add(info("llvmpipe", Backend.Vulkan, DeviceType.Cpu))
    s.label_mode = 1
    return s^


def sel(
    mut s: TSrc, env_name: Optional[String], selector: AppSelector, env_power: Optional[PowerPreference],
    app_power: Optional[PowerPreference], compositor: Optional[String], has_surface: Bool, presented: Bool,
    hardware_only: Bool,
) -> PickOutcome:
    return pick_with_selector_and_requirement(
        env_name, selector, env_power, app_power, compositor, has_surface, presented, hardware_only, s
    )


def test_app_adapter_selector_priority_policy_and_automatic_fallback() raises:
    var hp = Optional[PowerPreference](PowerPreference.HighPerformance)
    var lp = Optional[PowerPreference](PowerPreference.LowPower)
    var igpu_display = displays(did(0x8086, 0x9A49))

    # 1. WGPU_ADAPTER_NAME overrides the app selector and pins.
    var s1 = sel_src(True, True)
    s1.forbid_req = True
    var o1 = sel(s1, Optional[String]("Intel"), AppSelector.Callback(1), hp, hp, None, True, True, False)
    assert_true(o1.ok and s1.name_of(o1) == "Intel Iris Xe" and o1.reason == Reason.EnvName())
    assert_true(o1.reason.policy() == Policy.Pinned)

    # 2. App selector overrides power prefs, display and LowPower.
    var s2 = sel_src(True, True)
    s2.disp = igpu_display.copy()
    s2.forbid_req = True
    var o2 = sel(s2, None, AppSelector.Callback(1), lp, lp, None, True, True, True)
    assert_true(o2.ok and s2.name_of(o2) == "NVIDIA GeForce RTX 5070" and o2.reason == Reason.AppAdapter())
    assert_true(o2.reason.policy() == Policy.Automatic)
    assert_false(o2.reason.is_from_env())

    # 3. None falls back to power preference.
    var s3 = sel_src(True, True)
    s3.req_id = 1
    var o3 = sel(s3, None, AppSelector.Callback(2), None, hp, None, True, True, False)
    assert_true(o3.ok and s3.name_of(o3) == "NVIDIA GeForce RTX 5070")
    assert_true(o3.reason == Reason.AppPower(PowerPreference.HighPerformance))
    assert_true(s3.last_power == PowerPreference.HighPerformance)

    # 4. Out-of-bounds index falls back to display.
    var s4 = sel_src(True, True)
    s4.disp = igpu_display.copy()
    s4.forbid_req = True
    var o4 = sel(s4, None, AppSelector.Callback(3), None, None, None, True, True, False)
    assert_true(o4.ok and s4.name_of(o4) == "Intel Iris Xe" and o4.reason == Reason.Display())

    # 5. Surface-incompatible index falls back.
    var s5 = sel_src(True, False)
    s5.disp = igpu_display.copy()
    s5.forbid_req = True
    var o5 = sel(s5, None, AppSelector.Callback(1), None, None, None, True, True, False)
    assert_true(o5.ok and s5.name_of(o5) == "Intel Iris Xe" and o5.reason == Reason.Display())

    # 6. Compositor-incompatible index falls back to the compositor GPU.
    var s6 = sel_src(True, True)
    s6.forbid_req = True
    var o6 = sel(s6, None, AppSelector.Callback(1), None, None, Optional[String]("0000:00:02.0"), True, True, False)
    assert_true(o6.ok and s6.name_of(o6) == "Intel Iris Xe" and o6.reason == Reason.Compositor())

    # 7. hardware_only handling of a software selector pick.
    var s7 = sel_src(True, True)
    s7.disp = igpu_display.copy()
    s7.forbid_req = True
    var o7 = sel(s7, None, AppSelector.Callback(4), None, None, None, True, True, True)
    assert_true(o7.ok and s7.name_of(o7) == "Intel Iris Xe" and o7.reason == Reason.Display())
    var sw = info("llvmpipe", Backend.Vulkan, DeviceType.Cpu)
    var s8 = single(sw, 1)
    var o8 = sel(s8, None, AppSelector.Preselected(Optional[Int](0)), None, None, None, False, True, True)
    assert_true((not o8.ok) and o8.err.is_no_hardware())
    var s9 = sel_src(True, True)
    s9.forbid_req = True
    var o9 = sel(s9, None, AppSelector.Callback(4), None, None, None, False, False, False)
    assert_true(o9.ok and s9.name_of(o9) == "llvmpipe" and o9.reason == Reason.AppAdapter())

    # software-only fallback under hardware_only never calls request().
    var powers = List[Optional[PowerPreference]]()
    powers.append(hp)
    powers.append(lp)
    powers.append(None)
    for pi in range(3):
        for si in range(4):
            var s = single(sw, 1)
            s.forbid_req = True
            var selector: AppSelector
            if si == 0:
                selector = AppSelector.Preselected(Optional[Int](99))
            elif si == 1:
                selector = AppSelector.Preselected(Optional[Int](0))
            elif si == 2:
                selector = AppSelector.Callback(3)
            else:
                selector = AppSelector.Callback(4)
            var o = sel(s, None, selector, powers[pi], None, None, False, True, True)
            assert_true((not o.ok) and o.err.is_no_hardware())
            assert_equal(s.violations, 0)


def test_hybrid_kepler_nvk_prefers_healthy_igpu_and_honors_pin_and_forced_gpu() raises:
    var hp = PowerPreference.HighPerformance
    var np = PowerPreference.None_
    var kepler = info("NVIDIA GeForce GTX 650 (NVK GK107)", Backend.Vulkan, DeviceType.DiscreteGpu)
    kepler.vendor = 0x10DE
    kepler.device = 0x0FC6
    kepler.device_pci_bus_id = "0000:01:00.0"
    kepler.driver = "Vulkan"
    var intel = info("Intel Iris Xe", Backend.Vulkan, DeviceType.IntegratedGpu)
    intel.vendor = 0x8086
    intel.device = 0x9A49
    intel.device_pci_bus_id = "0000:00:02.0"
    intel.driver = "Vulkan"
    var sw = info("llvmpipe", Backend.Vulkan, DeviceType.Cpu)

    var hybrid = entries(e(kepler), e(intel))
    assert_true(opt_eq(pick_best_adapter(hp, hybrid), 1))
    assert_true(opt_eq(pick_best_adapter(np, hybrid), 1))
    assert_true(opt_eq(pick_best_adapter(np, entries(e(sw), e(kepler))), 1))

    def mk_hybrid() -> TSrc:
        var s = TSrc()
        var k = info("NVIDIA GeForce GTX 650 (NVK GK107)", Backend.Vulkan, DeviceType.DiscreteGpu)
        k.vendor = 0x10DE
        k.device = 0x0FC6
        k.device_pci_bus_id = "0000:01:00.0"
        k.driver = "Vulkan"
        var i = info("Intel Iris Xe", Backend.Vulkan, DeviceType.IntegratedGpu)
        i.vendor = 0x8086
        i.device = 0x9A49
        i.device_pci_bus_id = "0000:00:02.0"
        i.driver = "Vulkan"
        _ = s.add(k)
        _ = s.add(i)
        s.label_mode = 2
        s.req_id = 0
        return s^

    var s1 = mk_hybrid()
    var o1 = pick_with_requirement(None, None, None, Optional[String]("0000:01:00.0"), True, True, True, s1)
    assert_true(o1.ok and s1.name_of(o1) == "Intel Iris Xe" and o1.reason == Reason.LowPower())
    var s2 = mk_hybrid()
    var o2 = pick_with_requirement(None, Optional[PowerPreference](hp), None, None, False, True, True, s2)
    assert_true(o2.ok and s2.name_of(o2) == "Intel Iris Xe" and o2.reason == Reason.EnvPower())
    var s3 = mk_hybrid()
    s3.disp = displays(did(0x10DE, 0x0FC6), did(0x8086, 0x9A49))
    s3.req_id = -1
    var o3 = pick_with_requirement(None, None, None, None, True, True, True, s3)
    assert_true(o3.ok and s3.name_of(o3) == "Intel Iris Xe" and o3.reason == Reason.Display())

    def mk_kepler_only() -> TSrc:
        var s = TSrc()
        var k = info("NVIDIA GeForce GTX 650 (NVK GK107)", Backend.Vulkan, DeviceType.DiscreteGpu)
        k.vendor = 0x10DE
        k.device = 0x0FC6
        k.device_pci_bus_id = "0000:01:00.0"
        k.driver = "Vulkan"
        _ = s.add(k)
        _ = s.add(info("llvmpipe", Backend.Vulkan, DeviceType.Cpu))
        s.label_mode = 2
        s.req_id = 0
        return s^

    var s4 = mk_kepler_only()
    var o4 = pick_with_requirement(None, None, None, None, False, True, True, s4)
    assert_true((not o4.ok) and o4.err.is_no_hardware())
    var s5 = mk_kepler_only()
    var o5 = pick_with_requirement(None, None, None, None, False, True, False, s5)
    assert_true(o5.ok and s5.name_of(o5) == kepler.name and o5.reason == Reason.LowPower())
    var s6 = mk_hybrid()
    s6.forbid_req = True
    var o6 = pick_with_requirement(Optional[String]("GTX 650"), None, None, None, False, True, True, s6)
    assert_true(o6.ok and s6.name_of(o6) == kepler.name and o6.reason == Reason.EnvName())

    var other_sw = info("Mesa CPU", Backend.Vulkan, DeviceType.Other)
    other_sw.driver = "lavapipe"
    assert_true(opt_eq(pick_best_adapter(np, entries(e(other_sw), e(intel))), 1))
    assert_true(opt_eq(pick_best_adapter(np, entries(e(other_sw), e(kepler))), 1))
    var s7 = TSrc()
    _ = s7.add(other_sw)
    _ = s7.add(intel)
    s7.label_mode = 2
    s7.req_id = 0
    var o7 = pick_with_requirement(None, Optional[PowerPreference](np), None, None, False, True, True, s7)
    assert_true(o7.ok and s7.name_of(o7) == "Intel Iris Xe" and o7.reason == Reason.EnvPower())


def test_pick_error_from_request_separates_probe_failure_from_not_found() raises:
    var probe = PickError.from_request(RequestAdapterError.ProbeFailed(Backend.Vulkan, "oom"))
    assert_true(probe.is_probe_failed() and "oom" in probe.into_message())
    var nf = PickError.from_request(
        RequestAdapterError.NotFound(
            Backends.empty(), Backends.VULKAN, Backends.VULKAN, Backends.empty(), Backends.VULKAN, Backends.empty()
        )
    )
    assert_true(nf.is_unavailable())
    assert_true(PickError.from_request(RequestAdapterError.EnvNotSet()).is_unavailable())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
