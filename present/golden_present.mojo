# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/pacing (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same scripted traces as the scratch Rust crate; the two outputs must be identical."""
from std.memory import bitcast
from std.math import nan as std_nan, inf as std_inf
from frame_cap import *
from link_machine import *
from compositor_clock import *
from display_link import *
from drain import DrainPhase, DrainDiagnostics
from pacing_time import saturating_add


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


def main() raises:
    var out = String("")
    framecap(out, 1000)
    steering_only(out, 300)
    comp(out, 1000)
    link(out, 1000)
    dlink(out, 1500)
    pure(out)
    print(out, end="")
