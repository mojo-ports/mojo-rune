// Golden driver: prints the same lines as golden/remote_prefetch/remote_prefetch_golden.mojo
// (the upstream rune-media-av remote/state.rs compiled by rustc, unchanged via #[path]). Diff the
// two outputs. The `rune_core` path dependency (rune_core_stub/) stands in for the rune-core
// items state.rs imports (Attempt, Seq, Instant, now).
// RemoteError is reduced to the one variant state.rs constructs (InvalidConfig), because
// remote/mod.rs declares submodules that belong to later parts.
#![allow(dead_code)]

use std::fmt;
use std::time::Duration;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum RemoteError {
    InvalidConfig(String),
}

impl fmt::Display for RemoteError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidConfig(msg) => write!(f, "invalid remote stream configuration: {msg}"),
        }
    }
}

#[path = "../../../../../upstream/src/crates/rune-media-av/src/remote/state.rs"]
mod state;

use state::{ReconnectDecision, ReconnectPolicy, TransportMachine};

fn show_policy_error(policy: ReconnectPolicy) {
    match policy.validate() {
        Ok(()) => println!("validate ok"),
        Err(e) => println!("validate err {}", e),
    }
}

fn show_decision(d: ReconnectDecision) {
    match d {
        ReconnectDecision::Retry { attempt, backoff, token } => println!(
            "decision retry attempt {} backoff_ms {} token {}",
            attempt,
            backoff.as_millis(),
            token.0
        ),
        ReconnectDecision::GiveUp { offline_elapsed_ms } => {
            println!("decision giveup elapsed {}", offline_elapsed_ms)
        }
    }
}

fn show_state(m: &TransportMachine) {
    println!("state {}", m.state());
}

fn show_snapshot(m: &TransportMachine, now_ms: u64) {
    let s = m.snapshot(now_ms);
    println!(
        "snapshot state={} token={} failures={} reconnects={} bytes={} outage_ms={}",
        s.state,
        s.attempt_token.0,
        s.consecutive_failures,
        s.total_reconnects,
        s.total_bytes_fetched,
        s.current_outage_ms
    );
}

fn main() {
    let default = ReconnectPolicy::default();
    show_policy_error(default);

    let mut bad = default;
    bad.backoff_multiplier = 0;
    show_policy_error(bad);
    let mut bad = default;
    bad.max_backoff = Duration::from_millis(50);
    show_policy_error(bad);
    let mut bad = default;
    bad.max_attempts_per_read = 0;
    show_policy_error(bad);

    for a in [0u32, 1, 2, 3, 4, 5, 6, 40] {
        println!("backoff {} {}", a, default.backoff_for_attempt(a, None).as_millis());
    }
    println!(
        "backoff retry_after_9s {}",
        default
            .backoff_for_attempt(1, Some(Duration::from_millis(9000)))
            .as_millis()
    );
    println!(
        "backoff retry_after_20s {}",
        default
            .backoff_for_attempt(1, Some(Duration::from_millis(20000)))
            .as_millis()
    );
    println!(
        "backoff retry_after_50ms_attempt6 {}",
        default
            .backoff_for_attempt(6, Some(Duration::from_millis(50)))
            .as_millis()
    );

    let mut m = TransportMachine::new(default);
    show_state(&m);
    show_snapshot(&m, 0);

    println!("begin_fetch {}", m.begin_fetch());
    show_state(&m);
    println!("on_success 100 {}", m.on_success(100));
    show_state(&m);
    println!("on_success 50 {}", m.on_success(50));
    show_snapshot(&m, 0);

    // Outage: first failure at 1000 ms, reads started at 1000 ms.
    show_decision(m.on_transient_failure(1000, 1000, 1, None, true));
    show_state(&m);
    show_decision(m.on_transient_failure(1100, 1000, 2, None, true));
    show_state(&m);
    show_decision(m.on_transient_failure(1300, 1000, 3, Some(Duration::from_millis(900)), true));
    show_state(&m);
    show_snapshot(&m, 1300);
    // Outage passes the 3000 ms offline threshold.
    show_decision(m.on_transient_failure(4500, 1000, 4, None, false));
    show_state(&m);
    show_snapshot(&m, 4500);
    // Attempt ceiling reached: give up.
    show_decision(m.on_transient_failure(4600, 4500, 32, None, false));
    show_state(&m);
    // Read window reached: give up.
    show_decision(m.on_transient_failure(60000, 1000, 2, None, true));
    show_state(&m);

    println!("begin_reconnect_probe 61000 {}", m.begin_reconnect_probe(61000));
    show_state(&m);
    println!("on_success 10 {}", m.on_success(10));
    show_snapshot(&m, 61000);

    println!("on_fatal_error 404 {}", m.on_fatal_error("404"));
    show_state(&m);
    println!("on_fatal_error 404 again {}", m.on_fatal_error("404"));
    println!("begin_reconnect_probe on error {}", m.begin_reconnect_probe(62000));
    show_state(&m);
}
