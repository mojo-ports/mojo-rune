# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Step 124.6 unit tests for mac/mod.mojo, from tests.rs and mac/tests.rs (macOS):
# - macos_auth_options_include_sound_only_when_requested (tests.rs): ported.
# - configure_content_sets_thread_identifier_and_interruption_level (mac/tests.rs): ported.
# - a_click_reaches_the_handler_and_completes (tests.rs): ported. `set_handler` stands in for
#   `on_click` (not ported; on_click is set_handler plus draining buffered clicks, none here).
# - authorization_requests_alert_and_badge_without_sound (tests.rs): ported.
# - macos_permission_reads_authorization_status_from_center (tests.rs): ported.
# - macos_request_permission_requests_alert_and_badge_and_maps_result (tests.rs): ported.
# - delivered_on_and_remove_group_on_read_metadata_and_filter_group (mac/tests.rs): ported.
# Rust statics and channels become one Global test state; the stand-in centers call their
# completion blocks synchronously, as upstream, so the callbacks have run when the call returns.
# - post_on_skips_add_when_cancelled_or_superseded_before_auth_completes: ported (the fake center
#   completes synchronously, as upstream).
# - panicking_completion_callbacks_do_not_unwind_across_objc_blocks: ported. A Rust panic in a
#   callback is a Mojo raise. Upstream's center wraps `done.call` in catch_unwind and sets UNWOUND
#   when a panic comes out; here the block invoke is `abi("C")` (it cannot raise), so the check is
#   that control comes back to the center after `done` (UNWOUND is set before the call and
#   cleared after it) and that the callback did run and raise. Port addition: the pending-posts
#   lock is free again after the raising `add`.
# - post_on_and_remove_on_serialize_under_pending_posts_lock: ported with rune_thread: the remover
#   is a `spawn_job` thread, `sync_channel::<()>(1)` is `Signal`, the Rust `Mutex<Option<_>>` slots
#   are flags under the events Mutex, `thread::sleep` is `sleep_ns`.
from std.memory import ArcPointer
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_port_rt.dyn_fn import RcDynFn1Raises, DynFn1Raises
from rune_thread.global_state import Global
from rune_thread.job import spawn_job
from rune_thread.key import sleep_ns
from rune_thread.signal import Signal
from rune_thread.sync import Mutex
from rune_notify.dispatch import set_handler
from rune_notify.mac import (
    auth_options, configure_content, AUTH_OPTIONS, AUTH_SOUND, PENDING_POSTS, load_user_notifications,
    delegate_class, delivered_on, dictionary, ns, permission_on, post_on, remove_group_on, remove_on,
    request_authorization, request_permission_on,
)
from rune_notify.model import Click, DeliveredNotification, Notification, URGENCY_TIME_SENSITIVE, un_interruption_level
from rune_notify.permission import (
    PERMISSION_ALLOWED, PERMISSION_DENIED, PERMISSION_NOT_DETERMINED, PERMISSION_PROVISIONAL,
    PERMISSION_UNAVAILABLE, PermissionOptions,
)
from rune_objc.block import RcBlock
from rune_objc.class_builder import ClassBuilder, register_once
from rune_objc.runtime.dispatch import send, send_v
from rune_objc.runtime.mod import (
    NIL, Class, Id, as_fn, fn_addr, free, get_class, malloc, ns_string_value, objc_lookUpClass, peek,
    poke, pool_pop, pool_push, release, responds_to_selector,
)


