# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/prefs_storage_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ports 4 of the 6 storage tests of prefs_storage_tests.rs: js_storage_errors_classify_quota_blocked_and_other,
# native_disk_full_io_errors_classify_as_quota_exceeded, storage_estimate_parses_valid_and_rejects_malformed_counts
# and durable_storage_helpers_return_none_on_non_browser_targets.
# js_storage_errors is partial: the Display and Error::source assertions are not ported (PrefsError has no Display
# and no source chain); the kind and message checks are. io::Error is modelled as its StorageFull flag plus the raw errno.
# Deferred: is_persistent_flips_on_blocked_storage_but_not_on_quota_failure and
# open_time_storage_blocked_retains_store_surfaces_errors_and_recovers (need an injectable blocked/quota StringStore
# failure mode, which the in-memory StringStore does not have; navigator.storage is wasm-only).
from std.testing import assert_true, assert_equal, TestSuite
from std.collections import Optional
from rune_core.prefs.mod import PrefsError, ERR_QUOTA, ERR_BLOCKED, ERR_IO, classify_io_error
from rune_core.prefs.store import classify_js_storage_error, classify_storage_message
from rune_core.prefs.storage import (
    StorageEstimate,
    parse_storage_estimate,
    storage_persist,
    storage_persisted,
    storage_estimate,
)


def test_js_storage_errors_classify_quota_blocked_and_other() raises:
    var e1 = classify_js_storage_error(Optional[String]("QuotaExceededError"), Optional[UInt32](22), "quota full")
    assert_equal(e1.kind, ERR_QUOTA)
    assert_equal(e1.message, "quota full")
    var e2 = classify_js_storage_error(Optional[String]("NS_ERROR_DOM_QUOTA_REACHED"), Optional[UInt32](1014), "ff quota")
    assert_equal(e2.kind, ERR_QUOTA)
    assert_equal(e2.message, "ff quota")
    assert_equal(classify_js_storage_error(Optional[String](), Optional[UInt32](22), "DOM Exception 22").kind, ERR_QUOTA)
    assert_equal(classify_js_storage_error(Optional[String](), Optional[UInt32](1014), "legacy ff").kind, ERR_QUOTA)
    assert_equal(classify_storage_message("DOMException: QuotaExceededError: exceeded").kind, ERR_QUOTA)

    var e3 = classify_js_storage_error(Optional[String]("SecurityError"), Optional[UInt32](18), "operation insecure")
    assert_equal(e3.kind, ERR_BLOCKED)
    assert_equal(e3.message, "operation insecure")
    assert_equal(classify_js_storage_error(Optional[String](), Optional[UInt32](18), "DOM Exception 18").kind, ERR_BLOCKED)
    for blocked in [
        "SecurityError",
        "no window",
        "no localStorage",
        "Storage is disabled in private browsing",
        "Failed to read 'localStorage': Access is denied for this document.",
    ]:
        assert_equal(classify_storage_message(String(blocked)).kind, ERR_BLOCKED)

    var other = classify_js_storage_error(Optional[String]("TypeError"), Optional[UInt32](), "bad argument")
    assert_equal(other.kind, ERR_IO)
    assert_equal(other.message, "bad argument")


def test_native_disk_full_io_errors_classify_as_quota_exceeded() raises:
    assert_equal(classify_io_error(True, Optional[Int32](), "storage full").kind, ERR_QUOTA)
    assert_equal(classify_io_error(False, Optional[Int32](69), "EDQUOT").kind, ERR_QUOTA)
    assert_equal(classify_io_error(False, Optional[Int32](28), "ENOSPC").kind, ERR_QUOTA)
    assert_equal(classify_io_error(False, Optional[Int32](), "permission denied").kind, ERR_IO)
    assert_equal(classify_io_error(False, Optional[Int32](1), "EPERM").kind, ERR_IO)
    var other = classify_io_error(False, Optional[Int32](), "boom")
    assert_equal(other.kind, ERR_IO)
    assert_equal(other.message, "boom")


def test_storage_estimate_parses_valid_and_rejects_malformed_counts() raises:
    assert_true(
        parse_storage_estimate(Optional[Float64](1024.0), Optional[Float64](10485760.0)).value()
        == StorageEstimate(Optional[UInt64](1024), Optional[UInt64](10485760))
    )
    assert_equal(
        parse_storage_estimate(Optional[Float64](1024.0), Optional[Float64](10485760.0)).value().remaining().value(),
        10484736,
    )
    assert_equal(
        parse_storage_estimate(Optional[Float64](500.0), Optional[Float64](200.0)).value().remaining().value(),
        0,
    )
    assert_true(
        parse_storage_estimate(Optional[Float64](128.9), None).value()
        == StorageEstimate(Optional[UInt64](128), None)
    )
    assert_true(not parse_storage_estimate(Optional[Float64](128.9), None).value().remaining())
    assert_true(
        parse_storage_estimate(Optional[Float64](-5.0), Optional[Float64](4096.0)).value()
        == StorageEstimate(None, Optional[UInt64](4096))
    )
    assert_true(not parse_storage_estimate(Optional[Float64](-5.0), Optional[Float64](4096.0)).value().remaining())
    assert_true(
        parse_storage_estimate(Optional[Float64](-0.0), Optional[Float64](0.0)).value()
        == StorageEstimate(Optional[UInt64](0), Optional[UInt64](0))
    )
    assert_equal(
        parse_storage_estimate(Optional[Float64](-0.0), Optional[Float64](0.0)).value().remaining().value(),
        0,
    )

    assert_true(not parse_storage_estimate(None, None))
    var nan = Float64(0.0) / Float64(0.0)
    var inf = Float64(1.0) / Float64(0.0)
    assert_true(not parse_storage_estimate(Optional[Float64](nan), Optional[Float64](inf)))
    assert_true(not parse_storage_estimate(Optional[Float64](-1.0), Optional[Float64](-inf)))


def test_durable_storage_helpers_return_none_on_non_browser_targets() raises:
    assert_true(not storage_persist())
    assert_true(not storage_persisted())
    assert_true(not storage_estimate())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
