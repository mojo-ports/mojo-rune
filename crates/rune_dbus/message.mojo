# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-dbus/src/message.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""D-Bus v1 binary message framing, header fields (`1..=9`), and 8-byte header-end padding.

Deviations from Rust:
- `Message.method_call` / `signal` take a `List[Value]` body (Rust: generic `EncodeBody`).
- `Message.decode_body::<T>()` becomes `decode_body_as(expected_signature)` returning the
  decoded arguments as `List[Value]`; signature and trailing-byte checks are the same.
- `zeroize` (wipe on drop) is not modelled.
- Unix FDs are raw Int32 numbers; Rust `OwnedFd` ownership, `dup`, and close are not modelled.
- `into_method_error` returns `MethodErrorInfo`.
- Rust `Error::Protocol` values are raised `Error`s with the same Display text.
- The `unexpected variant value` header error prints the value's kind, not its Debug form."""

from rune_dbus.names import MAX_DEPTH, ObjectPath, Signature, bytes_of, protocol_error, validate_signature, parse_complete_type, validate_single_complete_type
from rune_dbus.encode import MAX_ARRAY_LEN, EncodedBody, Encoder, encode_body
from rune_dbus.decode import Decoder
from rune_dbus.error import MethodErrorInfo, ERR_FAILED
from rune_dbus.value import Value, ValueKind

comptime MAX_MESSAGE_LEN = 128 * 1024 * 1024
comptime PROTOCOL_VERSION: UInt8 = 1

comptime FIELD_INVALID: UInt8 = 0
comptime FIELD_PATH: UInt8 = 1
comptime FIELD_INTERFACE: UInt8 = 2
comptime FIELD_MEMBER: UInt8 = 3
comptime FIELD_ERROR_NAME: UInt8 = 4
comptime FIELD_REPLY_SERIAL: UInt8 = 5
comptime FIELD_DESTINATION: UInt8 = 6
comptime FIELD_SENDER: UInt8 = 7
comptime FIELD_SIGNATURE: UInt8 = 8
comptime FIELD_UNIX_FDS: UInt8 = 9

comptime FLAG_NONE: UInt8 = 0
comptime FLAG_NO_REPLY_EXPECTED: UInt8 = 0x1
comptime FLAG_NO_AUTO_START: UInt8 = 0x2
comptime FLAG_ALLOW_INTERACTIVE_AUTHORIZATION: UInt8 = 0x4


enum MessageType(Copyable, ImplicitlyCopyable, Equatable):
    case MethodCall
    case MethodReturn
    case Error
    case Signal


def message_type_from_u8(v: UInt8) raises -> MessageType:
    if v == 1:
        return MessageType.MethodCall
    if v == 2:
        return MessageType.MethodReturn
    if v == 3:
        return MessageType.Error
    if v == 4:
        return MessageType.Signal
    raise protocol_error("invalid D-Bus message type: " + String(Int(v)))


def message_type_to_u8(t: MessageType) -> UInt8:
    if t == MessageType.MethodCall:
        return 1
    if t == MessageType.MethodReturn:
        return 2
    if t == MessageType.Error:
        return 3
    return 4


struct Header(Copyable):
    var msg_type: MessageType
    var flags: UInt8
    var serial: UInt32
    var path: Optional[String]
    var interface: Optional[String]
    var member: Optional[String]
    var error_name: Optional[String]
    var reply_serial: Optional[UInt32]
    var destination: Optional[String]
    var sender: Optional[String]
    var signature: String
    var unix_fds: UInt32

    def __init__(out self, msg_type: MessageType, flags: UInt8, serial: UInt32):
        self.msg_type = msg_type
        self.flags = flags
        self.serial = serial
        self.path = None
        self.interface = None
        self.member = None
        self.error_name = None
        self.reply_serial = None
        self.destination = None
        self.sender = None
        self.signature = String()
        self.unix_fds = 0


struct FixedHeader(Copyable):
    var big_endian: Bool
    var msg_type: MessageType
    var flags: UInt8
    var serial: UInt32
    var fields_end: Int
    var header_len: Int
    var total_len: Int

    def __init__(
        out self,
        big_endian: Bool,
        msg_type: MessageType,
        flags: UInt8,
        serial: UInt32,
        fields_end: Int,
        header_len: Int,
        total_len: Int,
    ):
        self.big_endian = big_endian
        self.msg_type = msg_type
        self.flags = flags
        self.serial = serial
        self.fields_end = fields_end
        self.header_len = header_len
        self.total_len = total_len


struct ParsedHeader(Copyable):
    var header: Header
    var header_len: Int
    var total_len: Int
    var big_endian: Bool

    def __init__(out self, var header: Header, header_len: Int, total_len: Int, big_endian: Bool):
        self.header = header^
        self.header_len = header_len
        self.total_len = total_len
        self.big_endian = big_endian