struct _State(Defaultable, Movable):
    """Upstream's per-test statics (`SEEN`, `STATUS`, `PASS_NULL`, `GRANT`, `REMOVED`) and the
    values their channels carry."""

    var seen_options: Int
    var grant: Bool
    var status: Int
    var pass_null: Bool
    var completed: Bool
    var permissions: List[Int]
    var delivered: List[List[DeliveredNotification]]
    var removed: List[String]
    var race_mode: Int
    var add_called: Bool
    # panicking_completion_callbacks_do_not_unwind_across_objc_blocks
    var unwound: Bool
    var callback_raised: Int
    # post_on_and_remove_on_serialize_under_pending_posts_lock: `events` and the five slot flags
    # are guarded by `lock` (Rust EVENTS and the `Mutex<Option<Sender/Receiver>>` statics).
    var lock: Mutex
    var events: List[String]
    var add_entered_tx: Bool
    var remove_starting_rx: Bool
    var auth_started_tx: Bool
    var auth_gate_rx: Bool
    var remove_entered_tx: Bool
    var hold_remove_pending: Bool
    var add_entered: Signal
    var remove_starting: Signal
    var auth_started: Signal
    var remove_entered: Signal

    def __init__(out self):
        self.seen_options = 0
        self.grant = False
        self.status = 0
        self.pass_null = False
        self.completed = False
        self.permissions = List[Int]()
        self.delivered = List[List[DeliveredNotification]]()
        self.removed = List[String]()
        self.race_mode = 0
        self.add_called = False
        self.unwound = False
        self.callback_raised = 0
        self.lock = Mutex()
        self.events = List[String]()
        self.add_entered_tx = False
        self.remove_starting_rx = False
        self.auth_started_tx = False
        self.auth_gate_rx = False
        self.remove_entered_tx = False
        self.hold_remove_pending = False
        self.add_entered = Signal()
        self.remove_starting = Signal()
        self.auth_started = Signal()
        self.remove_entered = Signal()


comptime _S = Global["rune_notify.tests.test_mac", _State]


def _call_block_v(block: Int):
    as_fn[def(Int) thin abi("C") -> None](peek[Int](block + 16))(block)


def _call_block_id(block: Int, a: Id):
    as_fn[def(Int, Int) thin abi("C") -> None](peek[Int](block + 16))(block, a)


def _call_block_bool_id(block: Int, a: Bool, b: Id):
    as_fn[def(Int, Bool, Int) thin abi("C") -> None](peek[Int](block + 16))(block, a, b)


def _class(name: String, configure: def(mut ClassBuilder) thin -> None) -> Class:
    return register_once(get_class("NSObject"), name, configure)


def _new(cls: Class) -> Id:
    return send[Id](cls, "new")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()


def test_macos_auth_options_include_sound_only_when_requested() raises:
    comptime UN_AUTH_BADGE: Int = 1 << 0
    comptime UN_AUTH_SOUND: Int = 1 << 1
    comptime UN_AUTH_ALERT: Int = 1 << 2
    assert_equal(auth_options(False), UN_AUTH_BADGE | UN_AUTH_ALERT)
    assert_equal(auth_options(True), UN_AUTH_BADGE | UN_AUTH_ALERT | UN_AUTH_SOUND)
    assert_equal(AUTH_OPTIONS | AUTH_SOUND, auth_options(True))


def test_configure_content_sets_thread_identifier_and_interruption_level() raises:
    load_user_notifications()
    var note = Notification("n-grp", "Build ready").body("All green").group("repo:rune").urgency(URGENCY_TIME_SENSITIVE)
    var pool = pool_push()
    var content = send[Id](send[Id](get_class("UNMutableNotificationContent"), "alloc"), "init")
    assert_true(content != NIL)
    configure_content(content, note)
    assert_equal(ns_string_value(send[Id](content, "title")).value(), "Build ready")
    assert_equal(ns_string_value(send[Id](content, "body")).value(), "All green")
    assert_equal(ns_string_value(send[Id](content, "threadIdentifier")).value(), "repo:rune")
    if responds_to_selector(content, "interruptionLevel"):
        assert_equal(send[Int](content, "interruptionLevel"), un_interruption_level(URGENCY_TIME_SENSITIVE))
    pool_pop(pool)


# ---- a_click_reaches_the_handler_and_completes --------------------------------------------------


def _resp_this(this: Int, _cmd: Int) abi("C") -> Int:
    return this


def _resp_identifier(this: Int, _cmd: Int) abi("C") -> Int:
    return ns("n-7")


def _resp_user_info(this: Int, _cmd: Int) abi("C") -> Int:
    var info = List[Tuple[String, String]]()
    info.append(("session", "ses_7"))
    info.append(("server", "http://127.0.0.1:4096"))
    return dictionary(info)


