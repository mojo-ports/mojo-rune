# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/mac.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of mac.rs and mac/delivered.rs (step 124.6): the UNAuthorizationOptions mask,
`configure_content`, the `*_on` center calls (`request_authorization`, `permission_on`,
`request_permission_on`, `delivered_on`, `remove_group_on`), `click`, and the
`UNUserNotificationCenterDelegate` class (`delegate_class`, `did_receive`, `will_present`).

Ported: `post_on` and `remove_on`. The pending-post state is a `Global` guarded by its own
`Mutex` (Rust `pending_posts()`); `post_on`'s completion holds it across `complete` and `add`, and
`remove_on` holds it across cancelling the generations and both center removal calls, as upstream.
`remove_on` skips `apple_media::cancel_expiry` (apple_media is not ported).

Not ported: `add`, `category`, `install_delegate`, `app_focused`, `bring_to_front` and
`open_settings` (they need a bundled app and AppKit).

Differences from the Rust source: Rust closures become thin function pointers carried in block
captures (rune_objc blocks capture `Int` words), so a callback cannot capture state. A Rust panic
in a callback is a Mojo `raise` (callbacks are `raises`); upstream's `caught` (catch_unwind) is a
try/except in each block invoke that prints "rune-notify: <what> panicked" to stderr. Block
invokes are `abi("C")` and cannot raise, so no raise crosses the Objective-C frame. `click` sorts the user info with an insertion sort, as protocol.mojo.
The `FnOnce` take-once guard is a capture word set after the first call.
"""

from std.sys import stderr
from rune_notify.dispatch import PendingGenerations, deliver
from rune_notify.model import ACTION, INPUT, Click, DeliveredNotification, Notification, un_interruption_level
from rune_thread.global_state import Global
from rune_thread.sync import Mutex
from rune_notify.permission import PERMISSION_ALLOWED, PERMISSION_DENIED, PERMISSION_UNAVAILABLE, PermissionOptions, permission_from_un_authorization_status
from rune_objc.block import RcBlock, block_capture, set_block_capture
from rune_objc.class_builder import ClassBuilder
from rune_objc.runtime.dispatch import send, send_v
from rune_objc.runtime.mod import (
    NIL, Class, Id, as_fn, fn_addr, free, get_class, load_framework, malloc, ns_string, ns_string_value,
    objc_getProtocol, objc_lookUpClass, peek, poke, pool_pop, pool_push, read_cstr, responds_to_selector,
)

# UNAuthorizationOptionBadge | UNAuthorizationOptionAlert: banners and Dock icon badges.
comptime AUTH_OPTIONS: Int = (1 << 0) | (1 << 2)
# UNAuthorizationOptionSound, added only when a notification or permission request opts in.
comptime AUTH_SOUND: Int = 1 << 1
# UNNotificationPresentationOptionList | Banner: shown even while the app is in front.
comptime PRESENT_LIST_BANNER: Int = (1 << 3) | (1 << 4)
comptime PRESENT_SOUND: Int = 1 << 1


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


# ---- Strings and dictionaries -------------------------------------------------------------------


def ns(s: String) -> Id:
    """Rust `mac::ns`: an autoreleased `NSString` with any NUL bytes removed. Caller holds a pool."""
    if not s.find("\0"):
        return ns_string(s)
    return ns_string(s.replace("\0", ""))


def string(s: Id) -> Optional[String]:
    """Rust `mac::string`: the text of a live `NSString`, None for nil."""
    return ns_string_value(s)


def dictionary(info: List[Tuple[String, String]]) -> Id:
    """Rust `mac::dictionary`: an autoreleased `NSDictionary` of `info`. Caller holds a pool."""
    var n = len(info)
    var keys = malloc(max(n, 1) * 8)
    var values = malloc(max(n, 1) * 8)
    for i in range(n):
        poke[Int](keys + 8 * i, ns(info[i][0]))
        poke[Int](values + 8 * i, ns(info[i][1]))
    var d = send[Id](get_class("NSDictionary"), "dictionaryWithObjects:forKeys:count:", values, keys, n)
    free(keys)
    free(values)
    return d


def _array(items: List[Id]) -> Id:
    var n = len(items)
    var buf = malloc(max(n, 1) * 8)
    for i in range(n):
        poke[Int](buf + 8 * i, items[i])
    var a = send[Id](get_class("NSArray"), "arrayWithObjects:count:", buf, n)
    free(buf)
    return a


# ---- Authorization and settings -----------------------------------------------------------------


def request_authorization(center: Id, done: Int):
    """Rust `mac::request_authorization` (test helper): the default (silent) options."""
    request_authorization_with_options(center, AUTH_OPTIONS, done)


def request_authorization_with_options(center: Id, options: Int, done: Int):
    """`[center requestAuthorizationWithOptions:options completionHandler:done]`; `done` is a block
    pointer taking `(BOOL granted, NSError *error)`."""
    send_v(center, "requestAuthorizationWithOptions:completionHandler:", options, done)


def get_notification_settings(center: Id, done: Int):
    """`[center getNotificationSettingsWithCompletionHandler:done]`; `done` takes the settings."""
    send_v(center, "getNotificationSettingsWithCompletionHandler:", done)


# Block capture layout of the permission and delivered blocks: 0 callback, 1 taken flag, 2 extra.
comptime _CB = 0
comptime _TAKEN = 1
comptime _EXTRA = 2


def _panicked(what: String):
    """Rust `caught`'s report line: the callback raised and the raise stops here."""
    print("rune-notify:", what, "panicked", file=stderr)


