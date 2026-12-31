# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/open_url.rs (queueing,
# inline tests) and crates/rune/src/open_url/tests.rs (queueing tests without the frame runtime),
# copyright (c) 2026 Anomaly, MIT License.
"""Tests for the link queue of rune_shell (step 121.2): the `Tx::open_url*` queueing as free
functions, per-method flags, delivery of each result once, refused links, and the redacted `Link`
debug line. No link is opened: `open_queued` runs with a test opener, so no window server is needed.
The upstream tests that need the frame runtime or the erased `StateAccess` are not ported."""

from std.memory import ArcPointer
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_shell.open_url.mod import (
    Link,
    Opened,
    OPEN_URL_EMPTY,
    OPEN_URL_INVALID,
    OPEN_URL_UNSUPPORTED_SCHEME,
    OpenOutcome,
    OpenUrlError,
    OpenUrlQueue,
    check_same_tab,
    open_queued,
    queue_open_in_app_browser,
    queue_open_url,
    queue_open_url_redacted,
    queue_open_url_redacted_then,
    queue_open_url_same_tab,
    queue_open_url_same_tab_redacted,
    queue_open_url_same_tab_redacted_then,
    queue_open_url_same_tab_then,
    queue_open_url_then,
)


def _noop(o: OpenOutcome) -> None:
    pass


def _has_callback(link: Link) -> Bool:
    if link.opened:
        return True
    return False


def _blocked_except_a(link: Link) -> OpenOutcome:
    # Test opener (upstream `open_urls_with`): the first link opens, every other one is blocked.
    if link.url == "https://example.com/a":
        return OpenOutcome(True, OpenUrlError(OPEN_URL_EMPTY, String()))
    return OpenOutcome(False, OpenUrlError(3, "blocked"))


def _label(name: String, o: OpenOutcome) -> String:
    if o.ok:
        return name + ":ok"
    return name + ":" + o.error.text


def test_check_same_tab_refuses_relative_links_on_native() raises:
    var checked = check_same_tab("/notes/42")
    assert_false(checked.ok)
    assert_equal(checked.error.kind, OPEN_URL_INVALID)
    assert_true(check_same_tab("https://example.com/here").ok)


def test_queue_flags_per_method() raises:
    var oauth = "https://auth.example.com/authorize?state=s3cr3t&code_challenge=pkce"
    var magic = "https://auth.example.com/magic/one-time-token"
    var same = "https://auth.example.com/session?token=same1"
    var same_cb = "https://auth.example.com/session?token=same2"

    var q = OpenUrlQueue()
    assert_true(queue_open_url(q, "https://example.com/plain").ok)
    assert_true(queue_open_url_then(q, "https://example.com/plain_cb", _noop).ok)
    assert_true(queue_open_url_same_tab(q, "https://example.com/same").ok)
    assert_true(queue_open_url_same_tab_then(q, "https://example.com/same_cb", _noop).ok)
    assert_true(queue_open_url_redacted(q, oauth).ok)
    assert_true(queue_open_url_redacted_then(q, magic, _noop).ok)
    assert_true(queue_open_url_same_tab_redacted(q, same).ok)
    assert_true(queue_open_url_same_tab_redacted_then(q, same_cb, _noop).ok)

    var links = q.take_links()
    var want = [
        ("https://example.com/plain", False, False, False),
        ("https://example.com/plain_cb", False, False, True),
        ("https://example.com/same", True, False, False),
        ("https://example.com/same_cb", True, False, True),
        (oauth, False, True, False),
        (magic, False, True, True),
        (same, True, True, False),
        (same_cb, True, True, True),
    ]
    assert_equal(len(links), len(want))
    for i in range(len(want)):
        var row = want[i]
        assert_equal(links[i].url, row[0])
        assert_equal(links[i].same_tab, row[1])
        assert_equal(links[i].redact_logs, row[2])
        assert_equal(_has_callback(links[i]), row[3])
    assert_equal(len(q.take_links()), 0)


def test_open_in_app_browser_queues_http_only() raises:
    var q = OpenUrlQueue()
    assert_true(queue_open_in_app_browser(q, "https://example.com/oauth").ok)
    var refused = queue_open_in_app_browser(q, "mailto:a@example.com")
    assert_false(refused.ok)
    assert_equal(refused.error.kind, OPEN_URL_UNSUPPORTED_SCHEME)
    assert_equal(refused.error.text, "mailto")
    var links = q.take_links()
    assert_equal(len(links), 1)
    assert_true(links[0].in_app)
    assert_false(links[0].redact_logs)


def test_open_queued_delivers_each_result_once_in_order() raises:
    var seen = ArcPointer[List[String]](List[String]())

    def on_a(o: OpenOutcome) {var seen} -> None:
        seen[].append(_label("a", o))

    def on_c(o: OpenOutcome) {var seen} -> None:
        seen[].append(_label("c", o))

    var q = OpenUrlQueue()
    assert_true(queue_open_url_then(q, "https://example.com/a", on_a).ok)
    assert_true(queue_open_url(q, "https://example.com/b").ok)
    assert_true(queue_open_url_then(q, "https://example.com/c", on_c).ok)

    open_queued(q, _blocked_except_a)
    assert_equal(seen[], ["a:ok", "c:blocked"])
    assert_equal(len(q.take_links()), 0, "the queue is empty once run")

    # A second run has nothing left to open or deliver.
    open_queued(q, _blocked_except_a)
    assert_equal(seen[], ["a:ok", "c:blocked"])


def test_refused_link_queues_nothing_and_never_calls_back() raises:
    var seen = ArcPointer[List[String]](List[String]())

    def on_file(o: OpenOutcome) {var seen} -> None:
        seen[].append(_label("file", o))

    var q = OpenUrlQueue()
    var file = queue_open_url_then(q, "file:///etc/hosts", on_file)
    assert_false(file.ok)
    assert_equal(file.error.kind, OPEN_URL_UNSUPPORTED_SCHEME)
    assert_equal(file.error.text, "file")

    var relative = queue_open_url_same_tab_redacted(q, "/notes/42")
    assert_equal(relative.error.kind, OPEN_URL_INVALID)
    var empty = queue_open_url_same_tab_redacted_then(q, "", _noop)
    assert_equal(empty.error.kind, OPEN_URL_EMPTY)
    var js = queue_open_url_redacted_then(q, "javascript:alert(1)", _noop)
    assert_equal(js.error.text, "javascript")

    assert_equal(len(q.take_links()), 0)
    open_queued(q, _blocked_except_a)
    assert_equal(seen[], List[String]())


def test_link_debug_redacts_url_when_redact_logs_is_set() raises:
    var url = "https://tenant.example.com/magic?token=topsecret"
    var plain = Link(url, False, False, False, Optional[Opened]())
    var redacted = Link(url, False, False, True, Optional[Opened]())

    var plain_dbg = plain.debug_string()
    assert_true(url in plain_dbg, plain_dbg)

    var redacted_dbg = redacted.debug_string()
    assert_true("<redacted>" in redacted_dbg, redacted_dbg)
    assert_false("tenant.example.com" in redacted_dbg, redacted_dbg)
    assert_false("topsecret" in redacted_dbg, redacted_dbg)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