def read_u32_at(prefix: List[UInt8], off: Int, big_endian: Bool) -> UInt32:
    var v: UInt32 = 0
    if big_endian:
        for k in range(4):
            v = (v << 8) | UInt32(prefix[off + k])
    else:
        var k = 3
        while k >= 0:
            v = (v << 8) | UInt32(prefix[off + k])
            k -= 1
    return v


def parse_fixed_header(prefix: List[UInt8]) raises -> FixedHeader:
    var big_endian: Bool
    if prefix[0] == UInt8(ord("l")):
        big_endian = False
    elif prefix[0] == UInt8(ord("B")):
        big_endian = True
    else:
        raise protocol_error("invalid D-Bus endian byte: 0x" + String(Int(prefix[0])))
    var msg_type = message_type_from_u8(prefix[1])
    var flags = prefix[2]
    if prefix[3] != PROTOCOL_VERSION:
        raise protocol_error("unsupported D-Bus protocol version: " + String(Int(prefix[3])))
    var body_len = Int(read_u32_at(prefix, 4, big_endian))
    var serial = read_u32_at(prefix, 8, big_endian)
    if serial == 0:
        raise protocol_error("received D-Bus message with serial 0")
    var fields_len = Int(read_u32_at(prefix, 12, big_endian))
    if fields_len > MAX_ARRAY_LEN:
        raise protocol_error("D-Bus header fields array exceeds 64 MiB limit")
    var header_unpadded = 16 + fields_len
    var header_len = (header_unpadded + 7) & ~7
    var total_len = header_len + body_len
    if total_len > MAX_MESSAGE_LEN:
        raise protocol_error("incoming D-Bus message exceeds 128 MiB limit")
    return FixedHeader(big_endian, msg_type, flags, serial, header_unpadded, header_len, total_len)


def parse_header_with_fixed(raw: List[UInt8], fixed: FixedHeader) raises -> ParsedHeader:
    if len(raw) < fixed.total_len:
        raise protocol_error("truncated D-Bus message frame")
    var head_bytes = List[UInt8]()
    for k in range(fixed.header_len):
        head_bytes.append(raw[k])
    var dec = Decoder(head_bytes^, fixed.big_endian, List[Int32]())
    dec.skip_bytes(16)
    var fields_end = fixed.fields_end
    var header = Header(fixed.msg_type, fixed.flags, fixed.serial)
    var seen = List[UInt64]()
    for _ in range(4):
        seen.append(0)
    while dec.pos < fields_end:
        dec.begin_struct()
        try:
            var code = dec.read_u8()
            if code == FIELD_INVALID:
                raise protocol_error("invalid D-Bus header field code 0")
            var word = Int(code >> 6)
            var bit = UInt64(1) << UInt64(code & 63)
            if (seen[word] & bit) != 0:
                raise protocol_error("duplicate D-Bus header field code " + String(Int(code)))
            seen[word] = seen[word] | bit
            dec.enter_depth()
            try:
                var sig = dec.read_signature_str()
                validate_single_complete_type(sig)
                if code == FIELD_PATH and sig == "o":
                    header.path = dec.read_object_path().as_str()
                elif code == FIELD_INTERFACE and sig == "s":
                    header.interface = dec.read_str()
                elif code == FIELD_MEMBER and sig == "s":
                    header.member = dec.read_str()
                elif code == FIELD_ERROR_NAME and sig == "s":
                    header.error_name = dec.read_str()
                elif code == FIELD_REPLY_SERIAL and sig == "u":
                    var reply_serial = dec.read_u32()
                    if reply_serial == 0:
                        raise protocol_error("D-Bus header REPLY_SERIAL must be non-zero")
                    header.reply_serial = reply_serial
                elif code == FIELD_DESTINATION and sig == "s":
                    header.destination = dec.read_str()
                elif code == FIELD_SENDER and sig == "s":
                    header.sender = dec.read_str()
                elif code == FIELD_SIGNATURE and sig == "g":
                    header.signature = dec.read_signature_str()
                elif code == FIELD_UNIX_FDS and sig == "u":
                    header.unix_fds = dec.read_u32()
                elif code >= FIELD_PATH and code <= FIELD_UNIX_FDS:
                    var other = dec.decode_variant_body(sig)
                    raise protocol_error(
                        "unexpected variant value for D-Bus header field " + String(Int(code))
                        + ": " + other.kind_name()
                    )
                else:
                    _ = dec.decode_variant_body(sig)
            except e:
                dec.leave_depth()
                raise e^
            dec.leave_depth()
        except e:
            dec.leave_depth()
            raise e^
        dec.end_struct()
    if dec.pos != fields_end:
        raise protocol_error("D-Bus header field overran fields array boundary")
    for k in range(fields_end, fixed.header_len):
        if raw[k] != 0:
            raise protocol_error("non-zero padding byte in D-Bus message header")
    return ParsedHeader(header^, fixed.header_len, fixed.total_len, fixed.big_endian)