def _resp_action_identifier(this: Int, _cmd: Int) abi("C") -> Int:
    return ns("com.apple.UNNotificationDefaultActionIdentifier")


def _configure_fake_response(mut b: ClassBuilder):
    var this_f: def(Int, Int) thin abi("C") -> Int = _resp_this
    var id_f: def(Int, Int) thin abi("C") -> Int = _resp_identifier
    var info_f: def(Int, Int) thin abi("C") -> Int = _resp_user_info
    var action_f: def(Int, Int) thin abi("C") -> Int = _resp_action_identifier
    _ = b.add_method("notification", fn_addr(this_f), "@@:")
    _ = b.add_method("request", fn_addr(this_f), "@@:")
    _ = b.add_method("content", fn_addr(this_f), "@@:")
    _ = b.add_method("identifier", fn_addr(id_f), "@@:")
    _ = b.add_method("userInfo", fn_addr(info_f), "@@:")
    _ = b.add_method("actionIdentifier", fn_addr(action_f), "@@:")


def _click_done(block: Int) abi("C"):
    _S.get()[].completed = True


def test_a_click_reaches_the_handler_and_completes() raises:
    var fake = _class("RuneMacFakeResponse", _configure_fake_response)
    var got = ArcPointer[List[Click]](List[Click]())

    def sink(c: Click) raises {var got} -> None:
        got[].append(c.copy())

    set_handler(RcDynFn1Raises[Click, NoneType](DynFn1Raises[Click, NoneType](sink^)))
    _S.get()[].completed = False
    var f: def(Int) thin abi("C") -> None = _click_done
    var done = RcBlock.new(fn_addr(f))
    var pool = pool_push()
    var response = _new(fake)
    var delegate = _new(delegate_class())
    send_v(
        delegate,
        "userNotificationCenter:didReceiveNotificationResponse:withCompletionHandler:",
        NIL,
        response,
        done.as_ptr(),
    )
    release(response)
    release(delegate)
    pool_pop(pool)
    set_handler(None)

    assert_equal(len(got[]), 1)
    assert_equal(got[][0].id, "n-7")
    assert_equal(got[][0].get("session").value(), "ses_7")
    assert_equal(len(got[][0].info), 2)
    assert_true(_S.get()[].completed, "the completion handler runs")


# ---- post_on_skips_add_when_cancelled_or_superseded_before_auth_completes ------------------------


def _request_auth_race(this: Int, _cmd: Int, options: Int, done: Int) abi("C"):
    var mode = _S.get()[].race_mode
    PENDING_POSTS.get()[].lock.lock()
    if mode == 1:
        PENDING_POSTS.get()[].generations.remove("n-race")
    elif mode == 2:
        _ = PENDING_POSTS.get()[].generations.post("n-race")
    PENDING_POSTS.get()[].lock.unlock()
    _call_block_bool_id(done, True, NIL)


def _configure_race_center(mut b: ClassBuilder):
    var f: def(Int, Int, Int, Int) thin abi("C") -> None = _request_auth_race
    _ = b.add_method("requestAuthorizationWithOptions:completionHandler:", fn_addr(f), "v@:Q@?")


def _record_add(n: Notification):
    _S.get()[].add_called = True


def test_post_on_skips_add_when_cancelled_or_superseded_before_auth_completes() raises:
    var race = _class("RuneMacRaceCompletionCenter", _configure_race_center)
    var pool = pool_push()
    var center = _new(race)

    _S.get()[].race_mode = 0
    _S.get()[].add_called = False
    post_on(center, Notification("n-race", "Deliver"), _record_add)
    assert_true(_S.get()[].add_called, "uncancelled post must invoke add")

    _S.get()[].race_mode = 1
    _S.get()[].add_called = False
    post_on(center, Notification("n-race", "Cancelled"), _record_add)
    assert_false(_S.get()[].add_called, "cancelled post must not invoke add")

    _S.get()[].race_mode = 2
    _S.get()[].add_called = False
    post_on(center, Notification("n-race", "Superseded"), _record_add)
    assert_false(_S.get()[].add_called, "superseded post must not invoke add")

    release(center)
    pool_pop(pool)
    PENDING_POSTS.get()[].generations.remove("n-race")
    assert_equal(PENDING_POSTS.get()[].generations.len(), 0)


