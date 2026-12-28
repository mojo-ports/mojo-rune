# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/selector.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Process-wide startup GPU adapter selector and policy invalidation epoch.

Deviations: the Rust statics (`SELECTOR: Mutex<Option<Arc<dyn Fn>>>` and `POLICY_EPOCH:
AtomicU64`) become an explicit `SelectorState` value that the caller owns (Mojo 1.3 has no
closures and no global mutable state that is safe to share). The selector callback is an `Int`
selector id, evaluated by `PickSource.app_select` in `gpu_pick.mojo` (`AppSelector.Callback`).
The Rust `Mutex` poisoning and `Arc` clone are not needed: the port is single-threaded. `clear`
does not bump the epoch, as in Rust; the caller does that.
"""


struct SelectorState(Copyable, ImplicitlyCopyable):
    """`SELECTOR` and `POLICY_EPOCH` as one value. The epoch starts at 1, as in Rust."""

    var selector: Optional[Int]
    var policy_epoch: UInt64

    def __init__(out self):
        self.selector = None
        self.policy_epoch = 1

    def set(mut self, selector_id: Int):
        """`set`: installs the selector id for adapters chosen from now on (replaces any previous)."""
        self.selector = Optional[Int](selector_id)

    def clear(mut self) -> Bool:
        """`clear`: removes the selector. Returns true when one was installed."""
        var had = self.selector.__bool__()
        self.selector = None
        return had

    def current(self) -> Optional[Int]:
        """`current`: the installed selector id, if any."""
        return self.selector

    def is_set(self) -> Bool:
        """`is_set`."""
        return self.selector.__bool__()

    def policy_epoch_now(self) -> UInt64:
        """`policy_epoch`: the current monotonic selection/creation policy epoch."""
        return self.policy_epoch

    def bump_policy_epoch(mut self) -> UInt64:
        """`bump_policy_epoch`: advances the epoch (wrapping) and returns the new value."""
        # Mojo 1.3 has no `&+` operator (it parses as `&` then `+`), so wrap by hand.
        if self.policy_epoch == 0xFFFFFFFFFFFFFFFF:
            self.policy_epoch = 0
        else:
            self.policy_epoch = self.policy_epoch + 1
        return self.policy_epoch


def is_policy_epoch_stale(parked_epoch: UInt64, gpu_epoch: UInt64, current_epoch: UInt64) -> Bool:
    """`is_policy_epoch_stale`: a parked GPU stamped with `(parked_epoch, gpu_epoch)` is stale
    under `current_epoch` when either stamp differs from it."""
    return parked_epoch != current_epoch or gpu_epoch != current_epoch
