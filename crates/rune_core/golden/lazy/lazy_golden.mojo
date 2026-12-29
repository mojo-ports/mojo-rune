# Golden driver: prints the same portable LazySlot transitions as golden/lazy/main.rs.
from rune_core.lazy.mod import LazySlot, Waker
from rune_core.lazy.types import (
    Attempt,
    LazyOptions,
    LazyState,
    LazyStep,
    STATE_IDLE,
    STATE_LOADING,
    STATE_READY,
    EFFECT_START_LOAD,
    EFFECT_WAKE_AT,
    EFFECT_CANCEL_WAKE,
)

comptime NS: UInt64 = 1_000_000_000


def opt_attempt(o: Optional[Attempt]) -> UInt64:
    if o:
        return o.value().v
    return 0


def opt_wake_ms(o: Optional[Float64]) -> Int:
    if o:
        return Int(o.value() * 1000.0)
    return 0


def state_text(slot: LazySlot[Int32, String]) -> String:
    var s = slot.state_now()
    if s.tag == STATE_IDLE:
        return "idle"
    if s.tag == STATE_LOADING:
        return "loading"
    if s.tag == STATE_READY:
        return "ready:" + String(s.as_ready().value())
    var err = s.as_failed().value().copy()
    if err.is_timeout():
        return "failed:timeout"
    return "failed:" + err.as_load().value()


def effect_text(step: LazyStep) -> String:
    var out = String()
    for i in range(len(step.effects.items)):
        if i > 0:
            out += ","
        var effect = step.effects.items[i]
        if effect.kind == EFFECT_START_LOAD:
            out += "S" + String(effect.attempt.v)
        elif effect.kind == EFFECT_WAKE_AT:
            out += "W" + String(Int(effect.due * 1000.0))
        elif effect.kind == EFFECT_CANCEL_WAKE:
            out += "C"
    if len(step.effects.items) == 0:
        return "-"
    return out


def emit_step(label: String, step: LazyStep):
    var changed = 0
    if step.changed:
        changed = 1
    print("step", label, "changed=" + String(changed), "effects=" + effect_text(step))


def emit_slot(label: String, slot: LazySlot[Int32, String], wakes: Waker):
    print(
        "slot", label,
        "state=" + state_text(slot),
        "active=" + String(opt_attempt(slot.active_attempt())),
        "settled=" + String(opt_attempt(slot.settled_attempt())),
        "wake=" + String(opt_wake_ms(slot.next_wake_at())),
        "retries=" + String(slot.retries_used()),
        "wakes=" + String(wakes.fires()),
    )


def main():
    var waker = Waker()
    var wakes = waker.copy()
    var options = LazyOptions().with_deadline(Optional[UInt64](5 * NS))
    var slot = LazySlot[Int32, String].with_waker(options, waker.copy())

    var start = slot.load(1.0)
    var first = start.started_attempt().value()
    emit_step("start", start)
    emit_slot("started", slot, wakes)
    var mid = slot.poll(5.99)
    emit_step("before-deadline", mid)
    var resolved = slot.resolve(first, 42)
    emit_step("resolve", resolved)
    emit_slot("ready", slot, wakes)
    var duplicate = slot.resolve(first, 99)
    emit_step("duplicate", duplicate)
    emit_slot("duplicate-ignored", slot, wakes)

    var retry_options = LazyOptions().with_deadline(Optional[UInt64]()).with_max_retries(2).with_backoff(NS, 4 * NS)
    var retry_waker = Waker()
    var retry_wakes = retry_waker.copy()
    var retrying = LazySlot[Int32, String].with_waker(retry_options, retry_waker.copy())
    var initial = retrying.load(0.0)
    var a1 = initial.started_attempt().value()
    emit_step("retry-start", initial)
    var failed1 = retrying.fail(a1, String("offline"), 2.0)
    emit_step("fail-1", failed1)
    emit_slot("backoff-1", retrying, retry_wakes)
    var retry1 = retrying.poll(3.0)
    var a2 = retry1.started_attempt().value()
    emit_step("retry-2", retry1)
    var failed2 = retrying.fail(a2, String("offline"), 3.0)
    emit_step("fail-2", failed2)
    emit_slot("backoff-2", retrying, retry_wakes)
    var retry2 = retrying.poll(5.0)
    var a3 = retry2.started_attempt().value()
    emit_step("retry-3", retry2)
    var failed3 = retrying.fail(a3, String("offline"), 5.0)
    emit_step("fail-final", failed3)
    emit_slot("failed", retrying, retry_wakes)

    var stale = LazySlot[Int32, String](LazyOptions())
    var started = stale.load(0.0)
    var stale_attempt = started.started_attempt().value()
    var reloaded = stale.reload(1.0)
    var current = reloaded.started_attempt().value()
    emit_step("reload", reloaded)
    var ignored = stale.resolve(stale_attempt, 7)
    emit_step("stale-reply", ignored)
    var reset = stale.reset()
    emit_step("reset", reset)
    emit_slot("reset-idle", stale, waker)
    print("tokens", "stale=" + String(stale_attempt.v), "current=" + String(current.v))
