# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/network.rs (inline tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Build: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_core/tests/test_network.mojo
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_core.network import NetworkKind, NetworkStatus


def test_default_and_constants_have_expected_fields() raises:
    assert_true(NetworkStatus.unknown() == NetworkStatus.unknown())
    assert_true(NetworkStatus.unknown().is_online())
    assert_false(NetworkStatus.unknown().is_offline())
    assert_false(NetworkStatus.unknown().is_metered())
    assert_true(NetworkStatus.unknown().kind == NetworkKind.Unknown)

    assert_false(NetworkStatus.offline().is_online())
    assert_true(NetworkStatus.offline().is_offline())
    assert_false(NetworkStatus.offline().is_metered())
    assert_true(NetworkStatus.offline().kind == NetworkKind.Offline)


def test_sanitize_enforces_offline_and_online_invariants() raises:
    var dirty_offline = NetworkStatus(False, True, True, NetworkKind.Wifi)
    assert_true(dirty_offline.sanitized() == NetworkStatus.offline())
    assert_true(
        NetworkStatus.new(False, True, True, NetworkKind.Cellular) == NetworkStatus.offline()
    )

    var dirty_online = NetworkStatus(True, True, False, NetworkKind.Offline)
    var expected = NetworkStatus(True, True, False, NetworkKind.Unknown)
    assert_true(dirty_online.sanitized() == expected)

    var wifi = NetworkStatus.online_with(NetworkKind.Wifi)
    assert_true(wifi.is_online())
    assert_false(wifi.is_metered())
    assert_true(wifi.kind == NetworkKind.Wifi)

    var constrained = NetworkStatus.new(True, False, True, NetworkKind.Wifi)
    assert_true(constrained.is_metered())
    assert_false(constrained.expensive)
    assert_true(constrained.constrained)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
