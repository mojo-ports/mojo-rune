# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/split/hook.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Split hook stack for `#[rune::split]` boundaries (step 129.64).

Rust keeps the hook in a thread-local `RefCell` and returns a boxed future. Mojo has no mutable globals,
no closures and no futures, so the stack is an explicit `SplitHooks` value that the caller passes in.
A hook is a thin function. It gets the chunk name and a test-owned `SplitHookCx`, which replaces the state
the Rust closures captured. It returns a `HookPoll`: ready Ok, ready Err, or pending.

`install` pushes a hook and `uninstall` pops it, which is the explicit form of Rust's `SplitHookGuard`
drop. `check` runs the top hook for a chunk name. It returns ready Ok when the stack is empty, so the
caller runs the body only when `check` returns ready Ok. That replaces Rust's `dispatch`, which took a body
closure.
"""
from rune.split.error import SplitError


struct HookPoll(Copyable, Movable):
    """One poll of a split hook: pending, or ready with `Ok(())` or `Err(error)`."""

    var pending: Bool
    var error: Optional[SplitError]

    def __init__(out self, pending: Bool, var error: Optional[SplitError]):
        self.pending = pending
        self.error = error^

    @staticmethod
    def ready_ok() -> HookPoll:
        """Ready with `Ok(())`."""
        return HookPoll(False, Optional[SplitError]())

    @staticmethod
    def ready_err(e: SplitError) -> HookPoll:
        """Ready with `Err(e)`."""
        return HookPoll(False, Optional[SplitError](e))

    @staticmethod
    def pending_() -> HookPoll:
        """Not ready yet."""
        return HookPoll(True, Optional[SplitError]())

    def is_ready(self) -> Bool:
        """True when the hook has produced `Ok(())` or `Err(_)`."""
        return not self.pending

    def is_err(self) -> Bool:
        """True when the hook is ready with an error."""
        return not self.pending and Bool(self.error)


struct SplitHookCx(Movable):
    """Test-owned state that a split hook reads and writes, in place of the Rust closure captures.

    `calls` counts hook invocations and `seen` records each chunk name. `gate` is what a gate hook returns:
    when it is unset, the hook returns pending."""

    var calls: Int
    var seen: List[String]
    var gate: Optional[HookPoll]

    def __init__(out self):
        self.calls = 0
        self.seen = List[String]()
        self.gate = Optional[HookPoll]()


comptime SplitHookFn = def(String, mut SplitHookCx) thin -> HookPoll


struct SplitHooks(Movable):
    """The hook stack for one thread of control, plus the context its hooks share."""

    var stack: List[SplitHookFn]
    var cx: SplitHookCx

    def __init__(out self):
        self.stack = List[SplitHookFn]()
        self.cx = SplitHookCx()

    def install(mut self, f: SplitHookFn):
        """Rust `install` and `install_async`: push the hook. The newest hook is the one that runs."""
        self.stack.append(f)

    def uninstall(mut self):
        """Rust `SplitHookGuard` drop: pop the newest hook, restoring the previous one."""
        if len(self.stack) > 0:
            _ = self.stack.pop()

    def is_installed(self) -> Bool:
        """Rust `is_installed`: true when at least one hook is on the stack."""
        return len(self.stack) > 0

    def check(mut self, name: String) -> HookPoll:
        """Rust `check` and `dispatch`: run the top hook for `name`. Ready Ok when no hook is installed."""
        var n = len(self.stack)
        if n == 0:
            return HookPoll.ready_ok()
        var f = self.stack[n - 1]
        return f(name, self.cx)


comptime ENSURE_INIT: Int8 = 0
comptime ENSURE_HOOK: Int8 = 1
comptime ENSURE_DONE: Int8 = 2


struct EnsureLoaded(Movable):
    """Rust `EnsureLoaded` future, as a poll state machine.

    Init with no hook installed is ready Ok. Init with a hook calls it: a pending result moves to Hook, and a
    ready result moves to Done. Hook calls the hook again until it is ready. Polling in Done raises, as the
    Rust future panics when polled after completion. Nothing runs until the first poll, so a value that is
    dropped unpolled never calls the hook."""

    var name: String
    var state: Int8

    def __init__(out self, var name: String):
        self.name = name^
        self.state = ENSURE_INIT

    def poll(mut self, mut hooks: SplitHooks) raises -> HookPoll:
        if self.state == ENSURE_DONE:
            raise Error("EnsureLoaded polled after completion")
        if self.state == ENSURE_INIT and not hooks.is_installed():
            self.state = ENSURE_DONE
            return HookPoll.ready_ok()
        var poll = hooks.check(self.name)
        if poll.pending:
            self.state = ENSURE_HOOK
            return poll^
        self.state = ENSURE_DONE
        return poll^


def ensure_loaded(mut hooks: SplitHooks, name: String) raises -> HookPoll:
    """Rust `ensure_loaded`: polls one `EnsureLoaded` for `name` once."""
    var fut = EnsureLoaded(name)
    return fut.poll(hooks)
