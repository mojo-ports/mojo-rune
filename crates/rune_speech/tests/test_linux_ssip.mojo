# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-speech/src/linux/ssip_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure SSIP codec tests (the 5 non-socket tests of ssip_tests.rs).

Deferred (one-line markers below): the 11 mock-daemon tests need `LinuxBackend` (threads, Unix/TCP
sockets). Rust gates them all with `#[cfg(target_os = "linux")]`, so they do not run on macOS arm64 at all.
"""

from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_speech.linux.ssip import (
    MAX_SSML_MARKS,
    SsipEndpoint,
    SsipMessage,
    SsipParser,
    build_ssml_with_marks,
    dot_stuff_payload,
    map_pitch,
    map_rate,
    map_volume,
    parse_voice_list,
    parse_word_mark,
    resolve_endpoint,
    sanitize_command_arg,
)


def test_ssip_parser_handles_multiline_replies_and_async_events() raises:
    var p = SsipParser()
    assert_false(Bool(p.feed_line("249-Alex\ten_US\tnone\r\n")))
    assert_false(Bool(p.feed_line("249-Sora\tja_JP\tnone\r\n")))
    var msg = p.feed_line("249 OK VOICE LIST SENT\r\n")
    assert_true(Bool(msg))
    var m = msg.value().copy()
    assert_true(m.is_reply)
    assert_true(m.reply.is_ok())
    var voices = parse_voice_list(m.reply.lines)
    assert_equal(len(voices), 2)
    assert_equal(voices[0].id, "Alex")
    assert_equal(voices[0].language, "en-US")
    assert_true(voices[0].is_default)
    assert_equal(voices[1].language, "ja-JP")
    assert_false(voices[1].is_default)

    # 701 BEGIN
    assert_false(Bool(p.feed_line("701-42\r\n")))
    assert_false(Bool(p.feed_line("701-1\r\n")))
    var begin = p.feed_line("701 BEGIN\r\n").value().copy()
    assert_false(begin.is_reply)
    assert_equal(begin.event.code, 701)
    assert_equal(begin.event.msg_id, UInt64(42))

    # 700 INDEX MARK
    assert_false(Bool(p.feed_line("700-42\r\n")))
    assert_false(Bool(p.feed_line("700-1\r\n")))
    assert_false(Bool(p.feed_line("700-w6_11\r\n")))
    var mark = p.feed_line("700 INDEX MARK\r\n").value().copy()
    assert_equal(mark.event.code, 700)
    assert_equal(mark.event.msg_id, UInt64(42))
    assert_equal(mark.event.mark, "w6_11")
    var r = parse_word_mark("w6_11")
    assert_true(Bool(r))
    assert_equal(r.value()[0], 6)
    assert_equal(r.value()[1], 11)
    assert_false(Bool(parse_word_mark("bad")))

    # 704 PAUSE, 705 RESUME, 703 CANCEL, 702 END
    var codes: List[Int] = [704, 705, 703, 702]
    for i in range(len(codes)):
        var code = codes[i]
        assert_false(Bool(p.feed_line(String(code) + "-7\r\n")))
        assert_false(Bool(p.feed_line(String(code) + "-1\r\n")))
        var ev = p.feed_line(String(code) + " LABEL\r\n").value().copy()
        assert_equal(ev.event.code, code)
        assert_equal(ev.event.msg_id, UInt64(7))


def test_ssip_parser_ignores_malformed_multibyte_lines_without_panicking() raises:
    var p = SsipParser()
    var bad: List[String] = ["", "2", "200", "200é\r\n", "200😀\r\n", "😀200 OK\r\n", "200\tOK\r\n"]
    for i in range(len(bad)):
        assert_false(Bool(p.feed_line(bad[i])))
    # A valid reply immediately afterwards still parses cleanly.
    var ok = p.feed_line("200 OK\r\n").value().copy()
    assert_true(ok.is_reply)
    assert_equal(ok.reply.code, 200)


def test_dot_stuffing_ssml_marks_and_parameter_mapping() raises:
    var stuffed = dot_stuff_payload(".leading\nnormal\r\n..double")
    assert_equal(stuffed, "..leading\r\nnormal\r\n...double\r\n.\r\n")

    var ssml = build_ssml_with_marks("Hi & <bye>")
    assert_equal(
        ssml,
        '<speak><mark name="w0_2"/>Hi <mark name="w3_4"/>&amp; <mark name="w5_6"/>&lt;<mark name="w6_9"/>bye<mark name="w9_10"/>&gt;</speak>',
    )

    # Mark cap on large inputs: exactly MAX_SSML_MARKS marks.
    var many = String("")
    for _ in range(MAX_SSML_MARKS + 50):
        many += "a "
    var capped = build_ssml_with_marks(many)
    assert_equal(capped.count("<mark name="), MAX_SSML_MARKS)

    assert_equal(map_rate(1.0), 0)
    assert_equal(map_rate(4.0), 100)
    assert_equal(map_pitch(1.0), 0)
    assert_equal(map_pitch(2.0), 100)
    assert_equal(map_pitch(0.5), -100)
    assert_equal(map_volume(1.0), 100)
    assert_equal(map_volume(0.0), -100)
    assert_equal(map_volume(0.5), 0)
    assert_equal(sanitize_command_arg("en-US\r\nQUIT"), "en-USQUIT")


def test_endpoint_resolution_priority() raises:
    var a = resolve_endpoint(
        Optional[String]("unix_socket:/tmp/s.sock"), Optional[String]("/run/user/1"), None
    )
    assert_true(Bool(a))
    assert_true(a.value() == SsipEndpoint.unix("/tmp/s.sock"))

    var b = resolve_endpoint(Optional[String]("inet_socket:127.0.0.1:6561"), None, None)
    assert_true(Bool(b))
    assert_true(b.value() == SsipEndpoint.tcp("127.0.0.1", 6561))

    var c = resolve_endpoint(None, Optional[String]("/run/user/1000"), Optional[String]("/home/u"))
    assert_true(Bool(c))
    assert_true(c.value() == SsipEndpoint.unix("/run/user/1000/speech-dispatcher/speechd.sock"))

    var d = resolve_endpoint(None, None, Optional[String]("/home/u"))
    assert_true(Bool(d))
    assert_true(d.value() == SsipEndpoint.unix("/home/u/.speech-dispatcher/speechd.sock"))


def test_endpoint_resolution_ipv6_and_malformed() raises:
    var raws: List[String] = [
        "inet_socket:[::1]:6561",
        "inet_socket:[::1]",
        "inet_socket:[2001:db8::1]:7000",
        "inet_socket:[fe80::1%eth0]:6562",
        "inet_socket: [::1]:6563 ",
        "inet_socket:::1",
        "inet_socket:fe80::1",
        "inet_socket:fe80::1%eth0",
        "inet_socket:2001:db8::8080",
        "inet_socket:localhost",
    ]
    var hosts: List[String] = ["::1", "::1", "2001:db8::1", "fe80::1%eth0", "::1", "::1", "fe80::1", "fe80::1%eth0", "2001:db8::8080", "localhost"]
    var ports: List[Int] = [6561, 6560, 7000, 6562, 6563, 6560, 6560, 6560, 6560, 6560]
    for i in range(len(raws)):
        var ep = resolve_endpoint(Optional[String](raws[i]), Optional[String]("/run/user/7"), None)
        assert_true(Bool(ep))
        assert_true(ep.value() == SsipEndpoint.tcp(hosts[i], ports[i]))

    var fallback = SsipEndpoint.unix("/run/user/7/speech-dispatcher/speechd.sock")
    var bads: List[String] = [
        "inet_socket:",
        "inet_socket:   ",
        "inet_socket:[]:6560",
        "inet_socket:[::1]:bad",
        "inet_socket:[::1]extra",
        "inet_socket:[::1",
        "inet_socket::6560",
        "inet_socket:127.0.0.1:bad",
        "inet_socket:127.0.0.1:",
        "inet_socket:fe80::1%",
        "inet_socket:fe80::1%eth 0",
        "inet_socket:not:an:ipv6",
        "inet_socket:[fe80::1%]",
        "inet_socket:[fe80::1%]:6560",
        "inet_socket:[fe80::1%eth 0]:6560",
        "inet_socket:[fe80::1%eth\n0]:6560",
        "inet_socket:[not:an:ipv6]",
        "inet_socket:[not:an:ipv6]:6560",
    ]
    for i in range(len(bads)):
        var with_xdg = resolve_endpoint(Optional[String](bads[i]), Optional[String]("/run/user/7"), None)
        assert_true(Bool(with_xdg))
        assert_true(with_xdg.value() == fallback)
        var without = resolve_endpoint(Optional[String](bads[i]), None, None)
        assert_false(Bool(without))


# Deferred, 11 tests (need LinuxBackend, threads and sockets; Rust cfg(target_os = "linux")):
#   linux_mock_unix_listener_speech_dispatcher_round_trip
#   linux_hardening::linux_ssml_rejection_falls_back_to_plain_text
#   linux_hardening::linux_set_rate_timeout_disconnects_and_reconnects_cleanly
#   linux_hardening::linux_speak_queue_reply_timeout_does_not_bind_late_msg_id
#   linux_hardening::linux_list_voices_timeout_fails_handshake
#   linux_hardening::linux_detach_conn_and_try_send_slot_prevent_post_drain_drops
#   linux_hardening::linux_writer_timeout_clears_conn_slot_before_reporting_failure
#   linux_hardening::linux_detach_conn_retires_handles_and_shutdown_joins_them
#   linux_hardening::linux_ensure_connected_drains_and_joins_retired_handles
#   linux_hardening::linux_reentrant_workers_defer_all_retired_joins_for_external_shutdown
#   linux_hardening::linux_worker_reaps_finished_retired_peer_only


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