def _take(block: Int) -> Bool:
    """The take-once guard of upstream's `Mutex<Option<Box<FnOnce>>>`: true on the first call."""
    if block_capture(block, _TAKEN) != 0:
        return False
    set_block_capture(block, _TAKEN, 1)
    return True


def _permission_settings_invoke(block: Int, settings: Id) abi("C"):
    var status: Int
    if settings == NIL:
        status = PERMISSION_UNAVAILABLE
    else:
        status = permission_from_un_authorization_status(send[Int](settings, "authorizationStatus"))
    if _take(block):
        try:
            as_fn[def(Int) thin raises -> None](block_capture(block, _CB))(status)
        except:
            _panicked("a notification permission callback")


def permission_on(center: Id, cb: def(Int) thin raises -> None):
    """Rust `mac::permission_on`: reads `authorizationStatus` from the center's settings and reports
    the Permission code to `cb` once (Unavailable when the center passes nil settings)."""
    var f: def(Int, Int) thin abi("C") -> None = _permission_settings_invoke
    var done = RcBlock.new(fn_addr(f), [fn_addr(cb), 0])
    get_notification_settings(center, done.as_ptr())
    _ = done.as_ptr()


def _request_permission_invoke(block: Int, granted: Bool, error: Id) abi("C"):
    _ = error
    var status = PERMISSION_ALLOWED if granted else PERMISSION_DENIED
    if _take(block):
        try:
            as_fn[def(Int) thin raises -> None](block_capture(block, _CB))(status)
        except:
            _panicked("a notification permission callback")


def request_permission_on(center: Id, options: PermissionOptions, cb: def(Int) thin raises -> None):
    """Rust `mac::request_permission_on`: requests authorization with `auth_options(sound)` and
    reports Allowed or Denied to `cb` once."""
    var auth = auth_options(options.has_sound())
    var f: def(Int, Bool, Int) thin abi("C") -> None = _request_permission_invoke
    var done = RcBlock.new(fn_addr(f), [fn_addr(cb), 0])
    request_authorization_with_options(center, auth, done.as_ptr())
    _ = done.as_ptr()


# ---- Posting ------------------------------------------------------------------------------------


struct PostState(Defaultable, Movable):
    """Upstream's `pending_posts()` static: the latest generation per id, and the notification of
    each post still waiting for its authorization completion, keyed by generation. `lock` guards
    all three fields (Rust `Mutex<PendingGenerations>`); take it with `lock.lock()`."""

    var lock: Mutex
    var generations: PendingGenerations
    var inflight_seqs: List[UInt64]
    var inflight: List[Notification]

    def __init__(out self):
        self.lock = Mutex()
        self.generations = PendingGenerations()
        self.inflight_seqs = List[UInt64]()
        self.inflight = List[Notification]()


comptime PENDING_POSTS = Global["rune_notify.mac.pending_posts", PostState]