# ---- authorization_requests_alert_and_badge_without_sound ---------------------------------------


def _request_auth(this: Int, _cmd: Int, options: Int, done: Int) abi("C"):
    _S.get()[].seen_options = options
    _call_block_bool_id(done, False, NIL)


def _configure_fake_center(mut b: ClassBuilder):
    var f: def(Int, Int, Int, Int) thin abi("C") -> None = _request_auth
    _ = b.add_method("requestAuthorizationWithOptions:completionHandler:", fn_addr(f), "v@:Q@?")


def _auth_done(block: Int, granted: Bool, error: Int) abi("C"):
    _S.get()[].completed = True


def test_authorization_requests_alert_and_badge_without_sound() raises:
    var fake = _class("RuneMacFakeCenter", _configure_fake_center)
    _S.get()[].seen_options = 0
    _S.get()[].completed = False
    var f: def(Int, Bool, Int) thin abi("C") -> None = _auth_done
    var done = RcBlock.new(fn_addr(f))
    var pool = pool_push()
    var center = _new(fake)
    request_authorization(center, done.as_ptr())
    release(center)
    pool_pop(pool)

    comptime UN_AUTH_BADGE: Int = 1 << 0
    comptime UN_AUTH_SOUND: Int = 1 << 1
    comptime UN_AUTH_ALERT: Int = 1 << 2
    var options = _S.get()[].seen_options
    assert_true(_S.get()[].completed, "the completion handler runs")
    assert_true(options & UN_AUTH_BADGE != 0, "must request UNAuthorizationOptionBadge so Dock badges stay visible")
    assert_true(options & UN_AUTH_ALERT != 0, "must request UNAuthorizationOptionAlert for banners")
    assert_equal(options & UN_AUTH_SOUND, 0, "must stay silent and omit UNAuthorizationOptionSound")
    assert_equal(options, UN_AUTH_BADGE | UN_AUTH_ALERT)


# ---- macos_permission_reads_authorization_status_from_center ------------------------------------


def _authorization_status(this: Int, _cmd: Int) abi("C") -> Int:
    return _S.get()[].status


def _configure_fake_settings(mut b: ClassBuilder):
    var f: def(Int, Int) thin abi("C") -> Int = _authorization_status
    _ = b.add_method("authorizationStatus", fn_addr(f), "q@:")


def _get_settings(this: Int, _cmd: Int, done: Int) abi("C"):
    if _S.get()[].pass_null:
        _call_block_id(done, NIL)
        return
    var settings = _new(objc_lookUpClass("RuneMacFakeNotificationSettings"))
    _call_block_id(done, settings)
    release(settings)


def _configure_fake_settings_center(mut b: ClassBuilder):
    var f: def(Int, Int, Int) thin abi("C") -> None = _get_settings
    _ = b.add_method("getNotificationSettingsWithCompletionHandler:", fn_addr(f), "v@:@?")


def _record_permission(p: Int):
    _S.get()[].permissions.append(p)


def test_macos_permission_reads_authorization_status_from_center() raises:
    _ = _class("RuneMacFakeNotificationSettings", _configure_fake_settings)
    var center_cls = _class("RuneMacFakeSettingsCenter", _configure_fake_settings_center)
    var cases = List[Tuple[Int, Bool, Int]]()
    cases.append((0, False, PERMISSION_NOT_DETERMINED))
    cases.append((1, False, PERMISSION_DENIED))
    cases.append((2, False, PERMISSION_ALLOWED))
    cases.append((3, False, PERMISSION_PROVISIONAL))
    cases.append((4, False, PERMISSION_ALLOWED))
    cases.append((0, True, PERMISSION_UNAVAILABLE))
    for c in cases:
        _S.get()[].status = c[0]
        _S.get()[].pass_null = c[1]
        _S.get()[].permissions.clear()
        var pool = pool_push()
        var center = _new(center_cls)
        permission_on(center, _record_permission)
        release(center)
        pool_pop(pool)
        assert_equal(len(_S.get()[].permissions), 1)
        assert_equal(_S.get()[].permissions[0], c[2])


