# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/mac.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of mac.rs (step 124.6): the UNAuthorizationOptions mask and `configure_content`.

Not ported: the rest of mac.rs. It calls UNUserNotificationCenter through rune_objc (ObjC
blocks, delegate classes) and runs callbacks on other threads.
"""

from rune_notify.model import Notification, un_interruption_level
from rune_objc.runtime.dispatch import send, send_v
from rune_objc.runtime.mod import NIL, Id, get_class, load_framework, ns_string, ns_string_value, responds_to_selector

# UNAuthorizationOptionBadge | UNAuthorizationOptionAlert: banners and Dock icon badges.
comptime AUTH_OPTIONS: Int = (1 << 0) | (1 << 2)
# UNAuthorizationOptionSound, added only when a notification or permission request opts in.
comptime AUTH_SOUND: Int = 1 << 1


def auth_options(sound: Bool) -> Int:
    """Rust `mac::auth_options`: the authorization mask, with Sound when `sound` is set."""
    if sound:
        return AUTH_OPTIONS | AUTH_SOUND
    return AUTH_OPTIONS


def bundled() -> Bool:
    """Rust `mac::bundled`: the main bundle has an identifier and a `.app` path, so
    UNUserNotificationCenter can be used without throwing. A bare test binary is not bundled."""
    var bundle = send[Id](get_class("NSBundle"), "mainBundle")
    if bundle == NIL or send[Id](bundle, "bundleIdentifier") == NIL:
        return False
    var path = ns_string_value(send[Id](bundle, "bundlePath"))
    return path.__bool__() and path.value().endswith(".app")


def load_user_notifications():
    """UserNotifications is not in rune_objc's default framework list; load it on first use."""
    if get_class("UNMutableNotificationContent") == NIL:
        load_framework("/System/Library/Frameworks/UserNotifications.framework")


def configure_content(content: Id, n: Notification):
    """Rust `mac::configure_content`: title, body, userInfo, sound, thread id and interruption level
    of a live `UNMutableNotificationContent`. Caller holds an autorelease pool."""
    send_v(content, "setTitle:", ns_string(n._title))
    send_v(content, "setBody:", ns_string(n._body))
    if len(n._info) > 0:
        var dict = send[Id](send[Id](get_class("NSMutableDictionary"), "alloc"), "init")
        for kv in n._info:
            send_v(dict, "setObject:forKey:", ns_string(kv[1]), ns_string(kv[0]))
        send_v(content, "setUserInfo:", dict)
    if n._sound:
        var sound = send[Id](get_class("UNNotificationSound"), "defaultSound")
        send_v(content, "setSound:", sound)
    if n._group:
        send_v(content, "setThreadIdentifier:", ns_string(n._group.value()))
    if responds_to_selector(content, "setInterruptionLevel:"):
        send_v(content, "setInterruptionLevel:", un_interruption_level(n._urgency))
