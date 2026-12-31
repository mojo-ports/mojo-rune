# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/transport/tls/{mod,macos}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the same cases as golden/transport_tls/rust (diff against expected.txt)."""
from rune_http.http_error import HttpError, IoError, IoErrorKind
from rune_update.transport.tls.mod import (
    bare_tls_host,
    is_ip_literal,
    is_raw_network_io_kind,
    unauthenticated_eof_error,
)
from rune_update.transport.tls.macos import map_read_close_status, translate_err


def q(s: String) -> String:
    return String('"', s, '"')


def kind_name(k: IoErrorKind) -> String:
    if k == IoErrorKind.UnexpectedEof:
        return "UnexpectedEof"
    if k == IoErrorKind.TimedOut:
        return "TimedOut"
    return "Other"


def main() raises:
    var ips = ["127.0.0.1", "::1", "2001:db8::1", "example.com", "256.0.0.1", "[::1]", "01.2.3.4", "fe80::1%eth0", "1.2.3", ""]
    for h in ips:
        print("ip", q(h), "true" if is_ip_literal(h) else "false")
    var hosts = ["[::1]", "example.com", "[", "]", "[]", "", "[a", "a]", "[[x]]"]
    for h in hosts:
        try:
            print("bare", q(h), String("Ok(", q(bare_tls_host(h)), ")"))
        except e:
            print("bare", q(h), String("Err(", q(e.msg), ")"))
    var names = List[String]()
    var kinds = List[IoErrorKind]()
    names.append("TimedOut")
    kinds.append(IoErrorKind.TimedOut)
    names.append("UnexpectedEof")
    kinds.append(IoErrorKind.UnexpectedEof)
    names.append("Interrupted")
    kinds.append(IoErrorKind.Interrupted)
    names.append("WouldBlock")
    kinds.append(IoErrorKind.WouldBlock)
    names.append("Other")
    kinds.append(IoErrorKind.Other)
    names.append("InvalidData")
    kinds.append(IoErrorKind.InvalidData)
    # Rust prints the same six kinds in this order, with TimedOut first.
    for i in range(len(names)):
        print("raw", names[i], "true" if is_raw_network_io_kind(kinds[i]) else "false", "translate", translate_err(kinds[i]))
    for mid in [False, True]:
        print("eof", "true" if mid else "false", unauthenticated_eof_error(mid).message)
    var statuses = [Int32(-9805), Int32(-9806), Int32(-9816), Int32(-9841), Int32(-36)]
    for status in statuses:
        for cap in [False, True]:
            var captured = Optional[IoError]()
            if cap:
                captured = IoError(IoErrorKind.TimedOut, "cap")
            var r = map_read_close_status(status, captured)
            var cs = "true" if cap else "false"
            if not r:
                print("close", status, cs, "none")
            else:
                var c = r.value().copy()
                if c.ok:
                    print("close", status, cs, "ok 0")
                else:
                    print("close", status, cs, "err", kind_name(c.err.kind), c.err.message)
