# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/pick.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`pick`, `pick_quiet`, `pick_software` and `pick_software_quiet` over the noop `Instance`.

The Rust versions take `&Instance`; here the instance is `NoopInstance` and the picked adapter is an
index into `NoopPickSource.adapters` (the arena standing in for `A = Adapter`). The compositor PCI
address, display probes and the app adapter selector are not available without a native instance
(the Linux/Windows parts of pick.rs), so they are `None`/empty; env overrides
(`WGPU_ADAPTER_NAME`, `WGPU_POWER_PREF`) are honoured. Failures are reported into an explicit
`DiagnosticLog` (`pick`, `pick_software`) or not at all (`*_quiet`).
"""

from rune_core.gpu_adapter_info import AdapterInfo
from rune_gpu.gpu_fallback import AdapterEntry, DisplayId, pick_best_adapter
from rune_gpu.gpu_noop import NoopAdapter, NoopInstance
from rune_gpu.gpu_pick import (
    AppSelector,
    DiagnosticLog,
    EnumResult,
    Pick,
    PickError,
    PickSource,
    Reason,
    RequestResult,
    check_software_device_type,
    env_policy,
    is_auto_deferred_info,
    pick_with_selector_and_requirement,
    report_failure,
)
from rune_gpu.gpu_flags import Backends
from rune_gpu.gpu_str import env_var
from rune_gpu.gpu_fallback import Policy
from rune_gpu.gpu_types import PowerPreference, RequestAdapterOptions


struct NoopPickSource(Copyable, PickSource):
    var instance: NoopInstance
    var adapters: List[NoopAdapter]
    var probe_failed: Bool

    def __init__(out self, var instance: NoopInstance):
        self.instance = instance^
        self.adapters = List[NoopAdapter]()
        self.probe_failed = False

    def _push(mut self, var a: NoopAdapter) -> Int:
        self.adapters.append(a^)
        return len(self.adapters) - 1

    def enumerate(mut self) -> EnumResult:
        var found = self.instance.enumerate_adapters(Backends.all())
        var ids = List[Int]()
        var infos = List[AdapterEntry]()
        for i in range(len(found)):
            infos.append(AdapterEntry(found[i].info.copy(), True))
            ids.append(self._push(found[i].copy()))
        return EnumResult(ids^, infos^)

    def displays(mut self) -> List[DisplayId]:
        return List[DisplayId]()

    def request(mut self, power: PowerPreference) -> RequestResult:
        var opts = RequestAdapterOptions()
        opts.power_preference = power
        var r = self.instance.request_adapter(opts)
        if not r.ok:
            var e = PickError.from_request(r.err)
            self.probe_failed = e.is_probe_failed()
            return RequestResult(e.into_message())
        return RequestResult(self._push(r.adapter.copy()))

    def software_label(mut self, adapter: Int) -> Optional[String]:
        ref info = self.adapters[adapter].info
        if is_auto_deferred_info(info):
            if len(info.name.as_bytes()) == 0:
                return Optional[String](info.device_type.debug())
            return Optional[String](info.name)
        return None

    def app_select(mut self, selector: Int, infos: List[AdapterInfo]) -> Optional[Int]:
        return None


struct PickResult(Copyable):
    """`Result<Pick, String>`; `source` owns the adapter arena that `pick.adapter` indexes."""
    var ok: Bool
    var pick: Pick
    var err: String
    var source: NoopPickSource

    def __init__(out self, var pick: Pick, var source: NoopPickSource):
        self.ok = True
        self.pick = pick^
        self.err = String("")
        self.source = source^

    def __init__(out self, err: String, var source: NoopPickSource):
        self.ok = False
        self.pick = Pick(-1, Reason.LowPower(), None)
        self.err = err
        self.source = source^


def pick_quiet_with_requirement(
    instance: NoopInstance, presented: Bool, hardware_only: Bool
) -> Tuple[Optional[Pick], PickError, NoopPickSource]:
    var src = NoopPickSource(instance.copy())
    var out = pick_with_selector_and_requirement(
        env_var("WGPU_ADAPTER_NAME"),
        AppSelector.None_(),
        PowerPreference.from_env(),
        None,
        None,
        False,
        presented,
        hardware_only,
        src,
    )
    if not out.ok:
        var e = out.err.copy()
        if src.probe_failed and e.is_unavailable():
            e = PickError.ProbeFailed(e.into_message())
        return (Optional[Pick](), e^, src^)
    return (Optional[Pick](Pick(out.adapter, out.reason.copy(), None)), PickError.Unavailable(""), src^)


def pick_quiet(instance: NoopInstance, presented: Bool) -> PickResult:
    var r = pick_quiet_with_requirement(instance, presented, False)
    if r[0]:
        return PickResult(r[0].value().copy(), r[2].copy())
    return PickResult(r[1].into_message(), r[2].copy())


def pick(instance: NoopInstance, presented: Bool, mut log: DiagnosticLog) -> PickResult:
    var r = pick_quiet(instance, presented)
    if not r.ok:
        report_failure(r.err, log)
    return r^


def pick_software_quiet(instance: NoopInstance) -> PickResult:
    var src = NoopPickSource(instance.copy())
    if env_policy() == Policy.Pinned:
        return PickResult("software fallback is disabled while WGPU_ADAPTER_NAME is set", src^)
    var opts = RequestAdapterOptions()
    opts.power_preference = PowerPreference.LowPower
    opts.force_fallback_adapter = True
    var r = instance.request_adapter(opts)
    if not r.ok:
        return PickResult(String("no software GPU adapter: ") + r.err.display(), src^)
    var chk = check_software_device_type(r.adapter.info.device_type)
    if chk:
        return PickResult(chk.value(), src^)
    var id = src._push(r.adapter.copy())
    return PickResult(Pick(id, Reason.SoftwareFallback(), None), src^)


def pick_software(instance: NoopInstance, mut log: DiagnosticLog) -> PickResult:
    var r = pick_software_quiet(instance)
    if not r.ok:
        report_failure(r.err, log)
    return r^
