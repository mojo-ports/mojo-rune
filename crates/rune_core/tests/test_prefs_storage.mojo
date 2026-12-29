# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/prefs_storage_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ports the 2 storage tests of prefs_storage_tests.rs: storage_estimate_parses_valid_and_rejects_malformed_counts
# and durable_storage_helpers_return_none_on_non_browser_targets.
# Deferred: browser storage error classifiers and navigator.storage are wasm-only; file-system quota
# error classification needs native error mapping. Caller-owned StringStore behavior is tested in
# test_prefs_store.mojo, but it has no injected blocked/quota failure mode.
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.prefs.storage import (
    StorageEstimate,
    parse_storage_estimate,
    storage_persist,
    storage_persisted,
    storage_estimate,
)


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