# ---- macos_request_permission_requests_alert_and_badge_and_maps_result --------------------------


def _request_auth_grant(this: Int, _cmd: Int, options: Int, done: Int) abi("C"):
    _S.get()[].seen_options = options
    _call_block_bool_id(done, _S.get()[].grant, NIL)


def _configure_fake_request_center(mut b: ClassBuilder):
    var f: def(Int, Int, Int, Int) thin abi("C") -> None = _request_auth_grant
    _ = b.add_method("requestAuthorizationWithOptions:completionHandler:", fn_addr(f), "v@:Q@?")


def test_macos_request_permission_requests_alert_and_badge_and_maps_result() raises:
    var center_cls = _class("RuneMacFakeRequestPermCenter", _configure_fake_request_center)
    var cases = List[Tuple[PermissionOptions, Int]]()
    cases.append((PermissionOptions(), (1 << 0) | (1 << 2)))
    cases.append((PermissionOptions().sound(True), (1 << 0) | (1 << 1) | (1 << 2)))
    var grants = List[Tuple[Bool, Int]]()
    grants.append((True, PERMISSION_ALLOWED))
    grants.append((False, PERMISSION_DENIED))
    for c in cases:
        var opts = c[0]
        for g in grants:
            _S.get()[].seen_options = 0
            _S.get()[].grant = g[0]
            _S.get()[].permissions.clear()
            var pool = pool_push()
            var center = _new(center_cls)
            request_permission_on(center, opts, _record_permission)
            release(center)
            pool_pop(pool)
            assert_equal(len(_S.get()[].permissions), 1)
            assert_equal(_S.get()[].permissions[0], g[1])
            assert_equal(_S.get()[].seen_options, c[1])
            assert_equal(_S.get()[].seen_options, auth_options(opts.has_sound()))


# ---- delivered_on_and_remove_group_on_read_metadata_and_filter_group ----------------------------


def _item_a_id(this: Int, _cmd: Int) abi("C") -> Int:
    return ns("n-1")


def _item_a_title(this: Int, _cmd: Int) abi("C") -> Int:
    return ns("First")


def _item_a_thread(this: Int, _cmd: Int) abi("C") -> Int:
    return ns("team-a")


def _item_b_id(this: Int, _cmd: Int) abi("C") -> Int:
    return ns("n-2")


def _item_b_title(this: Int, _cmd: Int) abi("C") -> Int:
    return ns("Second")


def _item_b_thread(this: Int, _cmd: Int) abi("C") -> Int:
    return ns("")


def _add_item_getters(mut b: ClassBuilder, id_f: Int, title_f: Int, thread_f: Int):
    var this_f: def(Int, Int) thin abi("C") -> Int = _resp_this
    _ = b.add_method("request", fn_addr(this_f), "@@:")
    _ = b.add_method("content", fn_addr(this_f), "@@:")
    _ = b.add_method("identifier", id_f, "@@:")
    _ = b.add_method("title", title_f, "@@:")
    _ = b.add_method("threadIdentifier", thread_f, "@@:")


def _configure_item_a(mut b: ClassBuilder):
    var i: def(Int, Int) thin abi("C") -> Int = _item_a_id
    var t: def(Int, Int) thin abi("C") -> Int = _item_a_title
    var g: def(Int, Int) thin abi("C") -> Int = _item_a_thread
    _add_item_getters(b, fn_addr(i), fn_addr(t), fn_addr(g))


def _configure_item_b(mut b: ClassBuilder):
    var i: def(Int, Int) thin abi("C") -> Int = _item_b_id
    var t: def(Int, Int) thin abi("C") -> Int = _item_b_title
    var g: def(Int, Int) thin abi("C") -> Int = _item_b_thread
    _add_item_getters(b, fn_addr(i), fn_addr(t), fn_addr(g))


