# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-dbus/src/encode.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Little-endian D-Bus v1 binary wire encoder and message-body encoding.

Deviations from Rust:
- Typed `DbusEncode` / `EncodeBody` trait impls become `Value`-driven writers. A Rust typed
  argument maps to a Value of the same wire type; a Rust `Value` argument (signature `v`) maps to
  `Value.of_variant(...)`. `write_value_raw` = Rust typed encode, `encode_variant` = Rust
  `DbusEncode for Value` (variant wrapper).
- Rust closure-based `write_struct` / `write_array` / `write_variant` become explicit
  begin/end pairs (depth is restored on error in each recursive writer).
- Rust `Drop`-time zeroizing (`new_sensitive`) is not modelled; buffers are plain `List[UInt8]`.
- `write_fd` takes a raw fd number and records it; Rust duplicates the descriptor (`dup`) and owns
  it. Not modelled here: the caller owns descriptors.
- `write_byte_array`'s Rust `Vec<u8>` / `[u8]` fast path is the same code path as other arrays.
- Rust `Result<()>` becomes `raises`."""

from std.memory import bitcast
from rune_dbus.names import MAX_DEPTH, MAX_SIGNATURE_LEN, Signature, bytes_of, protocol_error, type_alignment, validate_single_complete_type
from rune_dbus.value import Value, ValueKind, validate_basic_dict_key

comptime MAX_ARRAY_LEN = 64 * 1024 * 1024


struct Encoder(Movable):
    var buf: List[UInt8]
    var fds: List[Int32]
    var big_endian: Bool
    var depth: Int

    def __init__(out self):
        self.buf = List[UInt8]()
        self.fds = List[Int32]()
        self.big_endian = False
        self.depth = 0

    def len(self) -> Int:
        return len(self.buf)

    def is_empty(self) -> Bool:
        return len(self.buf) == 0

    def as_bytes(self) -> List[UInt8]:
        return self.buf.copy()

    def fd_list(self) -> List[Int32]:
        return self.fds.copy()

    def align(mut self, align: Int):
        """Pads with NUL bytes to a multiple of `align`. Invalid alignments are ignored."""
        if align != 1 and align != 2 and align != 4 and align != 8:
            return
        var rem = len(self.buf) & (align - 1)
        if rem != 0:
            for _ in range(align - rem):
                self.buf.append(0)

    def _put(mut self, v: UInt64, n: Int):
        if self.big_endian:
            var k = n - 1
            while k >= 0:
                self.buf.append(UInt8((v >> UInt64(8 * k)) & 0xFF))
                k -= 1
        else:
            for k in range(n):
                self.buf.append(UInt8((v >> UInt64(8 * k)) & 0xFF))

    def write_u8(mut self, v: UInt8):
        self.buf.append(v)

    def write_bool(mut self, v: Bool):
        self.write_u32(UInt32(1) if v else UInt32(0))

    def write_i16(mut self, v: Int16):
        self.align(2)
        self._put(UInt64(bitcast[DType.uint16](v)), 2)

    def write_u16(mut self, v: UInt16):
        self.align(2)
        self._put(UInt64(v), 2)

    def write_i32(mut self, v: Int32):
        self.align(4)
        self._put(UInt64(bitcast[DType.uint32](v)), 4)

    def write_u32(mut self, v: UInt32):
        self.align(4)
        self._put(UInt64(v), 4)

    def write_i64(mut self, v: Int64):
        self.align(8)
        self._put(bitcast[DType.uint64](v), 8)

    def write_u64(mut self, v: UInt64):
        self.align(8)
        self._put(v, 8)

    def write_f64(mut self, v: Float64):
        self.align(8)
        self._put(bitcast[DType.uint64](v), 8)

    def write_str(mut self, s: String) raises:
        var bytes = bytes_of(s)
        for b in bytes:
            if b == 0:
                raise protocol_error("D-Bus string contains interior NUL byte")
        var n = len(bytes)
        if n > 0xFFFF_FFFF:
            raise protocol_error("D-Bus string exceeds u32::MAX")
        self.write_u32(UInt32(n))
        for b in bytes:
            self.buf.append(b)
        self.buf.append(0)

    def write_signature_str(mut self, sig: String) raises:
        var bytes = bytes_of(sig)
        if len(bytes) > 255:
            raise protocol_error("D-Bus signature exceeds 255 bytes")
        self.buf.append(UInt8(len(bytes)))
        for b in bytes:
            self.buf.append(b)
        self.buf.append(0)

    def write_fd(mut self, fd: Int32) raises:
        if len(self.fds) > 0xFFFF_FFFF:
            raise protocol_error("too many file descriptors in D-Bus message")
        var idx = UInt32(len(self.fds))
        self.fds.append(fd)
        self.write_u32(idx)

    def enter_depth(mut self) raises:
        if self.depth >= MAX_DEPTH:
            raise protocol_error("D-Bus wire nesting exceeds maximum depth")
        self.depth += 1

    def leave_depth(mut self):
        self.depth -= 1

    def write_byte_array(mut self, bytes: List[UInt8]) raises:
        self.enter_depth()
        try:
            if len(bytes) > MAX_ARRAY_LEN:
                raise protocol_error("D-Bus byte array exceeds 64 MiB limit")
            self.write_u32(UInt32(len(bytes)))
            for b in bytes:
                self.buf.append(b)
        except e:
            self.leave_depth()
            raise e^
        self.leave_depth()

    def begin_struct(mut self) raises:
        self.enter_depth()
        self.align(8)

    def end_struct(mut self):
        self.leave_depth()

    def begin_array(mut self, elem_align: Int) raises -> Tuple[Int, Int]:
        """Writes the length placeholder and aligns to `elem_align`. Returns (len_pos, data_start)."""
        if elem_align != 1 and elem_align != 2 and elem_align != 4 and elem_align != 8:
            raise protocol_error("invalid D-Bus array alignment: " + String(elem_align))
        self.enter_depth()
        self.align(4)
        var len_pos = len(self.buf)
        for _ in range(4):
            self.buf.append(0)
        self.align(elem_align)
        return (len_pos, len(self.buf))

    def end_array(mut self, len_pos: Int, data_start: Int) raises:
        var byte_len = len(self.buf) - data_start
        if byte_len > MAX_ARRAY_LEN:
            self.leave_depth()
            raise protocol_error("D-Bus array exceeds 64 MiB limit")
        var lb = List[UInt8]()
        if self.big_endian:
            for k in range(4):
                lb.append(UInt8((byte_len >> (8 * (3 - k))) & 0xFF))
        else:
            for k in range(4):
                lb.append(UInt8((byte_len >> (8 * k)) & 0xFF))
        for k in range(4):
            self.buf[len_pos + k] = lb[k]
        self.leave_depth()

    def write_variant_str(mut self, inner_sig: String, value: Value) raises:
        """Variant: 1-byte-aligned signature, padded to the payload alignment, then payload."""
        validate_single_complete_type(inner_sig)
        var first = bytes_of(inner_sig)[0]
        var align = type_alignment(first)
        self.enter_depth()
        try:
            self.write_signature_str(inner_sig)
            self.align(align)
            self.write_value_raw(value)
        except e:
            self.leave_depth()
            raise e^
        self.leave_depth()

    def encode_variant(mut self, value: Value) raises:
        """Rust `DbusEncode for Value`: writes the value wrapped in a `v`."""
        var sig = value.value_signature()
        self.write_variant_str(sig.as_str(), value)

    def write_value_raw(mut self, value: Value) raises:
        """Rust `write_value_raw`: the typed (non-variant) wire encoding of `value`."""
        var k = value.kind
        if k == ValueKind.U8:
            self.write_u8(UInt8(value.u))
        elif k == ValueKind.Bool:
            self.write_bool(value.u != 0)
        elif k == ValueKind.I16:
            self.write_i16(Int16(value.i))
        elif k == ValueKind.U16:
            self.write_u16(UInt16(value.u))
        elif k == ValueKind.I32:
            self.write_i32(Int32(value.i))
        elif k == ValueKind.U32:
            self.write_u32(UInt32(value.u))
        elif k == ValueKind.I64:
            self.write_i64(value.i)
        elif k == ValueKind.U64:
            self.write_u64(value.u)
        elif k == ValueKind.F64:
            self.write_f64(value.f)
        elif k == ValueKind.Str:
            self.write_str(value.s)
        elif k == ValueKind.ObjectPath:
            self.write_str(value.s)
        elif k == ValueKind.Signature:
            self.write_signature_str(value.s)
        elif k == ValueKind.Bytes:
            self.write_byte_array(value.bytes)
        elif k == ValueKind.Array:
            validate_single_complete_type(value.sig_a)
            var elem_align = Signature.new_single(value.sig_a).alignment()
            var is_variant_elem = value.sig_a == "v"
            var pos = self.begin_array(elem_align)
            try:
                for item in value.items:
                    if is_variant_elem:
                        self.encode_variant(item)
                    else:
                        item.check_matches_signature(value.sig_a, self.depth)
                        self.write_value_raw(item)
            except e:
                self.leave_depth()
                raise e^
            self.end_array(pos[0], pos[1])
        elif k == ValueKind.Struct:
            if len(value.items) == 0:
                raise protocol_error("cannot encode empty D-Bus struct")
            self.begin_struct()
            try:
                for field in value.items:
                    self.write_value_raw(field)
            except e:
                self.leave_depth()
                raise e^
            self.end_struct()
        elif k == ValueKind.Dict:
            validate_basic_dict_key(value.sig_a)
            validate_single_complete_type(value.sig_b)
            var is_variant_val = value.sig_b == "v"
            var pos = self.begin_array(8)
            try:
                for idx in range(len(value.items)):
                    self.begin_struct()
                    try:
                        value.items[idx].check_matches_signature(value.sig_a, self.depth)
                        self.write_value_raw(value.items[idx])
                        if is_variant_val:
                            self.encode_variant(value.vals[idx])
                        else:
                            value.vals[idx].check_matches_signature(value.sig_b, self.depth)
                            self.write_value_raw(value.vals[idx])
                    except e:
                        self.leave_depth()
                        raise e^
                    self.end_struct()
            except e:
                self.leave_depth()
                raise e^
            self.end_array(pos[0], pos[1])
        elif k == ValueKind.Variant:
            self.encode_variant(value.items[0])
        else:
            self.write_fd(value.fd)


struct EncodedBody(Movable):
    """Marshaled message body: its wire signature, bytes, and attached file descriptors."""

    var signature: String
    var bytes: List[UInt8]
    var fds: List[Int32]

    def __init__(out self):
        self.signature = String()
        self.bytes = List[UInt8]()
        self.fds = List[Int32]()


def encode_body(values: List[Value]) raises -> EncodedBody:
    """Encodes top-level message arguments (no outer struct). Each argument is a raw typed value."""
    var sig = String()
    for v in values:
        sig += v.value_signature().as_str()
    _ = Signature.new(sig)
    var enc = Encoder()
    for v in values:
        enc.write_value_raw(v)
    var out = EncodedBody()
    out.signature = sig^
    out.bytes = enc.as_bytes()
    out.fds = enc.fd_list()
    return out^
