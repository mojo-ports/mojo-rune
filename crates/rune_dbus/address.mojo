# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-dbus/src/address.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""D-Bus transport address parser and session/system bus discovery (`unix:path=` and Linux
`unix:abstract=`).

Deviations from Rust: `Transport` is a struct with a `kind` tag (`TRANSPORT_PATH` or
`TRANSPORT_ABSTRACT`) instead of an enum; `connect` returns an owned descriptor (`OwnedFd`) rather
than `UnixStream`. Abstract names are kept only on Linux, as in Rust."""

from std.os import getenv
from std.sys import CompilationTarget

from rune_time.clock import Instant
from rune_unix.fd import OwnedFd
from rune_dbus.sys import connect_unix_abstract, connect_unix_path, geteuid, is_timed_out

comptime TRANSPORT_PATH = 0
comptime TRANSPORT_ABSTRACT = 1


@fieldwise_init
struct Transport(Copyable):
    var kind: Int
    var path: String
    var name: List[UInt8]


def _index_of(s: String, c: UInt8) -> Int:
    """Byte index of the first `c` in `s`, or -1."""
    var b = s.as_bytes()
    for i in range(len(b)):
        if b[i] == c:
            return i
    return -1


def _hex_nibble(b: UInt8) raises -> UInt8:
    if b >= 48 and b <= 57:
        return b - 48
    if b >= 97 and b <= 102:
        return b - 97 + 10
    if b >= 65 and b <= 70:
        return b - 65 + 10
    raise Error("D-Bus protocol error: invalid hex digit in D-Bus address")


def percent_unescape(input: String) raises -> List[UInt8]:
    var bytes = input.as_bytes()
    var n = len(bytes)
    var out = List[UInt8]()
    var i = 0
    while i < n:
        if bytes[i] == 37:  # '%'
            if i + 2 >= n:
                raise Error("D-Bus protocol error: truncated percent escape in " + input)
            var hi = _hex_nibble(bytes[i + 1])
            var lo = _hex_nibble(bytes[i + 2])
            out.append((hi << 4) | lo)
            i += 3
        else:
            out.append(bytes[i])
            i += 1
    return out^


struct Address(Copyable, Movable):
    """Ordered list of D-Bus transport endpoints parsed from a D-Bus address string."""

    var entries: List[Transport]

    def __init__(out self, var entries: List[Transport]):
        self.entries = entries^

    @staticmethod
    def session() raises -> Address:
        """`$DBUS_SESSION_BUS_ADDRESS`, else `$XDG_RUNTIME_DIR/bus`, else `/run/user/<euid>/bus`."""
        var raw = getenv("DBUS_SESSION_BUS_ADDRESS")
        if raw.byte_length() > 0:
            return Address.parse(raw)
        var dir = getenv("XDG_RUNTIME_DIR")
        if dir.byte_length() > 0:
            var trimmed = String(dir)
            while trimmed.byte_length() > 0 and trimmed.endswith("/"):
                var keep = trimmed.byte_length() - 1
                var shorter = String(trimmed[byte=:keep])
                trimmed = shorter^
            var out = List[Transport]()
            out.append(Transport(TRANSPORT_PATH, trimmed + "/bus", List[UInt8]()))
            return Address(out^)
        var uid = geteuid()
        var out = List[Transport]()
        out.append(Transport(TRANSPORT_PATH, "/run/user/" + String(Int(uid)) + "/bus", List[UInt8]()))
        return Address(out^)

    @staticmethod
    def system() raises -> Address:
        """`$DBUS_SYSTEM_BUS_ADDRESS`, else the standard system bus socket paths."""
        var raw = getenv("DBUS_SYSTEM_BUS_ADDRESS")
        if raw.byte_length() > 0:
            return Address.parse(raw)
        var out = List[Transport]()
        out.append(Transport(TRANSPORT_PATH, "/run/dbus/system_bus_socket", List[UInt8]()))
        out.append(Transport(TRANSPORT_PATH, "/var/run/dbus/system_bus_socket", List[UInt8]()))
        return Address(out^)

    @staticmethod
    def parse(raw: String) raises -> Address:
        """Parses a semicolon-separated D-Bus address (with `%XX` unescaping)."""
        var entries = List[Transport]()
        for part0 in raw.split(";"):
            var part = String(part0.strip())
            if part.byte_length() == 0:
                continue
            var colon = _index_of(part, 58)
            if colon < 0:
                raise Error("D-Bus protocol error: malformed D-Bus address entry: " + part)
            var transport = String(part[byte=:colon])
            var params = String(part[byte=colon + 1 :])
            if transport != "unix":
                continue
            var has_path = False
            var has_abstract = False
            var path = List[UInt8]()
            var abstract_name = List[UInt8]()
            for kv in params.split(","):
                if kv.byte_length() == 0:
                    continue
                var eq = _index_of(String(kv), 61)
                if eq < 0:
                    raise Error("D-Bus protocol error: malformed D-Bus address option: " + String(kv))
                var k = String(String(kv)[byte=:eq])
                var v = String(String(kv)[byte=eq + 1 :])
                if k == "path":
                    path = percent_unescape(v)
                    has_path = True
                elif k == "abstract":
                    abstract_name = percent_unescape(v)
                    has_abstract = True
            if has_path:
                entries.append(Transport(TRANSPORT_PATH, String(unsafe_from_utf8=path), List[UInt8]()))
            elif has_abstract:
                comptime if CompilationTarget.is_linux():
                    entries.append(Transport(TRANSPORT_ABSTRACT, "", abstract_name^))
        if len(entries) == 0:
            raise Error("D-Bus protocol error: no supported unix: transport found in D-Bus address: " + raw)
        return Address(entries^)

    def connect_until(self, deadline: Optional[Instant]) raises -> OwnedFd:
        """Connects to the first reachable entry before `deadline` (None waits forever). A timeout
        on any entry is final; other failures move on to the next entry."""
        var last_err = String("")
        var have_err = False
        for entry in self.entries:
            try:
                if entry.kind == TRANSPORT_PATH:
                    return connect_unix_path(entry.path, deadline)
                return connect_unix_abstract(entry.name, deadline)
            except e:
                if is_timed_out(e):
                    raise e^
                last_err = String(e)
                have_err = True
        if have_err:
            raise Error(last_err)
        raise Error("I/O error: empty D-Bus address")
