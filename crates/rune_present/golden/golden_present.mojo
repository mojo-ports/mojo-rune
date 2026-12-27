# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/pacing (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same scripted traces as the scratch Rust crate; the two outputs must be identical."""
from std.memory import bitcast
from std.math import nan as std_nan, inf as std_inf
from rune_present.frame_cap import *
from rune_present.link_machine import *
from rune_present.compositor_clock import *
from rune_present.display_link import *
from rune_present.drain import DrainPhase, DrainDiagnostics
from rune_core.pacing_time import saturating_add
from rune_present.surface_stats import SurfaceMeter, SurfaceFailure, Pacing
from rune_present.stall import (
    StallTrialWindow, EncodedAttempt, PresentFeedback, FeedbackMap, WorkerSample, FeedbackAvailability,
    analyze_stall_trial, summarize_arm, TrialStageSummary, FRange,
)
from rune_present.encoded_types import FrameOutcome, FrameSkip
from rune_present.gpu import DamageFastPathSnapshot, FrameGpuStats, damage_area_pct
from rune_present.touch import TouchLatencyTracker
from rune_present.pose_telemetry import PoseTelemetry, PoseRejectReason, PoseNoArmedReason, PoseDirtySubreason
from rune_present.fast_paths import *
from rune_present.stage import GateRegistry
from rune_present.worker import PresentWorker
from rune_present.presented import FramePresentReports, ScriptedPresentSource