def _get_delivered(this: Int, _cmd: Int, done: Int) abi("C"):
    var cls_a = _class("RuneMacDeliveredItemA", _configure_item_a)
    var cls_b = _class("RuneMacDeliveredItemB", _configure_item_b)
    var pool = pool_push()
    var a = _new(cls_a)
    var b = _new(cls_b)
    var items = malloc(16)
    poke[Int](items, a)
    poke[Int](items + 8, b)
    var array = send[Id](get_class("NSArray"), "arrayWithObjects:count:", items, 2)
    free(items)
    _call_block_id(done, array)
    release(a)
    release(b)
    pool_pop(pool)


def _configure_delivered_center(mut b: ClassBuilder):
    var f: def(Int, Int, Int) thin abi("C") -> None = _get_delivered
    _ = b.add_method("getDeliveredNotificationsWithCompletionHandler:", fn_addr(f), "v@:@?")


def _record_delivered(list: List[DeliveredNotification]):
    _S.get()[].delivered.append(list.copy())


def _record_remove(ids: List[String]):
    for id in ids:
        _S.get()[].removed.append(id)


def test_delivered_on_and_remove_group_on_read_metadata_and_filter_group() raises:
    var center_cls = _class("RuneMacDeliveredCenter", _configure_delivered_center)
    _S.get()[].delivered.clear()
    var pool = pool_push()
    var center = _new(center_cls)
    delivered_on(center, _record_delivered)
    release(center)
    pool_pop(pool)
    assert_equal(len(_S.get()[].delivered), 1)
    var list = _S.get()[].delivered[0].copy()
    assert_equal(len(list), 2)
    assert_equal(list[0].id, "n-1")
    assert_equal(list[0].group.value(), "team-a")
    assert_equal(list[0].title, "First")
    assert_equal(list[1].id, "n-2")
    assert_false(Bool(list[1].group))
    assert_equal(list[1].title, "Second")

    _S.get()[].removed.clear()
    pool = pool_push()
    center = _new(center_cls)
    remove_group_on(center, "team-a", _record_remove)
    release(center)
    pool_pop(pool)
    assert_equal(len(_S.get()[].removed), 1)
    assert_equal(_S.get()[].removed[0], "n-1")


# ---- panicking_completion_callbacks_do_not_unwind_across_objc_blocks ----------------------------


def _get_settings_catching(this: Int, _cmd: Int, done: Int) abi("C"):
    # Rust: `catch_unwind(|| done.call(..))` and UNWOUND on Err. A raise cannot leave `done` (an
    # abi("C") invoke), so reaching the line after the call is the "did not unwind" evidence.
    _S.get()[].unwound = True
    _call_block_id(done, NIL)
    _S.get()[].unwound = False


def _request_auth_catching(this: Int, _cmd: Int, options: Int, done: Int) abi("C"):
    _S.get()[].unwound = True
    _call_block_bool_id(done, True, NIL)
    _S.get()[].unwound = False


def _configure_panic_center(mut b: ClassBuilder):
    var g: def(Int, Int, Int) thin abi("C") -> None = _get_settings_catching
    var r: def(Int, Int, Int, Int) thin abi("C") -> None = _request_auth_catching
    _ = b.add_method("getNotificationSettingsWithCompletionHandler:", fn_addr(g), "v@:@?")
    _ = b.add_method("requestAuthorizationWithOptions:completionHandler:", fn_addr(r), "v@:Q@?")


def _panic_permission(p: Int) raises:
    _S.get()[].callback_raised += 1
    raise Error("permission callback panic")


def _panic_request_permission(p: Int) raises:
    _S.get()[].callback_raised += 1
    raise Error("request_permission callback panic")


def _panic_add(n: Notification) raises:
    _S.get()[].callback_raised += 1
    raise Error("post add callback panic")