def _post_done_invoke(block: Int, granted: Bool, error: Id) abi("C"):
    """The authorization completion of `post_on`: submits the notification with the capture's add
    function only when the grant is allowed and this is still the id's newest generation.
    `pending_posts` is held across both `complete` and `add`, so a concurrent `remove_on` cannot
    clear the center in between; a raise in `add` is reported and the lock is still released."""
    _ = error
    var add = as_fn[def(Notification) thin raises -> None](block_capture(block, 0))
    var seq = UInt64(block_capture(block, 1))
    var state = PENDING_POSTS.get()
    state[].lock.lock()
    var index = -1
    for i in range(len(state[].inflight_seqs)):
        if state[].inflight_seqs[i] == seq:
            index = i
            break
    if index < 0:
        state[].lock.unlock()
        return
    var n = state[].inflight[index].copy()
    _ = state[].inflight.pop(index)
    _ = state[].inflight_seqs.pop(index)
    var current = state[].generations.complete(n._id, seq)
    if granted and current:
        try:
            add(n)
        except:
            _panicked("a notification post callback")
    state[].lock.unlock()


def post_on(center: Id, n: Notification, add: def(Notification) thin raises -> None):
    """Rust `post_on`: records the post's generation, then asks the center for authorization with
    `auth_options(sound)`. `add` submits the notification when the completion is still current."""
    var options = auth_options(n._sound)
    var state = PENDING_POSTS.get()
    state[].lock.lock()
    var seq = state[].generations.post(n._id)
    state[].inflight_seqs.append(seq)
    state[].inflight.append(n.copy())
    state[].lock.unlock()
    var f: def(Int, Bool, Int) thin abi("C") -> None = _post_done_invoke
    var done = RcBlock.new(fn_addr(f), [fn_addr(add), Int(seq)])
    request_authorization_with_options(center, options, done.as_ptr())
    _ = done.as_ptr()


def remove_on(center: Id, ids: List[String]):
    """Rust `remove_on`: cancels the in-flight posts of `ids` and removes their pending and
    delivered notifications from the center, all while holding `pending_posts`, so a concurrent
    `post_on` completion cannot add one of them after the removal."""
    if len(ids) == 0:
        return
    var state = PENDING_POSTS.get()
    state[].lock.lock()
    for id in ids:
        state[].generations.remove(id)
    var pool = pool_push()
    var items = List[Id]()
    for id in ids:
        items.append(ns(id))
    var array = _array(items)
    send_v(center, "removePendingNotificationRequestsWithIdentifiers:", array)
    send_v(center, "removeDeliveredNotificationsWithIdentifiers:", array)
    pool_pop(pool)
    state[].lock.unlock()


# ---- Clicks and the delegate --------------------------------------------------------------------


def _is_string(o: Id) -> Bool:
    return send[Bool](o, "isKindOfClass:", get_class("NSString"))


def click(response: Id) -> Click:
    """Rust `mac::click`: the click's notification id and string user info, from a
    `UNNotificationResponse`, plus the button's action and a text box's words. Caller holds a pool."""
    var notification = send[Id](response, "notification")
    var request = send[Id](notification, "request")
    var id = string(send[Id](request, "identifier")).or_else(String())
    var content = send[Id](request, "content")
    var info = send[Id](content, "userInfo")
    var pairs = List[Tuple[String, String]]()
    if info != NIL:
        var keys = send[Id](info, "allKeys")
        var n = send[Int](keys, "count")
        for i in range(n):
            var key = send[Id](keys, "objectAtIndex:", i)
            var value = send[Id](info, "objectForKey:", key)
            if _is_string(key) and value != NIL and _is_string(value):
                pairs.append((string(key).or_else(String()), string(value).or_else(String())))
        # Insertion sort by (key, value), as upstream's `small_sort_unstable_by(a < b)`.
        for i in range(1, len(pairs)):
            var j = i
            while j > 0 and (pairs[j][0] < pairs[j - 1][0] or (pairs[j][0] == pairs[j - 1][0] and pairs[j][1] < pairs[j - 1][1])):
                pairs.swap_elements(j, j - 1)
                j -= 1
    var action = string(send[Id](response, "actionIdentifier"))
    if action and not action.value().startswith("com.apple.UNNotification"):
        var a = action.value()
        var text_cls = get_class("UNTextInputNotificationResponse")
        if text_cls != NIL and send[Bool](response, "isKindOfClass:", text_cls):
            var text = string(send[Id](response, "userText"))
            if text:
                pairs.append((INPUT + a, text.value()))
        pairs.append((ACTION, a))
    return Click(id^, pairs^)


