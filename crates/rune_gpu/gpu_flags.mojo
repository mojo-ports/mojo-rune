# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/types/flags.rs and types/features.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""All `bitflags!` flag sets of rune-gpu (generated, see the header of gpu_types.mojo).

Deviation: Mojo has no macros, so every flag set is its own struct over a UInt64 backing
integer (the original u16/u32/u64 width is kept in `WIDTH_MASK`). Debug text follows
bitflags 2: `Name(A | B | 0x80)`, `Name(0x0)` for an empty set.
"""


from rune_core.gpu_adapter_info import Backend


def _hex(v: UInt64) -> String:
    if v == 0:
        return "0x0"
    var digits = String("0123456789abcdef")
    var out = String("")
    var x = v
    var chars = List[String]()
    while x != 0:
        var d = Int(x & 15)
        chars.append(String(digits[byte=d]))
        x = x >> 4
    var i = len(chars) - 1
    while i >= 0:
        out += chars[i]
        i -= 1
    return String("0x") + out


def parse_env_bool(val: String) -> Optional[Bool]:
    """`parse_env_bool`: empty/whitespace is None, 0/false/off/no (any ASCII case) is False, else True."""
    var trimmed = String(val.strip())
    if len(trimmed.as_bytes()) == 0:
        return None
    var lower = trimmed.lower()
    var falsy = trimmed == "0" or lower == "false" or lower == "off" or lower == "no"
    return Optional[Bool](not falsy)


def _opt_env_bool(v: Optional[String]) -> Optional[Bool]:
    if not v:
        return None
    return parse_env_bool(v.value())


def _flags_body(raw: UInt64, names: List[String], values: List[UInt64]) -> String:
    """Port of `fmt_flags_body` over `iter_names`."""
    var written = False
    var remaining = raw
    var out = String("")
    var i = 0
    while i < len(names):
        if remaining == 0:
            break
        var bits = values[i]
        if bits != 0 and (raw & bits) == bits and (remaining & bits) != 0:
            if written:
                out += " | "
            out += names[i]
            remaining = remaining & ~bits
            written = True
        i += 1
    if (not written) or remaining != 0:
        if written:
            out += " | "
        out += _hex(remaining)
    return out


@fieldwise_init
struct Backends(Copyable, ImplicitlyCopyable, Equatable):
    var raw: UInt64
    comptime NOOP = Backends(1)
    comptime VULKAN = Backends(2)
    comptime GL = Backends(0x10)
    comptime METAL = Backends(4)
    comptime DX12 = Backends(8)
    comptime BROWSER_WEBGPU = Backends(0x20)
    comptime PRIMARY = Backends(0x2e)
    comptime SECONDARY = Backends(0x10)
    comptime ALL_BITS: UInt64 = 0x3f
    comptime WIDTH_MASK: UInt64 = 0xffffffff

    @staticmethod
    def empty() -> Self:
        return Self(0)

    @staticmethod
    def all() -> Self:
        return Self(Self.ALL_BITS)

    def bits(self) -> UInt64:
        return self.raw

    @staticmethod
    def from_bits(bits: UInt64) -> Optional[Self]:
        if (bits & Self.ALL_BITS) == bits:
            return Optional[Self](Self(bits))
        return None

    @staticmethod
    def from_bits_truncate(bits: UInt64) -> Self:
        return Self(bits & Self.ALL_BITS)

    @staticmethod
    def from_bits_retain(bits: UInt64) -> Self:
        return Self(bits & Self.WIDTH_MASK)

    def is_empty(self) -> Bool:
        return self.raw == 0

    def is_all(self) -> Bool:
        return (self.raw & Self.ALL_BITS) == Self.ALL_BITS

    def contains_unknown_bits(self) -> Bool:
        return (self.raw & ~Self.ALL_BITS) != 0

    def contains(self, o: Self) -> Bool:
        return (self.raw & o.raw) == o.raw

    def intersects(self, o: Self) -> Bool:
        return (self.raw & o.raw) != 0

    def insert(mut self, o: Self):
        self.raw |= o.raw

    def remove(mut self, o: Self):
        self.raw &= ~o.raw

    def toggle(mut self, o: Self):
        self.raw ^= o.raw

    def set(mut self, o: Self, value: Bool):
        if value:
            self.raw |= o.raw
        else:
            self.raw &= ~o.raw

    def union(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def intersection(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def difference(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def symmetric_difference(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def complement(self) -> Self:
        return Self(~self.raw & Self.ALL_BITS)

    def __or__(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def __and__(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def __sub__(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def __xor__(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def __eq__(self, o: Self) -> Bool:
        return self.raw == o.raw

    def __ne__(self, o: Self) -> Bool:
        return self.raw != o.raw

    @staticmethod
    def _names() -> List[String]:
        var n = List[String]()
        n.append("NOOP")
        n.append("VULKAN")
        n.append("GL")
        n.append("METAL")
        n.append("DX12")
        n.append("BROWSER_WEBGPU")
        n.append("PRIMARY")
        n.append("SECONDARY")
        return n^

    @staticmethod
    def _values() -> List[UInt64]:
        var v = List[UInt64]()
        v.append(Self.NOOP.raw)
        v.append(Self.VULKAN.raw)
        v.append(Self.GL.raw)
        v.append(Self.METAL.raw)
        v.append(Self.DX12.raw)
        v.append(Self.BROWSER_WEBGPU.raw)
        v.append(Self.PRIMARY.raw)
        v.append(Self.SECONDARY.raw)
        return v^

    def debug_body(self) -> String:
        return _flags_body(self.raw, Self._names(), Self._values())

    def debug(self) -> String:
        return String("Backends(") + self.debug_body() + ")"

    def display(self) -> String:
        var names = Self._names()
        var values = Self._values()
        var out = String("")
        var remaining = self.raw
        var i = 0
        while i < len(names):
            if remaining == 0:
                break
            var bits = values[i]
            if bits != 0 and (self.raw & bits) == bits and (remaining & bits) != 0:
                if len(out.as_bytes()) > 0:
                    out += " | "
                out += names[i]
                remaining = remaining & ~bits
            i += 1
        return out^


    @staticmethod
    def from_backend(b: Backend) -> Backends:
        return Backends(UInt64(1) << UInt64(b.as_u8()))

    @staticmethod
    def from_comma_list(string: String) -> Backends:
        var backends = Backends.empty()
        for part in string.lower().split(","):
            var p = String(part.strip())
            if p == "vulkan" or p == "vk":
                backends.insert(Backends.VULKAN)
            elif p == "dx12" or p == "d3d12":
                backends.insert(Backends.DX12)
            elif p == "metal" or p == "mtl":
                backends.insert(Backends.METAL)
            elif p == "opengl" or p == "gles" or p == "gl":
                backends.insert(Backends.GL)
            elif p == "webgpu":
                backends.insert(Backends.BROWSER_WEBGPU)
            elif p == "noop":
                backends.insert(Backends.NOOP)
        return backends^

    @staticmethod
    def from_env() -> Optional[Backends]:
        from std.os import getenv

        var v = getenv("WGPU_BACKEND")
        if len(v.as_bytes()) == 0:
            return None
        return Optional[Backends](Backends.from_comma_list(v))

    def with_env(self) -> Backends:
        var e = Backends.from_env()
        if e:
            return e.value()
        return self


@fieldwise_init
struct InstanceFlags(Copyable, ImplicitlyCopyable, Equatable):
    var raw: UInt64
    comptime DEBUG = InstanceFlags(1)
    comptime VALIDATION = InstanceFlags(2)
    comptime DISCARD_HAL_LABELS = InstanceFlags(4)
    comptime ALLOW_UNDERLYING_NONCOMPLIANT_ADAPTER = InstanceFlags(8)
    comptime GPU_BASED_VALIDATION = InstanceFlags(0x10)
    comptime VALIDATION_INDIRECT_CALL = InstanceFlags(0x20)
    comptime AUTOMATIC_TIMESTAMP_NORMALIZATION = InstanceFlags(0x40)
    comptime STRICT_WEBGPU_COMPLIANCE = InstanceFlags(0x80)
    comptime ALL_BITS: UInt64 = 0xff
    comptime WIDTH_MASK: UInt64 = 0xffffffff

    @staticmethod
    def empty() -> Self:
        return Self(0)

    @staticmethod
    def all() -> Self:
        return Self(Self.ALL_BITS)

    def bits(self) -> UInt64:
        return self.raw

    @staticmethod
    def from_bits(bits: UInt64) -> Optional[Self]:
        if (bits & Self.ALL_BITS) == bits:
            return Optional[Self](Self(bits))
        return None

    @staticmethod
    def from_bits_truncate(bits: UInt64) -> Self:
        return Self(bits & Self.ALL_BITS)

    @staticmethod
    def from_bits_retain(bits: UInt64) -> Self:
        return Self(bits & Self.WIDTH_MASK)

    def is_empty(self) -> Bool:
        return self.raw == 0

    def is_all(self) -> Bool:
        return (self.raw & Self.ALL_BITS) == Self.ALL_BITS

    def contains_unknown_bits(self) -> Bool:
        return (self.raw & ~Self.ALL_BITS) != 0

    def contains(self, o: Self) -> Bool:
        return (self.raw & o.raw) == o.raw

    def intersects(self, o: Self) -> Bool:
        return (self.raw & o.raw) != 0

    def insert(mut self, o: Self):
        self.raw |= o.raw

    def remove(mut self, o: Self):
        self.raw &= ~o.raw

    def toggle(mut self, o: Self):
        self.raw ^= o.raw

    def set(mut self, o: Self, value: Bool):
        if value:
            self.raw |= o.raw
        else:
            self.raw &= ~o.raw

    def union(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def intersection(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def difference(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def symmetric_difference(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def complement(self) -> Self:
        return Self(~self.raw & Self.ALL_BITS)

    def __or__(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def __and__(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def __sub__(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def __xor__(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def __eq__(self, o: Self) -> Bool:
        return self.raw == o.raw

    def __ne__(self, o: Self) -> Bool:
        return self.raw != o.raw

    @staticmethod
    def _names() -> List[String]:
        var n = List[String]()
        n.append("DEBUG")
        n.append("VALIDATION")
        n.append("DISCARD_HAL_LABELS")
        n.append("ALLOW_UNDERLYING_NONCOMPLIANT_ADAPTER")
        n.append("GPU_BASED_VALIDATION")
        n.append("VALIDATION_INDIRECT_CALL")
        n.append("AUTOMATIC_TIMESTAMP_NORMALIZATION")
        n.append("STRICT_WEBGPU_COMPLIANCE")
        return n^

    @staticmethod
    def _values() -> List[UInt64]:
        var v = List[UInt64]()
        v.append(Self.DEBUG.raw)
        v.append(Self.VALIDATION.raw)
        v.append(Self.DISCARD_HAL_LABELS.raw)
        v.append(Self.ALLOW_UNDERLYING_NONCOMPLIANT_ADAPTER.raw)
        v.append(Self.GPU_BASED_VALIDATION.raw)
        v.append(Self.VALIDATION_INDIRECT_CALL.raw)
        v.append(Self.AUTOMATIC_TIMESTAMP_NORMALIZATION.raw)
        v.append(Self.STRICT_WEBGPU_COMPLIANCE.raw)
        return v^

    def debug_body(self) -> String:
        return _flags_body(self.raw, Self._names(), Self._values())

    def debug(self) -> String:
        return String("InstanceFlags(") + self.debug_body() + ")"

    def display(self) -> String:
        var names = Self._names()
        var values = Self._values()
        var out = String("")
        var remaining = self.raw
        var i = 0
        while i < len(names):
            if remaining == 0:
                break
            var bits = values[i]
            if bits != 0 and (self.raw & bits) == bits and (remaining & bits) != 0:
                if len(out.as_bytes()) > 0:
                    out += " | "
                out += names[i]
                remaining = remaining & ~bits
            i += 1
        return out^


    @staticmethod
    def debugging() -> InstanceFlags:
        return InstanceFlags.DEBUG | InstanceFlags.VALIDATION | InstanceFlags.VALIDATION_INDIRECT_CALL

    @staticmethod
    def advanced_debugging() -> InstanceFlags:
        return InstanceFlags.debugging() | InstanceFlags.GPU_BASED_VALIDATION

    @staticmethod
    def from_build_config(debug_assertions: Bool) -> InstanceFlags:
        if debug_assertions:
            return InstanceFlags.debugging()
        return InstanceFlags.VALIDATION_INDIRECT_CALL

    @staticmethod
    def default() -> InstanceFlags:
        """`Default`: Rust's `cfg!(debug_assertions)` is true in the test profile."""
        return InstanceFlags.from_build_config(True)

    def with_env_values(
        self,
        validation: Optional[String],
        debug: Optional[String],
        discard_hal_labels: Optional[String],
        allow_underlying_noncompliant_adapter: Optional[String],
        gpu_based_validation: Optional[String],
        validation_indirect_call: Optional[String],
        strict_webgpu_compliance: Optional[String],
    ) -> InstanceFlags:
        var f = self
        var b = _opt_env_bool(validation)
        if b:
            f.set(InstanceFlags.VALIDATION, b.value())
        b = _opt_env_bool(debug)
        if b:
            f.set(InstanceFlags.DEBUG, b.value())
        b = _opt_env_bool(discard_hal_labels)
        if b:
            f.set(InstanceFlags.DISCARD_HAL_LABELS, b.value())
        b = _opt_env_bool(allow_underlying_noncompliant_adapter)
        if b:
            f.set(InstanceFlags.ALLOW_UNDERLYING_NONCOMPLIANT_ADAPTER, b.value())
        b = _opt_env_bool(gpu_based_validation)
        if b:
            f.set(InstanceFlags.GPU_BASED_VALIDATION, b.value())
        b = _opt_env_bool(validation_indirect_call)
        if b:
            f.set(InstanceFlags.VALIDATION_INDIRECT_CALL, b.value())
        b = _opt_env_bool(strict_webgpu_compliance)
        if b:
            f.set(InstanceFlags.STRICT_WEBGPU_COMPLIANCE, b.value())
        return f

    def with_env(self) -> InstanceFlags:
        from std.os import getenv

        def get(key: String) -> Optional[String]:
            var v = getenv(key)
            if len(v.as_bytes()) == 0:
                return None
            return Optional[String](v)

        return self.with_env_values(
            get("WGPU_VALIDATION"),
            get("WGPU_DEBUG"),
            get("WGPU_DISCARD_HAL_LABELS"),
            get("WGPU_ALLOW_UNDERLYING_NONCOMPLIANT_ADAPTER"),
            get("WGPU_GPU_BASED_VALIDATION"),
            get("WGPU_VALIDATION_INDIRECT_CALL"),
            get("WGPU_STRICT_WEBGPU_COMPLIANCE"),
        )