def test_panicking_completion_callbacks_do_not_unwind_across_objc_blocks() raises:
    var cls = _class("RuneMacPanicCompletionCenter", _configure_panic_center)
    _S.get()[].unwound = False
    _S.get()[].callback_raised = 0
    var pool = pool_push()
    var center = _new(cls)
    permission_on(center, _panic_permission)
    release(center)
    pool_pop(pool)
    assert_false(_S.get()[].unwound, "permission_on completion block unwound across ObjC FFI boundary")
    assert_equal(_S.get()[].callback_raised, 1)

    var opts = List[PermissionOptions]()
    opts.append(PermissionOptions())
    opts.append(PermissionOptions().sound(True))
    for o in opts:
        _S.get()[].unwound = False
        var before = _S.get()[].callback_raised
        pool = pool_push()
        center = _new(cls)
        request_permission_on(center, o, _panic_request_permission)
        release(center)
        pool_pop(pool)
        assert_false(_S.get()[].unwound, "request_permission_on completion block unwound across ObjC FFI boundary")
        assert_equal(_S.get()[].callback_raised, before + 1)

    _S.get()[].unwound = False
    var before = _S.get()[].callback_raised
    pool = pool_push()
    center = _new(cls)
    post_on(center, Notification("n-panic", "Title"), _panic_add)
    release(center)
    pool_pop(pool)
    assert_false(_S.get()[].unwound, "post completion block unwound across ObjC FFI boundary")
    assert_equal(_S.get()[].callback_raised, before + 1)
    # Port addition: the raise in `add` released pending_posts (Rust drops the guard in `caught`).
    assert_true(PENDING_POSTS.get()[].lock.try_lock(), "pending_posts must be unlocked after a raising add")
    PENDING_POSTS.get()[].lock.unlock()


# ---- post_on_and_remove_on_serialize_under_pending_posts_lock ----------------------------------

comptime _SLOT_ADD_ENTERED_TX = 0
comptime _SLOT_REMOVE_STARTING_RX = 1
comptime _SLOT_AUTH_STARTED_TX = 2
comptime _SLOT_AUTH_GATE_RX = 3
comptime _SLOT_REMOVE_ENTERED_TX = 4
comptime _FIVE_S: Int = 5_000_000_000
comptime _25_MS: Int = 25_000_000


def _record(event: String):
    var s = _S.get()
    s[].lock.lock()
    s[].events.append(event)
    s[].lock.unlock()


def _take_slot(slot: Int) -> Bool:
    """Rust `take(&SLOT).is_some()`: true once after the slot was armed."""
    var s = _S.get()
    s[].lock.lock()
    var armed: Bool
    if slot == _SLOT_ADD_ENTERED_TX:
        armed = s[].add_entered_tx
        s[].add_entered_tx = False
    elif slot == _SLOT_REMOVE_STARTING_RX:
        armed = s[].remove_starting_rx
        s[].remove_starting_rx = False
    elif slot == _SLOT_AUTH_STARTED_TX:
        armed = s[].auth_started_tx
        s[].auth_started_tx = False
    elif slot == _SLOT_AUTH_GATE_RX:
        armed = s[].auth_gate_rx
        s[].auth_gate_rx = False
    else:
        armed = s[].remove_entered_tx
        s[].remove_entered_tx = False
    s[].lock.unlock()
    return armed


def _take_events() -> List[String]:
    var s = _S.get()
    s[].lock.lock()
    var out = s[].events.copy()
    s[].events.clear()
    s[].lock.unlock()
    return out^


def _request_auth_serialize(this: Int, _cmd: Int, options: Int, done: Int) abi("C"):
    if _take_slot(_SLOT_AUTH_STARTED_TX):
        _S.get()[].auth_started.send()
    if _take_slot(_SLOT_AUTH_GATE_RX):
        if not _S.get()[].remove_entered.recv_timeout(_FIVE_S):
            _record("remove_on must enter center removal")
    _call_block_bool_id(done, True, NIL)


def _remove_pending_serialize(this: Int, _cmd: Int, ids: Int) abi("C"):
    _record("remove_pending")
    if _take_slot(_SLOT_REMOVE_ENTERED_TX):
        _S.get()[].remove_entered.send()
    if _S.get()[].hold_remove_pending:
        sleep_ns(_25_MS)


def _remove_delivered_serialize(this: Int, _cmd: Int, ids: Int) abi("C"):
    _record("remove_delivered")


def _slow_add(n: Notification) raises:
    _record("add_enter")
    if _take_slot(_SLOT_ADD_ENTERED_TX):
        _S.get()[].add_entered.send()
    if _take_slot(_SLOT_REMOVE_STARTING_RX):
        if not _S.get()[].remove_starting.recv_timeout(_FIVE_S):
            raise Error("remover thread must start racing")
    sleep_ns(_25_MS)
    _record("add_exit")


