# Golden driver: prints the same lines as golden/remote_prefetch/src/main.rs (the upstream
# rune-media-av remote/state.rs compiled by rustc). Diff the two outputs.
from rune_core.machine import Attempt
from rune_media_av.remote.state import (
    ReconnectDecision,
    ReconnectPolicy,
    TransportMachine,
    TransportState,
)


def b(x: Bool) -> String:
    return "true" if x else "false"


def show_policy_error(policy: ReconnectPolicy):
    try:
        policy.validate()
        print("validate ok")
    except e:
        print("validate err " + e.to_string())


def show_decision(d: ReconnectDecision):
    if d.kind == "Retry":
        print(
            "decision retry attempt "
            + String(d.attempt)
            + " backoff_ms "
            + String(d.backoff_ms)
            + " token "
            + String(d.token.value)
        )
    else:
        print("decision giveup elapsed " + String(d.offline_elapsed_ms))


def show_state(m: TransportMachine):
    print("state " + m.get_state().to_string())


def show_snapshot(m: TransportMachine, now_ms: UInt64):
    var s = m.snapshot(now_ms)
    print(
        "snapshot state="
        + s.state.to_string()
        + " token="
        + String(s.attempt_token.value)
        + " failures="
        + String(s.consecutive_failures)
        + " reconnects="
        + String(s.total_reconnects)
        + " bytes="
        + String(s.total_bytes_fetched)
        + " outage_ms="
        + String(s.current_outage_ms)
    )


def show_backoff(label: String, ms: UInt64):
    print("backoff " + label + " " + String(ms))


def main():
    var default_policy = ReconnectPolicy.default()
    show_policy_error(default_policy)

    var bad1 = ReconnectPolicy.default()
    bad1.backoff_multiplier = 0
    show_policy_error(bad1)
    var bad2 = ReconnectPolicy.default()
    bad2.max_backoff_ms = 50
    show_policy_error(bad2)
    var bad3 = ReconnectPolicy.default()
    bad3.max_attempts_per_read = 0
    show_policy_error(bad3)

    var attempts: List[UInt32] = [0, 1, 2, 3, 4, 5, 6, 40]
    for i in range(len(attempts)):
        var a = attempts[i]
        print("backoff " + String(a) + " " + String(default_policy.backoff_for_attempt(a, None)))
    print(
        "backoff retry_after_9s "
        + String(default_policy.backoff_for_attempt(1, Optional[UInt64](UInt64(9000))))
    )
    print(
        "backoff retry_after_20s "
        + String(default_policy.backoff_for_attempt(1, Optional[UInt64](UInt64(20000))))
    )
    print(
        "backoff retry_after_50ms_attempt6 "
        + String(default_policy.backoff_for_attempt(6, Optional[UInt64](UInt64(50))))
    )

    var m = TransportMachine(ReconnectPolicy.default())
    show_state(m)
    show_snapshot(m, 0)

    print("begin_fetch " + b(m.begin_fetch()))
    show_state(m)
    print("on_success 100 " + b(m.on_success(100)))
    show_state(m)
    print("on_success 50 " + b(m.on_success(50)))
    show_snapshot(m, 0)

    # Outage: first failure at 1000 ms, reads started at 1000 ms.
    show_decision(m.on_transient_failure(1000, 1000, 1, None, True))
    show_state(m)
    show_decision(m.on_transient_failure(1100, 1000, 2, None, True))
    show_state(m)
    show_decision(m.on_transient_failure(1300, 1000, 3, Optional[UInt64](UInt64(900)), True))
    show_state(m)
    show_snapshot(m, 1300)
    # Outage passes the 3000 ms offline threshold.
    show_decision(m.on_transient_failure(4500, 1000, 4, None, False))
    show_state(m)
    show_snapshot(m, 4500)
    # Attempt ceiling reached: give up.
    show_decision(m.on_transient_failure(4600, 4500, 32, None, False))
    show_state(m)
    # Read window reached: give up.
    show_decision(m.on_transient_failure(60000, 1000, 2, None, True))
    show_state(m)

    print("begin_reconnect_probe 61000 " + b(m.begin_reconnect_probe(61000)))
    show_state(m)
    print("on_success 10 " + b(m.on_success(10)))
    show_snapshot(m, 61000)

    print("on_fatal_error 404 " + b(m.on_fatal_error("404")))
    show_state(m)
    print("on_fatal_error 404 again " + b(m.on_fatal_error("404")))
    print("begin_reconnect_probe on error " + b(m.begin_reconnect_probe(62000)))
    show_state(m)
