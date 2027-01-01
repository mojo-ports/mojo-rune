# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Step 124.5 unit tests for the pure part of lib.mojo and model.mojo. Ported from tests.rs:
# - click_reads_user_info: ported.
# - notification_sound_defaults_false_and_can_opt_in: ported.
# - notification_group_and_urgency_defaults_and_builder_methods: ported.
# - apple_interruption_level_maps_all_urgency_variants: ported.
# - click_from_url_with_scheme_validates_before_adoption: ported (the non-Windows `click_from_url`
#   check is included).
# - pending_generations_*: covered by test_dispatch.mojo.
# - permission_* and un_authorization_status_*: covered by test_permission.mojo.
# - non_windows_set_click_retention_is_noop: ported.
# - register, adopt, set_badge, clear_badge, serve_activations, wait_activation: no-op paths
#   (see test_non_platform_identity_badge_and_activation_are_noops).
# - a_bare_test_binary_cannot_post: ported (available, post and remove on an unbundled process).
# - unavailable_process_returns_empty_delivered_and_ignores_remove_group: ported (unbundled path).
#   unavailable_process_reports_unavailable_permission is in test_permission.mojo.
# - the windows/macos tests: not ported. They call the platform APIs.
# - a_panicking_handler_*, a_handler_that_installs_*, and the permission/callback tests: not
#   ported. They need threads or callbacks across threads.
from std.os import abort
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_notify.model import *
from rune_notify.image import Dur
from rune_notify.lib import (
    adopt,
    available,
    clear_badge,
    click_from_url,
    click_from_url_with_scheme,
    delivered,
    post,
    register,
    remove,
    remove_group,
    serve_activations,
    set_badge,
    set_click_retention,
    wait_activation,
)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()


def test_non_windows_set_click_retention_is_noop() raises:
    assert_equal(set_click_retention(128), 0)


def test_non_platform_identity_badge_and_activation_are_noops() raises:
    # Not in tests.rs: covers the lib.rs no-op paths that this macOS port takes.
    var identity = Identity("com.example.app", "Example")
    register(identity)
    adopt(identity)
    assert_false(set_badge(5))
    assert_false(clear_badge())
    serve_activations("{00000000-0000-0000-0000-000000000000}")
    assert_false(wait_activation("{00000000-0000-0000-0000-000000000000}", Dur(1, 0)).__bool__())


def test_a_bare_test_binary_cannot_post() raises:
    # A test binary is not a .app bundle, so it never reaches UNUserNotificationCenter.
    assert_false(available())
    assert_false(post(Notification("n-1", "Response ready").body("Fix the build")))
    remove(["n-1"])


def _expect_no_delivered(list: List[DeliveredNotification]) -> None:
    if len(list) != 0:
        abort("expected an empty delivered list from an unbundled test process")


def test_unavailable_process_returns_empty_delivered_and_ignores_remove_group() raises:
    delivered(_expect_no_delivered)
    remove_group("chat-1")
    remove_group("")


def test_click_reads_user_info() raises:
    var info = List[Tuple[String, String]]()
    info.append(("session", "ses_1"))
    var click = Click("n-1", info^)
    assert_equal(click.get("session").value(), "ses_1")
    assert_false(click.get("server").__bool__())


def test_notification_sound_defaults_false_and_can_opt_in() raises:
    var silent = Notification("n-1", "Quiet")
    assert_false(silent._sound)
    var loud = Notification("n-1", "Quiet").sound(True)
    assert_true(loud._sound)
    assert_false(Notification("n-1", "Quiet").sound(True).sound(False)._sound)