def _configure_serialize_center(mut b: ClassBuilder):
    var a: def(Int, Int, Int, Int) thin abi("C") -> None = _request_auth_serialize
    var p: def(Int, Int, Int) thin abi("C") -> None = _remove_pending_serialize
    var d: def(Int, Int, Int) thin abi("C") -> None = _remove_delivered_serialize
    _ = b.add_method("requestAuthorizationWithOptions:completionHandler:", fn_addr(a), "v@:Q@?")
    _ = b.add_method("removePendingNotificationRequestsWithIdentifiers:", fn_addr(p), "v@:@")
    _ = b.add_method("removeDeliveredNotificationsWithIdentifiers:", fn_addr(d), "v@:@")


def _run_post(cls: Class, id: String, title: String):
    var pool = pool_push()
    var c = _new(cls)
    post_on(c, Notification(id, title), _slow_add)
    release(c)
    pool_pop(pool)


def _run_remove(cls: Class, id: String):
    var pool = pool_push()
    var c = _new(cls)
    remove_on(c, [id])
    release(c)
    pool_pop(pool)


def _arm(add_entered: Bool, remove_starting: Bool, auth_started: Bool, auth_gate: Bool, remove_entered: Bool):
    var s = _S.get()
    s[].lock.lock()
    s[].add_entered_tx = add_entered
    s[].remove_starting_rx = remove_starting
    s[].auth_started_tx = auth_started
    s[].auth_gate_rx = auth_gate
    s[].remove_entered_tx = remove_entered
    s[].lock.unlock()


def test_post_on_and_remove_on_serialize_under_pending_posts_lock() raises:
    var cls = _class("RuneMacSerializeCenter", _configure_serialize_center)
    _ = PENDING_POSTS.get()  # first touch on the main thread (Global rule G1)

    # Case 1: `remove_on` races with an in-progress `add_fn`; it must linearize strictly AFTER it.
    _ = _take_events()
    _S.get()[].hold_remove_pending = False
    _S.get()[].add_entered = Signal()
    _S.get()[].remove_starting = Signal()
    _arm(True, True, False, False, False)

    def remover1() raises {var cls} -> Int:
        if not _S.get()[].add_entered.recv_timeout(_FIVE_S):
            raise Error("post_on must enter add_fn")
        _S.get()[].remove_starting.send()
        _run_remove(cls, "n-serialize-race")
        return 0

    var h1 = spawn_job(remover1)
    _run_post(cls, "n-serialize-race", "In-progress")
    var r1 = h1^.join()
    assert_true(r1.ok, "remover thread must not panic: " + r1.error)
    var ev1 = _take_events()
    assert_equal(len(ev1), 4, "remove_on must linearize strictly after an in-progress add_fn finishes")
    assert_equal(ev1[0], "add_enter")
    assert_equal(ev1[1], "add_exit")
    assert_equal(ev1[2], "remove_pending")
    assert_equal(ev1[3], "remove_delivered")

    # Case 2: `remove_on` wins `pending_posts` first; `post_on` must wait and cancel before `add_fn`.
    _S.get()[].hold_remove_pending = True
    _S.get()[].auth_started = Signal()
    _S.get()[].remove_entered = Signal()
    _arm(False, False, True, True, True)

    def remover2() raises {var cls} -> Int:
        if not _S.get()[].auth_started.recv_timeout(_FIVE_S):
            raise Error("post_on must start auth")
        _run_remove(cls, "n-serialize-cancel")
        return 0

    var h2 = spawn_job(remover2)
    _run_post(cls, "n-serialize-cancel", "Cancelled")
    var r2 = h2^.join()
    assert_true(r2.ok, "remover thread must not panic: " + r2.error)
    var ev2 = _take_events()
    assert_equal(len(ev2), 2, "remove_on winning pending_posts must cancel post_on before add_fn starts")
    assert_equal(ev2[0], "remove_pending")
    assert_equal(ev2[1], "remove_delivered")
    _S.get()[].hold_remove_pending = False
