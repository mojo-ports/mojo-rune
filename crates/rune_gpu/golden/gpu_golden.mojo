# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden-output driver: prints stable text that a Rust driver over the real crate prints too.

Usage: `mojo run -I gpu -I . gpu/gpu_golden.mojo <section>` with section one of formats, strategy,
policy, fallback, noop, mipmap, health, pick. Inputs come from the same LCG as the Rust driver;
there are no floats, so the lines are compared byte for byte.
"""

from std.sys import argv

from rune_gpu.gpu_health import ErrorLog, HealthPoll, poll, removed
from rune_gpu.gpu_instance import PickResult, pick_quiet, pick_software_quiet
from rune_core.gpu_adapter_info import AdapterInfo, Backend, DeviceType
from rune_gpu.gpu_flags import Backends, BufferUsages
from rune_gpu.gpu_noop import NoopCommandEncoder, NoopDevice, NoopInstance, NoopQueue, NoopCommandBuffer
from rune_gpu.gpu_texture import (
    TexelCopyBufferInfo,
    TexelCopyBufferLayout,
    TexelCopyTextureInfo,
    TextureDescriptor,
)
from rune_gpu.gpu_types import (
    BufferDescriptor,
    DeviceDescriptor,
    DeviceKeySource,
    ErrorFilter,
    InstanceDescriptor,
    MapMode,
    Origin3d,
    PollType,
    RequestAdapterOptions,
    SubmissionIndex,
)
from rune_gpu.gpu_format import TextureAspect
from rune_gpu.gpu_fallback import (
    AdapterEntry,
    DisplayId,
    Decision,
    Failure,
    Policy,
    adapter_rank_key,
    backend_rank,
    decide,
    pick_best_adapter,
    power_rank,
)
from rune_gpu.gpu_features import (
    SampleCounts,
    is_mapped_texture_format,
    is_supported_texture_format,
    texture_format_features,
)
from rune_gpu.gpu_flags import Features, TextureUsages
from rune_gpu.gpu_format import AstcBlock, AstcChannel, Extent3d, TextureDimension, TextureFormat
from rune_gpu.gpu_mipmap import (
    DOWNSAMPLE_WGSL,
    MipmapChain,
    MipmapError,
    MipmapGenerator,
    MipmapResult,
    Strategy,
    generate_mipmaps,
    StrategyResult,
    select_strategy,
    supports_metal_blit_format,
    supports_render_downsample_format,
)
from rune_gpu.gpu_pick import (
    by_display,
    by_name,
    by_pci,
    dev_numbers,
    driver_name,
    pci_address,
    pci_ids,
    PciIds,
    DevNumbers,
    shows,
)
import rune_gpu.gpu_present_policy as pp
from rune_gpu.gpu_software import is_software_adapter, is_software_info
from rune_gpu.gpu_types import Dx12SwapchainKind, PowerPreference


struct Rng(Copyable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def next(mut self) -> UInt32:
        self.s = self.s * 6364136223846793005 + 1442695040888963407
        return UInt32(self.s >> 33)

    def below(mut self, n: Int) -> Int:
        return Int(self.next() % UInt32(n))

    def chance(mut self, pct: Int) -> Bool:
        return self.below(100) < pct


def b(x: Bool) -> String:
    return "true" if x else "false"


def hex(v: UInt64) -> String:
    if v == 0:
        return "0"
    var digits = "0123456789abcdef"
    var out = String("")
    var x = v
    while x != 0:
        var d = Int(x & 15)
        var prev = out
        out = String(digits[byte=d]) + prev
        x = x >> 4
    return out^


def q(s: String) -> String:
    return '"' + s + '"'


def opt_u32(o: Optional[UInt32]) -> String:
    if o:
        return "Some(" + String(o.value()) + ")"
    return "None"


def opt_int(o: Optional[Int]) -> String:
    if o:
        return "Some(" + String(o.value()) + ")"
    return "None"


def opt_str(o: Optional[String]) -> String:
    if o:
        return "Some(" + q(o.value()) + ")"
    return "None"


def opt_bool(o: Optional[Bool]) -> String:
    if o:
        return "Some(" + b(o.value()) + ")"
    return "None"


def ver(v: Optional[pp.InlineVersion]) -> String:
    if v:
        var x = v.value()
        return "v(" + String(x.a) + "," + String(x.b) + "," + String(x.c) + "," + String(x.d) + ")"
    return "-"


def fmt_list() -> List[TextureFormat]:
    var v = TextureFormat.all_plain()
    var blocks = List[AstcBlock]()
    blocks.append(AstcBlock.B4x4)
    blocks.append(AstcBlock.B5x4)
    blocks.append(AstcBlock.B5x5)
    blocks.append(AstcBlock.B6x5)
    blocks.append(AstcBlock.B6x6)
    blocks.append(AstcBlock.B8x5)
    blocks.append(AstcBlock.B8x6)
    blocks.append(AstcBlock.B8x8)
    blocks.append(AstcBlock.B10x5)
    blocks.append(AstcBlock.B10x6)
    blocks.append(AstcBlock.B10x8)
    blocks.append(AstcBlock.B10x10)
    blocks.append(AstcBlock.B12x10)
    blocks.append(AstcBlock.B12x12)
    var chans = List[AstcChannel]()
    chans.append(AstcChannel.Unorm)
    chans.append(AstcChannel.UnormSrgb)
    chans.append(AstcChannel.Hdr)
    for bi in range(len(blocks)):
        for ci in range(len(chans)):
            v.append(TextureFormat.Astc(blocks[bi], chans[ci]))
    return v^


struct FSet(Copyable):
    var name: String
    var f: Features

    def __init__(out self, name: String, f: Features):
        self.name = name
        self.f = f


def feature_sets() -> List[FSet]:
    var l = List[FSet]()
    l.append(FSet("none", Features.empty()))
    l.append(FSet("all", Features.all()))
    l.append(FSet("f32", Features.FLOAT32_FILTERABLE))
    l.append(FSet("rg11", Features.RG11B10UFLOAT_RENDERABLE))
    l.append(FSet("n16", Features.TEXTURE_FORMAT_16BIT_NORM))
    l.append(FSet("bc", Features.TEXTURE_COMPRESSION_BC))
    l.append(FSet("etc2astc", Features.TEXTURE_COMPRESSION_ETC2 | Features.TEXTURE_COMPRESSION_ASTC))
    return l^


def section_formats(mut out: String):
    var sizes = List[Extent3d]()
    sizes.append(Extent3d(1, 1, 1))
    sizes.append(Extent3d(5, 7, 3))
    sizes.append(Extent3d(64, 33, 1))
    sizes.append(Extent3d(1023, 1025, 2))
    var fsets = feature_sets()
    for f in fmt_list():
        var bd = f.block_dimensions()
        out += (
            "fmt " + f.debug() + " bd=" + String(bd[0]) + "x" + String(bd[1])
            + " bcs=" + opt_u32(f.block_copy_size(None)) + " srgb=" + b(f.is_srgb())
            + " c=" + b(f.has_color_aspect()) + " d=" + b(f.has_depth_aspect()) + " s=" + b(f.has_stencil_aspect())
            + " req=" + hex(f.required_features().bits())
        )
        for si in range(len(sizes)):
            var p = sizes[si].physical_size(f)
            out += (
                " foot=" + String(f.theoretical_memory_footprint(sizes[si]))
                + " phys=" + String(p.width) + "x" + String(p.height) + "x" + String(p.depth_or_array_layers)
            )
        out += "\n"
        for k in range(len(fsets)):
            var t = texture_format_features(f, fsets[k].f, SampleCounts(True, True, False))
            out += (
                "fmtf " + f.debug() + " " + fsets[k].name + " mapped=" + b(is_mapped_texture_format(f))
                + " sup=" + b(is_supported_texture_format(f, fsets[k].f))
                + " mblit=" + b(supports_metal_blit_format(f, fsets[k].f))
                + " rds=" + b(supports_render_downsample_format(f, fsets[k].f))
                + " usages=" + hex(t.allowed_usages.bits()) + " flags=" + hex(t.flags.bits()) + "\n"
            )
    var e = Extent3d(1000, 300, 70)
    var dims = List[TextureDimension]()
    dims.append(TextureDimension.D1)
    dims.append(TextureDimension.D2)
    dims.append(TextureDimension.D3)
    var lvls = List[UInt32]()
    for v in u32s(0, 1, 3, 9, 10, 31, 32, 40):
        lvls.append(v)
    for di in range(3):
        out += "mips " + dims[di].debug() + " max=" + String(e.max_mips(dims[di]))
        for li in range(len(lvls)):
            var m = e.mip_level_size(lvls[li], dims[di])
            out += (
                " " + String(lvls[li]) + ":" + String(m.width) + "x" + String(m.height) + "x"
                + String(m.depth_or_array_layers)
            )
        out += "\n"


def strat_str(r: StrategyResult) -> String:
    if not r.ok:
        return err_str(r.err)
    if not r.strategy:
        return "none"
    return "ok:" + ("MetalBlit" if r.strategy.value() == Strategy.MetalBlit else "RenderPass")


def err_str(e: MipmapError) -> String:
    var c = e.copy()
    match c:
        case MipmapError.UnsupportedFormat(f):
            return "fmt:" + f.debug()
        case MipmapError.UnsupportedDimension(d):
            return "dim:" + d.debug()
        case MipmapError.Multisampled(n):
            return "ms:" + String(n)
        case MipmapError.MissingUsage(r, a):
            return "usage:" + hex(r.bits()) + ":" + hex(a.bits())
        case MipmapError.InvalidTexture():
            return "invalid"
        case MipmapError.DeviceMismatch():
            return "mismatch"


def section_strategy(mut out: String):
    var usages = List[TextureUsages]()
    usages.append(TextureUsages.empty())
    usages.append(TextureUsages.COPY_DST | TextureUsages.COPY_SRC)
    usages.append(TextureUsages.TEXTURE_BINDING | TextureUsages.RENDER_ATTACHMENT)
    usages.append(TextureUsages.TEXTURE_BINDING)
    var dims = List[TextureDimension]()
    dims.append(TextureDimension.D1)
    dims.append(TextureDimension.D2)
    dims.append(TextureDimension.D3)
    var combos = List[Tuple[UInt32, UInt32]]()
    combos.append((UInt32(1), UInt32(1)))
    combos.append((UInt32(1), UInt32(4)))
    combos.append((UInt32(4), UInt32(1)))
    combos.append((UInt32(1), UInt32(0)))
    var fsets = feature_sets()
    for f in fmt_list():
        for ni in range(2):
            var native = ni == 0
            for di in range(3):
                for si in range(4):
                    for ui in range(4):
                        for k in range(3):
                            var r = select_strategy(
                                native, f, dims[di], combos[si][0], combos[si][1], usages[ui], fsets[k].f
                            )
                            out += (
                                "sel " + f.debug() + " " + b(native) + " " + dims[di].debug() + " " + String(si)
                                + " " + String(ui) + " " + fsets[k].name + " " + strat_str(r) + "\n"
                            )


def names() -> List[String]:
    var l = List[String]()
    l.append("NVIDIA GeForce RTX 5070")
    l.append("AMD Radeon RX 7900")
    l.append("Intel(R) Iris(R) Xe Graphics")
    l.append("llvmpipe (LLVM 19)")
    l.append("Microsoft Basic Render Driver")
    l.append("Apple M2")
    l.append("NVIDIA GeForce GTX 650 (NVK GK107)")
    l.append("Mesa Intel(R) HD Graphics 4600")
    l.append("SwiftShader Device")
    l.append("Adreno (TM) 650")
    l.append("Mali-G78")
    l.append("Intel(R) Arc(TM) A770")
    l.append("Virtio-GPU Venus")
    l.append("")
    l.append("Rune Noop Adapter")
    return l^


def u32s(*v: Int) -> List[UInt32]:
    var l = List[UInt32]()
    for x in v:
        l.append(UInt32(x))
    return l^


def strs(*v: String) -> List[String]:
    var l = List[String]()
    for x in v:
        l.append(x)
    return l^


def dtypes() -> List[DeviceType]:
    var l = List[DeviceType]()
    l.append(DeviceType.Other)
    l.append(DeviceType.IntegratedGpu)
    l.append(DeviceType.DiscreteGpu)
    l.append(DeviceType.VirtualGpu)
    l.append(DeviceType.Cpu)
    return l^


def backends() -> List[Backend]:
    var l = List[Backend]()
    l.append(Backend.Noop)
    l.append(Backend.Vulkan)
    l.append(Backend.Metal)
    l.append(Backend.Dx12)
    l.append(Backend.Gl)
    l.append(Backend.BrowserWebGpu)
    return l^


struct Tables(Copyable):
    var names: List[String]
    var vendors: List[UInt32]
    var devices: List[UInt32]
    var drivers: List[String]
    var pcis: List[String]
    var dtypes: List[DeviceType]
    var backends: List[Backend]

    def __init__(out self):
        self.names = names()
        self.vendors = u32s(0x10DE, 0x1002, 0x8086, 0x1414, 0x106B, 0x5143, 0x13B5, 0)
        self.devices = u32s(0x2C05, 0x13C0, 0x9A49, 0x008C, 0x0FC6, 0x0412, 0x0416, 0x1912, 0x56A0, 0x0D26, 0x0, 0x4005)
        self.drivers = strs("", "Vulkan", "lavapipe", "31.0.101.2111", "27.20.100.9168", "32.0.15.5612", "NVK", "swrast")
        self.pcis = strs("", "0000:01:00.0", "0000:00:02.0", "0000:0F:00.0")
        self.dtypes = dtypes()
        self.backends = backends()


def rand_info(mut r: Rng, t: Tables) -> AdapterInfo:
    var dt = t.dtypes[r.below(5)]
    var bk = t.backends[r.below(6)]
    var i = AdapterInfo(dt, bk)
    i.name = t.names[r.below(15)]
    i.vendor = t.vendors[r.below(8)]
    i.device = t.devices[r.below(12)]
    i.driver = t.drivers[r.below(8)]
    i.device_pci_bus_id = t.pcis[r.below(4)]
    return i^


def swap_kind(k: Dx12SwapchainKind) -> String:
    if k == Dx12SwapchainKind.DxgiFromHwnd:
        return "DxgiFromHwnd"
    return "DxgiFromVisual"


def section_policy(mut out: String):
    var t = Tables()
    var r = Rng(0xA11CE)
    for n in range(3000):
        var info = rand_info(r, t)
        out += (
            "pp " + String(n) + " " + q(info.name) + " " + q(info.driver) + " " + info.device_type.debug()
            + " " + info.backend.debug() + " " + b(pp.is_nvidia_kepler_nvk(info)) + " " + b(pp.is_dx12_warp(info))
            + " " + b(pp.is_legacy_intel_dx12(info)) + " " + b(pp.dx12_disables_sub4byte_t2t_copy(info))
            + " " + b(pp.dx12_uses_cpu_glyph_atlas_fills_with(info, Optional[Bool]()))
            + " " + b(pp.dx12_uses_cpu_glyph_atlas_fills_with(info, Optional[Bool](False)))
            + " " + b(pp.dx12_disables_compact_glyphs(info)) + " " + b(pp.forces_whole_frames(info))
            + " " + opt_str(pp.whole_frames_reason_for_build(info, Optional[UInt32](18000)))
            + " " + opt_str(pp.whole_frames_reason(info)) + " " + ver(pp.dx12_driver_version(info))
            + " " + b(pp.is_low_fill_rate_intel_igpu(info)) + " " + b(pp.is_mobile_gpu(info))
            + " " + b(pp.outline_gliding_for_adapter_with(info, Optional[Bool]()))
            + " " + b(is_software_adapter(info)) + " " + b(is_software_info(info))
            + " " + swap_kind(pp.dx12_handover_swapchain_kind(info, Optional[Dx12SwapchainKind]())) + "\n"
        )
    var id = 0
    while id < 0x10000:
        var u = UInt32(id)
        out += (
            "ppid " + hex(UInt64(id)) + " " + b(pp.is_nvidia_kepler_device_id(u)) + " "
            + b(pp.is_intel_haswell_device_id(u)) + " " + b(pp.is_legacy_intel_igpu_device_id(u)) + "\n"
        )
        id += 7
    var vs = strs("31.0.101.2111", "27.20.100.9168", "1.2.3", "", "a.b.c.d", "1.2.3.4.5", "65536.1.1.1", "0.0.0.0", " 1.2.3.4", "10.0.19041.1")
    for i in range(len(vs)):
        out += "dv " + q(vs[i]) + " " + ver(pp.parse_dx12_driver_version(vs[i])) + " " + b(pp.is_legacy_intel_dx12_driver(vs[i])) + "\n"
    var ovs = List[Optional[String]]()
    ovs.append(None)
    for s in strs("", "1", " TRUE ", "off", "No", "2", "auto", "gpu", "prefer-gpu", "only", "0"):
        ovs.append(Optional[String](s))
    for i in range(len(ovs)):
        out += (
            "ov " + opt_str(ovs[i]) + " " + opt_bool(pp.parse_outline_glide_override(ovs[i]))
            + " " + opt_bool(pp.parse_macos_intel_defer_override(ovs[i]))
            + " " + b(pp.defer_macos_intel_for(True, ovs[i])) + " " + b(pp.defer_macos_intel_for(False, ovs[i])) + "\n"
        )
    var mnames = strs("Intel(R) UHD Graphics 630", "AMD Radeon Pro 5500M", "Apple M1", "Intel Iris Plus", "intel-amd")
    for major in u32s(11, 12, 13, 15):
        for ni in range(5):
            for si in range(2):
                var si_b = si == 1
                out += (
                    "mac " + String(major) + " " + q(mnames[ni]) + " " + b(si_b) + " "
                    + b(pp.should_prefer_cpu_for_macos_gpu(major, mnames[ni], si_b, True)) + "\n"
                )
    for n in range(300):
        var length = r.below(5)
        var c = List[pp.MetalCandidate]()
        var shown = String("[")
        for k in range(length):
            var u = r.chance(50)
            var d = r.chance(50)
            c.append(pp.MetalCandidate(u, d))
            if k != 0:
                shown += ", "
            shown += "(" + b(u) + ", " + b(d) + ")"
        shown += "]"
        var pi = r.chance(50)
        var di = r.chance(50)
        out += "mtl " + String(n) + " " + shown + " " + b(pi) + " " + b(di) + " " + opt_int(pp.pick_preferred_macos_metal_index(c, pi, di)) + "\n"


def pol_name(p: Policy) -> String:
    return p.debug()


def pref_name(p: PowerPreference) -> String:
    if p == PowerPreference.None_:
        return "None"
    if p == PowerPreference.LowPower:
        return "LowPower"
    return "HighPerformance"


def opt_pci(o: Optional[PciIds]) -> String:
    if o:
        return "Some((" + String(o.value().vendor) + ", " + String(o.value().device) + "))"
    return "None"


def opt_dev(o: Optional[DevNumbers]) -> String:
    if o:
        return "Some((" + String(o.value().major) + ", " + String(o.value().minor) + "))"
    return "None"


def section_fallback(mut out: String):
    var pols = List[Policy]()
    pols.append(Policy.Automatic)
    pols.append(Policy.Pinned)
    var fails = List[Failure]()
    fails.append(Failure.DeviceCreate)
    fails.append(Failure.SurfaceUnsupported)
    fails.append(Failure.SurfaceRefused)
    fails.append(Failure.ShaderRejected)
    fails.append(Failure.OutOfMemory)
    fails.append(Failure.DeviceLost)
    fails.append(Failure.RepeatedDeviceLost)
    fails.append(Failure.SurfaceCreate)
    for pi in range(2):
        for fi in range(8):
            out += "decide " + pols[pi].debug() + " " + fails[fi].debug() + " " + b(decide(pols[pi], fails[fi]) == Decision.MoveOn) + "\n"
    var t = Tables()
    for d in t.dtypes:
        out += "prank " + d.debug() + " " + String(power_rank(d)) + "\n"
    for bk in t.backends:
        out += "brank " + bk.debug() + " " + String(backend_rank(bk)) + "\n"
    var r = Rng(0xFA11)
    var prefs = List[PowerPreference]()
    prefs.append(PowerPreference.None_)
    prefs.append(PowerPreference.LowPower)
    prefs.append(PowerPreference.HighPerformance)
    for n in range(2000):
        var length = r.below(7)
        var lst = List[AdapterEntry]()
        for _ in range(length):
            var info = rand_info(r, t)
            var usable = r.chance(80)
            lst.append(AdapterEntry(info^, usable))
        for pi in range(3):
            out += "best " + String(n) + " " + pref_name(prefs[pi]) + " " + opt_int(pick_best_adapter(prefs[pi], lst)) + "\n"
        for i in range(len(lst)):
            var k = adapter_rank_key(lst[i].info, PowerPreference.LowPower, i)
            out += (
                "key " + String(n) + " " + String(i) + " " + b(k.is_software) + "," + String(k.backend) + ","
                + String(k.device) + "," + String(k.index) + "\n"
            )
    var by_names = strs("nvidia", "RADEON", "llvm", "", "xe", "intel")
    var by_pcis = strs("0000:01:00.0", "0000:0f:00.0", "0000:02:00.0", "")
    for n in range(400):
        var length = r.below(6)
        var lst = List[AdapterEntry]()
        for _ in range(length):
            var info = rand_info(r, t)
            var usable = r.chance(80)
            lst.append(AdapterEntry(info^, usable))
        var name = by_names[r.below(6)]
        var pci = by_pcis[r.below(4)]
        var nd = r.below(3)
        var disp = List[DisplayId]()
        for _ in range(nd):
            var v = t.vendors[r.below(8)]
            var d = t.devices[r.below(12)]
            disp.append(DisplayId(v, d))
        out += (
            "by " + String(n) + " " + opt_int(by_name(name, lst)) + " " + opt_int(by_pci(pci, lst)) + " "
            + opt_int(by_display(disp, lst)) + " " + b(shows(Optional[String](pci), t.pcis[r.below(4)])) + "\n"
        )
    for s in strs(
        "PCI\\VEN_10DE&DEV_2C05&SUBSYS_205E1458&REV_A1", "pci\\ven_1002&dev_13c0", "SWD\\x", "PCI\\VEN_10DE", "",
        "PCI\\VEN_ZZZZ&DEV_0001", "PCI\\VEN_10DE&DEV_2C05",
    ):
        out += "pciids " + q(s.replace("\\", "\\\\")) + " " + opt_pci(pci_ids(s)) + "\n"
    for p in strs(
        "../../../0000:01:00.0", "../../../0000:C5:00.0", "../../../simple-framebuffer.0", "x/0000:0g:00.0", "", "/",
        "0000:01:00.0",
    ):
        out += "link " + q(p) + " " + opt_str(pci_address(p)) + " " + opt_str(driver_name(p)) + "\n"
    var vecs = List[List[UInt8]]()
    var v1 = List[UInt8]()
    v1.append(1)
    v1.append(2)
    v1.append(3)
    vecs.append(v1^)
    var v2 = List[UInt8]()
    v2.append(0x80)
    v2.append(0xE2)
    v2.append(0)
    v2.append(0)
    vecs.append(v2^)
    vecs.append(le(226, 8))
    vecs.append(le((UInt64(226) << 8) | 128, 8))
    vecs.append(le(0x0123456789ABCDEF, 8))
    for i in range(len(vecs)):
        var shown = String("[")
        for k in range(len(vecs[i])):
            if k != 0:
                shown += ", "
            shown += String(vecs[i][k])
        shown += "]"
        out += "devno " + shown + " " + opt_dev(dev_numbers(vecs[i])) + "\n"


def hex16(v: UInt64) -> String:
    var h = hex(v)
    while h.byte_length() < 16:
        var prev = h
        h = "0" + prev
    return h^


def list_u8(s: String) -> List[UInt8]:
    var l = List[UInt8]()
    for x in s.as_bytes():
        l.append(x)
    return l^


def fnv(bytes: List[UInt8]) -> UInt64:
    var h: UInt64 = 0xCBF29CE484222325
    for i in range(len(bytes)):
        h = h ^ UInt64(bytes[i])
        h = h * 0x100000001B3
    return h


def open_device(mut keys: DeviceKeySource) raises -> NoopDevice:
    var desc = InstanceDescriptor.new_without_display_handle()
    desc.backends = Backends.NOOP
    desc.backend_options.noop.enable = True
    var instance = NoopInstance(keys, desc)
    var a = instance.request_adapter(RequestAdapterOptions())
    return a.adapter.request_device(keys, DeviceDescriptor())


def mk_buf(mut dev: NoopDevice, size: UInt64, usage: BufferUsages) -> Int:
    return dev.create_buffer(BufferDescriptor("", size, usage, False))


def mk_tex(mut dev: NoopDevice, w: UInt32, h: UInt32, layers: UInt32, mips: UInt32, format: TextureFormat) -> Int:
    return dev.create_texture(
        TextureDescriptor(
            "", Extent3d(w, h, layers), mips, 1, TextureDimension.D2, format,
            TextureUsages.COPY_SRC | TextureUsages.COPY_DST,
        )
    )


def lay_str(l: TexelCopyBufferLayout) -> String:
    return String(l.offset) + "/" + opt_u32(l.bytes_per_row) + "/" + opt_u32(l.rows_per_image)


def rand_layout(mut r: Rng) -> TexelCopyBufferLayout:
    var l = TexelCopyBufferLayout()
    var a = r.next() % 3
    var b2 = r.next() % 50
    l.offset = UInt64(a * b2)
    var bi = r.below(7)
    if bi == 0:
        l.bytes_per_row = None
    else:
        var bprs = u32s(0, 256, 512, 16, 32, 12, 256)
        l.bytes_per_row = Optional[UInt32](bprs[bi])
    var ri = r.below(6)
    var rpis = u32s(0, 1, 4, 8, 11, 0)
    if ri == 0 or ri == 5:
        l.rows_per_image = None
    else:
        l.rows_per_image = Optional[UInt32](rpis[ri])
    return l^


struct TexInfo(Copyable):
    var id: Int
    var w: UInt32
    var h: UInt32
    var layers: UInt32
    var mips: UInt32
    var format: TextureFormat

    def __init__(out self, id: Int, w: UInt32, h: UInt32, layers: UInt32, mips: UInt32, var format: TextureFormat):
        self.id = id
        self.w = w
        self.h = h
        self.layers = layers
        self.mips = mips
        self.format = format^


def submit1(mut dev: NoopDevice, mut enc: NoopCommandEncoder) -> SubmissionIndex:
    var batch = List[NoopCommandBuffer]()
    batch.append(enc.finish(dev))
    return NoopQueue().submit(dev, batch^)


def readback_buf(mut dev: NoopDevice, rb: Int, mut enc: NoopCommandEncoder) raises -> UInt64:
    enc.map_buffer_on_submit(dev, rb, MapMode.Read, 0, 4096, 1)
    _ = submit1(dev, enc)
    _ = dev.poll(PollType.wait_indefinitely())
    _ = dev.take_fired()
    var view = dev.get_mapped_range(dev.buffer_slice_all(rb))
    var h = fnv(view)
    dev.unmap(rb)
    return h


def hash_state(mut dev: NoopDevice, bufs: List[Int], sizes: List[UInt64], rb: Int, texs: List[TexInfo], mut out: String) raises:
    for i in range(len(bufs)):
        var enc = dev.create_command_encoder()
        enc.copy_buffer_to_buffer(dev, bufs[i], 0, rb, 0, Optional[UInt64](sizes[i]))
        out += "  buf" + String(i) + " " + hex16(readback_buf(dev, rb, enc)) + "\n"
    for i in range(len(texs)):
        var bd = texs[i].format.block_dimensions()
        var rows = (texs[i].h + bd[1] - 1) // bd[1]
        var enc = dev.create_command_encoder()
        var lay = TexelCopyBufferLayout()
        lay.offset = 0
        lay.bytes_per_row = Optional[UInt32](256)
        lay.rows_per_image = Optional[UInt32](rows)
        enc.copy_texture_to_buffer(
            dev, TexelCopyTextureInfo.whole(texs[i].id), TexelCopyBufferInfo(rb, lay),
            Extent3d(texs[i].w, texs[i].h, texs[i].layers),
        )
        out += "  tex" + String(i) + " " + hex16(readback_buf(dev, rb, enc)) + "\n"


def pop_text(mut dev: NoopDevice, scope: UInt64) raises -> String:
    var e = dev.pop_error_scope(scope)
    if e:
        return "ERR[" + e.value().display() + "]"
    return "ok"


def section_noop(mut out: String) raises:
    var keys = DeviceKeySource()
    var dev = open_device(keys)
    var q = NoopQueue()
    var bufs = List[Int]()
    var sizes = List[UInt64]()
    var cs = BufferUsages.COPY_SRC | BufferUsages.COPY_DST
    bufs.append(mk_buf(dev, 64, cs))
    sizes.append(64)
    bufs.append(mk_buf(dev, 128, cs))
    sizes.append(128)
    bufs.append(mk_buf(dev, 1024, cs))
    sizes.append(1024)
    var rb = mk_buf(dev, 4096, BufferUsages.COPY_DST | BufferUsages.MAP_READ)
    var texs = List[TexInfo]()
    texs.append(TexInfo(mk_tex(dev, 8, 8, 2, 3, TextureFormat.Rgba8Unorm()), 8, 8, 2, 3, TextureFormat.Rgba8Unorm()))
    texs.append(TexInfo(mk_tex(dev, 16, 16, 1, 2, TextureFormat.Bc1RgbaUnorm()), 16, 16, 1, 2, TextureFormat.Bc1RgbaUnorm()))
    texs.append(TexInfo(mk_tex(dev, 5, 7, 1, 1, TextureFormat.R8Unorm()), 5, 7, 1, 1, TextureFormat.R8Unorm()))
    var r = Rng(0xD00D)
    for step in range(500):
        var kind = r.below(7)
        var scope = dev.push_error_scope(ErrorFilter.Validation)
        var desc: String
        if kind == 0:
            var b = r.below(3)
            var off: UInt64
            if r.chance(60):
                off = UInt64(r.below(40) * 4)
            else:
                off = UInt64(r.below(140))
            var length = r.below(90)
            var data = List[UInt8]()
            for _ in range(length):
                data.append(UInt8(r.next() & 0xFF))
            q.write_buffer(dev, bufs[b], off, data)
            desc = "write_buffer b" + String(b) + " off=" + String(off) + " len=" + String(length)
        elif kind == 1:
            var s = r.below(3)
            var d = r.below(3)
            var so: UInt64
            if r.chance(70):
                so = UInt64(r.below(30) * 4)
            else:
                so = UInt64(r.below(100))
            var dofs: UInt64
            if r.chance(70):
                dofs = UInt64(r.below(30) * 4)
            else:
                dofs = UInt64(r.below(100))
            var size = Optional[UInt64]()
            if r.chance(15):
                pass
            elif r.chance(70):
                size = Optional[UInt64](UInt64(r.below(20) * 4))
            else:
                size = Optional[UInt64](UInt64(r.below(70)))
            var enc = dev.create_command_encoder()
            enc.copy_buffer_to_buffer(dev, bufs[s], so, bufs[d], dofs, size)
            _ = submit1(dev, enc)
            desc = "copy_b2b " + String(s) + "->" + String(d) + " so=" + String(so) + " do=" + String(dofs) + " size=" + opt_u64(size)
        elif kind == 2:
            var b = r.below(3)
            var off: UInt64
            if r.chance(70):
                off = UInt64(r.below(30) * 4)
            else:
                off = UInt64(r.below(100))
            var size = Optional[UInt64]()
            if r.chance(30):
                pass
            elif r.chance(70):
                size = Optional[UInt64](UInt64(r.below(20) * 4))
            else:
                size = Optional[UInt64](UInt64(r.below(70)))
            var enc = dev.create_command_encoder()
            enc.clear_buffer(dev, bufs[b], off, size)
            _ = submit1(dev, enc)
            desc = "clear b" + String(b) + " off=" + String(off) + " size=" + opt_u64(size)
        else:
            var t = r.below(3)
            var tex = texs[t].copy()
            var mip = UInt32(r.below(Int(tex.mips) + 1))
            var bd = tex.format.block_dimensions()
            var bw = bd[0]
            var bh = bd[1]
            var blocky = r.chance(60)
            var ox: UInt32
            var oy: UInt32
            if blocky:
                ox = UInt32(r.below(3)) * bw
                oy = UInt32(r.below(3)) * bh
            else:
                ox = UInt32(r.below(6))
                oy = UInt32(r.below(6))
            var oz = UInt32(r.below(Int(tex.layers) + 1))
            var sw: UInt32
            var sh: UInt32
            if blocky:
                sw = bw * UInt32(1 + r.below(3))
                sh = bh * UInt32(1 + r.below(3))
            else:
                sw = UInt32(1 + r.below(9))
                sh = UInt32(1 + r.below(9))
            var sd = UInt32(1 + r.below(2))
            var layout = rand_layout(r)
            var tci = TexelCopyTextureInfo(tex.id, mip, Origin3d(ox, oy, oz), TextureAspect.All)
            var tail = String(" o=(") + String(ox) + "," + String(oy) + "," + String(oz) + ") s=(" + String(sw) + "," + String(sh) + "," + String(sd) + ")"
            if kind == 3:
                var length = r.below(400)
                var data = List[UInt8]()
                for _ in range(length):
                    data.append(UInt8(r.next() & 0xFF))
                q.write_texture(dev, tci, data, layout, Extent3d(sw, sh, sd))
                desc = "write_tex t" + String(t) + " m" + String(mip) + tail + " len=" + String(length) + " lay=" + lay_str(layout)
            elif kind == 4:
                var b = r.below(3)
                var enc = dev.create_command_encoder()
                enc.copy_buffer_to_texture(dev, TexelCopyBufferInfo(bufs[b], layout), tci, Extent3d(sw, sh, sd))
                _ = submit1(dev, enc)
                desc = "b2t b" + String(b) + " t" + String(t) + " m" + String(mip) + tail + " lay=" + lay_str(layout)
            elif kind == 5:
                var b = r.below(3)
                var enc = dev.create_command_encoder()
                enc.copy_texture_to_buffer(dev, tci, TexelCopyBufferInfo(bufs[b], layout), Extent3d(sw, sh, sd))
                _ = submit1(dev, enc)
                desc = "t2b t" + String(t) + " m" + String(mip) + " b" + String(b) + tail + " lay=" + lay_str(layout)
            else:
                var t2: Int
                if r.chance(50):
                    t2 = t
                else:
                    t2 = r.below(3)
                var tex2 = texs[t2].copy()
                var mip2 = UInt32(r.below(Int(tex2.mips) + 1))
                var x2 = UInt32(r.below(6))
                var y2 = UInt32(r.below(6))
                var z2 = UInt32(r.below(Int(tex2.layers) + 1))
                var tci2 = TexelCopyTextureInfo(tex2.id, mip2, Origin3d(x2, y2, z2), TextureAspect.All)
                var enc = dev.create_command_encoder()
                enc.copy_texture_to_texture(dev, tci, tci2, Extent3d(sw, sh, sd))
                _ = submit1(dev, enc)
                desc = (
                    "t2t t" + String(t) + " m" + String(mip) + " o=(" + String(ox) + "," + String(oy) + "," + String(oz) + ")" + " -> t" + String(t2) + " m" + String(mip2)
                    + " o=(" + String(x2) + "," + String(y2) + "," + String(z2) + ") s=(" + String(sw) + "," + String(sh) + "," + String(sd) + ")"
                )
        _ = dev.poll(PollType.wait_indefinitely())
        var res = pop_text(dev, scope)
        out += "op " + String(step) + " " + desc + " => " + res + "\n"
        if step % 25 == 24:
            hash_state(dev, bufs, sizes, rb, texs, out)
    hash_state(dev, bufs, sizes, rb, texs, out)


def opt_u64(o: Optional[UInt64]) -> String:
    if o:
        return "Some(" + String(o.value()) + ")"
    return "None"


def ctr(dev: NoopDevice) -> String:
    return (
        "tex=" + String(dev.n_textures) + " view=" + String(dev.n_texture_views) + " bg=" + String(dev.n_bind_groups)
        + " bgl=" + String(dev.n_bind_group_layouts) + " rp=" + String(dev.n_render_pipelines)
        + " pl=" + String(dev.n_pipeline_layouts) + " smp=" + String(dev.n_samplers) + " sm=" + String(dev.n_shader_modules)
    )


def res_str(r: MipmapResult) -> String:
    if r.ok:
        return "ok"
    return err_str(r.err) + " | " + r.err.display()


def sweep(mut dev: NoopDevice, chain: MipmapChain, mut held: List[Int]):
    var keep = List[Int]()
    for i in range(len(held)):
        if chain.entry and chain.entry.value().texture == held[i]:
            keep.append(held[i])
        else:
            dev.release_texture(held[i])
    held = keep^


def section_mipmap(mut out: String) raises:
    out += "wgsl " + String(DOWNSAMPLE_WGSL.byte_length()) + " " + hex16(fnv(list_u8(DOWNSAMPLE_WGSL))) + "\n"
    var keys = DeviceKeySource()
    var dev = open_device(keys)
    var fl = fmt_list()
    var usages = List[TextureUsages]()
    usages.append(TextureUsages.TEXTURE_BINDING | TextureUsages.RENDER_ATTACHMENT | TextureUsages.COPY_DST)
    usages.append(TextureUsages.TEXTURE_BINDING | TextureUsages.RENDER_ATTACHMENT)
    usages.append(TextureUsages.TEXTURE_BINDING)
    usages.append(TextureUsages.COPY_DST | TextureUsages.COPY_SRC)
    var common = List[TextureFormat]()
    common.append(TextureFormat.Rgba8Unorm())
    common.append(TextureFormat.Bgra8UnormSrgb())
    common.append(TextureFormat.Rgba8Unorm())
    common.append(TextureFormat.R8Unorm())
    common.append(TextureFormat.Rg8Unorm())
    var r = Rng(0x3131)
    var gener = MipmapGenerator()
    var chain = MipmapChain()
    var held = List[Int]()  # Rust `Arc` emulation: textures the chain still references
    out += "start " + ctr(dev) + " pc=" + String(gener.cached_pipeline_count(dev)) + "\n"
    for n in range(400):
        var format: TextureFormat
        if r.chance(55):
            format = common[r.below(5)].copy()
        else:
            format = fl[r.below(len(fl))].copy()
        var bd = format.block_dimensions()
        var w: UInt32
        if r.chance(40):
            w = UInt32(1) << UInt32(r.below(7))
        else:
            w = UInt32(1 + r.below(70))
        w = w * bd[0]
        var h: UInt32
        if r.chance(40):
            h = UInt32(1) << UInt32(r.below(7))
        else:
            h = UInt32(1 + r.below(70))
        h = h * bd[1]
        var layers = UInt32(1 + r.below(3))
        var maxm = Extent3d(w, h, layers).max_mips(TextureDimension.D2)
        var mips = UInt32(1 + r.below(Int(maxm)))
        var usage = usages[r.below(4)]
        var sc = UInt32(1)
        if r.chance(10):
            sc = 4
        var scope = dev.push_error_scope(ErrorFilter.Validation)
        var tex = dev.create_texture(
            TextureDescriptor("", Extent3d(w, h, layers), mips, sc, TextureDimension.D2, format.copy(), usage)
        )
        var cr = pop_text(dev, scope)
        out += (
            "mm " + String(n) + " " + format.debug() + " " + String(w) + "x" + String(h) + "x" + String(layers)
            + " mips=" + String(mips) + " u=" + hex(usage.bits()) + " sc=" + String(sc) + " create=" + cr + "\n"
        )
        for pas in range(2):
            var enc = dev.create_command_encoder()
            var res: MipmapResult
            if pas == 0:
                res = gener.generate(dev, enc, tex)
            else:
                res = gener.generate_cached(dev, enc, tex, chain)
            _ = submit1(dev, enc)
            _ = dev.poll(PollType.wait_indefinitely())
            sweep(dev, chain, held)
            out += (
                "  gen" + String(pas) + " " + res_str(res) + " " + ctr(dev) + " pc=" + String(gener.cached_pipeline_count(dev))
                + " chain_empty=" + b(chain.is_empty()) + "\n"
            )
        if r.chance(50):
            var enc = dev.create_command_encoder()
            var res = generate_mipmaps(dev, enc, tex)
            out += "  free " + res_str(res) + "\n"
        if r.chance(30):
            chain.clear(dev)
        if chain.entry and chain.entry.value().texture == tex:
            held.append(tex)
        else:
            dev.release_texture(tex)
        sweep(dev, chain, held)
        if r.chance(20):
            out += "  dropped " + ctr(dev) + "\n"


def hp_str(r: HealthPoll) -> String:
    if r.ok:
        return r.status.debug()
    return "ERR[" + r.failed.display() + "]"


def section_health(mut out: String) raises:
    var msgs = strs("a", "b", "c", "d", "e", "f", "validation: x", "validation: y", "")
    var r = Rng(0x4EA1)
    for n in range(500):
        var log = ErrorLog()
        var length = r.below(12)
        var line = String("")
        for _ in range(length):
            var m = msgs[r.below(9)]
            line += " " + log.note(m).debug()
        out += "log " + String(n) + line + "\n"
    var keys = DeviceKeySource()
    var dev = open_device(keys)
    var q = NoopQueue()
    var last = UInt64(0)
    for step in range(400):
        var k = r.below(10)
        var t: String
        if k == 0 or k == 1:
            var enc = dev.create_command_encoder()
            var batch = List[NoopCommandBuffer]()
            batch.append(enc.finish(dev))
            var idx = q.submit(dev, batch^)
            last = idx.index
            t = "submit idx=" + String(last)
        elif k == 2:
            t = "poll " + hp_str(poll(dev, PollType.poll()))
        elif k == 3:
            t = "wait " + hp_str(poll(dev, PollType.wait_indefinitely()))
        elif k == 4 or k == 5:
            var nn: UInt64
            if r.chance(50):
                nn = last
            else:
                nn = last + 1 + UInt64(r.below(3))
            t = "waitfor " + String(nn) + " " + hp_str(poll(dev, PollType.wait_for(SubmissionIndex.new(nn))))
        elif k == 6:
            t = "removed " + b(removed(dev))
        elif k == 7:
            var v = dev.push_error_scope(ErrorFilter.Validation)
            var m = dev.push_error_scope(ErrorFilter.OutOfMemory)
            var i = dev.push_error_scope(ErrorFilter.Internal)
            var usage = BufferUsages.empty()
            if r.chance(50):
                usage = BufferUsages.COPY_DST
            var buf = dev.create_buffer(BufferDescriptor("", 16, usage, False))
            var ei = dev.pop_error_scope(i)
            var em = dev.pop_error_scope(m)
            var ev = dev.pop_error_scope(v)
            _ = buf
            var vs = String("")
            if ev:
                vs = ev.value().display()
            t = "scopes 16 mem=" + b(Bool(em)) + " int=" + b(Bool(ei)) + " val=" + vs
        elif k == 8:
            if r.chance(30):
                dev.destroy()
                t = "destroy"
            else:
                t = "nop"
        else:
            if removed(dev):
                dev = open_device(keys)
                last = 0
                t = "reopen"
            else:
                t = "keep"
        out += "h " + String(step) + " " + t + "\n"


def pick_str(r: PickResult) -> String:
    if not r.ok:
        return "ERR[" + r.err + "]"
    var i = r.source.adapters[r.pick.adapter].info.copy()
    return (
        "ok reason=" + r.pick.reason.describe() + " name=" + q(i.name) + " vendor=" + String(i.vendor)
        + " device=" + String(i.device) + " type=" + i.device_type.debug() + " backend=" + i.backend.debug()
        + " driver=" + q(i.driver)
    )


def section_pick(mut out: String) raises:
    var keys = DeviceKeySource()
    var desc = InstanceDescriptor.new_without_display_handle()
    desc.backends = Backends.NOOP
    desc.backend_options.noop.enable = True
    var inst = NoopInstance(keys, desc)
    out += "pick_quiet false " + pick_str(pick_quiet(inst, False)) + "\n"
    out += "pick_quiet true " + pick_str(pick_quiet(inst, True)) + "\n"
    out += "pick_software_quiet " + pick_str(pick_software_quiet(inst)) + "\n"


def bench() raises:
    from std.time import perf_counter_ns

    var keys = DeviceKeySource()
    var dev = open_device(keys)
    var tex = dev.create_texture(
        TextureDescriptor(
            "", Extent3d(2048, 2048, 1), 12, 1, TextureDimension.D2, TextureFormat.Rgba8Unorm(),
            TextureUsages.TEXTURE_BINDING | TextureUsages.RENDER_ATTACHMENT,
        )
    )
    var g = MipmapGenerator()
    var chain = MipmapChain()
    var iters = 20000
    for mode in range(2):
        var best = Float64(1e30)
        for _rep in range(5):
            var t0 = perf_counter_ns()
            var okc = 0
            for _ in range(iters):
                var enc = dev.create_command_encoder()
                var r: MipmapResult
                if mode == 0:
                    r = g.generate(dev, enc, tex)
                else:
                    r = g.generate_cached(dev, enc, tex, chain)
                if r.ok:
                    okc += 1
            var el = Float64(perf_counter_ns() - t0) / 1e9
            if okc != iters:
                print("FAILED")
            if el < best:
                best = el
        print(
            "mojo mode=" + ("generate" if mode == 0 else "generate_cached") + " iters=" + String(iters)
            + " best_s=" + String(best) + " us_per_gen=" + String(best * 1e6 / Float64(iters))
        )


def le(v: UInt64, n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(n):
        out.append(UInt8((v >> UInt64(8 * i)) & 0xFF))
    return out^


def main() raises:
    var args = argv()
    var which = String(args[1]) if len(args) > 1 else String("")
    var out = String("")
    if which == "formats":
        section_formats(out)
    elif which == "strategy":
        section_strategy(out)
    elif which == "policy":
        section_policy(out)
    elif which == "fallback":
        section_fallback(out)
    elif which == "health":
        section_health(out)
    elif which == "pick":
        section_pick(out)
    elif which == "bench":
        bench()
    elif which == "noop":
        section_noop(out)
    elif which == "mipmap":
        section_mipmap(out)
    print(out, end="")