@fieldwise_init
struct BufferUsages(Copyable, ImplicitlyCopyable, Equatable):
    var raw: UInt64
    comptime MAP_READ = BufferUsages(1)
    comptime MAP_WRITE = BufferUsages(2)
    comptime COPY_SRC = BufferUsages(4)
    comptime COPY_DST = BufferUsages(8)
    comptime INDEX = BufferUsages(0x10)
    comptime VERTEX = BufferUsages(0x20)
    comptime UNIFORM = BufferUsages(0x40)
    comptime STORAGE = BufferUsages(0x80)
    comptime INDIRECT = BufferUsages(0x100)
    comptime QUERY_RESOLVE = BufferUsages(0x200)
    comptime ALL_BITS: UInt64 = 0x3ff
    comptime WIDTH_MASK: UInt64 = 0xffffffff

    @staticmethod
    def empty() -> Self:
        return Self(0)

    @staticmethod
    def all() -> Self:
        return Self(Self.ALL_BITS)

    def bits(self) -> UInt64:
        return self.raw

    @staticmethod
    def from_bits(bits: UInt64) -> Optional[Self]:
        if (bits & Self.ALL_BITS) == bits:
            return Optional[Self](Self(bits))
        return None

    @staticmethod
    def from_bits_truncate(bits: UInt64) -> Self:
        return Self(bits & Self.ALL_BITS)

    @staticmethod
    def from_bits_retain(bits: UInt64) -> Self:
        return Self(bits & Self.WIDTH_MASK)

    def is_empty(self) -> Bool:
        return self.raw == 0

    def is_all(self) -> Bool:
        return (self.raw & Self.ALL_BITS) == Self.ALL_BITS

    def contains_unknown_bits(self) -> Bool:
        return (self.raw & ~Self.ALL_BITS) != 0

    def contains(self, o: Self) -> Bool:
        return (self.raw & o.raw) == o.raw

    def intersects(self, o: Self) -> Bool:
        return (self.raw & o.raw) != 0

    def insert(mut self, o: Self):
        self.raw |= o.raw

    def remove(mut self, o: Self):
        self.raw &= ~o.raw

    def toggle(mut self, o: Self):
        self.raw ^= o.raw

    def set(mut self, o: Self, value: Bool):
        if value:
            self.raw |= o.raw
        else:
            self.raw &= ~o.raw

    def union(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def intersection(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def difference(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def symmetric_difference(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def complement(self) -> Self:
        return Self(~self.raw & Self.ALL_BITS)

    def __or__(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def __and__(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def __sub__(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def __xor__(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def __eq__(self, o: Self) -> Bool:
        return self.raw == o.raw

    def __ne__(self, o: Self) -> Bool:
        return self.raw != o.raw

    @staticmethod
    def _names() -> List[String]:
        var n = List[String]()
        n.append("MAP_READ")
        n.append("MAP_WRITE")
        n.append("COPY_SRC")
        n.append("COPY_DST")
        n.append("INDEX")
        n.append("VERTEX")
        n.append("UNIFORM")
        n.append("STORAGE")
        n.append("INDIRECT")
        n.append("QUERY_RESOLVE")
        return n^

    @staticmethod
    def _values() -> List[UInt64]:
        var v = List[UInt64]()
        v.append(Self.MAP_READ.raw)
        v.append(Self.MAP_WRITE.raw)
        v.append(Self.COPY_SRC.raw)
        v.append(Self.COPY_DST.raw)
        v.append(Self.INDEX.raw)
        v.append(Self.VERTEX.raw)
        v.append(Self.UNIFORM.raw)
        v.append(Self.STORAGE.raw)
        v.append(Self.INDIRECT.raw)
        v.append(Self.QUERY_RESOLVE.raw)
        return v^

    def debug_body(self) -> String:
        return _flags_body(self.raw, Self._names(), Self._values())

    def debug(self) -> String:
        return String("BufferUsages(") + self.debug_body() + ")"

    def display(self) -> String:
        var names = Self._names()
        var values = Self._values()
        var out = String("")
        var remaining = self.raw
        var i = 0
        while i < len(names):
            if remaining == 0:
                break
            var bits = values[i]
            if bits != 0 and (self.raw & bits) == bits and (remaining & bits) != 0:
                if len(out.as_bytes()) > 0:
                    out += " | "
                out += names[i]
                remaining = remaining & ~bits
            i += 1
        return out^


@fieldwise_init
struct BufferUses(Copyable, ImplicitlyCopyable, Equatable):
    var raw: UInt64
    comptime MAP_READ = BufferUses(1)
    comptime MAP_WRITE = BufferUses(2)
    comptime COPY_SRC = BufferUses(4)
    comptime COPY_DST = BufferUses(8)
    comptime INDEX = BufferUses(0x10)
    comptime VERTEX = BufferUses(0x20)
    comptime UNIFORM = BufferUses(0x40)
    comptime STORAGE_READ_ONLY = BufferUses(0x80)
    comptime STORAGE_READ_WRITE = BufferUses(0x100)
    comptime INDIRECT = BufferUses(0x200)
    comptime QUERY_RESOLVE = BufferUses(0x400)
    comptime ACCELERATION_STRUCTURE_SCRATCH = BufferUses(0x800)
    comptime BOTTOM_LEVEL_ACCELERATION_STRUCTURE_INPUT = BufferUses(0x1000)
    comptime TOP_LEVEL_ACCELERATION_STRUCTURE_INPUT = BufferUses(0x2000)
    comptime ACCELERATION_STRUCTURE_QUERY = BufferUses(0x4000)
    comptime RAY_TRACING_PIPELINE_SHADER_DATA = BufferUses(0x8000)
    comptime INCLUSIVE = BufferUses(0xb2f5)
    comptime EXCLUSIVE = BufferUses(0x90a)
    comptime ALL_BITS: UInt64 = 0xffff
    comptime WIDTH_MASK: UInt64 = 0xffff

    @staticmethod
    def empty() -> Self:
        return Self(0)

    @staticmethod
    def all() -> Self:
        return Self(Self.ALL_BITS)

    def bits(self) -> UInt64:
        return self.raw

    @staticmethod
    def from_bits(bits: UInt64) -> Optional[Self]:
        if (bits & Self.ALL_BITS) == bits:
            return Optional[Self](Self(bits))
        return None

    @staticmethod
    def from_bits_truncate(bits: UInt64) -> Self:
        return Self(bits & Self.ALL_BITS)

    @staticmethod
    def from_bits_retain(bits: UInt64) -> Self:
        return Self(bits & Self.WIDTH_MASK)

    def is_empty(self) -> Bool:
        return self.raw == 0

    def is_all(self) -> Bool:
        return (self.raw & Self.ALL_BITS) == Self.ALL_BITS

    def contains_unknown_bits(self) -> Bool:
        return (self.raw & ~Self.ALL_BITS) != 0

    def contains(self, o: Self) -> Bool:
        return (self.raw & o.raw) == o.raw

    def intersects(self, o: Self) -> Bool:
        return (self.raw & o.raw) != 0

    def insert(mut self, o: Self):
        self.raw |= o.raw

    def remove(mut self, o: Self):
        self.raw &= ~o.raw

    def toggle(mut self, o: Self):
        self.raw ^= o.raw

    def set(mut self, o: Self, value: Bool):
        if value:
            self.raw |= o.raw
        else:
            self.raw &= ~o.raw

    def union(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def intersection(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def difference(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def symmetric_difference(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def complement(self) -> Self:
        return Self(~self.raw & Self.ALL_BITS)

    def __or__(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def __and__(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def __sub__(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def __xor__(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def __eq__(self, o: Self) -> Bool:
        return self.raw == o.raw

    def __ne__(self, o: Self) -> Bool:
        return self.raw != o.raw

    @staticmethod
    def _names() -> List[String]:
        var n = List[String]()
        n.append("MAP_READ")
        n.append("MAP_WRITE")
        n.append("COPY_SRC")
        n.append("COPY_DST")
        n.append("INDEX")
        n.append("VERTEX")
        n.append("UNIFORM")
        n.append("STORAGE_READ_ONLY")
        n.append("STORAGE_READ_WRITE")
        n.append("INDIRECT")
        n.append("QUERY_RESOLVE")
        n.append("ACCELERATION_STRUCTURE_SCRATCH")
        n.append("BOTTOM_LEVEL_ACCELERATION_STRUCTURE_INPUT")
        n.append("TOP_LEVEL_ACCELERATION_STRUCTURE_INPUT")
        n.append("ACCELERATION_STRUCTURE_QUERY")
        n.append("RAY_TRACING_PIPELINE_SHADER_DATA")
        n.append("INCLUSIVE")
        n.append("EXCLUSIVE")
        return n^

    @staticmethod
    def _values() -> List[UInt64]:
        var v = List[UInt64]()
        v.append(Self.MAP_READ.raw)
        v.append(Self.MAP_WRITE.raw)
        v.append(Self.COPY_SRC.raw)
        v.append(Self.COPY_DST.raw)
        v.append(Self.INDEX.raw)
        v.append(Self.VERTEX.raw)
        v.append(Self.UNIFORM.raw)
        v.append(Self.STORAGE_READ_ONLY.raw)
        v.append(Self.STORAGE_READ_WRITE.raw)
        v.append(Self.INDIRECT.raw)
        v.append(Self.QUERY_RESOLVE.raw)
        v.append(Self.ACCELERATION_STRUCTURE_SCRATCH.raw)
        v.append(Self.BOTTOM_LEVEL_ACCELERATION_STRUCTURE_INPUT.raw)
        v.append(Self.TOP_LEVEL_ACCELERATION_STRUCTURE_INPUT.raw)
        v.append(Self.ACCELERATION_STRUCTURE_QUERY.raw)
        v.append(Self.RAY_TRACING_PIPELINE_SHADER_DATA.raw)
        v.append(Self.INCLUSIVE.raw)
        v.append(Self.EXCLUSIVE.raw)
        return v^

    def debug_body(self) -> String:
        return _flags_body(self.raw, Self._names(), Self._values())

    def debug(self) -> String:
        return String("BufferUses(") + self.debug_body() + ")"

    def display(self) -> String:
        var names = Self._names()
        var values = Self._values()
        var out = String("")
        var remaining = self.raw
        var i = 0
        while i < len(names):
            if remaining == 0:
                break
            var bits = values[i]
            if bits != 0 and (self.raw & bits) == bits and (remaining & bits) != 0:
                if len(out.as_bytes()) > 0:
                    out += " | "
                out += names[i]
                remaining = remaining & ~bits
            i += 1
        return out^


@fieldwise_init
struct TextureUsages(Copyable, ImplicitlyCopyable, Equatable):
    var raw: UInt64
    comptime COPY_SRC = TextureUsages(1)
    comptime COPY_DST = TextureUsages(2)
    comptime TEXTURE_BINDING = TextureUsages(4)
    comptime STORAGE_BINDING = TextureUsages(8)
    comptime RENDER_ATTACHMENT = TextureUsages(0x10)
    comptime TRANSIENT_ATTACHMENT = TextureUsages(0x20)
    comptime STORAGE_ATOMIC = TextureUsages(0x10000)
    comptime ALL_BITS: UInt64 = 0x1003f
    comptime WIDTH_MASK: UInt64 = 0xffffffff

    @staticmethod
    def empty() -> Self:
        return Self(0)

    @staticmethod
    def all() -> Self:
        return Self(Self.ALL_BITS)

    def bits(self) -> UInt64:
        return self.raw

    @staticmethod
    def from_bits(bits: UInt64) -> Optional[Self]:
        if (bits & Self.ALL_BITS) == bits:
            return Optional[Self](Self(bits))
        return None

    @staticmethod
    def from_bits_truncate(bits: UInt64) -> Self:
        return Self(bits & Self.ALL_BITS)

    @staticmethod
    def from_bits_retain(bits: UInt64) -> Self:
        return Self(bits & Self.WIDTH_MASK)

    def is_empty(self) -> Bool:
        return self.raw == 0

    def is_all(self) -> Bool:
        return (self.raw & Self.ALL_BITS) == Self.ALL_BITS

    def contains_unknown_bits(self) -> Bool:
        return (self.raw & ~Self.ALL_BITS) != 0

    def contains(self, o: Self) -> Bool:
        return (self.raw & o.raw) == o.raw

    def intersects(self, o: Self) -> Bool:
        return (self.raw & o.raw) != 0

    def insert(mut self, o: Self):
        self.raw |= o.raw

    def remove(mut self, o: Self):
        self.raw &= ~o.raw

    def toggle(mut self, o: Self):
        self.raw ^= o.raw

    def set(mut self, o: Self, value: Bool):
        if value:
            self.raw |= o.raw
        else:
            self.raw &= ~o.raw

    def union(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def intersection(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def difference(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def symmetric_difference(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def complement(self) -> Self:
        return Self(~self.raw & Self.ALL_BITS)

    def __or__(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def __and__(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def __sub__(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def __xor__(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def __eq__(self, o: Self) -> Bool:
        return self.raw == o.raw

    def __ne__(self, o: Self) -> Bool:
        return self.raw != o.raw

    @staticmethod
    def _names() -> List[String]:
        var n = List[String]()
        n.append("COPY_SRC")
        n.append("COPY_DST")
        n.append("TEXTURE_BINDING")
        n.append("STORAGE_BINDING")
        n.append("RENDER_ATTACHMENT")
        n.append("TRANSIENT_ATTACHMENT")
        n.append("STORAGE_ATOMIC")
        return n^

    @staticmethod
    def _values() -> List[UInt64]:
        var v = List[UInt64]()
        v.append(Self.COPY_SRC.raw)
        v.append(Self.COPY_DST.raw)
        v.append(Self.TEXTURE_BINDING.raw)
        v.append(Self.STORAGE_BINDING.raw)
        v.append(Self.RENDER_ATTACHMENT.raw)
        v.append(Self.TRANSIENT_ATTACHMENT.raw)
        v.append(Self.STORAGE_ATOMIC.raw)
        return v^

    def debug_body(self) -> String:
        return _flags_body(self.raw, Self._names(), Self._values())

    def debug(self) -> String:
        return String("TextureUsages(") + self.debug_body() + ")"

    def display(self) -> String:
        var names = Self._names()
        var values = Self._values()
        var out = String("")
        var remaining = self.raw
        var i = 0
        while i < len(names):
            if remaining == 0:
                break
            var bits = values[i]
            if bits != 0 and (self.raw & bits) == bits and (remaining & bits) != 0:
                if len(out.as_bytes()) > 0:
                    out += " | "
                out += names[i]
                remaining = remaining & ~bits
            i += 1
        return out^


@fieldwise_init
struct TextureUses(Copyable, ImplicitlyCopyable, Equatable):
    var raw: UInt64
    comptime UNINITIALIZED = TextureUses(1)
    comptime PRESENT = TextureUses(2)
    comptime COPY_SRC = TextureUses(4)
    comptime COPY_DST = TextureUses(8)
    comptime RESOURCE = TextureUses(0x10)
    comptime COLOR_TARGET = TextureUses(0x20)
    comptime DEPTH_STENCIL_READ = TextureUses(0x40)
    comptime DEPTH_STENCIL_WRITE = TextureUses(0x80)
    comptime STORAGE_READ_ONLY = TextureUses(0x100)
    comptime STORAGE_WRITE_ONLY = TextureUses(0x200)
    comptime STORAGE_READ_WRITE = TextureUses(0x400)
    comptime STORAGE_ATOMIC = TextureUses(0x800)
    comptime TRANSIENT = TextureUses(0x1000)
    comptime INCLUSIVE = TextureUses(0x154)
    comptime EXCLUSIVE = TextureUses(0xeaa)
    comptime COMPLEX = TextureUses(0x2000)
    comptime UNKNOWN = TextureUses(0x4000)
    comptime ALL_BITS: UInt64 = 0x7fff
    comptime WIDTH_MASK: UInt64 = 0xffff

    @staticmethod
    def empty() -> Self:
        return Self(0)

    @staticmethod
    def all() -> Self:
        return Self(Self.ALL_BITS)

    def bits(self) -> UInt64:
        return self.raw

    @staticmethod
    def from_bits(bits: UInt64) -> Optional[Self]:
        if (bits & Self.ALL_BITS) == bits:
            return Optional[Self](Self(bits))
        return None

    @staticmethod
    def from_bits_truncate(bits: UInt64) -> Self:
        return Self(bits & Self.ALL_BITS)

    @staticmethod
    def from_bits_retain(bits: UInt64) -> Self:
        return Self(bits & Self.WIDTH_MASK)

    def is_empty(self) -> Bool:
        return self.raw == 0

    def is_all(self) -> Bool:
        return (self.raw & Self.ALL_BITS) == Self.ALL_BITS

    def contains_unknown_bits(self) -> Bool:
        return (self.raw & ~Self.ALL_BITS) != 0

    def contains(self, o: Self) -> Bool:
        return (self.raw & o.raw) == o.raw

    def intersects(self, o: Self) -> Bool:
        return (self.raw & o.raw) != 0

    def insert(mut self, o: Self):
        self.raw |= o.raw

    def remove(mut self, o: Self):
        self.raw &= ~o.raw

    def toggle(mut self, o: Self):
        self.raw ^= o.raw

    def set(mut self, o: Self, value: Bool):
        if value:
            self.raw |= o.raw
        else:
            self.raw &= ~o.raw

    def union(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def intersection(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def difference(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def symmetric_difference(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def complement(self) -> Self:
        return Self(~self.raw & Self.ALL_BITS)

    def __or__(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def __and__(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def __sub__(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def __xor__(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def __eq__(self, o: Self) -> Bool:
        return self.raw == o.raw

    def __ne__(self, o: Self) -> Bool:
        return self.raw != o.raw

    @staticmethod
    def _names() -> List[String]:
        var n = List[String]()
        n.append("UNINITIALIZED")
        n.append("PRESENT")
        n.append("COPY_SRC")
        n.append("COPY_DST")
        n.append("RESOURCE")
        n.append("COLOR_TARGET")
        n.append("DEPTH_STENCIL_READ")
        n.append("DEPTH_STENCIL_WRITE")
        n.append("STORAGE_READ_ONLY")
        n.append("STORAGE_WRITE_ONLY")
        n.append("STORAGE_READ_WRITE")
        n.append("STORAGE_ATOMIC")
        n.append("TRANSIENT")
        n.append("INCLUSIVE")
        n.append("EXCLUSIVE")
        n.append("COMPLEX")
        n.append("UNKNOWN")
        return n^

    @staticmethod
    def _values() -> List[UInt64]:
        var v = List[UInt64]()
        v.append(Self.UNINITIALIZED.raw)
        v.append(Self.PRESENT.raw)
        v.append(Self.COPY_SRC.raw)
        v.append(Self.COPY_DST.raw)
        v.append(Self.RESOURCE.raw)
        v.append(Self.COLOR_TARGET.raw)
        v.append(Self.DEPTH_STENCIL_READ.raw)
        v.append(Self.DEPTH_STENCIL_WRITE.raw)
        v.append(Self.STORAGE_READ_ONLY.raw)
        v.append(Self.STORAGE_WRITE_ONLY.raw)
        v.append(Self.STORAGE_READ_WRITE.raw)
        v.append(Self.STORAGE_ATOMIC.raw)
        v.append(Self.TRANSIENT.raw)
        v.append(Self.INCLUSIVE.raw)
        v.append(Self.EXCLUSIVE.raw)
        v.append(Self.COMPLEX.raw)
        v.append(Self.UNKNOWN.raw)
        return v^

    def debug_body(self) -> String:
        return _flags_body(self.raw, Self._names(), Self._values())

    def debug(self) -> String:
        return String("TextureUses(") + self.debug_body() + ")"

    def display(self) -> String:
        var names = Self._names()
        var values = Self._values()
        var out = String("")
        var remaining = self.raw
        var i = 0
        while i < len(names):
            if remaining == 0:
                break
            var bits = values[i]
            if bits != 0 and (self.raw & bits) == bits and (remaining & bits) != 0:
                if len(out.as_bytes()) > 0:
                    out += " | "
                out += names[i]
                remaining = remaining & ~bits
            i += 1
        return out^


@fieldwise_init
struct TextureChannel(Copyable, ImplicitlyCopyable, Equatable, Comparable):
    var raw: UInt64
    comptime RED = TextureChannel(1)
    comptime GREEN = TextureChannel(2)
    comptime BLUE = TextureChannel(4)
    comptime ALPHA = TextureChannel(8)
    comptime STENCIL = TextureChannel(0x10)
    comptime DEPTH = TextureChannel(0x20)
    comptime LUMINANCE = TextureChannel(0x40)
    comptime CHROMINANCE_BLUE = TextureChannel(0x80)
    comptime CHROMINANCE_RED = TextureChannel(0x100)
    comptime RG = TextureChannel(3)
    comptime RGB = TextureChannel(7)
    comptime RGBA = TextureChannel(0xf)
    comptime DEPTH_STENCIL = TextureChannel(0x30)
    comptime LUMINANCE_CHROMINANCE = TextureChannel(0x1c0)
    comptime ALL_BITS: UInt64 = 0x1ff
    comptime WIDTH_MASK: UInt64 = 0xffff

    @staticmethod
    def empty() -> Self:
        return Self(0)

    @staticmethod
    def all() -> Self:
        return Self(Self.ALL_BITS)

    def bits(self) -> UInt64:
        return self.raw

    @staticmethod
    def from_bits(bits: UInt64) -> Optional[Self]:
        if (bits & Self.ALL_BITS) == bits:
            return Optional[Self](Self(bits))
        return None

    @staticmethod
    def from_bits_truncate(bits: UInt64) -> Self:
        return Self(bits & Self.ALL_BITS)

    @staticmethod
    def from_bits_retain(bits: UInt64) -> Self:
        return Self(bits & Self.WIDTH_MASK)

    def is_empty(self) -> Bool:
        return self.raw == 0

    def is_all(self) -> Bool:
        return (self.raw & Self.ALL_BITS) == Self.ALL_BITS

    def contains_unknown_bits(self) -> Bool:
        return (self.raw & ~Self.ALL_BITS) != 0

    def contains(self, o: Self) -> Bool:
        return (self.raw & o.raw) == o.raw

    def intersects(self, o: Self) -> Bool:
        return (self.raw & o.raw) != 0

    def insert(mut self, o: Self):
        self.raw |= o.raw

    def remove(mut self, o: Self):
        self.raw &= ~o.raw

    def toggle(mut self, o: Self):
        self.raw ^= o.raw

    def set(mut self, o: Self, value: Bool):
        if value:
            self.raw |= o.raw
        else:
            self.raw &= ~o.raw

    def union(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def intersection(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def difference(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def symmetric_difference(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def complement(self) -> Self:
        return Self(~self.raw & Self.ALL_BITS)

    def __or__(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def __and__(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def __sub__(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def __xor__(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def __eq__(self, o: Self) -> Bool:
        return self.raw == o.raw

    def __ne__(self, o: Self) -> Bool:
        return self.raw != o.raw

    def __lt__(self, o: Self) -> Bool:
        return self.raw < o.raw

    def __le__(self, o: Self) -> Bool:
        return self.raw <= o.raw

    def __gt__(self, o: Self) -> Bool:
        return self.raw > o.raw

    def __ge__(self, o: Self) -> Bool:
        return self.raw >= o.raw

    @staticmethod
    def _names() -> List[String]:
        var n = List[String]()
        n.append("RED")
        n.append("GREEN")
        n.append("BLUE")
        n.append("ALPHA")
        n.append("STENCIL")
        n.append("DEPTH")
        n.append("LUMINANCE")
        n.append("CHROMINANCE_BLUE")
        n.append("CHROMINANCE_RED")
        n.append("RG")
        n.append("RGB")
        n.append("RGBA")
        n.append("DEPTH_STENCIL")
        n.append("LUMINANCE_CHROMINANCE")
        return n^

    @staticmethod
    def _values() -> List[UInt64]:
        var v = List[UInt64]()
        v.append(Self.RED.raw)
        v.append(Self.GREEN.raw)
        v.append(Self.BLUE.raw)
        v.append(Self.ALPHA.raw)
        v.append(Self.STENCIL.raw)
        v.append(Self.DEPTH.raw)
        v.append(Self.LUMINANCE.raw)
        v.append(Self.CHROMINANCE_BLUE.raw)
        v.append(Self.CHROMINANCE_RED.raw)
        v.append(Self.RG.raw)
        v.append(Self.RGB.raw)
        v.append(Self.RGBA.raw)
        v.append(Self.DEPTH_STENCIL.raw)
        v.append(Self.LUMINANCE_CHROMINANCE.raw)
        return v^

    def debug_body(self) -> String:
        return _flags_body(self.raw, Self._names(), Self._values())

    def debug(self) -> String:
        return String("TextureChannel(") + self.debug_body() + ")"

    def display(self) -> String:
        var names = Self._names()
        var values = Self._values()
        var out = String("")
        var remaining = self.raw
        var i = 0
        while i < len(names):
            if remaining == 0:
                break
            var bits = values[i]
            if bits != 0 and (self.raw & bits) == bits and (remaining & bits) != 0:
                if len(out.as_bytes()) > 0:
                    out += " | "
                out += names[i]
                remaining = remaining & ~bits
            i += 1
        return out^


@fieldwise_init
struct TextureFormatFeatureFlags(Copyable, ImplicitlyCopyable, Equatable):
    var raw: UInt64
    comptime FILTERABLE = TextureFormatFeatureFlags(1)
    comptime MULTISAMPLE_X2 = TextureFormatFeatureFlags(2)
    comptime MULTISAMPLE_X4 = TextureFormatFeatureFlags(4)
    comptime MULTISAMPLE_X8 = TextureFormatFeatureFlags(8)
    comptime MULTISAMPLE_X16 = TextureFormatFeatureFlags(0x10)
    comptime MULTISAMPLE_RESOLVE = TextureFormatFeatureFlags(0x20)
    comptime STORAGE_READ_ONLY = TextureFormatFeatureFlags(0x40)
    comptime STORAGE_WRITE_ONLY = TextureFormatFeatureFlags(0x80)
    comptime STORAGE_READ_WRITE = TextureFormatFeatureFlags(0x100)
    comptime STORAGE_ATOMIC = TextureFormatFeatureFlags(0x200)
    comptime BLENDABLE = TextureFormatFeatureFlags(0x400)
    comptime ALL_BITS: UInt64 = 0x7ff
    comptime WIDTH_MASK: UInt64 = 0xffffffff

    @staticmethod
    def empty() -> Self:
        return Self(0)

    @staticmethod
    def all() -> Self:
        return Self(Self.ALL_BITS)

    def bits(self) -> UInt64:
        return self.raw

    @staticmethod
    def from_bits(bits: UInt64) -> Optional[Self]:
        if (bits & Self.ALL_BITS) == bits:
            return Optional[Self](Self(bits))
        return None

    @staticmethod
    def from_bits_truncate(bits: UInt64) -> Self:
        return Self(bits & Self.ALL_BITS)

    @staticmethod
    def from_bits_retain(bits: UInt64) -> Self:
        return Self(bits & Self.WIDTH_MASK)

    def is_empty(self) -> Bool:
        return self.raw == 0

    def is_all(self) -> Bool:
        return (self.raw & Self.ALL_BITS) == Self.ALL_BITS

    def contains_unknown_bits(self) -> Bool:
        return (self.raw & ~Self.ALL_BITS) != 0

    def contains(self, o: Self) -> Bool:
        return (self.raw & o.raw) == o.raw

    def intersects(self, o: Self) -> Bool:
        return (self.raw & o.raw) != 0

    def insert(mut self, o: Self):
        self.raw |= o.raw

    def remove(mut self, o: Self):
        self.raw &= ~o.raw

    def toggle(mut self, o: Self):
        self.raw ^= o.raw

    def set(mut self, o: Self, value: Bool):
        if value:
            self.raw |= o.raw
        else:
            self.raw &= ~o.raw

    def union(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def intersection(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def difference(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def symmetric_difference(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def complement(self) -> Self:
        return Self(~self.raw & Self.ALL_BITS)

    def __or__(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def __and__(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def __sub__(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def __xor__(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def __eq__(self, o: Self) -> Bool:
        return self.raw == o.raw

    def __ne__(self, o: Self) -> Bool:
        return self.raw != o.raw

    @staticmethod
    def _names() -> List[String]:
        var n = List[String]()
        n.append("FILTERABLE")
        n.append("MULTISAMPLE_X2")
        n.append("MULTISAMPLE_X4")
        n.append("MULTISAMPLE_X8")
        n.append("MULTISAMPLE_X16")
        n.append("MULTISAMPLE_RESOLVE")
        n.append("STORAGE_READ_ONLY")
        n.append("STORAGE_WRITE_ONLY")
        n.append("STORAGE_READ_WRITE")
        n.append("STORAGE_ATOMIC")
        n.append("BLENDABLE")
        return n^

    @staticmethod
    def _values() -> List[UInt64]:
        var v = List[UInt64]()
        v.append(Self.FILTERABLE.raw)
        v.append(Self.MULTISAMPLE_X2.raw)
        v.append(Self.MULTISAMPLE_X4.raw)
        v.append(Self.MULTISAMPLE_X8.raw)
        v.append(Self.MULTISAMPLE_X16.raw)
        v.append(Self.MULTISAMPLE_RESOLVE.raw)
        v.append(Self.STORAGE_READ_ONLY.raw)
        v.append(Self.STORAGE_WRITE_ONLY.raw)
        v.append(Self.STORAGE_READ_WRITE.raw)
        v.append(Self.STORAGE_ATOMIC.raw)
        v.append(Self.BLENDABLE.raw)
        return v^

    def debug_body(self) -> String:
        return _flags_body(self.raw, Self._names(), Self._values())

    def debug(self) -> String:
        return String("TextureFormatFeatureFlags(") + self.debug_body() + ")"

    def display(self) -> String:
        var names = Self._names()
        var values = Self._values()
        var out = String("")
        var remaining = self.raw
        var i = 0
        while i < len(names):
            if remaining == 0:
                break
            var bits = values[i]
            if bits != 0 and (self.raw & bits) == bits and (remaining & bits) != 0:
                if len(out.as_bytes()) > 0:
                    out += " | "
                out += names[i]
                remaining = remaining & ~bits
            i += 1
        return out^


    def sample_count_supported(self, count: UInt32) -> Bool:
        if count == 1:
            return True
        if count == 2:
            return self.contains(TextureFormatFeatureFlags.MULTISAMPLE_X2)
        if count == 4:
            return self.contains(TextureFormatFeatureFlags.MULTISAMPLE_X4)
        if count == 8:
            return self.contains(TextureFormatFeatureFlags.MULTISAMPLE_X8)
        if count == 16:
            return self.contains(TextureFormatFeatureFlags.MULTISAMPLE_X16)
        return False

    def supported_sample_counts(self) -> List[UInt32]:
        var out = List[UInt32]()
        var counts: List[UInt32] = [1, 2, 4, 8, 16]
        for sc in counts:
            if self.sample_count_supported(sc):
                out.append(sc)
        return out^


@fieldwise_init
struct ShaderStages(Copyable, ImplicitlyCopyable, Equatable):
    var raw: UInt64
    comptime NONE = ShaderStages(0)
    comptime VERTEX = ShaderStages(1)
    comptime FRAGMENT = ShaderStages(2)
    comptime COMPUTE = ShaderStages(4)
    comptime VERTEX_FRAGMENT = ShaderStages(3)
    comptime ALL_BITS: UInt64 = 0x7
    comptime WIDTH_MASK: UInt64 = 0xffffffff

    @staticmethod
    def empty() -> Self:
        return Self(0)

    @staticmethod
    def all() -> Self:
        return Self(Self.ALL_BITS)

    def bits(self) -> UInt64:
        return self.raw

    @staticmethod
    def from_bits(bits: UInt64) -> Optional[Self]:
        if (bits & Self.ALL_BITS) == bits:
            return Optional[Self](Self(bits))
        return None

    @staticmethod
    def from_bits_truncate(bits: UInt64) -> Self:
        return Self(bits & Self.ALL_BITS)

    @staticmethod
    def from_bits_retain(bits: UInt64) -> Self:
        return Self(bits & Self.WIDTH_MASK)

    def is_empty(self) -> Bool:
        return self.raw == 0

    def is_all(self) -> Bool:
        return (self.raw & Self.ALL_BITS) == Self.ALL_BITS

    def contains_unknown_bits(self) -> Bool:
        return (self.raw & ~Self.ALL_BITS) != 0

    def contains(self, o: Self) -> Bool:
        return (self.raw & o.raw) == o.raw

    def intersects(self, o: Self) -> Bool:
        return (self.raw & o.raw) != 0

    def insert(mut self, o: Self):
        self.raw |= o.raw

    def remove(mut self, o: Self):
        self.raw &= ~o.raw

    def toggle(mut self, o: Self):
        self.raw ^= o.raw

    def set(mut self, o: Self, value: Bool):
        if value:
            self.raw |= o.raw
        else:
            self.raw &= ~o.raw

    def union(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def intersection(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def difference(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def symmetric_difference(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def complement(self) -> Self:
        return Self(~self.raw & Self.ALL_BITS)

    def __or__(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def __and__(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def __sub__(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def __xor__(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def __eq__(self, o: Self) -> Bool:
        return self.raw == o.raw

    def __ne__(self, o: Self) -> Bool:
        return self.raw != o.raw

    @staticmethod
    def _names() -> List[String]:
        var n = List[String]()
        n.append("NONE")
        n.append("VERTEX")
        n.append("FRAGMENT")
        n.append("COMPUTE")
        n.append("VERTEX_FRAGMENT")
        return n^

    @staticmethod
    def _values() -> List[UInt64]:
        var v = List[UInt64]()
        v.append(Self.NONE.raw)
        v.append(Self.VERTEX.raw)
        v.append(Self.FRAGMENT.raw)
        v.append(Self.COMPUTE.raw)
        v.append(Self.VERTEX_FRAGMENT.raw)
        return v^

    def debug_body(self) -> String:
        return _flags_body(self.raw, Self._names(), Self._values())

    def debug(self) -> String:
        return String("ShaderStages(") + self.debug_body() + ")"

    def display(self) -> String:
        var names = Self._names()
        var values = Self._values()
        var out = String("")
        var remaining = self.raw
        var i = 0
        while i < len(names):
            if remaining == 0:
                break
            var bits = values[i]
            if bits != 0 and (self.raw & bits) == bits and (remaining & bits) != 0:
                if len(out.as_bytes()) > 0:
                    out += " | "
                out += names[i]
                remaining = remaining & ~bits
            i += 1
        return out^


@fieldwise_init
struct ColorWrites(Copyable, ImplicitlyCopyable, Equatable):
    var raw: UInt64
    comptime RED = ColorWrites(1)
    comptime GREEN = ColorWrites(2)
    comptime BLUE = ColorWrites(4)
    comptime ALPHA = ColorWrites(8)
    comptime COLOR = ColorWrites(7)
    comptime ALL = ColorWrites(0xf)
    comptime ALL_BITS: UInt64 = 0xf
    comptime WIDTH_MASK: UInt64 = 0xffffffff

    @staticmethod
    def empty() -> Self:
        return Self(0)

    @staticmethod
    def all() -> Self:
        return Self(Self.ALL_BITS)

    def bits(self) -> UInt64:
        return self.raw

    @staticmethod
    def from_bits(bits: UInt64) -> Optional[Self]:
        if (bits & Self.ALL_BITS) == bits:
            return Optional[Self](Self(bits))
        return None

    @staticmethod
    def from_bits_truncate(bits: UInt64) -> Self:
        return Self(bits & Self.ALL_BITS)

    @staticmethod
    def from_bits_retain(bits: UInt64) -> Self:
        return Self(bits & Self.WIDTH_MASK)

    def is_empty(self) -> Bool:
        return self.raw == 0

    def is_all(self) -> Bool:
        return (self.raw & Self.ALL_BITS) == Self.ALL_BITS

    def contains_unknown_bits(self) -> Bool:
        return (self.raw & ~Self.ALL_BITS) != 0

    def contains(self, o: Self) -> Bool:
        return (self.raw & o.raw) == o.raw

    def intersects(self, o: Self) -> Bool:
        return (self.raw & o.raw) != 0

    def insert(mut self, o: Self):
        self.raw |= o.raw

    def remove(mut self, o: Self):
        self.raw &= ~o.raw

    def toggle(mut self, o: Self):
        self.raw ^= o.raw

    def set(mut self, o: Self, value: Bool):
        if value:
            self.raw |= o.raw
        else:
            self.raw &= ~o.raw

    def union(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def intersection(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def difference(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def symmetric_difference(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def complement(self) -> Self:
        return Self(~self.raw & Self.ALL_BITS)

    def __or__(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def __and__(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def __sub__(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def __xor__(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def __eq__(self, o: Self) -> Bool:
        return self.raw == o.raw

    def __ne__(self, o: Self) -> Bool:
        return self.raw != o.raw

    @staticmethod
    def _names() -> List[String]:
        var n = List[String]()
        n.append("RED")
        n.append("GREEN")
        n.append("BLUE")
        n.append("ALPHA")
        n.append("COLOR")
        n.append("ALL")
        return n^

    @staticmethod
    def _values() -> List[UInt64]:
        var v = List[UInt64]()
        v.append(Self.RED.raw)
        v.append(Self.GREEN.raw)
        v.append(Self.BLUE.raw)
        v.append(Self.ALPHA.raw)
        v.append(Self.COLOR.raw)
        v.append(Self.ALL.raw)
        return v^

    def debug_body(self) -> String:
        return _flags_body(self.raw, Self._names(), Self._values())

    def debug(self) -> String:
        return String("ColorWrites(") + self.debug_body() + ")"

    def display(self) -> String:
        var names = Self._names()
        var values = Self._values()
        var out = String("")
        var remaining = self.raw
        var i = 0
        while i < len(names):
            if remaining == 0:
                break
            var bits = values[i]
            if bits != 0 and (self.raw & bits) == bits and (remaining & bits) != 0:
                if len(out.as_bytes()) > 0:
                    out += " | "
                out += names[i]
                remaining = remaining & ~bits
            i += 1
        return out^


    @staticmethod
    def default() -> ColorWrites:
        return ColorWrites.ALL


@fieldwise_init
struct SurfaceColorSpaces(Copyable, ImplicitlyCopyable, Equatable):
    var raw: UInt64
    comptime SRGB = SurfaceColorSpaces(1)
    comptime EXTENDED_SRGB_LINEAR = SurfaceColorSpaces(2)
    comptime DISPLAY_P3 = SurfaceColorSpaces(4)
    comptime BT2100_PQ = SurfaceColorSpaces(8)
    comptime BT2100_HLG = SurfaceColorSpaces(0x10)
    comptime EXTENDED_SRGB = SurfaceColorSpaces(0x20)
    comptime EXTENDED_DISPLAY_P3 = SurfaceColorSpaces(0x40)
    comptime ALL_BITS: UInt64 = 0x7f
    comptime WIDTH_MASK: UInt64 = 0xffffffff

    @staticmethod
    def empty() -> Self:
        return Self(0)

    @staticmethod
    def all() -> Self:
        return Self(Self.ALL_BITS)

    def bits(self) -> UInt64:
        return self.raw

    @staticmethod
    def from_bits(bits: UInt64) -> Optional[Self]:
        if (bits & Self.ALL_BITS) == bits:
            return Optional[Self](Self(bits))
        return None

    @staticmethod
    def from_bits_truncate(bits: UInt64) -> Self:
        return Self(bits & Self.ALL_BITS)

    @staticmethod
    def from_bits_retain(bits: UInt64) -> Self:
        return Self(bits & Self.WIDTH_MASK)

    def is_empty(self) -> Bool:
        return self.raw == 0

    def is_all(self) -> Bool:
        return (self.raw & Self.ALL_BITS) == Self.ALL_BITS

    def contains_unknown_bits(self) -> Bool:
        return (self.raw & ~Self.ALL_BITS) != 0

    def contains(self, o: Self) -> Bool:
        return (self.raw & o.raw) == o.raw

    def intersects(self, o: Self) -> Bool:
        return (self.raw & o.raw) != 0

    def insert(mut self, o: Self):
        self.raw |= o.raw

    def remove(mut self, o: Self):
        self.raw &= ~o.raw

    def toggle(mut self, o: Self):
        self.raw ^= o.raw

    def set(mut self, o: Self, value: Bool):
        if value:
            self.raw |= o.raw
        else:
            self.raw &= ~o.raw

    def union(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def intersection(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def difference(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def symmetric_difference(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def complement(self) -> Self:
        return Self(~self.raw & Self.ALL_BITS)

    def __or__(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def __and__(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def __sub__(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def __xor__(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def __eq__(self, o: Self) -> Bool:
        return self.raw == o.raw

    def __ne__(self, o: Self) -> Bool:
        return self.raw != o.raw

    @staticmethod
    def _names() -> List[String]:
        var n = List[String]()
        n.append("SRGB")
        n.append("EXTENDED_SRGB_LINEAR")
        n.append("DISPLAY_P3")
        n.append("BT2100_PQ")
        n.append("BT2100_HLG")
        n.append("EXTENDED_SRGB")
        n.append("EXTENDED_DISPLAY_P3")
        return n^

    @staticmethod
    def _values() -> List[UInt64]:
        var v = List[UInt64]()
        v.append(Self.SRGB.raw)
        v.append(Self.EXTENDED_SRGB_LINEAR.raw)
        v.append(Self.DISPLAY_P3.raw)
        v.append(Self.BT2100_PQ.raw)
        v.append(Self.BT2100_HLG.raw)
        v.append(Self.EXTENDED_SRGB.raw)
        v.append(Self.EXTENDED_DISPLAY_P3.raw)
        return v^

    def debug_body(self) -> String:
        return _flags_body(self.raw, Self._names(), Self._values())

    def debug(self) -> String:
        return String("SurfaceColorSpaces(") + self.debug_body() + ")"

    def display(self) -> String:
        var names = Self._names()
        var values = Self._values()
        var out = String("")
        var remaining = self.raw
        var i = 0
        while i < len(names):
            if remaining == 0:
                break
            var bits = values[i]
            if bits != 0 and (self.raw & bits) == bits and (remaining & bits) != 0:
                if len(out.as_bytes()) > 0:
                    out += " | "
                out += names[i]
                remaining = remaining & ~bits
            i += 1
        return out^


@fieldwise_init
struct WgslLanguageFeatures(Copyable, ImplicitlyCopyable, Equatable, Comparable):
    var raw: UInt64
    comptime ReadOnlyAndReadWriteStorageTextures = WgslLanguageFeatures(1)
    comptime Packed4x8IntegerDotProduct = WgslLanguageFeatures(2)
    comptime UnrestrictedPointerParameters = WgslLanguageFeatures(4)
    comptime PointerCompositeAccess = WgslLanguageFeatures(8)
    comptime ALL_BITS: UInt64 = 0xf
    comptime WIDTH_MASK: UInt64 = 0xffffffff

    @staticmethod
    def empty() -> Self:
        return Self(0)

    @staticmethod
    def all() -> Self:
        return Self(Self.ALL_BITS)

    def bits(self) -> UInt64:
        return self.raw

    @staticmethod
    def from_bits(bits: UInt64) -> Optional[Self]:
        if (bits & Self.ALL_BITS) == bits:
            return Optional[Self](Self(bits))
        return None

    @staticmethod
    def from_bits_truncate(bits: UInt64) -> Self:
        return Self(bits & Self.ALL_BITS)

    @staticmethod
    def from_bits_retain(bits: UInt64) -> Self:
        return Self(bits & Self.WIDTH_MASK)

    def is_empty(self) -> Bool:
        return self.raw == 0

    def is_all(self) -> Bool:
        return (self.raw & Self.ALL_BITS) == Self.ALL_BITS

    def contains_unknown_bits(self) -> Bool:
        return (self.raw & ~Self.ALL_BITS) != 0

    def contains(self, o: Self) -> Bool:
        return (self.raw & o.raw) == o.raw

    def intersects(self, o: Self) -> Bool:
        return (self.raw & o.raw) != 0

    def insert(mut self, o: Self):
        self.raw |= o.raw

    def remove(mut self, o: Self):
        self.raw &= ~o.raw

    def toggle(mut self, o: Self):
        self.raw ^= o.raw

    def set(mut self, o: Self, value: Bool):
        if value:
            self.raw |= o.raw
        else:
            self.raw &= ~o.raw

    def union(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def intersection(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def difference(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def symmetric_difference(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def complement(self) -> Self:
        return Self(~self.raw & Self.ALL_BITS)

    def __or__(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def __and__(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def __sub__(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def __xor__(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def __eq__(self, o: Self) -> Bool:
        return self.raw == o.raw

    def __ne__(self, o: Self) -> Bool:
        return self.raw != o.raw

    def __lt__(self, o: Self) -> Bool:
        return self.raw < o.raw

    def __le__(self, o: Self) -> Bool:
        return self.raw <= o.raw

    def __gt__(self, o: Self) -> Bool:
        return self.raw > o.raw

    def __ge__(self, o: Self) -> Bool:
        return self.raw >= o.raw

    @staticmethod
    def _names() -> List[String]:
        var n = List[String]()
        n.append("ReadOnlyAndReadWriteStorageTextures")
        n.append("Packed4x8IntegerDotProduct")
        n.append("UnrestrictedPointerParameters")
        n.append("PointerCompositeAccess")
        return n^

    @staticmethod
    def _values() -> List[UInt64]:
        var v = List[UInt64]()
        v.append(Self.ReadOnlyAndReadWriteStorageTextures.raw)
        v.append(Self.Packed4x8IntegerDotProduct.raw)
        v.append(Self.UnrestrictedPointerParameters.raw)
        v.append(Self.PointerCompositeAccess.raw)
        return v^

    def debug_body(self) -> String:
        return _flags_body(self.raw, Self._names(), Self._values())

    def debug(self) -> String:
        return String("WgslLanguageFeatures(") + self.debug_body() + ")"

    def display(self) -> String:
        var names = Self._names()
        var values = Self._values()
        var out = String("")
        var remaining = self.raw
        var i = 0
        while i < len(names):
            if remaining == 0:
                break
            var bits = values[i]
            if bits != 0 and (self.raw & bits) == bits and (remaining & bits) != 0:
                if len(out.as_bytes()) > 0:
                    out += " | "
                out += names[i]
                remaining = remaining & ~bits
            i += 1
        return out^


@fieldwise_init
struct Features(Copyable, ImplicitlyCopyable, Equatable):
    var raw: UInt64
    comptime DEPTH_CLIP_CONTROL = Features(1)
    comptime DEPTH32FLOAT_STENCIL8 = Features(2)
    comptime TEXTURE_COMPRESSION_BC = Features(4)
    comptime TEXTURE_COMPRESSION_BC_SLICED_3D = Features(8)
    comptime TEXTURE_COMPRESSION_ETC2 = Features(0x10)
    comptime TEXTURE_COMPRESSION_ASTC = Features(0x20)
    comptime TEXTURE_COMPRESSION_ASTC_SLICED_3D = Features(0x40)
    comptime TIMESTAMP_QUERY = Features(0x80)
    comptime INDIRECT_FIRST_INSTANCE = Features(0x100)
    comptime SHADER_F16 = Features(0x200)
    comptime RG11B10UFLOAT_RENDERABLE = Features(0x400)
    comptime BGRA8UNORM_STORAGE = Features(0x800)
    comptime FLOAT32_FILTERABLE = Features(0x1000)
    comptime FLOAT32_BLENDABLE = Features(0x2000)
    comptime DUAL_SOURCE_BLENDING = Features(0x4000)
    comptime CLIP_DISTANCES = Features(0x8000)
    comptime IMMEDIATES = Features(0x10000)
    comptime PRIMITIVE_INDEX = Features(0x20000)
    comptime TEXTURE_FORMAT_16BIT_NORM = Features(0x40000)
    comptime TEXTURE_COMPRESSION_ASTC_HDR = Features(0x80000)
    comptime TIMESTAMP_QUERY_INSIDE_ENCODERS = Features(0x100000)
    comptime TIMESTAMP_QUERY_INSIDE_PASSES = Features(0x200000)
    comptime POLYGON_MODE_LINE = Features(0x400000)
    comptime POLYGON_MODE_POINT = Features(0x800000)
    comptime CLEAR_TEXTURE = Features(0x1000000)
    comptime MULTIVIEW = Features(0x2000000)
    comptime VERTEX_ATTRIBUTE_64BIT = Features(0x4000000)
    comptime TEXTURE_FORMAT_NV12 = Features(0x8000000)
    comptime TEXTURE_FORMAT_P010 = Features(0x10000000)
    comptime EXTERNAL_TEXTURE = Features(0x20000000)
    comptime SUBGROUP = Features(0x40000000)
    comptime PIPELINE_CACHE = Features(0x80000000)
    comptime VULKAN_EXTERNAL_MEMORY_DMA_BUF = Features(0x100000000)
    comptime EXPERIMENTAL_MESH_SHADER = Features(0x200000000)
    comptime TEXTURE_INT64_ATOMIC = Features(0x400000000)
    comptime ALL_BITS: UInt64 = 0x7ffffffff
    comptime WIDTH_MASK: UInt64 = 0xffffffffffffffff

    @staticmethod
    def empty() -> Self:
        return Self(0)

    @staticmethod
    def all() -> Self:
        return Self(Self.ALL_BITS)

    def bits(self) -> UInt64:
        return self.raw

    @staticmethod
    def from_bits(bits: UInt64) -> Optional[Self]:
        if (bits & Self.ALL_BITS) == bits:
            return Optional[Self](Self(bits))
        return None

    @staticmethod
    def from_bits_truncate(bits: UInt64) -> Self:
        return Self(bits & Self.ALL_BITS)

    @staticmethod
    def from_bits_retain(bits: UInt64) -> Self:
        return Self(bits & Self.WIDTH_MASK)

    def is_empty(self) -> Bool:
        return self.raw == 0

    def is_all(self) -> Bool:
        return (self.raw & Self.ALL_BITS) == Self.ALL_BITS

    def contains_unknown_bits(self) -> Bool:
        return (self.raw & ~Self.ALL_BITS) != 0

    def contains(self, o: Self) -> Bool:
        return (self.raw & o.raw) == o.raw

    def intersects(self, o: Self) -> Bool:
        return (self.raw & o.raw) != 0

    def insert(mut self, o: Self):
        self.raw |= o.raw

    def remove(mut self, o: Self):
        self.raw &= ~o.raw

    def toggle(mut self, o: Self):
        self.raw ^= o.raw

    def set(mut self, o: Self, value: Bool):
        if value:
            self.raw |= o.raw
        else:
            self.raw &= ~o.raw

    def union(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def intersection(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def difference(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def symmetric_difference(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def complement(self) -> Self:
        return Self(~self.raw & Self.ALL_BITS)

    def __or__(self, o: Self) -> Self:
        return Self(self.raw | o.raw)

    def __and__(self, o: Self) -> Self:
        return Self(self.raw & o.raw)

    def __sub__(self, o: Self) -> Self:
        return Self(self.raw & ~o.raw)

    def __xor__(self, o: Self) -> Self:
        return Self(self.raw ^ o.raw)

    def __eq__(self, o: Self) -> Bool:
        return self.raw == o.raw

    def __ne__(self, o: Self) -> Bool:
        return self.raw != o.raw

    @staticmethod
    def _names() -> List[String]:
        var n = List[String]()
        n.append("DEPTH_CLIP_CONTROL")
        n.append("DEPTH32FLOAT_STENCIL8")
        n.append("TEXTURE_COMPRESSION_BC")
        n.append("TEXTURE_COMPRESSION_BC_SLICED_3D")
        n.append("TEXTURE_COMPRESSION_ETC2")
        n.append("TEXTURE_COMPRESSION_ASTC")
        n.append("TEXTURE_COMPRESSION_ASTC_SLICED_3D")
        n.append("TIMESTAMP_QUERY")
        n.append("INDIRECT_FIRST_INSTANCE")
        n.append("SHADER_F16")
        n.append("RG11B10UFLOAT_RENDERABLE")
        n.append("BGRA8UNORM_STORAGE")
        n.append("FLOAT32_FILTERABLE")
        n.append("FLOAT32_BLENDABLE")
        n.append("DUAL_SOURCE_BLENDING")
        n.append("CLIP_DISTANCES")
        n.append("IMMEDIATES")
        n.append("PRIMITIVE_INDEX")
        n.append("TEXTURE_FORMAT_16BIT_NORM")
        n.append("TEXTURE_COMPRESSION_ASTC_HDR")
        n.append("TIMESTAMP_QUERY_INSIDE_ENCODERS")
        n.append("TIMESTAMP_QUERY_INSIDE_PASSES")
        n.append("POLYGON_MODE_LINE")
        n.append("POLYGON_MODE_POINT")
        n.append("CLEAR_TEXTURE")
        n.append("MULTIVIEW")
        n.append("VERTEX_ATTRIBUTE_64BIT")
        n.append("TEXTURE_FORMAT_NV12")
        n.append("TEXTURE_FORMAT_P010")
        n.append("EXTERNAL_TEXTURE")
        n.append("SUBGROUP")
        n.append("PIPELINE_CACHE")
        n.append("VULKAN_EXTERNAL_MEMORY_DMA_BUF")
        n.append("EXPERIMENTAL_MESH_SHADER")
        n.append("TEXTURE_INT64_ATOMIC")
        return n^

    @staticmethod
    def _values() -> List[UInt64]:
        var v = List[UInt64]()
        v.append(Self.DEPTH_CLIP_CONTROL.raw)
        v.append(Self.DEPTH32FLOAT_STENCIL8.raw)
        v.append(Self.TEXTURE_COMPRESSION_BC.raw)
        v.append(Self.TEXTURE_COMPRESSION_BC_SLICED_3D.raw)
        v.append(Self.TEXTURE_COMPRESSION_ETC2.raw)
        v.append(Self.TEXTURE_COMPRESSION_ASTC.raw)
        v.append(Self.TEXTURE_COMPRESSION_ASTC_SLICED_3D.raw)
        v.append(Self.TIMESTAMP_QUERY.raw)
        v.append(Self.INDIRECT_FIRST_INSTANCE.raw)
        v.append(Self.SHADER_F16.raw)
        v.append(Self.RG11B10UFLOAT_RENDERABLE.raw)
        v.append(Self.BGRA8UNORM_STORAGE.raw)
        v.append(Self.FLOAT32_FILTERABLE.raw)
        v.append(Self.FLOAT32_BLENDABLE.raw)
        v.append(Self.DUAL_SOURCE_BLENDING.raw)
        v.append(Self.CLIP_DISTANCES.raw)
        v.append(Self.IMMEDIATES.raw)
        v.append(Self.PRIMITIVE_INDEX.raw)
        v.append(Self.TEXTURE_FORMAT_16BIT_NORM.raw)
        v.append(Self.TEXTURE_COMPRESSION_ASTC_HDR.raw)
        v.append(Self.TIMESTAMP_QUERY_INSIDE_ENCODERS.raw)
        v.append(Self.TIMESTAMP_QUERY_INSIDE_PASSES.raw)
        v.append(Self.POLYGON_MODE_LINE.raw)
        v.append(Self.POLYGON_MODE_POINT.raw)
        v.append(Self.CLEAR_TEXTURE.raw)
        v.append(Self.MULTIVIEW.raw)
        v.append(Self.VERTEX_ATTRIBUTE_64BIT.raw)
        v.append(Self.TEXTURE_FORMAT_NV12.raw)
        v.append(Self.TEXTURE_FORMAT_P010.raw)
        v.append(Self.EXTERNAL_TEXTURE.raw)
        v.append(Self.SUBGROUP.raw)
        v.append(Self.PIPELINE_CACHE.raw)
        v.append(Self.VULKAN_EXTERNAL_MEMORY_DMA_BUF.raw)
        v.append(Self.EXPERIMENTAL_MESH_SHADER.raw)
        v.append(Self.TEXTURE_INT64_ATOMIC.raw)
        return v^

    def debug_body(self) -> String:
        return _flags_body(self.raw, Self._names(), Self._values())

    def debug(self) -> String:
        return String("Features(") + self.debug_body() + ")"

    def display(self) -> String:
        var names = Self._names()
        var values = Self._values()
        var out = String("")
        var remaining = self.raw
        var i = 0
        while i < len(names):
            if remaining == 0:
                break
            var bits = values[i]
            if bits != 0 and (self.raw & bits) == bits and (remaining & bits) != 0:
                if len(out.as_bytes()) > 0:
                    out += " | "
                out += names[i]
                remaining = remaining & ~bits
            i += 1
        return out^


    @staticmethod
    def all_webgpu_mask() -> Features:
        return Features.from_bits_truncate((UInt64(1) << 18) - 1)

    @staticmethod
    def all_wgpu_mask() -> Features:
        return Features.from_bits_truncate(Features.all().bits() & ~Features.all_webgpu_mask().bits())

    @staticmethod
    def all_experimental_mask() -> Features:
        return Features.EXPERIMENTAL_MESH_SHADER