def did_receive(this: Id, cmd: Int, center: Id, response: Id, done: Int) abi("C"):
    """Rust `mac::did_receive`: delivers the click, then runs the completion handler."""
    _ = this
    _ = cmd
    _ = center
    var pool = pool_push()
    var c = click(response)
    pool_pop(pool)
    deliver(c)
    as_fn[def(Int) thin abi("C") -> None](_invoke_of(done))(done)


def will_present(this: Id, cmd: Int, center: Id, notification: Id, done: Int) abi("C"):
    """Rust `mac::will_present`: list and banner, plus sound when the content has one."""
    _ = this
    _ = cmd
    _ = center
    var has_sound = False
    if notification != NIL:
        var request = send[Id](notification, "request")
        var content = send[Id](request, "content") if request != NIL else NIL
        var sound = send[Id](content, "sound") if content != NIL else NIL
        has_sound = sound != NIL
    var options = PRESENT_LIST_BANNER | PRESENT_SOUND if has_sound else PRESENT_LIST_BANNER
    as_fn[def(Int, Int) thin abi("C") -> None](_invoke_of(done))(done, options)


def _invoke_of(block: Int) -> Int:
    """The invoke function of any Clang block the caller passes (offset 16 of `Block_layout`)."""
    return peek[Int](block + 16)


def delegate_class() -> Class:
    """Rust `mac::delegate_class`: `RuneMacNotificationDelegate`, registered on first use."""
    comptime NAME = "RuneMacNotificationDelegate"
    var existing = objc_lookUpClass(NAME)
    if existing != NIL:
        return existing
    load_user_notifications()
    var builder = ClassBuilder.new(get_class("NSObject"), NAME)
    if not builder:
        return objc_lookUpClass(NAME)
    var b = builder.take()
    var p = objc_getProtocol("UNUserNotificationCenterDelegate")
    if p != NIL:
        _ = b.add_protocol(p)
    var dr: def(Int, Int, Int, Int, Int) thin abi("C") -> None = did_receive
    var wp: def(Int, Int, Int, Int, Int) thin abi("C") -> None = will_present
    _ = b.add_method("userNotificationCenter:didReceiveNotificationResponse:withCompletionHandler:", fn_addr(dr), "v@:@@@?")
    _ = b.add_method("userNotificationCenter:willPresentNotification:withCompletionHandler:", fn_addr(wp), "v@:@@@?")
    return b^.register()


# ---- Delivered notifications (mac/delivered.rs) -------------------------------------------------


def extract_delivered(notifications: Id) -> List[DeliveredNotification]:
    """Rust `extract_delivered`: id, thread group and title of each `UNNotification` in an array."""
    var out = List[DeliveredNotification]()
    if notifications == NIL:
        return out^
    var count = send[Int](notifications, "count")
    for i in range(count):
        var notif = send[Id](notifications, "objectAtIndex:", i)
        if notif == NIL:
            continue
        var request = send[Id](notif, "request")
        if request == NIL:
            continue
        var id = string(send[Id](request, "identifier")).or_else(String())
        var content = send[Id](request, "content")
        if content == NIL:
            out.append(DeliveredNotification(id^, None, String()))
            continue
        var title = string(send[Id](content, "title")).or_else(String())
        var group = string(send[Id](content, "threadIdentifier"))
        if group and group.value() == "":
            group = None
        out.append(DeliveredNotification(id^, group^, title^))
    return out^


def extract_pending_group_ids(requests: Id, group: String) -> List[String]:
    """Rust `extract_pending_group_ids`: ids of the requests whose thread identifier is `group`."""
    var ids = List[String]()
    if requests == NIL:
        return ids^
    var count = send[Int](requests, "count")
    for i in range(count):
        var request = send[Id](requests, "objectAtIndex:", i)
        if request == NIL:
            continue
        var content = send[Id](request, "content")
        if content == NIL:
            continue
        var thread = string(send[Id](content, "threadIdentifier"))
        if thread and thread.value() == group:
            var id = string(send[Id](request, "identifier"))
            if id and id.value() != "":
                ids.append(id.value())
    return ids^


