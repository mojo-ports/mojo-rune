# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/sync.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Lock-style wrappers. The Rust original recovers from poisoning on every acquisition.

This port is single-threaded (no worker threads in Mojo 1.3 here), so there is no contention and no
poisoning: `Mutex` is a plain value holder with the same get/set/take surface, and `Condvar` only
records notifications. Nothing in this port blocks, so no `wait` is provided.
"""


struct Mutex[T: Copyable & Deinitable](Movable):
    var value: Self.T

    def __init__(out self, var value: Self.T):
        self.value = value^

    def get(self) -> Self.T:
        return self.value.copy()

    def set(mut self, var value: Self.T):
        self.value = value^

    def into_inner(deinit self) -> Self.T:
        return self.value^


struct Condvar(Copyable, ImplicitlyCopyable, Movable):
    var notifications: Int

    def __init__(out self):
        self.notifications = 0

    def notify_one(mut self):
        self.notifications += 1

    def notify_all(mut self):
        self.notifications += 1