def parse_header_checked(raw: List[UInt8]) raises -> ParsedHeader:
    if len(raw) < 16:
        raise protocol_error("truncated D-Bus message header")
    var prefix = List[UInt8]()
    for k in range(16):
        prefix.append(raw[k])
    var fixed = parse_fixed_header(prefix)
    return parse_header_with_fixed(raw, fixed)


struct Message(Copyable):
    var header: Header
    var body: List[UInt8]
    var big_endian: Bool
    var fds: List[Int32]

    def __init__(out self, var header: Header, var body: List[UInt8], var fds: List[Int32]):
        self.header = header^
        self.body = body^
        self.big_endian = False
        self.fds = fds^

    @staticmethod
    def method_call(
        serial: UInt32,
        destination: Optional[String],
        path: String,
        interface: Optional[String],
        member: String,
        flags: UInt8,
        var values: List[Value],
    ) raises -> Message:
        var encoded = encode_body(values)
        return Message.method_call_encoded(serial, destination, path, interface, member, flags, encoded^)

    @staticmethod
    def method_call_encoded(
        serial: UInt32,
        destination: Optional[String],
        path: String,
        interface: Optional[String],
        member: String,
        flags: UInt8,
        var encoded: EncodedBody,
    ) raises -> Message:
        var obj_path = ObjectPath.new(path)
        var h = Header(MessageType.MethodCall, flags, serial)
        h.path = obj_path.as_str()
        h.interface = interface
        h.member = member
        h.destination = destination
        h.signature = encoded.signature.copy()
        h.unix_fds = UInt32(len(encoded.fds))
        var m = Message(h^, encoded.bytes.copy(), encoded.fds.copy())
        return m^

    @staticmethod
    def method_return_encoded(
        serial: UInt32, reply_serial: UInt32, destination: Optional[String], var encoded: EncodedBody
    ) -> Message:
        var h = Header(MessageType.MethodReturn, FLAG_NONE, serial)
        h.reply_serial = reply_serial
        h.destination = destination
        h.signature = encoded.signature.copy()
        h.unix_fds = UInt32(len(encoded.fds))
        var m = Message(h^, encoded.bytes.copy(), encoded.fds.copy())
        return m^

    @staticmethod
    def error_reply(
        serial: UInt32,
        reply_serial: UInt32,
        destination: Optional[String],
        error_name: String,
        message: String,
    ) raises -> Message:
        var encoded = EncodedBody()
        if message.byte_length() > 0:
            var args = List[Value]()
            args.append(Value.of_str(message))
            encoded = encode_body(args)
        var m = Message.method_return_encoded(serial, reply_serial, destination, encoded^)
        m.header.msg_type = MessageType.Error
        m.header.error_name = error_name
        return m^

    @staticmethod
    def signal(
        serial: UInt32,
        destination: Optional[String],
        path: String,
        interface: String,
        member: String,
        var values: List[Value],
    ) raises -> Message:
        var encoded = encode_body(values)
        var obj_path = ObjectPath.new(path)
        var h = Header(MessageType.Signal, FLAG_NO_REPLY_EXPECTED, serial)
        h.path = obj_path.as_str()
        h.interface = interface
        h.member = member
        h.destination = destination
        h.signature = encoded.signature.copy()
        h.unix_fds = UInt32(len(encoded.fds))
        var m = Message(h^, encoded.bytes.copy(), encoded.fds.copy())
        return m^

    def decoder(self) -> Decoder:
        return Decoder(self.body.copy(), self.big_endian, self.fds.copy())

    def decode_body_as(self, expected: String) raises -> List[Value]:
        """Rust `decode_body::<T>`: checks the body signature, decodes each argument, and rejects
        trailing bytes. `expected` is the body signature (e.g. "us", or "" for no arguments)."""
        check_body_signature(self, expected)
        var dec = self.decoder()
        var out = List[Value]()
        var types = Signature.new(expected).complete_types()
        for t in types:
            out.append(dec.decode_value_with_validated_sig(t))
        check_fully_consumed(dec)
        return out^

    def into_method_error(self) -> MethodErrorInfo:
        var name = ERR_FAILED
        if self.header.error_name:
            name = self.header.error_name.value()
        var message = String()
        var has_message = False
        if self.header.signature.startswith("s"):
            try:
                var dec = self.decoder()
                message = dec.read_str()
                has_message = True
            except:
                has_message = False
        return MethodErrorInfo(name, message, has_message)

    def to_wire_bytes(self) raises -> List[UInt8]:
        """Serializes to a complete D-Bus v1 frame, keeping the message's endianness."""
        if self.header.serial == 0:
            raise protocol_error("D-Bus message serial must be non-zero")
        var body_len = len(self.body)
        if body_len > 0xFFFF_FFFF:
            raise protocol_error("D-Bus body exceeds u32::MAX")
        var enc = Encoder()
        enc.big_endian = self.big_endian
        enc.write_u8(UInt8(ord("B")) if self.big_endian else UInt8(ord("l")))
        enc.write_u8(message_type_to_u8(self.header.msg_type))
        enc.write_u8(self.header.flags)
        enc.write_u8(PROTOCOL_VERSION)
        enc.write_u32(UInt32(body_len))
        enc.write_u32(self.header.serial)

        var pos = enc.begin_array(8)
        try:
            if self.header.path:
                write_header_field(enc, FIELD_PATH, Value.of_object_path(self.header.path.value()))
            if self.header.interface:
                write_header_field(enc, FIELD_INTERFACE, Value.of_str(self.header.interface.value()))
            if self.header.member:
                write_header_field(enc, FIELD_MEMBER, Value.of_str(self.header.member.value()))
            if self.header.error_name:
                write_header_field(enc, FIELD_ERROR_NAME, Value.of_str(self.header.error_name.value()))
            if self.header.reply_serial:
                write_header_field(enc, FIELD_REPLY_SERIAL, Value.of_u32(self.header.reply_serial.value()))
            if self.header.destination:
                write_header_field(enc, FIELD_DESTINATION, Value.of_str(self.header.destination.value()))
            if self.header.sender:
                write_header_field(enc, FIELD_SENDER, Value.of_str(self.header.sender.value()))
            if self.header.signature.byte_length() > 0:
                write_header_field(enc, FIELD_SIGNATURE, Value.of_signature(self.header.signature.copy()))
            if self.header.unix_fds > 0:
                write_header_field(enc, FIELD_UNIX_FDS, Value.of_u32(self.header.unix_fds))
        except e:
            enc.leave_depth()
            raise e^
        enc.end_array(pos[0], pos[1])
        enc.align(8)
        var total = len(enc.buf) + body_len
        if total > MAX_MESSAGE_LEN:
            raise protocol_error("D-Bus message exceeds 128 MiB limit")
        var out = enc.as_bytes()
        for b in self.body:
            out.append(b)
        return out^

    @staticmethod
    def parse_frame_lengths(prefix: List[UInt8]) raises -> Tuple[Int, Int]:
        var fx = parse_fixed_header(prefix)
        return (fx.header_len, fx.total_len)

    @staticmethod
    def from_wire(raw: List[UInt8], var fds: List[Int32]) raises -> Message:
        """Parses a complete frame (with its attached file descriptor numbers)."""
        var parsed = parse_header_checked(raw)
        return Message.from_parsed_header(parsed^, raw, fds^)

    @staticmethod
    def from_parsed_header(var parsed: ParsedHeader, raw: List[UInt8], var fds: List[Int32]) raises -> Message:
        if len(raw) != parsed.total_len:
            raise protocol_error(
                "D-Bus frame length mismatch: expected " + String(parsed.total_len)
                + " bytes, got " + String(len(raw))
            )
        if Int(parsed.header.unix_fds) != len(fds):
            raise protocol_error(
                "D-Bus header declared " + String(parsed.header.unix_fds) + " Unix FDs but "
                + String(len(fds)) + " received"
            )
        var body = List[UInt8]()
        for k in range(parsed.header_len, parsed.total_len):
            body.append(raw[k])
        var big = parsed.big_endian
        var m = Message(parsed.header.copy(), body^, fds^)
        m.big_endian = big
        return m^


def write_header_field(mut enc: Encoder, code: UInt8, value: Value) raises:
    """One `(yv)` header field entry: code byte, then the value as a variant."""
    enc.begin_struct()
    try:
        enc.write_u8(code)
        var sig = value.value_signature()
        enc.write_variant_str(sig.as_str(), value)
    except e:
        enc.leave_depth()
        raise e^
    enc.end_struct()


def check_body_signature(msg: Message, expected: String) raises:
    if msg.header.signature != expected:
        raise protocol_error(
            "D-Bus body signature mismatch: expected \"" + expected + "\", got \""
            + msg.header.signature + "\""
        )


def check_fully_consumed(dec: Decoder) raises:
    var rem = len(dec.bytes) - dec.pos
    if rem != 0:
        raise protocol_error("D-Bus body has " + String(rem) + " trailing unconsumed byte(s)")
