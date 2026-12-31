# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/mac.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of mac.rs (step 124.6), pure part only: the UNAuthorizationOptions bit mask.

Not ported: the rest of mac.rs. It calls UNUserNotificationCenter through rune_objc (ObjC
blocks, delegate classes, NSString and NSDictionary helpers) and runs callbacks on other threads.
"""

# UNAuthorizationOptionBadge | UNAuthorizationOptionAlert: banners and Dock icon badges.
comptime AUTH_OPTIONS: Int = (1 << 0) | (1 << 2)
# UNAuthorizationOptionSound, added only when a notification or permission request opts in.
comptime AUTH_SOUND: Int = 1 << 1


def auth_options(sound: Bool) -> Int:
    """Rust `mac::auth_options`: the authorization mask, with Sound when `sound` is set."""
    if sound:
        return AUTH_OPTIONS | AUTH_SOUND
    return AUTH_OPTIONS