def test_notification_group_and_urgency_defaults_and_builder_methods() raises:
    var default_note = Notification("n-1", "Hello")
    assert_false(default_note._group.__bool__())
    assert_equal(default_note._urgency, URGENCY_NORMAL)

    var grouped = Notification("n-1", "Hello").group("channel:builds").urgency(
        URGENCY_TIME_SENSITIVE
    )
    assert_equal(grouped._group.value(), "channel:builds")
    assert_equal(grouped._urgency, URGENCY_TIME_SENSITIVE)

    # An empty group string clears the group.
    var cleared = Notification("n-1", "Hello").group("channel:builds").group("").urgency(URGENCY_LOW)
    assert_false(cleared._group.__bool__())
    assert_equal(cleared._urgency, URGENCY_LOW)

    var critical = Notification("n-2", "Outage").urgency(URGENCY_CRITICAL)
    assert_equal(critical._urgency, URGENCY_CRITICAL)


def test_apple_interruption_level_maps_all_urgency_variants() raises:
    assert_equal(un_interruption_level(URGENCY_LOW), 0)
    assert_equal(un_interruption_level(URGENCY_NORMAL), 1)
    assert_equal(un_interruption_level(URGENCY_TIME_SENSITIVE), 2)
    assert_equal(un_interruption_level(URGENCY_CRITICAL), 3)


def test_click_from_url_with_scheme_validates_before_adoption() raises:
    var click = click_from_url_with_scheme(
        "opencode://notification/run-1?session=ses_1&server=sidecar", "opencode"
    ).value().copy()
    assert_equal(click.id, "run-1")
    assert_equal(click.get("session").value(), "ses_1")
    assert_equal(click.get("server").value(), "sidecar")

    var mixed = click_from_url_with_scheme("OpenCode://Notification/run-2/?k=v", "OPENCODE").value().copy()
    assert_equal(mixed.id, "run-2")
    assert_equal(mixed.get("k").value(), "v")

    var encoded = click_from_url_with_scheme("opencode://notification/run%201%3A2", "opencode").value().copy()
    assert_equal(encoded.id, "run 1:2")

    var bad_schemes = List[String]()
    bad_schemes.append("")
    bad_schemes.append("   ")
    bad_schemes.append(" opencode")
    bad_schemes.append("opencode ")
    bad_schemes.append("open code")
    bad_schemes.append("open\tcode")
    bad_schemes.append("a")
    bad_schemes.append("1bad")
    for i in range(len(bad_schemes)):
        assert_false(
            click_from_url_with_scheme("opencode://notification/1", bad_schemes[i]).__bool__()
        )

    var disallowed = List[String]()
    disallowed.append("http")
    disallowed.append("https")
    disallowed.append("HTTPS")
    disallowed.append("file")
    disallowed.append("javascript")
    disallowed.append("data")
    disallowed.append("mailto")
    for i in range(len(disallowed)):
        var url = disallowed[i] + "://notification/1"
        assert_false(click_from_url_with_scheme(url, "opencode").__bool__())
        assert_false(click_from_url_with_scheme(url, disallowed[i]).__bool__())

    var bad_urls = List[String]()
    bad_urls.append("evil://notification/1")
    bad_urls.append("opencode://other/1")
    bad_urls.append("opencode://notification")
    bad_urls.append("opencode://notification/")
    bad_urls.append("opencode://notification/?k=v")
    bad_urls.append("opencode://notification/a/b")
    bad_urls.append("opencode://notification//1")
    bad_urls.append("opencode://notification/1//")
    bad_urls.append("opencode://notification/.")
    bad_urls.append("opencode://notification/..")
    bad_urls.append("opencode://notification/%2e%2e")
    bad_urls.append("opencode://notification/a%2fb")
    bad_urls.append("opencode://notification/a%2Fb")
    bad_urls.append("opencode://notification/a\\b")
    bad_urls.append("opencode://notification/a%5cb")
    bad_urls.append("opencode://notification/1#frag")
    bad_urls.append("opencode://notification/1?k=v#frag")
    bad_urls.append("opencode://notification/1\x00")
    bad_urls.append("opencode://notification/1%00")
    bad_urls.append("opencode://notification/1%0a")
    for i in range(len(bad_urls)):
        assert_false(click_from_url_with_scheme(bad_urls[i], "opencode").__bool__())

    # Not Windows: a click never arrives as a link.
    assert_false(click_from_url("opencode://notification/1").__bool__())
