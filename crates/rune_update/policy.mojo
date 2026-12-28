# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/policy.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure process-level policy deciding whether the self-updater may start.

Deviations:
- `Decision` is an enum in Rust; here it is `Int` codes with `DECISION_*` constants, since Mojo 1.3
  has no enum syntax used in this crate yet. `decision_allowed` is `Decision::allowed`.
- `Option<&str>` arguments are `Optional[String]`.
- `is_windows_package_managed_status` takes `UInt32`, as upstream does.
"""


comptime DECISION_NORMAL = 0
comptime DECISION_HEADLESS = 1
comptime DECISION_HARNESS_WINDOW_SUPPRESSED = 2
comptime DECISION_SCRATCH_ROOT_SUPPRESSED = 3
comptime DECISION_OPTED_IN = 4


@fieldwise_init
struct StartInputs(Copyable, ImplicitlyCopyable):
    """Process-level inputs deciding whether the self-updater may start and run."""

    var headless: Bool
    var rooted: Bool
    var harness_writes: Bool
    var opt_in: Bool


def decision_allowed(decision: Int) -> Bool:
    """True when the updater service may start, check, download, install, or show dialogs."""
    return decision == DECISION_NORMAL or decision == DECISION_OPTED_IN


def decide(input: StartInputs) -> Int:
    """Pure decision function for whether the self-updater may run in this process."""
    if input.headless:
        return DECISION_HEADLESS
    if not input.rooted:
        return DECISION_NORMAL
    if input.opt_in:
        return DECISION_OPTED_IN
    if input.harness_writes:
        return DECISION_HARNESS_WINDOW_SUPPRESSED
    return DECISION_SCRATCH_ROOT_SUPPRESSED


def _non_empty(v: Optional[String]) -> Optional[String]:
    """`str::trim` then filter out empty strings."""
    if not v:
        return None
    var t = String(v.value().strip())
    if len(t) == 0:
        return None
    return Optional[String](t)


def opt_in_active(
    debug_assertions: Bool,
    accepts_legacy_release_url: Bool,
    update_feed: Optional[String],
    release_url: Optional[String],
    allow_harness_updates: Optional[String],
) -> Bool:
    """Whether environment overrides explicitly opt in to running the updater in a scratch root
    or harness window.

    - `allow_harness_updates == "1"` opts in on any build.
    - `update_feed` (and legacy `release_url` when `accepts_legacy_release_url`) opt in only on
      debug builds.
    """
    var allow = _non_empty(allow_harness_updates)
    if allow and allow.value() == "1":
        return True
    if not debug_assertions:
        return False
    if _non_empty(update_feed):
        return True
    return accepts_legacy_release_url and Bool(_non_empty(release_url))


comptime WIN32_ERROR_SUCCESS: UInt32 = 0
"""`ERROR_SUCCESS`: `GetCurrentPackageFullName` succeeded with package identity."""
comptime WIN32_ERROR_INSUFFICIENT_BUFFER: UInt32 = 122
"""`ERROR_INSUFFICIENT_BUFFER`: packaged process whose name exceeds the zero-length probe."""
comptime APPMODEL_ERROR_NO_PACKAGE: UInt32 = 15700
"""`APPMODEL_ERROR_NO_PACKAGE`: the current process has no MSIX/AppX package identity."""


def is_windows_package_managed_status(code: UInt32) -> Bool:
    """Classifies a `GetCurrentPackageFullName` return code as externally managed (`True`) or a
    normal unpackaged install (`False`).

    Only `APPMODEL_ERROR_NO_PACKAGE` means unpackaged. Every other code, including success and
    insufficient buffer, fails safe as managed so self-update stays dormant.
    """
    return code != APPMODEL_ERROR_NO_PACKAGE