struct Rng(Copyable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def next(mut self) -> UInt64:
        self.s = self.s * UInt64(6364136223846793005) + UInt64(1442695040888963407)
        return self.s >> 33

    def n(mut self, n: Int) -> Int:
        return Int(self.next() % UInt64(n))


comptime DELTAS = SIMD[DType.int64, 16](
    0, 500_000, 1_000_000, 2_000_000, 4_000_000, 6_944_444, 8_333_333, 12_000_000, 16_666_666,
    17_000_000, 33_000_000, 99_000_000, 101_000_000, 150_000_000, 610_000_000, 2_100_000_000,
)


def delta(mut r: Rng) -> Int:
    return Int(DELTAS[r.n(16)])


def oi(x: Optional[Int]) -> String:
    if x:
        return String(x.value())
    return "-"


def bs(b: Bool) -> String:
    return "true" if b else "false"


def steer(s: Steering) -> String:
    match s:
        case Steering.Ambient():
            return "A"
        case Steering.Steered(li, run):
            match run:
                case SteeredRun.NoRun():
                    return "S(" + String(li) + ",N)"
                case SteeredRun.Active(lp):
                    return "S(" + String(li) + ",P" + String(lp) + ")"


def framecap(mut out: String, n: Int):
    var periods = List[Optional[Int]]()
    periods.append(Optional[Int]())
    periods.append(Optional[Int](0))
    periods.append(Optional[Int](16_666_666))
    periods.append(Optional[Int](33_333_333))
    periods.append(Optional[Int](100_000_000))
    for seed in range(n):
        var r = Rng(UInt64(seed) * 7919 + 1)
        out += "fc " + String(seed) + "\n"
        var a = periods[r.n(5)]
        var u = periods[r.n(5)]
        var cap = FrameCap.new(a, u, r.n(2) == 0)
        var cur = 1_000_000_000
        for _ in range(60):
            cur += delta(r)
            var now = cur
            var op = r.n(15)
            var desc: String
            if op == 0:
                var d = cap.request_at(now)
                if d.defer:
                    desc = "req defer " + String(d.until)
                else:
                    desc = "req allow"
            elif op == 1:
                desc = "input " + bs(cap.note_input(now))
            elif op == 2:
                var f = r.n(2) == 0
                desc = "focus " + bs(cap.set_focused(f))
            elif op == 3:
                desc = "admit " + bs(cap.admit_once())
            elif op == 4:
                cap.arm_urgent()
                desc = "arm"
            elif op == 5 or op == 6:
                var sub = now + delta(r) // 4
                cap.note_presented(now, sub)
                desc = "pres"
            elif op == 7:
                cap.note_unchanged_active(now)
                desc = "unch"
            elif op == 8:
                cap.clear_deferred()
                desc = "clr"
            elif op == 9:
                cap.reset_timing()
                desc = "rst"
            elif op == 10:
                desc = "due " + bs(cap.take_due(now))
            elif op == 11:
                desc = "dl " + oi(cap.deadline(now))
            elif op == 12:
                var pd = Optional[Int]()
                if r.n(2) == 0:
                    pd = Optional[Int](now + delta(r))
                var md = Optional[Int]()
                if r.n(2) == 0:
                    md = Optional[Int](now + delta(r))
                var has_poll = False
                var polled = Optional[Int]()
                var due = 0
                var k = r.n(3)
                if k == 0:
                    pass
                elif k == 1:
                    has_poll = True
                    due = now + delta(r)
                else:
                    has_poll = True
                    var p = now + delta(r)
                    polled = Optional[Int](p)
                    due = p + delta(r)
                var th = delta(r)
                var res = cap.clamp_runtime_deadline(now, has_poll, polled, due, pd, md, th)
                desc = "clamp " + oi(res)
            elif op == 13:
                desc = "period " + oi(cap.cap_period_at(now))
            else:
                desc = "next " + oi(cap.next_allowed_at(now))
            out += (
                desc + " @" + String(cur) + " | en=" + bs(cap.enabled()) + " def=" + bs(cap.deferred())
                + " foc=" + bs(cap.focused()) + " urg=" + bs(cap.is_urgent()) + " st=" + steer(cap.steering())
                + " lf=? steered=" + bs(is_steered(cap.steering(), now)) + "\n"
            )


def steering_only(mut out: String, n: Int):
    for seed in range(n):
        var r = Rng(UInt64(seed) * 104729 + 3)
        out += "st " + String(seed) + "\n"
        var s = Steering.Ambient()
        var cur = 1_000_000_000
        for _ in range(40):
            cur += delta(r)
            var at = cur
            var k = r.n(3)
            if k == 0:
                step_steering(s, SteeringEvent.Input(at))
            elif k == 1:
                step_steering(s, SteeringEvent.Presented(at))
            else:
                step_steering(s, SteeringEvent.FocusLost())
            var line = steer(s)
            out += line + " " + bs(is_steered(s, cur + delta(r))) + "\n"


def adm(a: CompositorAdmission) -> String:
    match a:
        case CompositorAdmission.RestedNow():
            return "Rested"
        case CompositorAdmission.Tick(t):
            return "Tick" + String(t)
        case CompositorAdmission.UrgentNow():
            return "Urgent"
        case CompositorAdmission.Wait(s):
            if s == CompositorSkip.SameTick:
                return "WaitSameTick"
            if s == CompositorSkip.TargetGap:
                return "WaitTargetGap"
            return "WaitFallback"


def cstate(s: CompositorPacerState) -> String:
    if s == CompositorPacerState.Idle:
        return "Idle"
    if s == CompositorPacerState.Active:
        return "Active"
    return "Fallback"


def comp(mut out: String, n: Int):
    var hzs = List[Optional[Float64]]()
    hzs.append(Optional[Float64](60.0))
    hzs.append(Optional[Float64](120.0))
    hzs.append(Optional[Float64](144.0))
    hzs.append(Optional[Float64](240.0))
    hzs.append(Optional[Float64]())
    hzs.append(Optional[Float64](0.0))
    hzs.append(Optional[Float64](10.0))
    hzs.append(Optional[Float64](nan()))
    hzs.append(Optional[Float64](59.94))
    for seed in range(n):
        var r = Rng(UInt64(seed) * 15485863 + 5)
        out += "cp " + String(seed) + "\n"
        var p = CompositorPacer(hzs[r.n(9)])
        var cur = 1_000_000_000
        var tick = r.n(5)
        var has_rb = False
        var last_rb = p.rollback_snapshot()
        for _ in range(60):
            cur += delta(r)
            if r.n(2) == 0:
                tick += 1 + r.n(2)
            var now = cur
            var op = r.n(18)
            var desc: String
            if op <= 5:
                var disp = r.n(2) == 0
                var res = p.claim(tick, disp, now)
                last_rb = res.rollback
                has_rb = True
                desc = "claim " + bs(disp) + " " + adm(res.admission)
            elif op == 6 or op == 7:
                var t = Optional[Int]()
                if r.n(4) != 0:
                    t = Optional[Int](tick)
                p.note_presented(t, now)
                desc = "pres " + oi(t)
            elif op == 8:
                p.admit_once()
                desc = "admit"
            elif op == 9:
                desc = "takeu " + bs(p.take_urgent())
            elif op == 10:
                p.activate()
                desc = "act"
            elif op == 11:
                p.coast_immediate()
                desc = "coast"
            elif op == 12:
                p.stop()
                desc = "stop"
            elif op == 13:
                var k = r.n(8)
                if k == 0:
                    p.recover()
                    desc = "recover"
                elif k == 1:
                    p.reset()
                    desc = "reset"
                elif k == 2:
                    p.reset_flip_guard()
                    desc = "rflip"
                elif k == 3:
                    p.on_clock_tick()
                    desc = "ctick"
                elif k == 4:
                    desc = "cto " + bs(p.on_clock_timeout())
                elif k == 5:
                    desc = "cerr " + bs(p.on_clock_error())
                elif k == 6:
                    if has_rb:
                        p.unclaim(last_rb)
                    desc = "unclaim"
                else:
                    p.set_display_hz(hzs[r.n(9)])
                    desc = "sethz"
            elif op == 14:
                var t = Optional[Int]()
                if r.n(3) != 0:
                    t = Optional[Int](tick)
                desc = "flip " + bs(p.evaluate_flip_guard(t, now).force_whole_present_and_reseed)
            elif op == 15:
                desc = "defers " + bs(p.defers_start(now))
            elif op == 16:
                desc = "rested " + bs(p.is_rested(now))
            else:
                desc = "after " + String(p.tick_after(now))
            out += (
                desc + " @" + String(cur) + " t" + String(tick) + " | " + cstate(p.state()) + " per=" + String(p.period)
                + " streak=" + String(p.failure_streak()) + " urg=" + bs(p.is_urgent()) + " act=" + bs(p.is_active())
                + " fb=" + bs(p.is_fallback()) + " use=" + bs(p.is_usable())
                + " lpt=" + oi(p.flip_guard().last_presented_tick()) + " lpa=" + oi(p.flip_guard().last_presented_at()) + "\n"
            )


def ls(s: LinkState) -> String:
    match s:
        case LinkState.Stopped():
            return "Stopped"
        case LinkState.Active():
            return "Active"
        case LinkState.Coasting(t):
            return "Coasting" + String(t)


def le(e: LinkEffect) -> String:
    match e:
        case LinkEffect.StartLink():
            return "StartLink"
        case LinkEffect.ResumeActive():
            return "ResumeActive"
        case LinkEffect.ArmCoast(t):
            return "ArmCoast" + String(t)
        case LinkEffect.WakeToStop():
            return "WakeToStop"
        case LinkEffect.StopLink():
            return "StopLink"


def wd(w: PromotionWatchdog) -> String:
    match w:
        case PromotionWatchdog.Idle():
            return "Idle"
        case PromotionWatchdog.Observing(a, b):
            return "Obs" + String(a) + "," + String(b)
        case PromotionWatchdog.Cooldown(a, b):
            return "Cool" + String(a) + "," + String(b)
        case PromotionWatchdog.Exhausted():
            return "Exh"


def nan() -> Float64:
    return std_nan[DType.float64]()


def link(mut out: String, n: Int):
    var periods: List[Int] = [0, 4_166_666, 6_944_444, 8_333_333, 11_111_111, 16_666_666, 33_333_333, 1_000_000_000]
    var evk = SIMD[DType.int64, 16](0, 0, 0, 0, 0, 0, 4, 4, 4, 4, 4, 4, 4, 4, 2, 7)
    var pps: List[Int] = [0, 8_333_333, 10_999_999, 11_000_000, 12_500_000, 14_999_999, 15_000_000, 16_666_667, 33_000_000]
    for seed in range(n):
        var r = Rng(UInt64(seed) * 32452843 + 7)
        out += "lk " + String(seed) + "\n"
        var s = LinkState.Stopped()
        var u = UrgentAdmission.Idle
        var w = PromotionWatchdog.Idle()
        var now_ns = 1_000_000_000
        var clean = seed % 2 == 0
        var den = 40 if clean else 8
        for _ in range(60):
            var desc: String
            var effects: Effects[LinkEffect]
            var k: Int
            if clean:
                k = Int(evk[r.n(16)])
            else:
                k = r.n(8)
            if k == 0:
                desc = "Start"
                effects = step(s, LinkEvent.Start())
            elif k == 1:
                desc = "StartFailed"
                effects = step(s, LinkEvent.StartFailed())
            elif k == 2:
                var p = periods[r.n(8)]
                desc = "Coast"
                effects = step(s, LinkEvent.Coast(p))
            elif k == 3:
                desc = "CoastImm"
                effects = step(s, LinkEvent.CoastImmediate())
            elif k == 4 or k == 5:
                desc = "CoastTick"
                effects = step(s, LinkEvent.CoastTick())
            elif k == 6:
                desc = "StopIfExp"
                effects = step(s, LinkEvent.StopIfExpired())
            else:
                desc = "Stop"
                effects = step(s, LinkEvent.Stop())
            var es = String("")
            var first = True
            for i in range(len(effects.items)):
                if not first:
                    es += ","
                first = False
                es += le(effects.items[i])
            var ue: String
            if r.n(2) == 0:
                var e = step_urgent(u, UrgentEvent.Request)
                ue = "req" + String(len(e))
            else:
                var e = step_urgent(u, UrgentEvent.Consume)
                ue = "con" + String(len(e))
            var pp = pps[r.n(9)]
            if clean and r.n(10) < 8:
                pp = 16_666_667
            now_ns += max(pp, 1_000_000) * r.n(3)
            var hzk = r.n(7)
            if clean and r.n(10) < 9:
                hzk = 0
            var hz = Optional[Float64]()
            if hzk == 0:
                hz = Optional[Float64](120.0)
            elif hzk == 1:
                hz = Optional[Float64](60.0)
            elif hzk == 2:
                hz = Optional[Float64](118.9)
            elif hzk == 3:
                pass
            elif hzk == 4:
                hz = Optional[Float64](119.0)
            elif hzk == 5:
                hz = Optional[Float64](nan())
            else:
                hz = Optional[Float64](240.0)
            var tk = r.n(12)
            if tk < 9:
                tk = 0
            else:
                tk -= 6
            var thermal = ThermalState.Nominal
            if tk == 3:
                thermal = ThermalState.Fair
            elif tk == 4:
                thermal = ThermalState.Serious
            elif tk == 5:
                thermal = ThermalState.Critical
            var link_state = s.copy()
            if r.n(den) == 0:
                link_state = LinkState.Coasting(3)
            var focused = r.n(den) != 0
            var capped = r.n(den) == 0
            var has_cap = r.n(den) == 0
            var tick = WatchdogTick(pp, now_ns, link_state^, focused, capped, thermal, has_cap, hz)
            var ev = PromotionWatchdogEvent.Tick(tick^)
            if r.n(80 if clean else 15) == 0:
                ev = PromotionWatchdogEvent.Reset()
            var we = step_promotion_watchdog(w, ev)
            var ustr = "Idle" if u == UrgentAdmission.Idle else "Armed"
            var west = "None" if we == PromotionWatchdogEffect.NoAction else "RebuildLink"
            out += desc + " -> " + ls(s) + " [" + es + "] u=" + ustr + " " + ue + " | wd=" + wd(w) + " " + west + "\n"



def oppstr(o: Opportunity) -> String:
    match o:
        case Opportunity.Tick(t):
            return "Tick" + String(t)
        case Opportunity.Now():
            return "Now"
        case Opportunity.UrgentNow():
            return "UrgentNow"
        case Opportunity.Wait():
            return "Wait"


def skp(x: Optional[PacingSkip]) -> String:
    if not x:
        return "-"
    var v = x.value()
    if v == PacingSkip.Stale:
        return "Stale"
    if v == PacingSkip.SubmitGap:
        return "SubmitGap"
    if v == PacingSkip.TargetGap:
        return "TargetGap"
    return "Drain"


def dph(p: DrainPhase) -> String:
    match p:
        case DrainPhase.Monitoring(a, b, c):
            return "Mon(" + String(a) + "," + String(b) + "," + String(c) + ")"
        case DrainPhase.PendingSkip(a, b):
            return "Pend(" + String(a) + "," + String(b) + ")"
        case DrainPhase.AwaitingProbe(a, b, c):
            return "Probe(" + String(a) + "," + String(b) + "," + String(c) + ")"
        case DrainPhase.Deferred(a):
            return "Def(" + String(a) + ")"


def effstr(e: Effects[LinkEffect]) -> String:
    var es = String("")
    for i in range(len(e.items)):
        if i > 0:
            es += ","
        es += le(e.items[i])
    return es


def dlink(mut out: String, n: Int):
    var pers: List[Int] = [8_333_333, 16_666_666, 6_944_444]
    var lags0: List[Int] = [0, 3_000_000, 9_000_000, 20_000_000, 40_000_000]
    var jit: List[Int] = [0, 0, 0, 500_000, 2_000_000]
    for seed in range(n):
        var r = Rng(UInt64(seed) * 982451653 + 11)
        out += "dl " + String(seed) + "\n"
        var per = pers[r.n(3)]
        var lagv = lags0[r.n(5)]
        var mode = seed % 3
        var skips = 0
        var core = DisplayLinkCore(per)
        _ = core.start()
        var cur = 1_000_000_000
        var seq: UInt64 = 0
        for _ in range(260):
            var deltas: List[Int] = [per, per, per, per, per // 2 + 1000, 2 * per, 30 * per]
            cur += deltas[r.n(7)]
            if r.n(40) == 0:
                lagv += per
            var now = cur
            var desc = String("")
            var k = r.n(60)
            if k == 0:
                core.note_input(now)
            elif k == 1:
                core.admit_once()
            elif k == 2:
                var f = r.n(2) == 0
                core.set_focused(f)
            elif k == 3:
                var a = r.n(2) == 0
                core.note_precise_scroll(now, a)
            elif k == 4:
                core.note_unphased_precise_scroll(now)
            elif k == 5:
                core.clear_unphased_precise_scroll()
            elif k == 6:
                var e: Effects[LinkEffect]
                if r.n(2) == 0:
                    e = core.coast_immediate()
                else:
                    e = core.coast()
                desc += "coast[" + effstr(e) + "] "
                var e2 = core.start()
                desc += "start[" + effstr(e2) + "] "
            elif k == 7:
                var e = core.coast_tick()
                desc += "ct" + String(len(e)) + " "
            elif k == 8:
                var b = r.n(2) == 0
                var e = core.stop_if_expired(b)
                desc += "sie" + String(len(e)) + " "
            elif k == 9:
                var e = core.stop()
                desc += "stop" + String(len(e)) + " "
                _ = core.start()
            elif k == 10:
                var t = r.n(4)
                if t == 0:
                    core.set_thermal(ThermalState.Nominal)
                elif t == 1:
                    core.set_thermal(ThermalState.Fair)
                elif t == 2:
                    core.set_thermal(ThermalState.Serious)
                else:
                    core.set_thermal(ThermalState.Critical)
            elif k == 11:
                var b = r.n(2) == 0
                core.set_capped(b)
            elif k == 12 or k == 13:
                var v = Optional[Int]()
                var j = r.n(4)
                if j == 1:
                    v = Optional[Int](0)
                elif j == 2:
                    v = Optional[Int](33_333_333)
                elif j == 3:
                    v = Optional[Int](50_000_000)
                if k == 12:
                    core.set_ambient_period(v)
                else:
                    core.set_unfocused_period(v)
            elif k == 14:
                var b = r.n(2) == 0
                core.set_fixed_refresh(b)
            elif k == 15:
                core.note_transactional_frame()
            elif k == 16:
                core.reset_drain()
            elif k == 17:
                core.reset_display_drain()
            elif k == 18:
                var ps: List[Int] = [per, 8_333_333, 16_666_666, 0]
                core.set_period(ps[r.n(4)])
            var has_tick = r.n(10) != 0
            var off = per // 2 + r.n(per // 4 + 1)
            var tick = Optional[Int]()
            if has_tick:
                tick = Optional[Int](now + off)
            var stale = r.n(10) == 0
            var mode_c = r.n(12)
            var o: Opportunity
            var sk = Optional[PacingSkip]()
            if mode_c == 9:
                var cr = core.claim_with_rollback(tick, now)
                if r.n(2) == 0:
                    core.unclaim(cr.rollback)
                    desc += "unclaim "
                o = cr.opportunity.copy()
            elif mode_c == 10:
                var rt = Optional[Int]()
                if r.n(2) == 0:
                    rt = Optional[Int](now + r.n(per))
                var ru = r.n(2) == 0
                var cs = core.claim_slot_retry(tick, stale, now, rt, ru)
                o = cs.opportunity.copy()
                sk = cs.skip
            elif mode_c == 11:
                o = core.claim(Optional[Int](), now)
            else:
                var cs = core.claim_with_skip(tick, stale, now)
                o = cs.opportunity.copy()
                sk = cs.skip
            desc += oppstr(o) + " " + skp(sk)
            match o:
                case Opportunity.Tick(target):
                    seq += 1
                    var cpu: Int
                    if r.n(8) == 0:
                        cpu = per + 1
                    else:
                        cpu = 1_000_000 + r.n(3) * 1_000_000
                    var iv = Optional[Int]()
                    var ik = r.n(10)
                    if ik == 0:
                        iv = Optional[Int](per * 3 // 2)
                    elif ik >= 1 and ik <= 4:
                        iv = Optional[Int](per)
                    core.note_submitted_with_interval(seq, target, cpu, iv)
                    core.presented(now + cpu)
                    var lag = lagv + jit[r.n(5)]
                    var pa = Optional[Int]()
                    if r.n(30) != 0:
                        pa = Optional[Int](target + lag)
                    core.note_presented_drawable(seq, pa)
                case Opportunity.Now() | Opportunity.UrgentNow():
                    core.presented(now + 1_000_000)
                case Opportunity.Wait():
                    pass
            if sk and sk.value() == PacingSkip.Drain:
                if mode == 0:
                    lagv = max(lagv - per, 0)
                elif mode == 2:
                    skips += 1
                    if skips % 2 == 0:
                        lagv = max(lagv - per, 0)
            var d = core.drain()
            var dg = core.drain_diagnostics()
            var prec = 1 if core.is_precise_scrolling(now) else 0
            var hold = 2 if core.has_unphased_precise_scroll_hold(now) else 0
            out += (
                desc + " | " + ls(core.state()) + " " + dph(d.phase()) + " fl=" + String(d.floor())
                + " ms=" + oi(d.min_seen_lag()) + " fp=" + oi(d.failed_plateau())
                + " dg=" + String(dg.drain_floor_us) + "," + String(dg.drain_plateau_us) + "," + String(dg.drain_last_pre_skip_lag_us)
                + "," + String(dg.drain_last_post_skip_lag_us) + "," + String(dg.drain_probes_improved) + ","
                + String(dg.drain_probes_unchanged) + "," + String(dg.drain_probes_inconclusive) + "," + String(dg.drain_floor_latches)
                + " fpd=" + String(core.frame_period()) + " cap=" + oi(core.cap_period_at(now))
                + " hz=" + String(bitcast[DType.uint64](core.refresh_hz())) + " dfs=" + bs(core.defers_start(now))
                + " ta=" + String(core.tick_after(now)) + " urg=" + bs(core.is_urgent()) + " st=" + steer(core.steering())
                + " stz=" + String(prec + hold) + "\n"
            )


def thn(t: ThermalState) -> String:
    if t == ThermalState.Nominal:
        return "Nominal"
    if t == ThermalState.Fair:
        return "Fair"
    if t == ThermalState.Serious:
        return "Serious"
    return "Critical"


def pure(mut out: String):
    var r = Rng(99)
    for i in range(200000):
        var hz: Float64
        var m = i % 4
        if m == 0:
            hz = 10.0 + Float64(r.n(100000)) / 100.0
        elif m == 1:
            var x = Float64(r.n(1100))
            hz = 14.0 + x / 1000.0 * 1000.0 / 1000.0 * 1.0 + Float64(r.n(1000)) / 1e6
        elif m == 2:
            hz = Float64(r.n(1_100_000)) / 1000.0
        else:
            hz = 15.0 + Float64(r.next()) / 4e9
        out += "hz " + String(bitcast[DType.uint64](hz)) + " " + String(period_from_hz(Optional[Float64](hz))) + "\n"
    var inf = std_inf[DType.float64]()
    var specials: List[Float64] = [nan(), inf, -inf, 15.0, 1000.0, 59.94, 143.856]
    for i in range(len(specials)):
        var hz = specials[i]
        out += "hz " + String(bitcast[DType.uint64](hz)) + " " + String(period_from_hz(Optional[Float64](hz))) + "\n"
    out += "hz none " + String(period_from_hz(Optional[Float64]())) + "\n"
    var ps: List[Int] = [0, 1, 999, 1_000_000, 4_166_666, 8_333_333, 11_111_111, 16_666_666, 33_333_333, 100_000_000, 2_000_000_000]
    for i in range(len(ps)):
        var p = ps[i]
        out += (
            "per " + String(p) + " jit=" + String(tick_jitter_margin(p)) + " gap=" + String(min_tick_gap(p))
            + " ka=" + String(keep_alive_ticks(p)) + " grace=" + String(unphased_scroll_grace(p)) + "\n"
        )
    # (last_check offset or none, delta)
    var has: List[Bool] = [False, True, True, True, True]
    var lcv: List[Int] = [0, 0, 0, 0, 100]
    var ds: List[Int] = [0, 0, 999_999_999, 1_000_000_000, 5_000_000_000]
    for i in range(5):
        var last = Optional[Int]()
        if has[i]:
            last = Optional[Int](lcv[i] + 1_000)
        var label = "Some(" + String(lcv[i]) + ")" if has[i] else "None"
        out += "poll " + label + " " + bs(power_poll_due(last, 1_000 + ds[i])) + "\n"
    var ths = [ThermalState.Nominal, ThermalState.Fair, ThermalState.Serious, ThermalState.Critical]
    for i in range(4):
        out += "th " + thn(ths[i]) + " " + oi(ths[i].steered_period()) + " " + oi(ths[i].ambient_period()) + "\n"
    var dxs: List[Float64] = [0.0, 4.0, nan(), inf]
    var dys: List[Float64] = [0.0, -30.0, nan()]
    var bools: List[Bool] = [True, False]
    for a in range(2):
        for ix in range(4):
            for iy in range(3):
                for b in range(2):
                    for g in range(2):
                        var c = classify_unphased_scroll(bools[a], dxs[ix], dys[iy], bools[b], bools[g])
                        var cs = "Hold" if c == UnphasedScrollAction.Hold else ("Clear" if c == UnphasedScrollAction.Clear else "Ignore")
                        out += "cls " + bs(bools[a]) + " " + String(ix) + " " + String(iy) + " " + bs(bools[b]) + " " + bs(bools[g]) + " " + cs + "\n"


def gbits(x: Float64) -> String:
    return String(bitcast[DType.uint64](x))


def ogb(x: Optional[Float64]) -> String:
    if x:
        return gbits(x.value())
    return String("-")


def ogr(x: Optional[FRange]) -> String:
    if x:
        return gbits(x.value().lo) + ":" + gbits(x.value().hi)
    return String("-")


def btxt(b: Bool) -> String:
    return String("true") if b else String("false")


def timing(mut out: String, n: Int):
    for seed in range(n):
        var r = Rng(UInt64(seed + 1))
        var start = 3_600_000_000_000
        var m = SurfaceMeter("m", start)
        var t = 0
        out += "meter " + String(seed) + "\n"
        for _ in range(60):
            var op = r.n(10)
            if op == 0:
                m.redraw(r.n(2) == 1, start)
            elif op == 1:
                m.presented(start)
            elif op == 2:
                var k = r.n(3)
                var f = SurfaceFailure.Occluded if k == 0 else (SurfaceFailure.Timeout if k == 1 else SurfaceFailure.Outdated)
                m.failed(f, start)
            elif op == 3:
                m.skipped(start)
            elif op == 4:
                var a = r.n(2) == 1
                var b = r.n(2) == 1
                m.turn(a, b, start)
            elif op == 5:
                m.waited()
            elif op == 6:
                m.configured(start)
            elif op == 7:
                var k = r.n(5)
                if k == 0:
                    m.set_pacing(Pacing.Idle())
                elif k == 1:
                    m.set_pacing(Pacing.DisplayLink())
                elif k == 2:
                    m.set_pacing(Pacing.Unpaced())
                elif k == 3:
                    m.set_pacing(Pacing.Vsync())
                else:
                    m.set_pacing(Pacing.Failed(-r.n(9)))
            elif op == 8:
                var k = r.n(1200)
                for _ in range(k):
                    m.redraw(False, start)
                    m.presented(start)
            else:
                t += r.n(4) * 450_000_000
                var w = m.tick(start + t)
                var line = "tick " + String(t) + " " + btxt(Bool(w)) + " | " + m.stats.summary() + " | "
                if w:
                    line += "Some(\"" + w.value() + "\")"
                else:
                    line += "None"
                out += line + "\n"
        var c = m.totals()
        out += (
            "totals " + String(c.redraws) + " " + String(c.unpaced) + " " + String(c.presents) + " "
            + String(c.skipped) + " " + String(c.occluded) + " " + String(c.timeouts) + " " + String(c.outdated)
            + " " + String(c.turns) + " " + String(c.wakes) + " " + String(c.configures) + "\n"
        )
    var bits: List[Int] = [0, 0x80000000, 0x41200000, 0x41a00000, 0x420c0000]
    for seed in range(n):
        var r = Rng(UInt64(seed + 100))
        var base = 1_000_000_000_000
        var arm = List[TrialStageSummary]()
        for trial in range(4):
            var start_us = 50_000 + r.n(150_000)
            var ss = Optional[Float64]()
            if r.n(5) != 0:
                ss = Optional[Float64](Float64(start_us) / 1e6)
            var es = Optional[Float64]()
            if r.n(5) != 0:
                es = Optional[Float64](Float64(start_us) / 1e6 + 0.05)
            var ea = Optional[Int]()
            if r.n(5) != 0:
                ea = Optional[Int](r.n(8))
            var cb = (40 + r.n(80_000)) * 1000
            var eb = r.n(4)
            var w = StallTrialWindow(base + start_us * 1000, 50_000_000, cb, ss, es, eb, ea)
            var samples = List[WorkerSample]()
            for i in range(r.n(8)):
                var tm = (Float64(start_us) + Float64(r.n(80_000)) - 10_000.0) / 1e6
                samples.append(WorkerSample(i, tm, bits[r.n(5)]))
            var attempts = List[EncodedAttempt]()
            var feedback = FeedbackMap()
            for i in range(r.n(14)):
                var seq = i + r.n(2)
                var ok = r.n(4)
                var outcome = FrameOutcome.Drawn
                if ok == 2:
                    outcome = FrameOutcome.Unchanged
                elif ok == 3:
                    outcome = FrameOutcome.Skipped
                var sk = r.n(4)
                var skipped = Optional[FrameSkip]()
                if sk == 0:
                    skipped = Optional[FrameSkip](FrameSkip.Timeout)
                elif sk == 1:
                    skipped = Optional[FrameSkip](FrameSkip.Covered)
                elif sk == 2:
                    skipped = Optional[FrameSkip](FrameSkip.Surface)
                var tb = Optional[Int]()
                if r.n(3) != 0:
                    tb = Optional[Int](bits[r.n(5)])
                var atus = start_us - 30_000 + r.n(100_000)
                attempts.append(EncodedAttempt(seq, base + atus * 1000, outcome, skipped, Optional[Int](), Optional[Int](), tb))
                var fk = r.n(4)
                if fk == 1:
                    feedback.insert(seq, PresentFeedback.NoneReported())
                elif fk == 2:
                    feedback.insert(seq, PresentFeedback.Unreported())
                elif fk == 3:
                    feedback.insert(seq, PresentFeedback.Positive(base + (start_us - 20_000 + r.n(150_000)) * 1000))
            var s = analyze_stall_trial(w, samples, attempts, feedback)
            out += (
                "trial " + String(seed) + " " + String(trial) + " " + gbits(s.nominal_window_ms) + " "
                + gbits(s.actual_callback_ms) + " " + btxt(s.unresolved_stage1) + " " + String(s.worker_samples)
                + " " + String(s.worker_distinct_x) + " " + String(s.worker_evictions) + " " + String(s.drawn)
                + " " + String(s.unchanged) + " " + String(s.skipped_timeout) + " " + String(s.skipped_covered)
                + " " + String(s.skipped_surface) + " " + String(s.skipped_other) + " "
                + btxt(s.feedback_availability == FeedbackAvailability.Available) + " "
                + String(s.pre_entry_positive_presents) + " " + String(s.post_entry_positive_presents) + " "
                + String(s.post_entry_changed_positive_presents) + " " + String(s.drawn_none_reported) + " "
                + String(s.drawn_unreported) + " " + ogb(s.largest_positive_gap_ms) + " "
                + btxt(s.has_unknown_between_positives) + " " + ogb(s.first_fresh_present_ms) + "\n"
            )
            arm.append(s)
        var a = summarize_arm(arm)
        var dr = String("None")
        if a.drawn_range:
            dr = "Some((" + String(a.drawn_range.value().lo) + ", " + String(a.drawn_range.value().hi) + "))"
        out += (
            "arm " + String(seed) + " " + String(a.trials) + " " + String(a.unresolved_stage1) + " "
            + String(a.total_worker_samples) + " " + String(a.total_worker_distinct_x) + " "
            + String(a.total_worker_evictions) + " " + String(a.total_drawn) + " " + dr + " "
            + String(a.total_unchanged) + " " + String(a.total_skipped_timeout) + " "
            + String(a.total_skipped_covered) + " " + String(a.total_skipped_surface) + " "
            + String(a.total_skipped_other) + " " + String(a.total_pre_entry_positive_presents) + " "
            + String(a.total_post_entry_positive_presents) + " " + String(a.total_post_entry_changed_positive_presents)
            + " " + String(a.total_drawn_none_reported) + " " + String(a.total_drawn_unreported) + " "
            + String(a.unknown_gap_trials) + " " + ogb(a.actual_callback_ms_median) + " "
            + ogr(a.actual_callback_ms_range) + " " + ogb(a.largest_gap_ms_median) + " "
            + ogr(a.largest_gap_ms_range) + " " + ogb(a.clean_gap_ms_median) + " " + ogr(a.clean_gap_ms_range)
            + " " + String(a.clean_gap_trials) + " " + ogb(a.first_fresh_present_ms_median) + " "
            + ogr(a.first_fresh_present_ms_range) + " "
            + btxt(a.feedback_availability == FeedbackAvailability.Available) + "\n"
        )


def od2(x: Optional[Int]) -> String:
    if x:
        return String(x.value())
    return String("-")


def gpu_touch(mut out: String, n: Int):
    var reasons: List[String] = ["most of it changed", "many changed", "reordered", "layer", "surface forces whole", "kept behind", "glyph atlas", "image", "retained pose", "unfocused", "damage gate", "apple tbdr area", "apple tbdr size", "scroll", "drag resize sync", "low fill rate uma area", "first", "zzz", "alpha", "fade stops"]
    for seed in range(n):
        var r = Rng(UInt64(seed + 7))
        var snap = DamageFastPathSnapshot().with_producer(r.n(2))
        var prev = snap
        for i in range(40):
            var pct = r.n(130)
            var why = Optional[String]()
            if r.n(2) != 0:
                why = Optional[String](reasons[r.n(20)])
            snap.record_frame(pct, why)
            if i % 7 == 0:
                var d = snap.checked_delta_since(prev)
                if d:
                    var x = d.value()
                    out += "gdelta " + String(seed) + " Some((" + String(x.partial_frames) + ", " + String(x.whole_frames) + ", " + String(x.damage_pct_sum) + ", " + String(x.whole_reasons.total()) + ", " + String(x.whole_reasons.other) + ", " + String(x.whole_reasons.most_changed) + ", " + String(x.whole_reasons.layer_or_effect) + "))\n"
                else:
                    out += "gdelta " + String(seed) + " None\n"
                prev = snap
        out += "gsnap " + String(seed) + " " + String(snap.partial_frames) + " " + String(snap.whole_frames) + " " + String(snap.damage_pct_sum) + " " + String(snap.whole_reasons.total()) + " " + String(snap.total_frames()) + "\n"
        var w = r.n(3) * 500
        var h = r.n(3) * 500 + r.n(2)
        var rects = List[Int]()
        for _ in range(r.n(4)):
            for _ in range(4):
                rects.append(r.n(1200) - 100)
        out += "gpct " + String(seed) + " " + String(damage_area_pct(rects, w, h)) + "\n"
        var g = FrameGpuStats.new(Optional[Int](), 1, 1, r.n(200), Optional[String]())
        out += "gfs " + String(g.damage_pct) + "\n"

        var t0 = 7_000_000_000_000_000
        var tr = TouchLatencyTracker()
        var mono = 1_000_000_000_000
        var seq = 0
        for _ in range(40):
            var ep = r.n(2)
            var dm = mono + r.n(10_000_000)
            var da = t0 + (dm - mono)
            var op = r.n(8)
            if op == 0 or op == 1:
                var ev = dm - r.n(4_000_000)
                if r.n(6) == 0:
                    ev += -dm
                if r.n(9) == 0:
                    ev += 5_000_000
                tr.on_touch(ep, ev, da, dm)
            elif op == 2:
                tr.on_runtime_latch(ep)
            elif op == 3:
                seq += 1
                var enc = da + r.n(5_000_000)
                var now = enc + r.n(2) * r.n(2_000_000)
                var nm = dm + r.n(8_000_000)
                var dr = tr.on_drawn(ep, seq, enc, now, nm)
                if not dr:
                    out += "drawn -\n"
                else:
                    var d = dr.value()
                    var e = d.encoded
                    var p = d.pending.into_presented(nm + r.n(30_000_000))
                    out += "drawn " + String(e.seq) + " " + String(e.sample_count) + " " + od2(e.earliest.event_to_dispatch) + " " + od2(e.earliest.dispatch_to_encode) + " " + od2(e.latest.event_to_dispatch) + " " + od2(e.latest.dispatch_to_encode) + " | " + od2(p.encode_to_present) + " " + od2(p.earliest_event_to_present) + " " + od2(p.latest_event_to_present) + " " + od2(d.pending.encode_mono_ns) + " " + od2(d.pending.earliest_event_mono_ns) + "\n"
            elif op == 4:
                seq += 1
                var u = tr.on_unchanged(ep, seq)
                if not u:
                    out += "unch -\n"
                else:
                    var e = u.value()
                    out += "unch " + String(e.seq) + " " + String(e.sample_count) + " " + od2(e.earliest.event_to_dispatch) + " " + od2(e.latest.event_to_dispatch) + " " + od2(e.latest.dispatch_to_encode) + "\n"
            elif op == 5:
                seq += 1
                var u = tr.on_skipped(ep, seq, FrameSkip.Surface)
                if not u:
                    out += "skip -\n"
                else:
                    var e = u.value()
                    out += "skip " + String(e.seq) + " " + String(e.sample_count) + " " + od2(e.earliest.event_to_dispatch) + " " + od2(e.latest.event_to_dispatch) + "\n"
            elif op == 6:
                tr.clear_unlatched()
            else:
                if r.n(3) == 0:
                    tr.clear()
            out += "st " + btxt(tr.is_idle()) + " " + btxt(tr.would_emit_drawn(0)) + "\n"


def lst(x: List[Int]) -> String:
    var s = String("[")
    for i in range(len(x)):
        if i > 0:
            s += ", "
        s += String(x[i])
    return s + "]"


def osome(x: Optional[Int]) -> String:
    if x:
        return "Some(" + String(x.value()) + ")"
    return String("None")


def presented_golden(mut out: String, n: Int):
    for seed in range(n):
        var r = Rng(UInt64(seed + 31))
        var rep = FramePresentReports(True, Optional[String]("w"))
        var honour = r.n(2) == 0
        var src = ScriptedPresentSource(honour)
        if r.n(4) != 0:
            rep.set_source(src)
        var dseq = 0
        var fseq = 0
        for _ in range(50):
            var op = r.n(9)
            if op == 0 or op == 1:
                dseq += 1 + r.n(2)
                fseq += 1
                if r.n(2) == 0:
                    rep.push_pending(dseq, fseq)
                else:
                    rep.push_and_drain(dseq, fseq)
            elif op == 2:
                var s = r.n(dseq + 2)
                var at = Optional[Int]()
                if r.n(3) != 0:
                    at = Optional[Int](r.n(1000))
                if rep.has_source:
                    rep.source.land(s, at)
                else:
                    src.land(s, at)
            elif op == 3:
                rep.drain()
            elif op == 4:
                rep.drain_up_to(r.n(dseq + 2))
            elif op == 5:
                var s = r.n(dseq + 2)
                var at = Optional[Int]()
                if r.n(3) != 0:
                    at = Optional[Int](r.n(1000))
                var ss = List[Int]()
                ss.append(s)
                var aa = List[Optional[Int]]()
                aa.append(at)
                rep.apply_completions(ss, aa)
            elif op == 6:
                if r.n(4) == 0:
                    rep.reset()
                else:
                    rep.drop_pending()
            elif op == 7:
                out += "wait " + String(seed) + " " + lst(rep.waiting_drawables()) + " " + osome(rep.max_pending_drawable_seq()) + "\n"
            var wl = String("[")
            var calls = rep.source.set_watch_calls.copy() if rep.has_source else src.set_watch_calls.copy()
            for i in range(len(calls)):
                if i > 0:
                    wl += ", "
                wl += btxt(calls[i])
            wl += "]"
            out += "p " + String(seed) + " " + String(rep.pending_len()) + " " + btxt(rep.is_watching()) + " " + btxt(rep.has_pending()) + " " + wl + "\n"
        var gl = String("[")
        for i in range(len(rep.delivered)):
            if i > 0:
                gl += ", "
            gl += "(" + String(rep.delivered[i].seq()) + ", " + osome(rep.delivered[i].presented_at()) + ")"
        out += "got " + String(seed) + " " + gl + "]\n"


def pdump(mut out: String, t: PoseTelemetry):
    out += (
        "pt " + String(t.wheel_frames_total) + " " + String(t.pose_only_frames) + " " + String(t.pose_only_16b_writes)
        + " " + String(t.pose_only_bytes_written) + " " + String(t.pose_chrome_frames) + " "
        + String(t.pose_chrome_quad_writes) + " " + String(t.pose_chrome_bytes_written) + " " + String(t.rejected_total)
        + " " + lst(t.rejections) + " " + lst(t.no_armed_subreasons) + " " + lst(t.dirty_subreasons) + " "
        + String(t.blocking_anim_sources_mask) + " " + String(t.arms_committed) + " " + String(t.zero_yield_suppressions)
        + " " + String(t.total_pose_payload_bytes()) + " " + gbits(t.admission_rate()) + " "
        + String(t.rejection_count(PoseRejectReason.all()[3])) + "\n"
    )


def pose_golden(mut out: String, n: Int):
    var rr = PoseRejectReason.all()
    var na = PoseNoArmedReason.all()
    var ds = PoseDirtySubreason.all()
    for seed in range(n):
        var r = Rng(UInt64(seed + 55))
        var t = PoseTelemetry()
        var prev = t.copy()
        var other = PoseTelemetry()
        for i in range(60):
            var op = r.n(12)
            if op == 0:
                t.record_wheel_frame()
            elif op == 1:
                t.record_rejected(rr[r.n(22)])
            elif op == 2:
                t.record_no_armed_subreason(na[r.n(8)])
            elif op == 3:
                t.record_dirty_subreason(ds[r.n(11)])
            elif op == 4:
                t.record_blocking_anim_sources(r.n(65536))
            elif op == 5:
                t.record_arm_committed()
            elif op == 6:
                t.record_zero_yield_suppression()
            elif op == 7:
                t.pose_only_frames += r.n(3)
                t.pose_only_16b_writes += r.n(3)
                t.pose_only_bytes_written += r.n(40)
            elif op == 8:
                t.pose_chrome_frames += r.n(3)
                t.pose_chrome_quad_writes += r.n(3)
                t.pose_chrome_bytes_written += r.n(40)
            elif op == 9:
                other.record_dirty_subreason(ds[r.n(11)])
                other.record_rejected(rr[r.n(22)])
                other.record_no_armed_subreason(na[r.n(8)])
                t.merge_subcounters(other)
            elif op == 10:
                if r.n(3) == 0:
                    t = PoseTelemetry()
            if i % 5 == 0:
                var d = t.checked_delta_since(prev)
                if not d:
                    out += "pd none " + btxt(t.is_monotonic_from(prev)) + "\n"
                else:
                    out += "pd " + btxt(t.is_monotonic_from(prev)) + " "
                    pdump(out, d.value())
                prev = t.copy()
            pdump(out, t)
        for i in range(len(rr)):
            out += rr[i].as_str() + " "
        for i in range(len(na)):
            out += na[i].as_str() + " "
        for i in range(len(ds)):
            out += ds[i].as_str() + " "
        out += "\n"


def wdog(mut out: String, n: Int):
    var periods: List[Int] = [16_666_666, 11_111_111, 8_333_333, 33_333_333, 20_000_000, 15_000_000, 14_999_999]
    for seed in range(n):
        var r = Rng(UInt64(seed + 900))
        var w = PromotionWatchdog.Idle()
        var now_ns = 1_000_000_000
        var bases: List[Int] = [16_666_666, 20_000_000, 33_333_333, 15_000_000]
        var base_pp = bases[r.n(4)]
        for _ in range(150):
            var pp = base_pp
            if r.n(40) == 0:
                pp = periods[r.n(7)]
            now_ns += pp * (1 + r.n(300))
            var ev = PromotionWatchdogEvent.Reset()
            if r.n(120) != 0:
                var ls_ = LinkState.Active()
                if r.n(40) == 0:
                    ls_ = LinkState.Coasting(3)
                var focused = r.n(40) != 0
                var capped = r.n(40) == 0
                var thermal = ThermalState.Nominal
                if r.n(40) == 0:
                    thermal = ThermalState.Fair
                var has_cap = r.n(40) == 0
                var hz = Optional[Float64](120.0)
                if r.n(40) == 0:
                    hz = Optional[Float64](60.0)
                ev = PromotionWatchdogEvent.Tick(WatchdogTick(pp, now_ns, ls_^, focused, capped, thermal, has_cap, hz))
            var we = step_promotion_watchdog(w, ev)
            out += "wdog " + String(seed) + " " + wd(w) + " " + ("None" if we == PromotionWatchdogEffect.NoAction else "RebuildLink") + "\n"


def bump(mut r: Rng, mut v: Int):
    var d = r.n(5)
    if r.n(12) == 0:
        v = v - d if v > d else 0
    else:
        v += d


def fp_golden(mut out: String, n: Int):
    for seed in range(n):
        var r = Rng(UInt64(seed + 4000))
        var b = PacingFastPathSnapshot().with_producer(r.n(2))
        b.admitted_tick = r.n(9)
        b.scanout_late = r.n(9)
        b.watchdog_rebuilds = r.n(9)
        b.drain_floor_latches = r.n(9)
        b.hw_period_us = r.n(9)
        b.last_raw_lead_us = r.n(9) - 4
        var a = b
        if r.n(8) == 0:
            a = a.with_producer(5)
        bump(r, a.admitted_tick)
        bump(r, a.scanout_late)
        bump(r, a.watchdog_rebuilds)
        bump(r, a.drain_floor_latches)
        a.hw_period_us = r.n(9)
        a.last_raw_lead_us = -r.n(9)
        var dp = a.checked_delta_since(b)
        if not dp:
            out += "pf " + String(seed) + " none " + btxt(a.is_monotonic_from(b)) + "\n"
        else:
            var d = dp.value()
            out += "pf " + String(seed) + " " + btxt(a.is_monotonic_from(b)) + " " + String(d.admitted_tick) + " " + String(d.scanout_late) + " " + String(d.watchdog_rebuilds) + " " + String(d.drain_floor_latches) + " " + String(d.hw_period_us) + " " + String(d.last_raw_lead_us) + "\n"
        var ub = UploadFastPathSnapshot().with_producer(r.n(2), 1)
        ub.write_calls = r.n(20)
        ub.patched_calls = r.n(6)
        ub.prefix_hits = r.n(6)
        ub.prefix_fallbacks = r.n(4)
        ub.uploaded_bytes = r.n(50)
        ub.reject_reasons.guard_mismatch = r.n(5)
        var ua = ub
        bump(r, ua.write_calls)
        bump(r, ua.patched_calls)
        bump(r, ua.prefix_hits)
        bump(r, ua.prefix_fallbacks)
        bump(r, ua.uploaded_bytes)
        bump(r, ua.reject_reasons.guard_mismatch)
        var du = ua.checked_delta_since(ub)
        if not du:
            out += "uf " + String(seed) + " none " + btxt(ua.is_monotonic_from(ub)) + " " + String(ua.no_candidate_calls()) + "\n"
        else:
            var d = du.value()
            out += "uf " + String(seed) + " " + String(ua.no_candidate_calls()) + " " + String(d.write_calls) + " " + String(d.patched_calls) + " " + String(d.prefix_hits) + " " + String(d.prefix_fallbacks) + " " + String(d.uploaded_bytes) + " " + String(d.reject_reasons.guard_mismatch) + " " + String(d.reject_reasons.total()) + "\n"
        var rb = RemountBlockerCounts()
        rb.multi_or_items = r.n(5)
        rb.cross_boundary = r.n(9)
        rb.cross_boundary_reasons.layout_read = r.n(5)
        rb.cross_boundary_reasons.shadow_check = r.n(5)
        rb.post_check = r.n(4)
        var ra = rb
        bump(r, ra.multi_or_items)
        bump(r, ra.cross_boundary)
        bump(r, ra.cross_boundary_reasons.layout_read)
        bump(r, ra.cross_boundary_reasons.shadow_check)
        bump(r, ra.post_check)
        var p1 = RemountFastPathSnapshot(r.n(2), r.n(7), rb)
        var pid = p1.producer_id + (1 if r.n(6) == 0 else 0)
        var p2 = RemountFastPathSnapshot(pid, p1.bounded + r.n(4), ra)
        var dr = p2.checked_delta_since(p1)
        if not dr:
            out += "rm " + String(seed) + " none " + btxt(p2.is_monotonic_from(p1)) + " " + String(p2.classified_total()) + "\n"
        else:
            var d = dr.value()
            out += "rm " + String(seed) + " " + String(p2.classified_total()) + " " + String(d.bounded) + " " + String(d.blockers.total()) + " " + String(d.blockers.cross_boundary_reasons.layout_read) + " " + String(d.blockers.cross_boundary_reasons.shadow_check) + " " + String(d.blockers.post_check) + "\n"
        var kb = PaintKeepFastPathSnapshot().with_producer(r.n(2))
        for _ in range(r.n(6)):
            kb.record_miss(r.n(19))
        kb.hits = r.n(7)
        var ka = kb.copy()
        for _ in range(r.n(4)):
            ka.record_miss(r.n(19))
        if r.n(8) == 0:
            ka.miss_reasons[r.n(19)] = 0
        bump(r, ka.hits)
        var dk = ka.checked_delta_since(kb)
        if not dk:
            out += "pk " + String(seed) + " none " + btxt(ka.is_monotonic_from(kb)) + "\n"
        else:
            var d = dk.value().copy()
            out += "pk " + String(seed) + " " + String(d.misses) + " " + String(d.hits) + " " + lst(d.miss_reasons) + "\n"
        var sb = SpatialFastPathSnapshot().with_producer(r.n(2))
        sb.chunk_hits = r.n(5)
        sb.spatial_nodes_active = r.n(5)
        var sa = sb
        bump(r, sa.chunk_hits)
        sa.spatial_nodes_active = r.n(5)
        var ds = sa.checked_delta_since(sb)
        if not ds:
            out += "sp " + String(seed) + " none\n"
        else:
            out += "sp " + String(seed) + " " + String(ds.value().chunk_hits) + " " + String(ds.value().spatial_nodes_active) + "\n"


def gate_golden(mut out: String, n: Int):
    for seed in range(n):
        var r = Rng(UInt64(seed + 8000))
        var reg = GateRegistry()
        var gates = List[Int]()  # -1 = dropped
        for _ in range(40):
            var op = r.n(5)
            if op == 0:
                var e = r.n(2) == 0
                gates.append(reg.new_gate(e))
            elif op == 1 or op == 2:
                if len(gates) > 0:
                    var i = r.n(len(gates))
                    var e = r.n(2) == 0
                    if gates[i] >= 0:
                        reg.set_enabled(gates[i], e)
            elif op == 3:
                if len(gates) > 0:
                    var i = r.n(len(gates))
                    if gates[i] >= 0:
                        reg.release(gates[i])
                    gates[i] = -1
            var st = String("")
            for i in range(len(gates)):
                if i > 0:
                    st += " "
                if gates[i] < 0:
                    st += "x"
                else:
                    var s = reg.state(gates[i])
                    st += "(" + btxt(s[0]) + ", " + String(s[1]) + ")"
            out += "gate " + String(seed) + " " + btxt(reg.any_gate_enabled()) + " " + st + "\n"
        for i in range(len(gates)):
            if gates[i] >= 0:
                reg.release(gates[i])
        out += "gate-end " + btxt(reg.any_gate_enabled()) + "\n"


def opanic(x: Optional[Int]) -> String:
    return osome(x)


def wlog(w: PresentWorker) -> String:
    var s = String("[")
    for i in range(len(w.log_id)):
        if i > 0:
            s += ", "
        s += "(" + String(w.log_id[i]) + ", " + btxt(w.log_on_caller[i]) + ")"
    return s + "]"


def worker_golden(mut out: String, n: Int):
    for seed in range(n):
        var r = Rng(UInt64(seed + 12000))
        var w = PresentWorker.spawn()
        var length = r.n(9)
        for id in range(length):
            var ev = r.n(3)
            var res: Optional[Int]
            if ev == 0 or ev == 1:
                res = w.run(id, ev == 1)
            else:
                res = w.wait()
            out += "w " + String(seed) + " " + String(id) + " " + opanic(res) + " busy=" + btxt(w.is_busy()) + " inline=" + btxt(w.is_inline()) + "\n"
            if ev == 2:
                out += "wlog " + String(seed) + " " + wlog(w) + "\n"
        var d = w.drop_worker()
        out += "wdrop " + String(seed) + " " + opanic(d) + " " + wlog(w) + "\n"


def main() raises:
    var out = String("")
    framecap(out, 1000)
    steering_only(out, 300)
    comp(out, 1000)
    link(out, 1000)
    dlink(out, 1500)
    pure(out)
    timing(out, 400)
    gpu_touch(out, 600)
    worker_golden(out, 400)
    gate_golden(out, 500)
    fp_golden(out, 1500)
    wdog(out, 300)
    pose_golden(out, 300)
    presented_golden(out, 400)
    print(out, end="")
