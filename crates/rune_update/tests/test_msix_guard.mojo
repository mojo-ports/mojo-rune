# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/tests/msix_guard_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ported (2 of 3 upstream tests):
#   - windows_package_identity_constants_match_win32
#   - classifies_get_current_package_full_name_return_codes
# Not ported (1 of 3 upstream tests):
#   - unpackaged_test_process_is_not_externally_managed: cfg(all(windows, feature = "in-app")),
#     calls crate::windows::is_externally_managed(). Rune's Windows target is not ported, so this
#     test is compiled out on macOS arm64 in upstream too.
#
# Also in this part, not ported (no test here): zeroize.rs has 1 inline test (wipes_and_redacts).
# It needs a `dyn Zeroize` slice of mixed element types, raw spare-capacity reads, and Rc/Cell
# spies, none of which Mojo 1.3 supports here. The zeroize behaviour itself is covered by
# rune_core/zeroize.mojo, which is a port of the same rune-core source.
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_update.policy import (
    APPMODEL_ERROR_NO_PACKAGE,
    WIN32_ERROR_INSUFFICIENT_BUFFER,
    WIN32_ERROR_SUCCESS,
    is_windows_package_managed_status,
)


def test_windows_package_identity_constants_match_win32() raises:
    assert_equal(WIN32_ERROR_SUCCESS, UInt32(0))
    assert_equal(WIN32_ERROR_INSUFFICIENT_BUFFER, UInt32(122))
    assert_equal(APPMODEL_ERROR_NO_PACKAGE, UInt32(15700))


def test_classifies_get_current_package_full_name_return_codes() raises:
    # Explicit unpackaged process.
    assert_false(is_windows_package_managed_status(APPMODEL_ERROR_NO_PACKAGE))

    # Packaged MSIX/AppX process (zero-length probe normally returns ERROR_INSUFFICIENT_BUFFER).
    assert_true(is_windows_package_managed_status(WIN32_ERROR_SUCCESS))
    assert_true(is_windows_package_managed_status(WIN32_ERROR_INSUFFICIENT_BUFFER))

    # Unexpected Win32 error codes fail safe as externally managed.
    var codes = List[UInt32]()
    codes.append(UInt32(1))
    codes.append(UInt32(5))  # ERROR_ACCESS_DENIED
    codes.append(UInt32(50))  # ERROR_NOT_SUPPORTED
    codes.append(UInt32(87))  # ERROR_INVALID_PARAMETER
    codes.append(UInt32(120))  # ERROR_CALL_NOT_IMPLEMENTED
    codes.append(UInt32(121))
    codes.append(UInt32(123))
    codes.append(UInt32(15699))
    codes.append(UInt32(15701))
    codes.append(UInt32(0xFFFF_FFFF))  # u32::MAX
    for i in range(len(codes)):
        assert_true(is_windows_package_managed_status(codes[i]))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
