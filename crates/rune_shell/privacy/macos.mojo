# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/privacy/macos.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""macOS privacy helpers of privacy/mod.mojo: pure parts only (step 121.19).

Ported: `map_av_authorization_status`, `usage_description_key`, `is_valid_usage_description`.
Not ported: the `live` module (AXIsProcessTrusted, CoreGraphics TCC `dlsym`, AVFoundation `dlopen`,
Info.plist reads through Objective-C); it calls TCC and AppKit, so it needs a macOS session.

Deviations: the Rust `Option` results are an `Int` status code and a `String` where "" means None.
The integer codes mirror `PERM_*` and `STATUS_*` in privacy/mod.mojo; the tests in
tests/test_privacy.mojo check that both sides agree.
"""

comptime _STATUS_NOT_DETERMINED = 0
comptime _STATUS_GRANTED = 1
comptime _STATUS_DENIED = 2
comptime _STATUS_RESTRICTED = 3
comptime _STATUS_UNSUPPORTED = 4

comptime _PERM_MICROPHONE = 3
comptime _PERM_CAMERA = 4


def map_av_authorization_status(raw: Int) -> Int:
    """Maps an `AVAuthorizationStatus` raw value to a status code."""
    if raw == 0:
        return _STATUS_NOT_DETERMINED
    if raw == 1:
        return _STATUS_RESTRICTED
    if raw == 2:
        return _STATUS_DENIED
    if raw == 3:
        return _STATUS_GRANTED
    return _STATUS_UNSUPPORTED


def usage_description_key(permission: Int) -> String:
    """Info.plist key needed before requesting `permission`, or "" when none is needed."""
    if permission == _PERM_MICROPHONE:
        return "NSMicrophoneUsageDescription"
    if permission == _PERM_CAMERA:
        return "NSCameraUsageDescription"
    return ""


def _is_unicode_whitespace(cp: UInt32) -> Bool:
    # Unicode White_Space property, as used by Rust's `str::trim`.
    if cp == 0x20 or (cp >= 0x09 and cp <= 0x0D) or cp == 0x85 or cp == 0xA0:
        return True
    if cp == 0x1680 or (cp >= 0x2000 and cp <= 0x200A):
        return True
    return cp == 0x2028 or cp == 0x2029 or cp == 0x202F or cp == 0x205F or cp == 0x3000


def is_valid_usage_description(present: Bool, val: String) -> Bool:
    """True when the usage string is present and holds at least one non-whitespace scalar."""
    if not present:
        return False
    for cp in val.codepoints():
        if not _is_unicode_whitespace(cp.to_u32()):
            return True
    return False