def _delivered_invoke(block: Int, notifications: Id) abi("C"):
    var pool = pool_push()
    var list = extract_delivered(notifications)
    pool_pop(pool)
    if _take(block):
        try:
            as_fn[def(List[DeliveredNotification]) thin raises -> None](block_capture(block, _CB))(list)
        except:
            _panicked("a delivered-notifications callback")


def delivered_on(center: Id, cb: def(List[DeliveredNotification]) thin raises -> None):
    """Rust `delivered_on`: the delivered notifications' metadata, reported to `cb` once (an empty
    list at once for a nil center)."""
    if center == NIL:
        try:
            cb(List[DeliveredNotification]())
        except:
            _panicked("a delivered-notifications callback")
        return
    var f: def(Int, Int) thin abi("C") -> None = _delivered_invoke
    var done = RcBlock.new(fn_addr(f), [fn_addr(cb), 0])
    send_v(center, "getDeliveredNotificationsWithCompletionHandler:", done.as_ptr())
    _ = done.as_ptr()


def _group_of(block: Int) -> String:
    """The target group held in capture `_EXTRA` (a `malloc` NUL-terminated copy)."""
    return read_cstr(block_capture(block, _EXTRA))


def _dispose_group(block: Int) abi("C"):
    var p = block_capture(block, _EXTRA)
    if p != 0:
        free(p)
        set_block_capture(block, _EXTRA, 0)


def _remove_delivered_group_invoke(block: Int, notifications: Id) abi("C"):
    var target = _group_of(block)
    var pool = pool_push()
    var list = extract_delivered(notifications)
    pool_pop(pool)
    var ids = List[String]()
    for n in list:
        if n.group and n.group.value() == target and n.id != "":
            ids.append(n.id)
    if len(ids) > 0:
        try:
            as_fn[def(List[String]) thin raises -> None](block_capture(block, _CB))(ids)
        except:
            _panicked("a notification group removal callback")


def _remove_pending_group_invoke(block: Int, requests: Id) abi("C"):
    var target = _group_of(block)
    var pool = pool_push()
    var ids = extract_pending_group_ids(requests, target)
    pool_pop(pool)
    if len(ids) > 0:
        try:
            as_fn[def(List[String]) thin raises -> None](block_capture(block, _CB))(ids)
        except:
            _panicked("a notification group removal callback")


def _group_block(invoke: Int, group: String, remove_ids: def(List[String]) thin raises -> None) -> RcBlock:
    var bytes = group.as_bytes()
    var p = malloc(len(bytes) + 1)
    for i in range(len(bytes)):
        poke[UInt8](p + i, bytes[i])
    poke[UInt8](p + len(bytes), 0)
    var d: def(Int) thin abi("C") -> None = _dispose_group
    return RcBlock.new(invoke, [fn_addr(remove_ids), 0, p], fn_addr(d))


def remove_group_on(center: Id, group: String, remove_ids: def(List[String]) thin raises -> None):
    """Rust `remove_group_on`: passes the ids of the delivered notifications and pending requests
    whose thread identifier is `group` to `remove_ids`. Selectors the center lacks are skipped."""
    if center == NIL or group == "":
        return
    var has_delivered = responds_to_selector(center, "getDeliveredNotificationsWithCompletionHandler:")
    var has_pending = responds_to_selector(center, "getPendingNotificationRequestsWithCompletionHandler:")
    if has_delivered:
        var f: def(Int, Int) thin abi("C") -> None = _remove_delivered_group_invoke
        var done = _group_block(fn_addr(f), group, remove_ids)
        send_v(center, "getDeliveredNotificationsWithCompletionHandler:", done.as_ptr())
        _ = done.as_ptr()
    if has_pending:
        var f: def(Int, Int) thin abi("C") -> None = _remove_pending_group_invoke
        var done = _group_block(fn_addr(f), group, remove_ids)
        send_v(center, "getPendingNotificationRequestsWithCompletionHandler:", done.as_ptr())
        _ = done.as_ptr()
