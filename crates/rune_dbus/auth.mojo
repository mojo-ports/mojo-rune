# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-dbus/src/auth.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Explicit D-Bus SASL `EXTERNAL` + `NEGOTIATE_UNIX_FD` handshake state machine.

Deviations from Rust: `AuthState` and `AuthEffect` are structs with a `kind` tag (Rust enums with
payloads). `step` takes the state by `mut` and returns the effect. Sockets are raw descriptors
(`Int32`) and use `rune_unix` for I/O and polling."""

from rune_time.clock import Instant
from rune_unix.fd import OwnedFd
from rune_unix.socket import recv_with_fds, send_with_fds

from rune_dbus.sys import POLLIN, POLLOUT, is_timed_out, is_would_block, remaining_poll_ms, timed_out_error
from rune_unix.poll import PollFd, poll

comptime MAX_SASL_LINE_LEN = 4096

comptime STATE_SENT_EXTERNAL_WITH_UID = 0
comptime STATE_SENT_EXTERNAL_EMPTY = 1
comptime STATE_SENT_EMPTY_DATA = 2
comptime STATE_SENT_NEGOTIATE_UNIX_FD = 3
comptime STATE_AUTHENTICATED = 4
comptime STATE_FAILED = 5

comptime EFFECT_SEND = 0
comptime EFFECT_SEND_AND_DONE = 1
comptime EFFECT_FAIL = 2


struct AuthState(Copyable, Movable):
    var kind: Int
    var guid: String
    var unix_fd: Bool
    var message: String

    def __init__(out self, kind: Int, guid: String = "", unix_fd: Bool = False, message: String = ""):
        self.kind = kind
        self.guid = guid
        self.unix_fd = unix_fd
        self.message = message


struct AuthEffect(Copyable, Movable):
    var kind: Int
    var send: String
    var guid: String
    var unix_fd: Bool
    var message: String

    def __init__(out self, kind: Int, send: String = "", guid: String = "", unix_fd: Bool = False, message: String = ""):
        self.kind = kind
        self.send = send
        self.guid = guid
        self.unix_fd = unix_fd
        self.message = message


struct AuthResult(Copyable, Movable):
    var guid: String
    var unix_fd: Bool

    def __init__(out self, guid: String, unix_fd: Bool):
        self.guid = guid
        self.unix_fd = unix_fd


def encode_uid_hex(uid: UInt32) -> String:
    """Encodes the decimal UID as lowercase hex ASCII (e.g. `1000` -> `"31303030"`)."""
    var dec = String(Int(uid))
    var hex = "0123456789abcdef"
    var hb = hex.as_bytes()
    var out = List[UInt8]()
    for b in dec.as_bytes():
        out.append(hb[Int(b >> 4)])
        out.append(hb[Int(b & 0x0F)])
    return String(unsafe_from_utf8=out)


def _strip_crlf(line: String) -> String:
    var b = line.as_bytes()
    var n = len(b)
    while n > 0 and (b[n - 1] == 10 or b[n - 1] == 13):
        n -= 1
    return String(unsafe_from_utf8=b[0:n])


def _parse_ok_guid(line: String) -> Optional[String]:
    if not line.startswith("OK "):
        return None
    var guid = String(String(line[byte=3:]).strip())
    if guid.byte_length() == 0:
        return None
    return Optional[String](guid)


def step(mut state: AuthState, line: String) -> AuthEffect:
    """Pure transition for `AuthState` given one server line (CRLF stripped)."""
    var trimmed = _strip_crlf(line)
    if state.kind == STATE_SENT_EXTERNAL_WITH_UID:
        var g = _parse_ok_guid(trimmed)
        if g:
            state = AuthState(STATE_SENT_NEGOTIATE_UNIX_FD, guid=g.value())
            return AuthEffect(EFFECT_SEND, send="NEGOTIATE_UNIX_FD\r\n")
        if trimmed.startswith("REJECTED") or trimmed.startswith("ERROR"):
            state = AuthState(STATE_SENT_EXTERNAL_EMPTY)
            return AuthEffect(EFFECT_SEND, send="AUTH EXTERNAL\r\n")
        var msg = "unexpected SASL response to AUTH EXTERNAL <uid>"
        state = AuthState(STATE_FAILED, message=msg)
        return AuthEffect(EFFECT_FAIL, message=msg)
    if state.kind == STATE_SENT_EXTERNAL_EMPTY:
        var g = _parse_ok_guid(trimmed)
        if g:
            state = AuthState(STATE_SENT_NEGOTIATE_UNIX_FD, guid=g.value())
            return AuthEffect(EFFECT_SEND, send="NEGOTIATE_UNIX_FD\r\n")
        if trimmed == "DATA" or trimmed.startswith("DATA "):
            state = AuthState(STATE_SENT_EMPTY_DATA)
            return AuthEffect(EFFECT_SEND, send="DATA\r\n")
        var msg = "SASL EXTERNAL authentication rejected"
        state = AuthState(STATE_FAILED, message=msg)
        return AuthEffect(EFFECT_FAIL, message=msg)
    if state.kind == STATE_SENT_EMPTY_DATA:
        var g = _parse_ok_guid(trimmed)
        if g:
            state = AuthState(STATE_SENT_NEGOTIATE_UNIX_FD, guid=g.value())
            return AuthEffect(EFFECT_SEND, send="NEGOTIATE_UNIX_FD\r\n")
        var msg = "SASL EXTERNAL empty DATA rejected"
        state = AuthState(STATE_FAILED, message=msg)
        return AuthEffect(EFFECT_FAIL, message=msg)
    if state.kind == STATE_SENT_NEGOTIATE_UNIX_FD:
        var guid = state.guid
        if trimmed == "AGREE_UNIX_FD":
            state = AuthState(STATE_AUTHENTICATED, guid=guid, unix_fd=True)
            return AuthEffect(EFFECT_SEND_AND_DONE, send="BEGIN\r\n", guid=guid, unix_fd=True)
        if trimmed.startswith("ERROR"):
            state = AuthState(STATE_AUTHENTICATED, guid=guid, unix_fd=False)
            return AuthEffect(EFFECT_SEND_AND_DONE, send="BEGIN\r\n", guid=guid, unix_fd=False)
        var msg = "unexpected SASL response to NEGOTIATE_UNIX_FD"
        state = AuthState(STATE_FAILED, message=msg)
        return AuthEffect(EFFECT_FAIL, message=msg)
    return AuthEffect(EFFECT_FAIL, message="SASL state machine already terminated")


def _wait_fd(fd: Int32, events: Int16, deadline: Optional[Instant]) raises:
    """Waits for `events` on `fd` until the deadline; raises the timed-out error on expiry."""
    while True:
        var ms = remaining_poll_ms(deadline)
        var fds = List[PollFd]()
        fds.append(PollFd(fd, events))
        try:
            var ready = poll(fds, ms)
            if ready == 0:
                raise timed_out_error()
            return
        except e:
            if is_timed_out(e):
                raise e^
            # EINTR and other poll errors: retry until the deadline.
            continue


def write_all_deadline(fd: Int32, data: List[UInt8], deadline: Optional[Instant]) raises:
    var off = 0
    var total = len(data)
    while off < total:
        var chunk = List[UInt8]()
        for i in range(off, total):
            chunk.append(data[i])
        try:
            var n = send_with_fds(fd, chunk, List[Int32]())
            if n == 0:
                raise Error("I/O error: socket closed during SASL write")
            off += n
        except e:
            if is_would_block(e):
                _wait_fd(fd, POLLOUT, deadline)
            else:
                raise e^


def read_line_deadline(fd: Int32, mut out: List[UInt8], deadline: Optional[Instant]) raises:
    """Reads one CRLF-terminated line one byte at a time, so no frame bytes are over-read."""
    out.clear()
    while True:
        var one = List[UInt8](length=1, fill=0)
        var fds_out = List[Int32]()
        try:
            var n = recv_with_fds(fd, one, fds_out)
            if len(fds_out) > 0:
                for f in fds_out:
                    OwnedFd(f).close()
                raise Error("D-Bus protocol error: unexpected Unix file descriptor received during SASL handshake")
            if n == 0:
                raise Error("I/O error: EOF during SASL handshake")
            out.append(one[0])
            var k = len(out)
            if k >= 2 and out[k - 2] == 13 and out[k - 1] == 10:
                return
            if k > MAX_SASL_LINE_LEN:
                raise Error("D-Bus protocol error: SASL line exceeds 4096 bytes")
        except e:
            if is_would_block(e):
                _wait_fd(fd, POLLIN, deadline)
            else:
                raise e^


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for c in s.as_bytes():
        out.append(c)
    return out^


def authenticate(fd: Int32, uid: UInt32, deadline: Optional[Instant]) raises -> AuthResult:
    """Client side: `\\0AUTH EXTERNAL <uid-hex>`, then the state machine until BEGIN is sent."""
    var uid_hex = encode_uid_hex(uid)
    var first = List[UInt8](length=1, fill=0)
    first.extend(_bytes("AUTH EXTERNAL " + uid_hex + "\r\n"))
    write_all_deadline(fd, first, deadline)
    var state = AuthState(STATE_SENT_EXTERNAL_WITH_UID)
    var line = List[UInt8]()
    while True:
        read_line_deadline(fd, line, deadline)
        var text = String(unsafe_from_utf8=line)
        var effect = step(state, text)
        if effect.kind == EFFECT_SEND:
            write_all_deadline(fd, _bytes(effect.send), deadline)
        elif effect.kind == EFFECT_SEND_AND_DONE:
            write_all_deadline(fd, _bytes(effect.send), deadline)
            return AuthResult(effect.guid, effect.unix_fd)
        else:
            raise Error("D-Bus protocol error: " + effect.message)
