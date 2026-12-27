# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/fallback_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite

from rune_core.machine import Effects
from rune_core.gpu_adapter_info import AdapterInfo, Backend, DeviceType
from rune_gpu.gpu_fallback import *
from rune_gpu.gpu_types import PowerPreference


def candidate(
    index: Int, name: String, backend: Backend, device_type: DeviceType, vendor: UInt32, device: UInt32,
    pci: String, surface_supported: Bool, translucent: Bool,
) -> Candidate:
    return Candidate(index, name, backend, device_type, vendor, device, pci, surface_supported, translucent)


def _one(e: Effects[Effect], want: Effect) -> Bool:
    return len(e.items) == 1 and e.items[0] == want


def _none(e: Effects[Effect]) -> Bool:
    return len(e.items) == 0


def _lone(e: Effects[LossEffect], want: LossEffect) -> Bool:
    return len(e.items) == 1 and e.items[0] == want


def _failed(kind: Failure, error: String) -> Event:
    return Event.Failed(kind, error)


def _cands(*v: Int) -> Event:
    var l = List[Int]()
    for x in v:
        l.append(x)
    return Event.Candidates(l^)


def _ints(*v: Int) -> List[Int]:
    var l = List[Int]()
    for x in v:
        l.append(x)
    return l^


def _same(a: List[Int], b: List[Int]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def test_decide_table_covers_every_policy_and_failure() raises:
    var a = Policy.Automatic
    var p = Policy.Pinned
    var m = Decision.MoveOn
    var s = Decision.Stop
    assert_true(decide(a, Failure.DeviceCreate) == m)
    assert_true(decide(a, Failure.SurfaceUnsupported) == m)
    assert_true(decide(a, Failure.SurfaceRefused) == m)
    assert_true(decide(a, Failure.ShaderRejected) == m)
    assert_true(decide(a, Failure.RepeatedDeviceLost) == m)
    assert_true(decide(a, Failure.OutOfMemory) == s)
    assert_true(decide(a, Failure.DeviceLost) == s)
    assert_true(decide(a, Failure.SurfaceCreate) == s)
    assert_true(decide(p, Failure.DeviceCreate) == s)
    assert_true(decide(p, Failure.SurfaceUnsupported) == s)
    assert_true(decide(p, Failure.SurfaceRefused) == s)
    assert_true(decide(p, Failure.ShaderRejected) == s)
    assert_true(decide(p, Failure.OutOfMemory) == s)
    assert_true(decide(p, Failure.DeviceLost) == s)
    assert_true(decide(p, Failure.RepeatedDeviceLost) == s)
    assert_true(decide(p, Failure.SurfaceCreate) == s)


def test_happy_path_finishes_without_enumerating_fallbacks() raises:
    var state = State.first(Policy.Automatic)
    assert_true(_one(step(state, Event.Succeeded()), Effect.FinishOk(False)))
    assert_true(state == State.Done())
    assert_true(_none(step(state, _failed(Failure.SurfaceRefused, "late"))))


def test_refused_surface_walks_fallbacks_until_one_succeeds() raises:
    var state = State.first(Policy.Automatic)
    assert_true(_one(step(state, _failed(Failure.SurfaceRefused, "E_NOTIMPL")), Effect.EnumerateFallbacks()))
    assert_equal(state.first_error().value(), "E_NOTIMPL")
    assert_true(_one(step(state, _cands(2, 1)), Effect.TryCandidate(2)))
    assert_true(_one(step(state, _failed(Failure.SurfaceRefused, "also refused")), Effect.TryCandidate(1)))
    assert_true(_one(step(state, Event.Succeeded()), Effect.FinishOk(True)))
    assert_true(state == State.Done())


def test_rejected_shader_walks_fallbacks_and_exhaustion_returns_first_error() raises:
    var state = State.first(Policy.Automatic)
    assert_true(_one(step(state, _failed(Failure.ShaderRejected, "classic shader rejected")), Effect.EnumerateFallbacks()))
    assert_equal(state.first_error().value(), "classic shader rejected")
    assert_true(_one(step(state, _cands(2, 1)), Effect.TryCandidate(2)))
    assert_true(_one(step(state, _failed(Failure.ShaderRejected, "second rejected")), Effect.TryCandidate(1)))
    assert_true(_one(step(state, Event.Succeeded()), Effect.FinishOk(True)))
    assert_true(state == State.Done())
    var ex = State.first(Policy.Automatic)
    _ = step(ex, _failed(Failure.ShaderRejected, "gpu0 rejected"))
    _ = step(ex, _cands(1))
    assert_true(_one(step(ex, _failed(Failure.ShaderRejected, "warp rejected")), Effect.FinishErr("gpu0 rejected")))
    assert_true(ex == State.Exhausted("gpu0 rejected"))


def test_exhausting_all_fallbacks_returns_the_first_error() raises:
    var state = State.first(Policy.Automatic)
    assert_true(_one(step(state, _failed(Failure.SurfaceRefused, "primary refused")), Effect.EnumerateFallbacks()))
    assert_true(_one(step(state, _cands(1)), Effect.TryCandidate(1)))
    assert_true(_one(step(state, _failed(Failure.DeviceCreate, "warp failed")), Effect.FinishErr("primary refused")))
    assert_true(state == State.Exhausted("primary refused"))


def test_empty_fallback_list_returns_the_first_error() raises:
    var state = State.first(Policy.Automatic)
    _ = step(state, _failed(Failure.SurfaceRefused, "primary refused"))
    assert_true(_one(step(state, _cands()), Effect.FinishErr("primary refused")))


def test_transient_and_pinned_failures_never_enumerate_fallbacks() raises:
    var ps = List[Policy]()
    var ks = List[Failure]()
    ps.append(Policy.Automatic)
    ks.append(Failure.OutOfMemory)
    ps.append(Policy.Automatic)
    ks.append(Failure.DeviceLost)
    ps.append(Policy.Automatic)
    ks.append(Failure.SurfaceCreate)
    ps.append(Policy.Pinned)
    ks.append(Failure.DeviceCreate)
    ps.append(Policy.Pinned)
    ks.append(Failure.SurfaceUnsupported)
    ps.append(Policy.Pinned)
    ks.append(Failure.SurfaceRefused)
    ps.append(Policy.Pinned)
    ks.append(Failure.ShaderRejected)
    for i in range(len(ps)):
        var state = State.first(ps[i])
        assert_true(_one(step(state, _failed(ks[i], "stop here")), Effect.FinishErr("stop here")))
        assert_true(state == State.Exhausted("stop here"))


def test_transient_failure_mid_fallback_stops_immediately() raises:
    var state = State.first(Policy.Automatic)
    _ = step(state, _failed(Failure.SurfaceRefused, "first"))
    _ = step(state, _cands(1, 2))
    assert_true(_one(step(state, _failed(Failure.OutOfMemory, "oom")), Effect.FinishErr("oom")))


def test_prewarmed_or_pooled_refusal_starts_at_need_fallbacks() raises:
    var state = State.need_fallbacks("warm refused")
    assert_true(_one(step(state, _cands(3)), Effect.TryCandidate(3)))
    assert_true(_one(step(state, Event.Succeeded()), Effect.FinishOk(True)))


def _cl(*c: Candidate) -> List[Candidate]:
    var l = List[Candidate]()
    for x in c:
        l.append(x.copy())
    return l^


def test_order_fallbacks_tries_other_hardware_before_warp_and_skips_tried() raises:
    var D = Backend.Dx12
    var nvidia = candidate(0, "NVIDIA GeForce RTX 5070 Ti", D, DeviceType.DiscreteGpu, 0x10DE, 0x2C05, "", True, True)
    var warp = candidate(1, "Microsoft Basic Render Driver", D, DeviceType.Cpu, 0x1414, 0x008C, "", True, True)
    var amd = candidate(2, "AMD Radeon(TM) Graphics", D, DeviceType.IntegratedGpu, 0x1002, 0x13C0, "", True, True)
    var all = _cl(nvidia, warp, amd)
    var disp = List[DisplayId]()
    disp.append(DisplayId(0x10DE, 0x2C05))
    assert_true(_same(order_fallbacks(_cl(nvidia), all, disp, None, False), _ints(2, 1)))
    var dxvk = candidate(0, "DXVK D3D12", D, DeviceType.VirtualGpu, 0x1234, 0x5678, "", True, True)
    assert_true(_same(order_fallbacks(_cl(dxvk), _cl(dxvk, warp), List[DisplayId](), None, False), _ints(1)))


def test_order_fallbacks_prefers_display_compositor_and_translucency_while_keeping_software_last() raises:
    var V = Backend.Vulkan
    var tried = candidate(0, "NVIDIA RTX", V, DeviceType.DiscreteGpu, 0x10DE, 0x2C05, "0000:01:00.0", True, True)
    var cpu_t = candidate(1, "llvmpipe", V, DeviceType.Cpu, 0x10005, 0, "", True, True)
    var hw_o = candidate(2, "Intel Arc", V, DeviceType.DiscreteGpu, 0x8086, 0x56A0, "0000:02:00.0", True, False)
    var hw_t = candidate(3, "AMD iGPU", V, DeviceType.IntegratedGpu, 0x1002, 0x13C0, "0000:0f:00.0", True, True)
    var unsup = candidate(4, "Broken", V, DeviceType.IntegratedGpu, 0x9999, 0x1, "0000:03:00.0", False, True)
    var gl_c = candidate(5, "NVIDIA RTX", Backend.Gl, DeviceType.DiscreteGpu, 0x10DE, 0x2C05, "0000:01:00.0", True, False)
    var all = _cl(tried, cpu_t, hw_o, hw_t, unsup, gl_c)
    var none = List[DisplayId]()
    assert_true(_same(order_fallbacks(_cl(tried), all, none, None, True), _ints(3, 2, 5, 1)))
    assert_true(_same(order_fallbacks(_cl(tried), all, none, Optional[String]("0000:01:00.0"), False), _ints(5, 3, 2, 1)))
    var d = List[DisplayId]()
    d.append(DisplayId(0x8086, 0x56A0))
    assert_true(_same(order_fallbacks(_cl(tried), all, d, None, False), _ints(2, 3, 5, 1)))


def test_repeated_losses_within_forgive_window_fall_back_to_software_then_give_up() raises:
    var t = now()
    var state = LossState.default()
    assert_true(state == LossState.Clean(GpuMode.Hardware))
    assert_equal(state.effective_losses(t), 0)
    var A = Policy.Automatic
    assert_true(_lone(step_loss(state, LossEvent.Replace(t, A, True)), LossEffect.Replace(GpuMode.Hardware, False)))
    assert_equal(state.effective_losses(t), 1)
    t += duration_from_secs(10)
    assert_true(_lone(step_loss(state, LossEvent.Replace(t, A, True)), LossEffect.Replace(GpuMode.Hardware, False)))
    assert_equal(state.effective_losses(t), 2)
    t += duration_from_secs(10)
    assert_true(_lone(step_loss(state, LossEvent.Replace(t, A, True)), LossEffect.Replace(GpuMode.Software, True)))
    assert_true(state == LossState.Clean(GpuMode.Software))
    assert_equal(state.effective_losses(t), 0)
    for expected in range(1, Int(LOSS_LIMIT)):
        t += duration_from_secs(10)
        assert_true(_lone(step_loss(state, LossEvent.Replace(t, A, True)), LossEffect.Replace(GpuMode.Software, False)))
        assert_equal(Int(state.effective_losses(t)), expected)
    t += duration_from_secs(10)
    assert_true(_lone(step_loss(state, LossEvent.Replace(t, A, True)), LossEffect.GiveUp()))
    assert_true(state == LossState.GivenUp())
    assert_true(_lone(step_loss(state, LossEvent.Replace(t, A, True)), LossEffect.GiveUp()))


def test_loss_forgiven_after_five_minutes_stays_on_hardware() raises:
    var t = now()
    var state = LossState.default()
    var A = Policy.Automatic
    var hw = LossEffect.Replace(GpuMode.Hardware, False)
    assert_true(_lone(step_loss(state, LossEvent.Replace(t, A, True)), hw))
    assert_equal(state.effective_losses(t), 1)
    t += FORGIVE_LOSS - duration_from_secs(1)
    assert_equal(state.effective_losses(t), 1)
    assert_true(_lone(step_loss(state, LossEvent.Replace(t, A, True)), hw))
    assert_equal(state.effective_losses(t), 2)
    t += FORGIVE_LOSS
    assert_equal(state.effective_losses(t), 1)
    assert_true(_lone(step_loss(state, LossEvent.Replace(t, A, True)), hw))
    assert_equal(state.effective_losses(t), 2)
    assert_true(state.mode().value() == GpuMode.Hardware)
    t += FORGIVE_LOSS * 2
    assert_equal(state.effective_losses(t), 0)
    assert_true(_lone(step_loss(state, LossEvent.Replace(t, A, True)), hw))
    assert_equal(state.effective_losses(t), 1)
    assert_true(state.mode().value() == GpuMode.Hardware)


def test_pinned_or_unavailable_software_gives_up_instead_of_switching() raises:
    var ps = List[Policy]()
    var sa = List[Bool]()
    ps.append(Policy.Pinned)
    sa.append(True)
    ps.append(Policy.Pinned)
    sa.append(False)
    ps.append(Policy.Automatic)
    sa.append(False)
    for i in range(len(ps)):
        var t = now()
        var state = LossState.default()
        var hw = LossEffect.Replace(GpuMode.Hardware, False)
        assert_true(_lone(step_loss(state, LossEvent.Replace(t, ps[i], sa[i])), hw))
        t += duration_from_secs(10)
        assert_true(_lone(step_loss(state, LossEvent.Replace(t, ps[i], sa[i])), hw))
        assert_false(Bool(state.next_backoff(t, ps[i], sa[i], duration_from_millis(100))))
        t += duration_from_secs(10)
        assert_true(_lone(step_loss(state, LossEvent.Replace(t, ps[i], sa[i])), LossEffect.GiveUp()))
        assert_true(state == LossState.GivenUp())


def test_on_software_no_software_adapter_and_replace_failed_transitions() raises:
    var t = now()
    var state = LossState.default()
    assert_equal(len(step_loss(state, LossEvent.OnSoftware()).items), 0)
    assert_true(state == LossState.Clean(GpuMode.Software))
    for _ in range(2):
        assert_true(_lone(step_loss(state, LossEvent.Replace(t, Policy.Automatic, True)), LossEffect.Replace(GpuMode.Software, False)))
        t += duration_from_secs(5)
    assert_true(_lone(step_loss(state, LossEvent.Replace(t, Policy.Automatic, True)), LossEffect.GiveUp()))
    var switched = LossState.for_mode(GpuMode.Software)
    assert_equal(len(step_loss(switched, LossEvent.ReplaceFailed(t)).items), 0)
    assert_equal(switched.effective_losses(t), 1)
    var missing = LossState.for_mode(GpuMode.Software)
    assert_equal(len(step_loss(missing, LossEvent.NoSoftwareAdapter()).items), 0)
    assert_true(missing == LossState.GivenUp())


def _info(name: String, kind: DeviceType, backend: Backend) -> AdapterInfo:
    var i = AdapterInfo(kind, backend)
    i.name = name
    return i^


def test_is_software_adapter_classifies_cpu_and_mesa_software_gl_while_keeping_hardware_gl() raises:
    assert_true(is_software_adapter_fields(Backend.Vulkan, DeviceType.Cpu, "llvmpipe (LLVM 19.1.0, 256 bits)"))
    assert_true(is_software_adapter_fields(Backend.Gl, DeviceType.Cpu, "llvmpipe (LLVM 19.1.0, 256 bits)"))
    assert_true(is_software_adapter_fields(Backend.Dx12, DeviceType.Cpu, "Microsoft Basic Render Driver"))
    var sw: List[String] = ["softpipe", "Gallium 0.4 on swrast", "Mesa Offscreen", "SwiftShader", "llvmpipe"]
    for n in sw:
        assert_true(is_software_adapter_fields(Backend.Gl, DeviceType.Other, n), n)
    assert_false(is_software_adapter(_info("AMD Radeon RX 7900", DeviceType.DiscreteGpu, Backend.Vulkan)))
    assert_false(is_software_adapter(_info("Virtio-GPU Venus", DeviceType.VirtualGpu, Backend.Vulkan)))
    assert_false(is_software_adapter(_info("NVIDIA GeForce GT 520", DeviceType.Other, Backend.Gl)))
    assert_false(is_software_adapter(_info("SVGA3D; build: RELEASE; LLVM;", DeviceType.Other, Backend.Gl)))
    assert_false(is_software_adapter(_info("virgl", DeviceType.Other, Backend.Gl)))
    assert_false(is_software_adapter(_info("Mesa Intel(R) HD Graphics 4000", DeviceType.IntegratedGpu, Backend.Gl)))


def test_order_fallbacks_ranks_hardware_vulkan_then_hardware_gl_then_software_vulkan_then_software_gl() raises:
    var V = Backend.Vulkan
    var G = Backend.Gl
    var tried = candidate(0, "Broken Vulkan", V, DeviceType.DiscreteGpu, 0x10DE, 0x1234, "", True, True)
    var c1 = candidate(1, "softpipe", G, DeviceType.Other, 0x10005, 0, "", True, True)
    var c2 = candidate(2, "llvmpipe", G, DeviceType.Cpu, 0x10005, 0, "", True, True)
    var c3 = candidate(3, "llvmpipe", V, DeviceType.Cpu, 0x10005, 0, "", True, True)
    var c4 = candidate(4, "NVIDIA GeForce GT 520", G, DeviceType.Other, 0x10DE, 0x1040, "", True, True)
    var c5 = candidate(5, "Mesa Intel HD 4000", G, DeviceType.IntegratedGpu, 0x8086, 0x0166, "", True, True)
    var c6 = candidate(6, "AMD Radeon RX 6700", V, DeviceType.DiscreteGpu, 0x1002, 0x73DF, "", True, True)
    var all = _cl(tried, c1, c2, c3, c4, c5, c6)
    var o = order_fallbacks(_cl(tried), all, List[DisplayId](), None, False)
    assert_equal(len(o), 6)
    assert_true(o[0] == 6 and o[1] == 5 and o[2] == 4 and o[3] == 3)
    assert_true((o[4] == 1 and o[5] == 2) or (o[4] == 2 and o[5] == 1))


struct _Lazy(LazyGlDriver):
    var probes: Int
    var pinned: Bool
    var gl: List[AdapterEntry]

    def __init__(out self, pinned: Bool, var gl: List[AdapterEntry]):
        self.probes = 0
        self.pinned = pinned
        self.gl = gl^

    def is_pinned(self, info: AdapterInfo) -> Bool:
        return self.pinned

    def is_software(self, info: AdapterInfo) -> Bool:
        return is_software_adapter(info)

    def probe_gl(mut self) -> AdapterResult:
        self.probes += 1
        return _probe(self.gl)


def _probe(l: List[AdapterEntry]) -> AdapterResult:
    var i = pick_best_adapter(PowerPreference.LowPower, l)
    if not i:
        return AdapterResult(String("no adapter"))
    return AdapterResult(l[i.value()].info)


def _el(*e: AdapterInfo) -> List[AdapterEntry]:
    var l = List[AdapterEntry]()
    for x in e:
        l.append(AdapterEntry(x.copy(), True))
    return l^


def _is_choice(o: LazyGlOutcome, kind: LazyGlKind, name: String, dt: DeviceType, be: Backend) -> Bool:
    if not o.choice:
        return False
    var c = o.choice.value().copy()
    return c.kind == kind and c.value.name == name and c.value.device_type == dt and c.value.backend == be


def test_pick_with_lazy_gl_never_probes_gl_on_hardware_vulkan_and_preserves_full_ranking() raises:
    var V = Backend.Vulkan
    var G = Backend.Gl
    var vk_hw = _el(_info("AMD Radeon RX 7900", DeviceType.DiscreteGpu, V), _info("llvmpipe", DeviceType.Cpu, V))
    var gl_hw = _el(_info("Mesa Intel HD 4000", DeviceType.IntegratedGpu, G))
    var d1 = _Lazy(False, gl_hw.copy())
    var o = pick_with_lazy_gl(_probe(vk_hw), True, False, d1)
    assert_true(_is_choice(o, LazyGlKind.Primary, "AMD Radeon RX 7900", DeviceType.DiscreteGpu, V))
    assert_equal(d1.probes, 0)

    var vk_sw = _el(_info("llvmpipe", DeviceType.Cpu, V))
    var d2 = _Lazy(True, gl_hw.copy())
    o = pick_with_lazy_gl(_probe(vk_sw), True, True, d2)
    assert_true(_is_choice(o, LazyGlKind.Primary, "llvmpipe", DeviceType.Cpu, V))
    assert_equal(d2.probes, 0)

    var gl_fermi = _el(_info("llvmpipe", DeviceType.Cpu, G), _info("NVIDIA GeForce GT 520", DeviceType.Other, G))
    var d3 = _Lazy(False, gl_fermi.copy())
    o = pick_with_lazy_gl(_probe(vk_sw), True, False, d3)
    assert_true(_is_choice(o, LazyGlKind.Gl, "NVIDIA GeForce GT 520", DeviceType.Other, G))
    assert_equal(d3.probes, 1)

    var gl_vm = _el(_info("virgl", DeviceType.VirtualGpu, G))
    var d4 = _Lazy(False, gl_vm.copy())
    o = pick_with_lazy_gl(_probe(vk_sw), True, False, d4)
    assert_true(_is_choice(o, LazyGlKind.Gl, "virgl", DeviceType.VirtualGpu, G))
    assert_equal(d4.probes, 1)

    var gl_sw = _el(_info("softpipe", DeviceType.Other, G), _info("llvmpipe", DeviceType.Cpu, G))
    var d5 = _Lazy(False, gl_sw.copy())
    o = pick_with_lazy_gl(_probe(vk_sw), True, False, d5)
    assert_true(_is_choice(o, LazyGlKind.Primary, "llvmpipe", DeviceType.Cpu, V))
    assert_equal(d5.probes, 1)
    o = pick_with_lazy_gl(_probe(vk_sw), True, True, d5)
    assert_true(_is_choice(o, LazyGlKind.Primary, "llvmpipe", DeviceType.Cpu, V))
    assert_equal(d5.probes, 2)

    var empty = List[AdapterEntry]()
    var d6 = _Lazy(False, gl_fermi.copy())
    o = pick_with_lazy_gl(_probe(empty), True, False, d6)
    assert_true(_is_choice(o, LazyGlKind.Gl, "NVIDIA GeForce GT 520", DeviceType.Other, G))
    assert_equal(d6.probes, 1)

    var d7 = _Lazy(False, gl_sw.copy())
    o = pick_with_lazy_gl(_probe(empty), True, False, d7)
    assert_false(o.is_ok())
    assert_equal(o.err, "no adapter")
    assert_equal(d7.probes, 1)
    o = pick_with_lazy_gl(_probe(empty), True, True, d7)
    assert_true(_is_choice(o, LazyGlKind.Gl, "softpipe", DeviceType.Other, G))
    assert_equal(d7.probes, 2)

    var d8 = _Lazy(False, empty.copy())
    o = pick_with_lazy_gl(_probe(empty), True, True, d8)
    assert_false(o.is_ok())
    assert_equal(o.err, "no adapter")
    assert_equal(d8.probes, 1)

    var d9 = _Lazy(False, gl_fermi.copy())
    o = pick_with_lazy_gl(_probe(vk_sw), False, True, d9)
    assert_true(_is_choice(o, LazyGlKind.Primary, "llvmpipe", DeviceType.Cpu, V))
    o = pick_with_lazy_gl(_probe(empty), False, True, d9)
    assert_false(o.is_ok())
    assert_equal(d9.probes, 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
