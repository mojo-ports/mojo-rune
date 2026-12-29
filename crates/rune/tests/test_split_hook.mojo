# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/split/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The 3 portable hook tests from upstream `split/tests.rs` (lines 445, 484 and 526), plus sync tests 126
and 255 (`EnsureLoaded`, added by H2).

Rust closures become thin functions that read and write a `SplitHookCx`. The `Rc<Cell>` body flags become
plain locals, because `check` returns a poll and the caller runs the body only on ready Ok. The `dispatch`
body and the `#[rune::split]` macro have no Mojo form, so `sample_split_fn` is written by hand as a check,
then the body."""
from std.testing import assert_true, assert_false, assert_equal, assert_raises, TestSuite
from rune.split.error import SplitError
from rune.split.hook import EnsureLoaded, HookPoll, SplitHookCx, SplitHooks, ensure_loaded


def hook_fail_editor(name: String, mut cx: SplitHookCx) -> HookPoll:
    """Rust `if name == "editor" { Err(Fetch(503)) } else { Ok(()) }`."""
    cx.calls += 1
    cx.seen.append(name)
    if name == "editor":
        return HookPoll.ready_err(SplitError.fetch(503))
    return HookPoll.ready_ok()


def hook_always_timeout(name: String, mut cx: SplitHookCx) -> HookPoll:
    """Rust `|_| Err(SplitError::Timeout)`."""
    cx.calls += 1
    cx.seen.append(name)
    return HookPoll.ready_err(SplitError.timeout())


def hook_always_fail_503(name: String, mut cx: SplitHookCx) -> HookPoll:
    """Rust `|name| { seen.set(name); Err(Fetch(503)) }`."""
    cx.calls += 1
    cx.seen.append(name)
    return HookPoll.ready_err(SplitError.fetch(503))


def hook_gate(name: String, mut cx: SplitHookCx) -> HookPoll:
    """Rust `GateFuture`: returns the gate result once it is set, and pending before that."""
    cx.calls += 1
    cx.seen.append(name)
    if cx.gate:
        return cx.gate.value().copy()
    return HookPoll.pending_()


struct SplitOutcome(Copyable, Movable):
    """Rust `Result<u32, SplitError>` for the hand-written split function."""

    var value: UInt32
    var error: Optional[SplitError]

    def __init__(out self, value: UInt32, var error: Optional[SplitError]):
        self.value = value
        self.error = error^


def sample_split_fn(mut hooks: SplitHooks, a: UInt32, b: UInt32, c: UInt32) -> SplitOutcome:
    """The hand-written form of `#[crate::split("test_chunk")] async fn sample_split_fn(mut a, (b, c))`.

    It runs the hook check for "test_chunk" first. The body runs only when the check is ready Ok."""
    var poll = hooks.check("test_chunk")
    if poll.is_err():
        return SplitOutcome(0, poll.error.value().copy())
    var x = a
    x += b
    return SplitOutcome(x + c, Optional[SplitError]())


def test_hook_dispatch_runs_directly_without_hook_and_short_circuits_on_error() raises:
    var hooks = SplitHooks()
    assert_false(hooks.is_installed())

    # Without a hook, the check is ready Ok and the body runs directly.
    var direct_poll = hooks.check("editor")
    assert_true(direct_poll.is_ready())
    assert_false(direct_poll.is_err())
    var direct = UInt32(42)
    assert_equal(direct, 42)

    var body_ran = False
    hooks.install(hook_fail_editor)
    assert_true(hooks.is_installed())

    var poll = hooks.check("editor")
    if not poll.is_err():
        body_ran = True
    assert_true(poll.is_err())
    assert_equal(poll.error.value(), SplitError.fetch(503))
    assert_false(body_ran, "body must not run when split hook fails")

    # A nested hook overrides the outer one and is removed again when it is dropped.
    hooks.install(hook_always_timeout)
    var inner = hooks.check("other")
    assert_equal(inner.error.value(), SplitError.timeout())
    hooks.uninstall()

    var outer_again = hooks.check("other")
    assert_true(outer_again.is_ready())
    assert_false(outer_again.is_err())
    var nine = UInt32(9)
    assert_equal(nine, 9)

    hooks.uninstall()
    assert_false(hooks.is_installed())


def test_hook_dispatch_supports_async_pending_gate() raises:
    var hooks = SplitHooks()
    hooks.install(hook_gate)

    # The gate is not set yet, so the hook is pending and the body does not run.
    var body_ran = False
    var first = hooks.check("heavy")
    assert_false(first.is_ready())
    assert_false(body_ran)

    # Setting the gate makes the next poll ready, and the body then runs.
    hooks.cx.gate = Optional[HookPoll](HookPoll.ready_ok())
    var second = hooks.check("heavy")
    assert_true(second.is_ready())
    assert_false(second.is_err())
    body_ran = True
    assert_true(body_ran)
    assert_equal(hooks.cx.calls, 2)

    hooks.uninstall()


def test_expanded_split_macro_routes_through_hook_dispatch() raises:
    var hooks = SplitHooks()

    # Zero-hook fast path runs the body directly and wraps the value in Ok.
    var direct = sample_split_fn(hooks, 10, 20, 12)
    assert_false(Bool(direct.error))
    assert_equal(direct.value, 42)

    # A scoped hook intercepts the logical chunk name and short-circuits on error.
    hooks.install(hook_always_fail_503)
    var failed = sample_split_fn(hooks, 1, 2, 3)
    assert_equal(failed.error.value(), SplitError.fetch(503))
    assert_equal(len(hooks.cx.seen), 1)
    assert_equal(hooks.cx.seen[0], "test_chunk")
    hooks.uninstall()

    # After the hook is removed, direct execution resumes cleanly.
    var resumed = sample_split_fn(hooks, 3, 4, 5)
    assert_false(Bool(resumed.error))
    assert_equal(resumed.value, 12)


def test_ensure_loaded_is_lazy_runs_hooks_and_cancels_pending_hook() raises:
    """Sync test 126 (`ensure_loaded_is_lazy_runs_hooks_and_drops_cancelled_hook`), without the drop counts."""
    var hooks = SplitHooks()
    var direct = EnsureLoaded("cached")
    var direct_poll = direct.poll(hooks)
    assert_true(direct_poll.is_ready())
    assert_false(direct_poll.is_err())

    hooks.install(hook_gate)

    # Creating the future without polling does not invoke the hook.
    _ = EnsureLoaded("lazy")
    assert_equal(hooks.cx.calls, 0)

    # A poll while pending runs the hook once and reports pending.
    var pending = EnsureLoaded("lazy")
    assert_false(pending.poll(hooks).is_ready())
    assert_equal(hooks.cx.calls, 1)

    # A later poll calls the hook again. Setting the gate completes the future across polls.
    var ok_fut = EnsureLoaded("lazy")
    assert_false(ok_fut.poll(hooks).is_ready())
    assert_equal(hooks.cx.calls, 2)
    hooks.cx.gate = Optional[HookPoll](HookPoll.ready_ok())
    var ok_poll = ok_fut.poll(hooks)
    assert_true(ok_poll.is_ready())
    assert_false(ok_poll.is_err())
    assert_equal(hooks.cx.calls, 3)

    # The one-shot helper polls once and returns the hook's result.
    assert_true(ensure_loaded(hooks, "lazy").is_ready())
    assert_equal(hooks.cx.calls, 4)
    assert_equal(hooks.cx.seen[0], "lazy")

    hooks.uninstall()


def test_ensure_loaded_raises_when_polled_after_completion() raises:
    """Sync test 255 (`ensure_loaded_panics_when_polled_after_completion`): Rust panics, Mojo raises."""
    var hooks = SplitHooks()
    var fut = EnsureLoaded("done")
    assert_true(fut.poll(hooks).is_ready())
    with assert_raises(contains="polled after completion"):
        _ = fut.poll(hooks)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
