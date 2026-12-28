# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-dbus/src/connection.rs,
# crates/rune-dbus/src/connection/io.rs and crates/rune-dbus/src/server.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Synchronous D-Bus `Connection` with signal subscriptions, `SCM_RIGHTS` fd passing, frame
reading, bounded re-entrant dispatch, and the `ObjectServer` (Properties, Introspectable, Peer).

Deviations from Rust (single-threaded port; see PORTING.md):
- No `Arc`, `Mutex`, atomics or threads. `Connection` is a `Movable` value; methods take `mut self`.
  `WakeChannel` and `Wakeup` are used only for the reply wakeup, which a single thread never needs
  to set from another thread, so it is kept for `poll` parity.
- Timeouts are `Int` nanoseconds (`timeout_ns`). `Instant` is `rune_time.clock.Instant`.
- Generic `EncodeBody`/`DecodeBody` are `List[Value]` (the codec's dynamic values). A reply body is
  `List[Value]` (`Connection.call`), and a `MethodReturn` for `Interface` handlers is a `CallResult`.
- Method errors are raised as `Error("D-Bus error <name>: <message>")`; `error_name_of` parses the name.
- Object handlers are thin `def` values (`CallFn`, `GetFn`, `SetFn`), not `dyn Interface` objects.
  Handlers get the connection as `mut conn`, so they can make re-entrant calls. Handler state lives in
  the connection's user-data store (`set_user_value` / `get_user_value`), not in the handler.
- File descriptors on received messages are raw `Int32`. The caller closes them (Rust drops `OwnedFd`).
- `zeroize` buffers are not modelled (Rust `Zeroizing`)."""

from std.sys import CompilationTarget
from std.collections import Optional
from std.ffi import external_call
from std.os import getenv

from rune_time.clock import Instant
from rune_unix.fd import OwnedFd, dup_cloexec, set_nonblocking
from rune_unix.socket import recv_with_fds, send_with_fds, socketpair_cloexec

from rune_dbus.address import Address
from rune_dbus.auth import authenticate, encode_uid_hex
from rune_dbus.decode import Decoder
from rune_dbus.encode import EncodedBody, encode_body
from rune_dbus.error import ERR_FAILED, ERR_INVALID_ARGS, ERR_UNKNOWN_INTERFACE, ERR_UNKNOWN_METHOD, ERR_UNKNOWN_OBJECT, ERR_UNKNOWN_PROPERTY, ERR_PROPERTY_READ_ONLY, ERR_LIMITS_EXCEEDED, MethodError
from rune_dbus.match_rule import MatchRule
from rune_dbus.names import Signature
from rune_dbus.message import (
    FLAG_NONE, FLAG_NO_REPLY_EXPECTED, FixedHeader, Header, Message, MessageType, ParsedHeader,
    parse_fixed_header, parse_header_with_fixed,
)
from rune_dbus.poll import PollSource, Wakeup, poll_until
from rune_dbus.sys import (
    cancelled_error, geteuid, is_timed_out, is_would_block, now_nanos, remaining_poll_ms, timed_out_error,
    POLLOUT, POLLIN,
)
from rune_dbus.value import Value

from rune_unix.poll import PollFd, poll

comptime DEFAULT_TIMEOUT_NS = 5_000_000_000
comptime SEND_CHUNK = 4096 if CompilationTarget.is_macos() else 64 * 1024
comptime MAX_SUBSCRIPTION_QUEUE = 1024
comptime MAX_DISPATCH_DEPTH = 16
comptime MAX_METHOD_CALL_BATCH = 64
comptime MAX_FRAME_FDS = 256
comptime INITIAL_FRAME_BUF_CAP = 64 * 1024
comptime FRAME_READ_CHUNK = 16 * 1024
comptime DBUS_DEST = "org.freedesktop.DBus"
comptime DBUS_PATH = "/org/freedesktop/DBus"
comptime DBUS_IFACE = "org.freedesktop.DBus"
comptime PROPERTIES_IFACE = "org.freedesktop.DBus.Properties"
comptime PEER_IFACE = "org.freedesktop.DBus.Peer"
comptime INTROSPECTABLE_IFACE = "org.freedesktop.DBus.Introspectable"

comptime READ_NEED_MORE = 0
comptime READ_WOULD_BLOCK = 1
comptime READ_FRAME = 2


def _index_of_byte(s: String, c: UInt8) -> Int:
    var b = s.as_bytes()
    for i in range(len(b)):
        if b[i] == c:
            return i
    return -1


def error_name_of(err: Error) -> String:
    """The D-Bus error name from an `Error` raised by a method call, or "" if it is not one."""
    var s = String(err)
    var prefix = "D-Bus error "
    if not s.startswith(prefix):
        return String("")
    var rest = String(s[byte=prefix.byte_length() :])
    var colon = _index_of_byte(rest, 58)
    if colon < 0:
        return rest
    return String(rest[byte=:colon])


def _is_method_error_text(err: Error) -> Bool:
    return String(err).startswith("D-Bus error ")


def _io_closed() -> Error:
    return Error("I/O error: D-Bus connection closed")


@fieldwise_init
struct SubscriptionEntry(Copyable):
    var id: Int
    var rule: MatchRule
    var queue: List[Message]


struct ReadStep(Copyable):
    var kind: Int
    var raw: List[UInt8]
    var fixed: FixedHeader

    def __init__(out self, kind: Int, var raw: List[UInt8], fixed: FixedHeader):
        self.kind = kind
        self.raw = raw^
        self.fixed = fixed.copy()


# --- Object server types ---


struct CallContext(Copyable):
    """Context passed to handlers: the sender's unique name (if any), the object path, the member."""

    var has_sender: Bool
    var sender: String
    var path: String
    var member: String

    def __init__(out self, path: String, member: String, has_sender: Bool, sender: String):
        self.path = path
        self.member = member
        self.has_sender = has_sender
        self.sender = sender


struct CallResult(Copyable):
    """Rust `Result<EncodedBody, MethodError>` for a handler: `values` on success, else an error."""

    var ok: Bool
    var values: List[Value]
    var err_name: String
    var err_message: String

    def __init__(out self, var values: List[Value]):
        self.ok = True
        self.values = values^
        self.err_name = String("")
        self.err_message = String("")

    @staticmethod
    def fail(name: String, message: String) -> CallResult:
        var r = CallResult(List[Value]())
        r.ok = False
        r.err_name = name
        r.err_message = message
        return r^


comptime CallFn = def(mut conn: Connection, ctx: CallContext, member: String, mut args: Decoder) thin raises -> CallResult
comptime GetFn = def(mut conn: Connection, path: String, name: String) thin raises -> Value
comptime SetFn = def(mut conn: Connection, path: String, name: String, value: Value) thin raises -> Bool


@fieldwise_init
struct PropDef(Copyable):
    """One property of an interface. `getter` may be absent (write-only is not supported)."""

    var name: String
    var sig: String
    var writable: Bool


struct Interface(Copyable):
    """A served D-Bus interface: its name, its `call` handler, optional property getter and setter,
    expected input signatures, and introspection XML fragments."""

    var name: String
    var call: CallFn
    var get_property: GetFn
    var set_property: SetFn
    var props: List[PropDef]
    var expected_sig_names: List[String]
    var expected_sig_values: List[String]
    var methods_xml: String
    var has_getter: Bool
    var has_setter: Bool

    def __init__(
        out self,
        name: String,
        call: CallFn,
        get_property: GetFn,
        set_property: SetFn,
        var props: List[PropDef],
        var expected_sig_names: List[String],
        var expected_sig_values: List[String],
        methods_xml: String,
        has_getter: Bool,
        has_setter: Bool,
    ):
        self.name = name
        self.call = call
        self.get_property = get_property
        self.set_property = set_property
        self.props = props^
        self.expected_sig_names = expected_sig_names^
        self.expected_sig_values = expected_sig_values^
        self.methods_xml = methods_xml
        self.has_getter = has_getter
        self.has_setter = has_setter

    def expected_signature(self, member: String) -> Optional[String]:
        for i in range(len(self.expected_sig_names)):
            if self.expected_sig_names[i] == member:
                return Optional[String](self.expected_sig_values[i])
        return None


struct ObjectEntry(Copyable):
    var path: String
    var ifaces: List[Interface]

    def __init__(out self, path: String):
        self.path = path
        self.ifaces = List[Interface]()


struct ObjectServer(Movable):
    """Registry of served object paths and their interfaces."""

    var objects: List[ObjectEntry]

    def __init__(out self):
        self.objects = List[ObjectEntry]()

    def serve_at(mut self, path: String, var iface: Interface) -> Bool:
        """Registers `iface` at `path`. True if newly inserted, False if it replaced one."""
        for i in range(len(self.objects)):
            if self.objects[i].path == path:
                for j in range(len(self.objects[i].ifaces)):
                    if self.objects[i].ifaces[j].name == iface.name:
                        self.objects[i].ifaces[j] = iface^
                        return False
                self.objects[i].ifaces.append(iface^)
                return True
        var e = ObjectEntry(path)
        e.ifaces.append(iface^)
        self.objects.append(e^)
        return True

    def remove_interface(mut self, path: String, interface_name: String) -> Bool:
        for i in range(len(self.objects)):
            if self.objects[i].path == path:
                for j in range(len(self.objects[i].ifaces)):
                    if self.objects[i].ifaces[j].name == interface_name:
                        _ = self.objects[i].ifaces.pop(j)
                        if len(self.objects[i].ifaces) == 0:
                            _ = self.objects.pop(i)
                        return True
                return False
        return False

    def has_object(self, path: String) -> Bool:
        for e in self.objects:
            if e.path == path:
                return True
        return False

    def get_interface(self, path: String, iface_name: String) -> Optional[Interface]:
        for e in self.objects:
            if e.path == path:
                for iface in e.ifaces:
                    if iface.name == iface_name:
                        return Optional[Interface](iface.copy())
        return None

    def all_interfaces(self, path: String) -> List[Interface]:
        var out = List[Interface]()
        for e in self.objects:
            if e.path == path:
                for iface in e.ifaces:
                    out.append(iface.copy())
        return out^

    def child_nodes(self, path: String) -> List[String]:
        """Immediate child segments below `path`, sorted and unique (Rust `BTreeSet`)."""
        var prefix = path + "/" if path != "/" else String("/")
        var out = List[String]()
        for e in self.objects:
            var key = e.path
            if not key.startswith(prefix) or key == path:
                continue
            var rest = String(key[byte=prefix.byte_length() :])
            var slash = _index_of_byte(rest, 47)
            var first = String(rest) if slash < 0 else String(rest[byte=:slash])
            if first.byte_length() == 0:
                continue
            var seen = False
            for c in out:
                if c == first:
                    seen = True
            if not seen:
                out.append(first)
        # insertion sort for stable BTreeSet order
        for i in range(1, len(out)):
            var j = i
            while j > 0 and out[j] < out[j - 1]:
                var t = out[j]
                out[j] = out[j - 1]
                out[j - 1] = t
                j -= 1
        return out^

    def introspect(self, path: String) raises -> String:
        var children = self.child_nodes(path)
        var found = False
        var idx = -1
        for i in range(len(self.objects)):
            if self.objects[i].path == path:
                found = True
                idx = i
        if not found and len(children) == 0 and path != "/":
            raise Error("D-Bus error " + ERR_UNKNOWN_OBJECT + ": No object at " + path)
        var xml = String(
            '<!DOCTYPE node PUBLIC "-//freedesktop//DTD D-BUS Object Introspection 1.0//EN"\n'
            + '"http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd">\n<node>\n'
        )
        xml += (
            '  <interface name="org.freedesktop.DBus.Peer">\n'
            + '    <method name="Ping"/>\n'
            + '    <method name="GetMachineId"><arg name="machine_uuid" type="s" direction="out"/></method>\n'
            + '  </interface>\n'
            + '  <interface name="org.freedesktop.DBus.Introspectable">\n'
            + '    <method name="Introspect"><arg name="xml_data" type="s" direction="out"/></method>\n'
            + '  </interface>\n'
            + '  <interface name="org.freedesktop.DBus.Properties">\n'
            + '    <method name="Get"><arg name="interface_name" type="s" direction="in"/><arg name="property_name" type="s" direction="in"/><arg name="value" type="v" direction="out"/></method>\n'
            + '    <method name="Set"><arg name="interface_name" type="s" direction="in"/><arg name="property_name" type="s" direction="in"/><arg name="value" type="v" direction="in"/></method>\n'
            + '    <method name="GetAll"><arg name="interface_name" type="s" direction="in"/><arg name="props" type="a{sv}" direction="out"/></method>\n'
            + '    <signal name="PropertiesChanged"><arg name="interface_name" type="s"/><arg name="changed_properties" type="a{sv}"/><arg name="invalidated_properties" type="as"/></signal>\n'
            + '  </interface>\n'
        )
        if found:
            for iface in self.objects[idx].ifaces:
                xml += '  <interface name="' + iface.name + '">\n'
                xml += iface.methods_xml
                for p in iface.props:
                    var access = "readwrite" if p.writable else "read"
                    xml += '    <property name="' + p.name + '" type="' + p.sig + '" access="' + access + '"/>\n'
                xml += "  </interface>\n"
        for c in children:
            xml += '  <node name="' + c + '"/>\n'
        xml += "</node>\n"
        return xml^


def _validate_call_signature(msg: Message, expected: String) raises:
    if msg.header.signature != expected:
        raise Error(
            "D-Bus error " + ERR_INVALID_ARGS + ": signature mismatch: expected '" + expected
            + "', got '" + msg.header.signature + "'"
        )


def _validate_empty_body(msg: Message) raises:
    if len(msg.body) > 0:
        raise Error("D-Bus error " + ERR_INVALID_ARGS + ": unexpected trailing argument bytes")


def _machine_id() -> String:
    """`/etc/machine-id`, else `/var/lib/dbus/machine-id`, else 32 zeros."""
    for candidate in ["/etc/machine-id", "/var/lib/dbus/machine-id"]:
        try:
            with open(candidate, "r") as f:
                var raw = String(f.read())
                var trimmed = String(raw.strip())
                if trimmed.byte_length() > 0:
                    return trimmed
        except:
            pass
    return "00000000000000000000000000000000"


def _values_of(msg: Message) raises -> List[Value]:
    """Decodes every value of a message body, typed by the header SIGNATURE (a body has no
    variant wrapper, so `read_value` would read a signature that is not there)."""
    var out = List[Value]()
    var dec = msg.decoder()
    for t in Signature.new(msg.header.signature).complete_types():
        out.append(dec.decode_value_with_validated_sig(t))
    return out^


def _lookup_iface(server: ObjectServer, path: String, iface_name: String) raises -> Interface:
    var got = server.get_interface(path, iface_name)
    if got:
        return got.value().copy()
    if not server.has_object(path):
        raise Error("D-Bus error " + ERR_UNKNOWN_OBJECT + ": No object at " + path)
    raise Error("D-Bus error " + ERR_UNKNOWN_INTERFACE + ": No interface " + iface_name + " at " + path)


def _find_prop(iface: Interface, name: String) -> Optional[PropDef]:
    for p in iface.props:
        if p.name == name:
            return Optional[PropDef](p.copy())
    return None


def _invoke_properties(mut conn: Connection, path: String, member: String, msg: Message) raises -> CallResult:
    var dec = msg.decoder()
    if member == "Get":
        _validate_call_signature(msg, "ss")
        var target = dec.read_str()
        var prop_name = dec.read_str()
        if dec.remaining() != 0:
            raise Error("D-Bus error " + ERR_INVALID_ARGS + ": trailing bytes in Properties.Get")
        var iface = _lookup_iface(conn.server, path, target)
        if not _find_prop(iface, prop_name) or not iface.has_getter:
            raise Error("D-Bus error " + ERR_UNKNOWN_PROPERTY + ": unknown property " + prop_name)
        var val = iface.get_property(conn, path, prop_name)
        var vals = List[Value]()
        vals.append(Value.of_variant(val^))
        return CallResult(vals^)
    if member == "Set":
        _validate_call_signature(msg, "ssv")
        var target = dec.read_str()
        var prop_name = dec.read_str()
        var val = dec.read_value()
        if dec.remaining() != 0:
            raise Error("D-Bus error " + ERR_INVALID_ARGS + ": trailing bytes in Properties.Set")
        var iface = _lookup_iface(conn.server, path, target)
        var prop = _find_prop(iface, prop_name)
        if not prop or not iface.has_setter:
            raise Error("D-Bus error " + ERR_UNKNOWN_PROPERTY + ": unknown property " + prop_name)
        if not prop.value().writable:
            raise Error("D-Bus error " + ERR_PROPERTY_READ_ONLY + ": property " + prop_name + " is read-only")
        _ = iface.set_property(conn, path, prop_name, val)
        return CallResult(List[Value]())
    if member == "GetAll":
        _validate_call_signature(msg, "s")
        var target = dec.read_str()
        if dec.remaining() != 0:
            raise Error("D-Bus error " + ERR_INVALID_ARGS + ": trailing bytes in Properties.GetAll")
        var keys = List[Value]()
        var vals = List[Value]()
        var ifaces = List[Interface]()
        if target.byte_length() == 0:
            if not conn.server.has_object(path):
                raise Error("D-Bus error " + ERR_UNKNOWN_OBJECT + ": No object at " + path)
            ifaces = conn.server.all_interfaces(path)
        else:
            ifaces.append(_lookup_iface(conn.server, path, target))
        for iface in ifaces:
            if not iface.has_getter:
                continue
            for p in iface.props:
                try:
                    var v = iface.get_property(conn, path, p.name)
                    keys.append(Value.of_str(p.name))
                    vals.append(Value.of_variant(v^))
                except:
                    pass
        var dict_vals = List[Value]()
        dict_vals.append(Value.of_dict("s", "v", keys^, vals^))
        return CallResult(dict_vals^)
    raise Error("D-Bus error " + ERR_UNKNOWN_METHOD + ": unknown Properties method " + member)


def _call_checked(mut conn: Connection, iface: Interface, ctx: CallContext, member: String, msg: Message) raises -> CallResult:
    var expected = iface.expected_signature(member)
    if expected:
        _validate_call_signature(msg, expected.value())
    var dec = msg.decoder()
    var reply = iface.call(conn, ctx, member, dec)
    if dec.remaining() != 0:
        raise Error(
            "D-Bus error " + ERR_INVALID_ARGS + ": " + String(dec.remaining())
            + " trailing unconsumed argument byte(s) in " + member
        )
    return reply^


def _invoke_method(mut conn: Connection, msg: Message) raises -> CallResult:
    """Rust `invoke_method`: Peer, Introspectable, Properties, then the registered interfaces."""
    if not msg.header.path:
        raise Error("D-Bus error " + ERR_UNKNOWN_OBJECT + ": missing object path")
    if not msg.header.member:
        raise Error("D-Bus error " + ERR_UNKNOWN_METHOD + ": missing member name")
    var path = msg.header.path.value()
    var member = msg.header.member.value()
    var iface_name = String("")
    var has_iface = False
    if msg.header.interface:
        iface_name = msg.header.interface.value()
        has_iface = True

    if has_iface and iface_name == PEER_IFACE:
        if member == "Ping":
            _validate_call_signature(msg, "")
            _validate_empty_body(msg)
            return CallResult(List[Value]())
        if member == "GetMachineId":
            _validate_call_signature(msg, "")
            _validate_empty_body(msg)
            var vals = List[Value]()
            vals.append(Value.of_str(_machine_id()))
            return CallResult(vals^)
        raise Error("D-Bus error " + ERR_UNKNOWN_METHOD + ": unknown Peer method " + member)

    if has_iface and iface_name == INTROSPECTABLE_IFACE:
        if member == "Introspect":
            _validate_call_signature(msg, "")
            _validate_empty_body(msg)
            var xml = conn.server.introspect(path)
            var vals = List[Value]()
            vals.append(Value.of_str(xml))
            return CallResult(vals^)
        raise Error("D-Bus error " + ERR_UNKNOWN_METHOD + ": unknown Introspectable method " + member)

    if has_iface and iface_name == PROPERTIES_IFACE:
        return _invoke_properties(conn, path, member, msg)

    var ctx = CallContext(path, member, Bool(msg.header.sender), msg.header.sender.value() if msg.header.sender else String(""))
    if has_iface:
        var got = conn.server.get_interface(path, iface_name)
        if not got:
            if not conn.server.has_object(path):
                raise Error("D-Bus error " + ERR_UNKNOWN_OBJECT + ": No object at " + path)
            raise Error("D-Bus error " + ERR_UNKNOWN_INTERFACE + ": No interface " + iface_name + " at " + path)
        return _call_checked(conn, got.value(), ctx, member, msg)
    var ifaces = conn.server.all_interfaces(path)
    if len(ifaces) == 0:
        raise Error("D-Bus error " + ERR_UNKNOWN_OBJECT + ": No object at " + path)
    for iface in ifaces:
        try:
            return _call_checked(conn, iface, ctx, member, msg)
        except e:
            if error_name_of(e) == ERR_UNKNOWN_METHOD:
                continue
            raise e^
    raise Error("D-Bus error " + ERR_UNKNOWN_METHOD + ": unknown method " + member + " at " + path)


def _ingest_fds(unix_fd: Bool, mut pending: List[Int32], mut recv: List[Int32]) raises:
    if len(recv) == 0:
        return
    if not unix_fd:
        for f in recv:
            OwnedFd(f).close()
        recv.clear()
        raise Error("I/O error: unexpected Unix file descriptor received without NEGOTIATE_UNIX_FD")
    if len(pending) + len(recv) > MAX_FRAME_FDS:
        for f in recv:
            OwnedFd(f).close()
        recv.clear()
        raise Error("D-Bus protocol error: incoming D-Bus frame exceeded maximum of 256 Unix file descriptors")
    for f in recv:
        pending.append(f)
    recv.clear()


def _route_signal(mut subs: List[SubscriptionEntry], var msg: Message) raises:
    var matching = List[Int]()
    for i in range(len(subs)):
        if subs[i].rule.matches(msg):
            matching.append(i)
    if len(matching) == 0:
        return
    var last = matching.pop()
    for idx in matching:
        var dup = List[Int32]()
        for f in msg.fds:
            dup.append(dup_cloexec(f).raw())
        var copy = msg.copy()
        copy.fds = dup^
        if len(subs[idx].queue) >= MAX_SUBSCRIPTION_QUEUE:
            _ = subs[idx].queue.pop(0)
        subs[idx].queue.append(copy^)
    if len(subs[last].queue) >= MAX_SUBSCRIPTION_QUEUE:
        _ = subs[last].queue.pop(0)
    subs[last].queue.append(msg^)


struct Connection(Movable):
    """Synchronous D-Bus connection. Use `Connection.session()` or `Connection.connect_address`."""

    var fd: Int32
    var unique_name: String
    var has_unique_name: Bool
    var unix_fd: Bool
    var next_serial_value: UInt32
    var closed: Bool
    var dispatch_depth: Int
    var reply_wakeup: Wakeup
    var head: List[UInt8]
    var head_filled: Int
    var body: List[UInt8]
    var body_fixed: FixedHeader
    var in_body: Bool
    var pending_fds: List[Int32]
    var in_flight: List[UInt32]
    var pending_serials: List[UInt32]
    var pending_msgs: List[Message]
    var subscriptions: List[SubscriptionEntry]
    var next_sub_id: Int
    var server: ObjectServer
    var user_keys: List[String]
    var user_vals: List[Value]

    def __init__(
        out self, fd: Int32, unique_name: Optional[String], unix_fd: Bool
    ) raises:
        self.fd = fd
        self.unique_name = unique_name.value() if unique_name else String("")
        self.has_unique_name = Bool(unique_name)
        self.unix_fd = unix_fd
        self.next_serial_value = 1
        self.closed = False
        self.dispatch_depth = 0
        self.reply_wakeup = Wakeup()
        self.head = List[UInt8](length=16, fill=0)
        self.head_filled = 0
        self.body = List[UInt8]()
        self.body_fixed = FixedHeader(False, MessageType.Signal, 0, 0, 0, 0, 0)
        self.in_body = False
        self.pending_fds = List[Int32]()
        self.in_flight = List[UInt32]()
        self.pending_serials = List[UInt32]()
        self.pending_msgs = List[Message]()
        self.subscriptions = List[SubscriptionEntry]()
        self.next_sub_id = 1
        self.server = ObjectServer()
        self.user_keys = List[String]()
        self.user_vals = List[Value]()

    # --- construction ---

    @staticmethod
    def session() raises -> Connection:
        return Connection.connect_addr(Address.session(), DEFAULT_TIMEOUT_NS)

    @staticmethod
    def system() raises -> Connection:
        return Connection.connect_addr(Address.system(), DEFAULT_TIMEOUT_NS)

    @staticmethod
    def connect_address(address: String, timeout_ns: Int) raises -> Connection:
        return Connection.connect_addr(Address.parse(address), timeout_ns)

    @staticmethod
    def connect_addr(addr: Address, timeout_ns: Int) raises -> Connection:
        """Connects, authenticates (EXTERNAL + NEGOTIATE_UNIX_FD), then calls `Hello`."""
        var deadline = Optional[Instant](Instant(now_nanos() + timeout_ns))
        var sock = addr.connect_until(deadline)
        var auth = authenticate(sock.raw(), geteuid(), deadline)
        var conn = Connection(sock.raw(), None, auth.unix_fd)
        var reply = conn.call_message(
            Optional[String](DBUS_DEST), DBUS_PATH, Optional[String](DBUS_IFACE), "Hello", List[Value](), timeout_ns, -1
        )
        var vals = _values_of(reply)
        conn.unique_name = vals[0].s if len(vals) > 0 else String("")
        conn.has_unique_name = True
        return conn^

    @staticmethod
    def from_test_fd(fd: Int32, unique_name: Optional[String], unix_fd: Bool) raises -> Connection:
        """Wraps an already authenticated descriptor (socketpair tests)."""
        set_nonblocking(fd, True)
        return Connection(fd, unique_name, unix_fd)

    def close(mut self):
        self.closed = True
        self.reply_wakeup.wake()
        _ = _shutdown(self.fd)

    def is_closed(self) -> Bool:
        return self.closed

    def next_serial(mut self) -> UInt32:
        while True:
            var s = self.next_serial_value
            self.next_serial_value += 1
            if s != 0:
                return s

    # --- user-data store (replaces handler-owned state) ---

    def set_user_value(mut self, key: String, value: Value):
        for i in range(len(self.user_keys)):
            if self.user_keys[i] == key:
                self.user_vals[i] = value.copy()
                return
        self.user_keys.append(key)
        self.user_vals.append(value.copy())

    def get_user_value(self, key: String) -> Optional[Value]:
        for i in range(len(self.user_keys)):
            if self.user_keys[i] == key:
                return Optional[Value](self.user_vals[i].copy())
        return None

    # --- sending ---

    def send_message_deadline(mut self, msg: Message, deadline: Optional[Instant]) raises:
        if self.closed:
            raise _io_closed()
        if len(msg.fds) > 0 and not self.unix_fd:
            raise Error("D-Bus protocol error: peer did not negotiate Unix FD passing")
        var wire = msg.to_wire_bytes()
        var offset = 0
        var fds_sent = False
        var failure = String("")
        var failed = False
        while offset < len(wire):
            # macOS returns EMSGSIZE (not a short write) when one stream send is larger than the
            # socket send buffer (about 8 KiB), so each sendmsg carries at most SEND_CHUNK bytes.
            var chunk = List[UInt8]()
            var end = min(len(wire), offset + SEND_CHUNK)
            for i in range(offset, end):
                chunk.append(wire[i])
            var send_fds = List[Int32]()
            if not fds_sent:
                send_fds = msg.fds.copy()
            try:
                var n = send_with_fds(self.fd, chunk, send_fds)
                if n == 0:
                    failed = True
                    failure = "I/O error: D-Bus socket closed on write"
                    break
                offset += n
                fds_sent = True
            except e:
                if is_would_block(e):
                    try:
                        var ms = remaining_poll_ms(deadline)
                        var fds = List[PollFd]()
                        fds.append(PollFd(self.fd, POLLOUT))
                        var ready = poll(fds, ms)
                        if ready == 0:
                            failed = True
                            failure = "timed out"
                            break
                    except pe:
                        if is_timed_out(pe):
                            failed = True
                            failure = "timed out"
                            break
                        failed = True
                        failure = String(pe)
                        break
                else:
                    failed = True
                    failure = String(e)
                    break
        if failed and offset > 0:
            self.close()
        if failed:
            if failure == "timed out":
                raise timed_out_error()
            raise Error(failure)

    # --- reading ---

    def _read_frame_step(mut self) raises -> ReadStep:
        if not self.in_body:
            var need = 16 - self.head_filled
            var buf = List[UInt8](length=need, fill=0)
            var fds = List[Int32]()
            var n: Int
            try:
                n = recv_with_fds(self.fd, buf, fds)
            except e:
                if is_would_block(e):
                    return ReadStep(READ_WOULD_BLOCK, List[UInt8](), self.body_fixed)
                raise e^
            if n == 0:
                raise Error("I/O error: D-Bus peer closed connection")
            _ingest_fds(self.unix_fd, self.pending_fds, fds)
            for i in range(n):
                self.head[self.head_filled + i] = buf[i]
            self.head_filled += n
            if self.head_filled < 16:
                return ReadStep(READ_NEED_MORE, List[UInt8](), self.body_fixed)
            var fixed = parse_fixed_header(self.head)
            if fixed.total_len == 16:
                var raw = self.head.copy()
                self.head_filled = 0
                return ReadStep(READ_FRAME, raw.copy(), fixed.copy())
            self.body = self.head.copy()
            self.body_fixed = fixed^
            self.in_body = True
            return ReadStep(READ_NEED_MORE, List[UInt8](), self.body_fixed)
        var total = self.body_fixed.total_len
        var want = total - len(self.body)
        if want > FRAME_READ_CHUNK:
            want = FRAME_READ_CHUNK
        var buf2 = List[UInt8](length=want, fill=0)
        var fds2 = List[Int32]()
        var n2: Int
        try:
            n2 = recv_with_fds(self.fd, buf2, fds2)
        except e:
            if is_would_block(e):
                return ReadStep(READ_WOULD_BLOCK, List[UInt8](), self.body_fixed)
            raise e^
        if n2 == 0:
            raise Error("I/O error: D-Bus peer closed connection mid-frame")
        _ingest_fds(self.unix_fd, self.pending_fds, fds2)
        for i in range(n2):
            self.body.append(buf2[i])
        if len(self.body) < total:
            return ReadStep(READ_NEED_MORE, List[UInt8](), self.body_fixed)
        var raw2 = self.body.copy()
        self.body = List[UInt8]()
        self.in_body = False
        self.head_filled = 0
        return ReadStep(READ_FRAME, raw2^, self.body_fixed.copy())

    def _poison_reader(mut self):
        self.head_filled = 0
        self.in_body = False
        self.body = List[UInt8]()
        for f in self.pending_fds:
            OwnedFd(f).close()
        self.pending_fds = List[Int32]()
        self.close()

    def read_and_route(
        mut self, wait_serial: Int
    ) raises -> Tuple[Bool, Message, List[Message]]:
        """Reads frames until the wait serial's reply, the batch limit, or EAGAIN. Replies for other
        in-flight serials are parked; signals go to subscriptions. Returns (found, reply, calls)."""
        if self.closed:
            raise _io_closed()
        var matched = False
        var reply = Message(
            _empty_header(), List[UInt8](), List[Int32]()
        )
        var calls = List[Message]()
        var wake_others = False
        while True:
            if len(calls) >= MAX_METHOD_CALL_BATCH:
                break
            var step: ReadStep
            try:
                step = self._read_frame_step()
            except e:
                self._poison_reader()
                raise e^
            if step.kind == READ_NEED_MORE:
                continue
            if step.kind == READ_WOULD_BLOCK:
                break
            var parsed: ParsedHeader
            try:
                parsed = parse_header_with_fixed(step.raw, step.fixed)
            except e:
                self._poison_reader()
                raise e^
            var need_fds = Int(parsed.header.unix_fds)
            var have_fds = len(self.pending_fds)
            if have_fds != need_fds:
                self._poison_reader()
                raise Error(
                    "D-Bus protocol error: D-Bus header declared " + String(need_fds) + " Unix FDs, "
                    + String(have_fds) + " queued"
                )
            var msg_fds = List[Int32]()
            for i in range(need_fds):
                msg_fds.append(self.pending_fds[i])
            var rest = List[Int32]()
            for i in range(need_fds, len(self.pending_fds)):
                rest.append(self.pending_fds[i])
            self.pending_fds = rest^
            var msg: Message
            try:
                msg = Message.from_parsed_header(parsed.copy(), step.raw.copy(), msg_fds^)
            except e:
                self._poison_reader()
                raise e^
            var mtype = msg.header.msg_type
            if mtype == MessageType.MethodCall:
                calls.append(msg^)
            elif mtype == MessageType.MethodReturn or mtype == MessageType.Error:
                if msg.header.reply_serial:
                    var rs = msg.header.reply_serial.value()
                    if wait_serial == Int(rs) and not matched:
                        reply = msg^
                        matched = True
                        break
                    elif _contains_u32(self.in_flight, rs):
                        self.pending_serials.append(rs)
                        self.pending_msgs.append(msg^)
                        wake_others = True
            else:
                _route_signal(self.subscriptions, msg^)
        if wake_others:
            self.reply_wakeup.wake()
        return (matched, reply^, calls^)

    def _take_reply(mut self, serial: UInt32) -> Optional[Message]:
        for i in range(len(self.pending_serials)):
            if self.pending_serials[i] == serial:
                var m = self.pending_msgs[i].copy()
                _ = self.pending_serials.pop(i)
                _ = self.pending_msgs.pop(i)
                return Optional[Message](m^)
        return None

    def _dispatch_incoming_call(mut self, call_msg: Message) raises:
        var prev = self.dispatch_depth
        self.dispatch_depth += 1
        try:
            if prev >= MAX_DISPATCH_DEPTH:
                if (Int(call_msg.header.flags) & Int(FLAG_NO_REPLY_EXPECTED)) == 0:
                    var serial = self.next_serial()
                    var reply = Message.error_reply(
                        serial,
                        call_msg.header.serial,
                        call_msg.header.sender,
                        ERR_LIMITS_EXCEEDED,
                        "maximum re-entrant dispatch depth exceeded",
                    )
                    try:
                        self.send_message_deadline(reply, Optional[Instant](Instant(now_nanos() + DEFAULT_TIMEOUT_NS)))
                    except:
                        pass
                self.dispatch_depth -= 1
                return
            self._dispatch_method_call(call_msg)
        except e:
            self.dispatch_depth -= 1
            raise e^
        self.dispatch_depth -= 1

    def _dispatch_method_call(mut self, msg: Message) raises:
        """Runs one incoming call and sends its METHOD_RETURN or ERROR unless NO_REPLY_EXPECTED."""
        var result: CallResult
        var failed_text = String("")
        var failed = False
        try:
            result = _invoke_method(self, msg)
        except e:
            failed = True
            failed_text = String(e)
            result = CallResult.fail(ERR_FAILED, String(e))
        if (Int(msg.header.flags) & Int(FLAG_NO_REPLY_EXPECTED)) != 0:
            return
        var serial = self.next_serial()
        var reply: Message
        if result.ok:
            var enc = encode_body(result.values)
            reply = Message.method_return_encoded(serial, msg.header.serial, msg.header.sender, enc^)
        else:
            var name = result.err_name
            if failed and name == ERR_FAILED and error_name_of(Error(failed_text)) != "":
                name = error_name_of(Error(failed_text))
            reply = Message.error_reply(serial, msg.header.serial, msg.header.sender, name, result.err_message)
        try:
            self.send_message_deadline(reply, Optional[Instant](Instant(now_nanos() + DEFAULT_TIMEOUT_NS)))
        except:
            pass

    def pump_incoming(mut self) raises:
        var r = self.read_and_route(-1)
        for c in r[2]:
            self._dispatch_incoming_call(c.copy())

    # --- calls ---

    def call_message(
        mut self,
        destination: Optional[String],
        path: String,
        interface: Optional[String],
        member: String,
        var args: List[Value],
        timeout_ns: Int,
        cancel_fd: Int32,
    ) raises -> Message:
        """Sends a METHOD_CALL and waits for its reply, dispatching incoming calls meanwhile."""
        var serial = self.next_serial()
        var msg = Message.method_call(serial, destination, path, interface, member, FLAG_NONE, args^)
        self.in_flight.append(serial)
        try:
            var reply = self._call_inner(msg^, serial, timeout_ns, cancel_fd)
            self._forget_serial(serial)
            return reply^
        except e:
            self._forget_serial(serial)
            raise e^

    def _forget_serial(mut self, serial: UInt32):
        for i in range(len(self.in_flight)):
            if self.in_flight[i] == serial:
                _ = self.in_flight.pop(i)
                break
        for i in range(len(self.pending_serials)):
            if self.pending_serials[i] == serial:
                _ = self.pending_serials.pop(i)
                _ = self.pending_msgs.pop(i)
                break

    def _call_inner(mut self, var msg: Message, serial: UInt32, timeout_ns: Int, cancel_fd: Int32) raises -> Message:
        var deadline = Optional[Instant](Instant(now_nanos() + timeout_ns))
        self.send_message_deadline(msg, deadline)
        var reply: Message
        while True:
            var parked = self._take_reply(serial)
            if parked:
                reply = parked.value().copy()
                break
            var r = self.read_and_route(Int(serial))
            if r[0]:
                reply = r[1].copy()
                for c in r[2]:
                    self._dispatch_incoming_call(c.copy())
                break
            var calls = r[2].copy()
            if len(calls) > 0:
                for c in calls:
                    self._dispatch_incoming_call(c.copy())
                var again = self._take_reply(serial)
                if again:
                    reply = again.value().copy()
                    break
                continue
            self.reply_wakeup.clear()
            var again2 = self._take_reply(serial)
            if again2:
                reply = again2.value().copy()
                break
            if self.closed:
                raise _io_closed()
            var sources = List[PollSource]()
            sources.append(PollSource.read(self.fd))
            sources.append(PollSource.read(self.reply_wakeup.as_fd()))
            var active = 2
            if cancel_fd >= 0:
                sources.append(PollSource.optional_read(cancel_fd))
                active = 3
            var sub = List[PollSource]()
            for i in range(active):
                sub.append(sources[i])
            var ready = poll_until(sub, deadline)
            if not ready:
                raise timed_out_error()
            if active == 3 and sub[2].is_readable():
                raise cancelled_error()
            if sub[1].is_readable() and len(self.pending_msgs) > 0:
                self.reply_wakeup.wake()
        if reply.header.msg_type == MessageType.Error:
            var name = ERR_FAILED
            if reply.header.error_name:
                name = reply.header.error_name.value()
            var text = String("")
            if reply.header.signature.startswith("s"):
                try:
                    var dec = reply.decoder()
                    text = dec.read_str()
                except:
                    text = String("")
            raise Error("D-Bus error " + name + ": " + text)
        return reply^

    def call(
        mut self,
        destination: Optional[String],
        path: String,
        interface: Optional[String],
        member: String,
        var args: List[Value],
        timeout_ns: Int,
    ) raises -> List[Value]:
        """Synchronous call; returns the reply's body values."""
        var reply = self.call_message(destination, path, interface, member, args^, timeout_ns, -1)
        return _values_of(reply)

    def call_noreply(
        mut self,
        destination: Optional[String],
        path: String,
        interface: Optional[String],
        member: String,
        var args: List[Value],
    ) raises:
        var serial = self.next_serial()
        var msg = Message.method_call(serial, destination, path, interface, member, FLAG_NO_REPLY_EXPECTED, args^)
        self.send_message_deadline(msg, Optional[Instant](Instant(now_nanos() + DEFAULT_TIMEOUT_NS)))

    def get_property(
        mut self, destination: String, path: String, interface: String, property: String, timeout_ns: Int
    ) raises -> Value:
        var args = List[Value]()
        args.append(Value.of_str(interface))
        args.append(Value.of_str(property))
        var vals = self.call(Optional[String](destination), path, Optional[String](PROPERTIES_IFACE), "Get", args^, timeout_ns)
        if len(vals) == 0:
            raise Error("D-Bus protocol error: property " + interface + "." + property + " had unexpected type")
        return vals[0].unwrap_variants()

    def release_name(mut self, name: String, timeout_ns: Int) raises -> UInt32:
        var args = List[Value]()
        args.append(Value.of_str(name))
        var vals = self.call(Optional[String](DBUS_DEST), DBUS_PATH, Optional[String](DBUS_IFACE), "ReleaseName", args^, timeout_ns)
        return UInt32(vals[0].u) if len(vals) > 0 else UInt32(0)

    def emit_signal(
        mut self, destination: Optional[String], path: String, interface: String, member: String, var values: List[Value]
    ) raises:
        """Sends a SIGNAL message (no reply expected)."""
        var serial = self.next_serial()
        var msg = Message.signal(serial, destination, path, interface, member, values^)
        self.send_message_deadline(msg, Optional[Instant](Instant(now_nanos() + DEFAULT_TIMEOUT_NS)))

    def request_name(mut self, name: String, flags: UInt32, timeout_ns: Int) raises -> UInt32:
        var args = List[Value]()
        args.append(Value.of_str(name))
        args.append(Value.of_u32(flags))
        var vals = self.call(Optional[String](DBUS_DEST), DBUS_PATH, Optional[String](DBUS_IFACE), "RequestName", args^, timeout_ns)
        return UInt32(vals[0].u) if len(vals) > 0 else UInt32(0)

    def name_has_owner(mut self, name: String, timeout_ns: Int) raises -> Bool:
        var args = List[Value]()
        args.append(Value.of_str(name))
        var vals = self.call(Optional[String](DBUS_DEST), DBUS_PATH, Optional[String](DBUS_IFACE), "NameHasOwner", args^, timeout_ns)
        return vals[0].as_bool().value() if len(vals) > 0 and vals[0].as_bool() else False

    def subscribe(mut self, var rule: MatchRule, timeout_ns: Int) raises -> Int:
        """Adds a signal subscription. On a bus connection also calls `AddMatch`."""
        var rule_str = rule.to_rule_string()
        var id = self.next_sub_id
        self.next_sub_id += 1
        self.subscriptions.append(SubscriptionEntry(id, rule^, List[Message]()))
        if self.has_unique_name:
            var args = List[Value]()
            args.append(Value.of_str(rule_str))
            try:
                _ = self.call(Optional[String](DBUS_DEST), DBUS_PATH, Optional[String](DBUS_IFACE), "AddMatch", args^, timeout_ns)
            except e:
                _ = self._remove_subscription(id)
                raise e^
        return id

    def _remove_subscription(mut self, id: Int) -> Optional[MatchRule]:
        for i in range(len(self.subscriptions)):
            if self.subscriptions[i].id == id:
                var rule = self.subscriptions[i].rule.copy()
                _ = self.subscriptions.pop(i)
                return Optional[MatchRule](rule^)
        return None

    def unsubscribe(mut self, id: Int) raises:
        var removed = self._remove_subscription(id)
        if removed and self.has_unique_name:
            var args = List[Value]()
            args.append(Value.of_str(removed.value().to_rule_string()))
            try:
                self.call_noreply(Optional[String](DBUS_DEST), DBUS_PATH, Optional[String](DBUS_IFACE), "RemoveMatch", args^)
            except:
                pass

    def try_next_signal(mut self, id: Int) -> Optional[Message]:
        for i in range(len(self.subscriptions)):
            if self.subscriptions[i].id == id:
                if len(self.subscriptions[i].queue) == 0:
                    return None
                var m = self.subscriptions[i].queue[0].copy()
                _ = self.subscriptions[i].queue.pop(0)
                return Optional[Message](m^)
        return None

    def wait_signal(mut self, id: Int, timeout_ns: Int, cancel_fd: Int32) raises -> Message:
        """Waits for the next signal for `id` (`timeout_ns < 0` waits forever), pumping calls meanwhile."""
        var deadline = Optional[Instant]()
        if timeout_ns >= 0:
            deadline = Optional[Instant](Instant(now_nanos() + timeout_ns))
        while True:
            var got = self.try_next_signal(id)
            if got:
                return got.value().copy()
            self.pump_incoming()
            var got2 = self.try_next_signal(id)
            if got2:
                return got2.value().copy()
            var sources = List[PollSource]()
            sources.append(PollSource.read(self.fd))
            var active = 1
            if cancel_fd >= 0:
                sources.append(PollSource.optional_read(cancel_fd))
                active = 2
            var ready = poll_until(sources, deadline)
            if not ready:
                raise timed_out_error()
            if active == 2 and sources[1].is_readable():
                raise cancelled_error()

    def serve_at(mut self, path: String, var iface: Interface) -> Bool:
        return self.server.serve_at(path, iface^)

    def remove_interface(mut self, path: String, interface_name: String) -> Bool:
        return self.server.remove_interface(path, interface_name)


def _shutdown(fd: Int32) -> Int32:
    return external_call["shutdown", Int32, Int32, Int32](fd, 2)


def _empty_header() -> Header:
    return Header(MessageType.Signal, FLAG_NONE, 0)


def _contains_u32(xs: List[UInt32], v: UInt32) -> Bool:
    for x in xs:
        if x == v:
            return True
    return False
