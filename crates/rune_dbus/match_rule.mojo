# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-dbus/src/match_rule.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""D-Bus signal match rule builder, wire rule serializer, and client-side message matcher.

Deviations from Rust:
- Builder methods take `var self` and return the rule (Rust: consuming `mut self`).
- Rust `Vec<(u8, String)>` args are two parallel lists (`arg_index`, `arg_value`).
- Rust `Option<String>` fields are `Optional[String]`; `Option<MessageType>` is `Optional[MessageType]`.
- `decode_leading_args` returns a value list plus a presence list, not `Option<Vec<Option<String>>>`."""

from rune_dbus.message import Message, MessageType
from rune_dbus.decode import Decoder
from rune_dbus.value import ValueKind
from rune_dbus.names import Signature


def push_quoted(mut out: String, val: String):
    out += "'"
    for ch in val.codepoint_slices():
        if ch == "'":
            out += "'\\''"
        else:
            out += ch
    out += "'"


def push_kv(mut out: String, key: String, val: String):
    if out.byte_length() > 0:
        out += ","
    out += key
    out += "="
    push_quoted(out, val)


def path_in_namespace(path: String, ns: String) -> Bool:
    if path == ns:
        return True
    if ns == "/":
        return path.startswith("/")
    if not path.startswith(ns):
        return False
    var b = path.as_bytes()
    var nb = ns.byte_length()
    return nb < len(b) and b[nb] == UInt8(ord("/"))


def name_in_namespace(name: String, ns: String) -> Bool:
    if name == ns:
        return True
    if not name.startswith(ns):
        return False
    var b = name.as_bytes()
    var nb = ns.byte_length()
    return nb < len(b) and b[nb] == UInt8(ord("."))


struct MatchRule(Copyable):
    var msg_type: Optional[MessageType]
    var sender: Optional[String]
    var interface: Optional[String]
    var member: Optional[String]
    var path: Optional[String]
    var path_namespace: Optional[String]
    var destination: Optional[String]
    var arg0namespace: Optional[String]
    var arg_index: List[UInt8]
    var arg_value: List[String]

    def __init__(out self):
        self.msg_type = None
        self.sender = None
        self.interface = None
        self.member = None
        self.path = None
        self.path_namespace = None
        self.destination = None
        self.arg0namespace = None
        self.arg_index = List[UInt8]()
        self.arg_value = List[String]()

    @staticmethod
    def signal() -> MatchRule:
        var r = MatchRule()
        r.msg_type = MessageType.Signal
        return r^

    def with_sender(var self, sender: String) -> MatchRule:
        self.sender = sender
        return self^

    def with_interface(var self, interface: String) -> MatchRule:
        self.interface = interface
        return self^

    def with_member(var self, member: String) -> MatchRule:
        self.member = member
        return self^

    def with_path(var self, path: String) -> MatchRule:
        self.path = path
        return self^

    def with_path_namespace(var self, ns: String) -> MatchRule:
        self.path_namespace = ns
        return self^

    def with_destination(var self, dest: String) -> MatchRule:
        self.destination = dest
        return self^

    def with_arg0namespace(var self, ns: String) -> MatchRule:
        self.arg0namespace = ns
        return self^

    def with_arg(var self, index: UInt8, value: String) -> MatchRule:
        self.arg_index.append(index)
        self.arg_value.append(value)
        return self^

    def to_rule_string(self) -> String:
        """The comma-separated `key='value'` string expected by AddMatch."""
        var out = String()
        if self.msg_type:
            var label = String("signal")
            var t = self.msg_type.value()
            if t == MessageType.MethodCall:
                label = "method_call"
            elif t == MessageType.MethodReturn:
                label = "method_return"
            elif t == MessageType.Error:
                label = "error"
            push_kv(out, "type", label)
        if self.sender:
            push_kv(out, "sender", self.sender.value())
        if self.interface:
            push_kv(out, "interface", self.interface.value())
        if self.member:
            push_kv(out, "member", self.member.value())
        if self.path:
            push_kv(out, "path", self.path.value())
        if self.path_namespace:
            push_kv(out, "path_namespace", self.path_namespace.value())
        if self.destination:
            push_kv(out, "destination", self.destination.value())
        if self.arg0namespace:
            push_kv(out, "arg0namespace", self.arg0namespace.value())
        for k in range(len(self.arg_index)):
            if out.byte_length() > 0:
                out += ","
            out += "arg" + String(Int(self.arg_index[k])) + "="
            push_quoted(out, self.arg_value[k])
        return out^

    def matches(self, msg: Message) -> Bool:
        """True if `msg` matches every configured field. A unique-name sender rule (`:...`) requires
        equality; a well-known sender accepts the well-known name or any unique name."""
        if self.msg_type:
            if msg.header.msg_type != self.msg_type.value():
                return False
        if self.sender:
            if not msg.header.sender:
                return False
            var msg_sender = msg.header.sender.value()
            var rule_sender = self.sender.value()
            if rule_sender.startswith(":"):
                if msg_sender != rule_sender:
                    return False
            elif msg_sender != rule_sender and not msg_sender.startswith(":"):
                return False
        if self.interface:
            if not msg.header.interface or msg.header.interface.value() != self.interface.value():
                return False
        if self.member:
            if not msg.header.member or msg.header.member.value() != self.member.value():
                return False
        if self.path:
            if not msg.header.path or msg.header.path.value() != self.path.value():
                return False
        if self.path_namespace:
            if not msg.header.path:
                return False
            if not path_in_namespace(msg.header.path.value(), self.path_namespace.value()):
                return False
        if self.destination:
            if not msg.header.destination or msg.header.destination.value() != self.destination.value():
                return False
        if self.arg0namespace or len(self.arg_index) > 0:
            var max_idx = 0
            for k in range(len(self.arg_index)):
                if Int(self.arg_index[k]) > max_idx:
                    max_idx = Int(self.arg_index[k])
            var vals = List[String]()
            var has = List[Bool]()
            if not decode_leading_args(msg, max_idx + 1, vals, has):
                return False
            if self.arg0namespace:
                if len(has) == 0 or not has[0]:
                    return False
                if not name_in_namespace(vals[0], self.arg0namespace.value()):
                    return False
            for k in range(len(self.arg_index)):
                var idx = Int(self.arg_index[k])
                if idx >= len(has) or not has[idx]:
                    return False
                if vals[idx] != self.arg_value[k]:
                    return False
        return True

    def __eq__(self, other: Self) -> Bool:
        return self.to_rule_string() == other.to_rule_string()


def decode_leading_args(msg: Message, count: Int, mut vals: List[String], mut has: List[Bool]) -> Bool:
    """Decodes the first `count` complete arguments as strings (`s` and `o`). Returns False when a
    decode fails. `has[i]` is False for arguments that are not strings."""
    var dec = msg.decoder()
    var types: List[String]
    try:
        types = Signature(msg.header.signature.copy()).complete_types()
    except:
        return False
    var n = 0
    for ty in types:
        if n >= count:
            break
        try:
            var val = dec.decode_value_with_sig(ty)
            if val.kind == ValueKind.Str or val.kind == ValueKind.ObjectPath:
                vals.append(val.as_str().value() if val.kind == ValueKind.Str else val.as_object_path().value())
                has.append(True)
            else:
                vals.append(String())
                has.append(False)
        except:
            return False
        n += 1
    return True
