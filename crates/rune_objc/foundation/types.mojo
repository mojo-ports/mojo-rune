# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/foundation/types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Foundation value structs, constants, enums and bitflags.

Deviation: the block aliases (`NSNotificationBlock`, ...) are all `RcBlock`; their invoke
signatures are documented at the call sites.
"""

from rune_objc.runtime.mod import CGFloat, NSInteger, NSUInteger

comptime NSNotFound = Int.max
comptime NSTimeInterval = Float64
comptime NSStringEncoding = NSUInteger
comptime NSUTF8StringEncoding = NSStringEncoding(4)


@fieldwise_init
struct NSEdgeInsets(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable):
    var top: CGFloat
    var left: CGFloat
    var bottom: CGFloat
    var right: CGFloat


@fieldwise_init
struct NSOperatingSystemVersion(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable):
    var majorVersion: NSInteger
    var minorVersion: NSInteger
    var patchVersion: NSInteger


@fieldwise_init
struct NSRectEdge(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSRectEdge(UInt)`."""

    var value: UInt

    comptime MinX = NSRectEdge(UInt(0))
    comptime MinY = NSRectEdge(UInt(1))
    comptime MaxX = NSRectEdge(UInt(2))
    comptime MaxY = NSRectEdge(UInt(3))
    comptime NSMinXEdge = NSRectEdge(UInt(0))
    comptime NSMinYEdge = NSRectEdge(UInt(1))
    comptime NSMaxXEdge = NSRectEdge(UInt(2))
    comptime NSMaxYEdge = NSRectEdge(UInt(3))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSRectEdge(", self.value, ")")


@fieldwise_init
struct NSKeyValueObservingOptions(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `NSKeyValueObservingOptions(UInt)`."""

    var value: UInt

    comptime New = NSKeyValueObservingOptions(UInt(0x01))
    comptime Old = NSKeyValueObservingOptions(UInt(0x02))
    comptime Initial = NSKeyValueObservingOptions(UInt(0x04))
    comptime Prior = NSKeyValueObservingOptions(UInt(0x08))

    @staticmethod
    def empty() -> NSKeyValueObservingOptions:
        return NSKeyValueObservingOptions(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: NSKeyValueObservingOptions) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: NSKeyValueObservingOptions) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: NSKeyValueObservingOptions) -> NSKeyValueObservingOptions:
        return NSKeyValueObservingOptions(self.value | other.value)

    def __and__(self, other: NSKeyValueObservingOptions) -> NSKeyValueObservingOptions:
        return NSKeyValueObservingOptions(self.value & other.value)

    def __xor__(self, other: NSKeyValueObservingOptions) -> NSKeyValueObservingOptions:
        return NSKeyValueObservingOptions(self.value ^ other.value)

    def __invert__(self) -> NSKeyValueObservingOptions:
        return NSKeyValueObservingOptions(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSKeyValueObservingOptions(", self.value, ")")


@fieldwise_init
struct NSProcessInfoThermalState(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSProcessInfoThermalState(Int)`."""

    var value: Int

    comptime Nominal = NSProcessInfoThermalState(Int(0))
    comptime Fair = NSProcessInfoThermalState(Int(1))
    comptime Serious = NSProcessInfoThermalState(Int(2))
    comptime Critical = NSProcessInfoThermalState(Int(3))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSProcessInfoThermalState(", self.value, ")")


@fieldwise_init
struct NSJSONWritingOptions(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `NSJSONWritingOptions(UInt)`."""

    var value: UInt

    comptime PrettyPrinted = NSJSONWritingOptions(UInt(1 << 0))
    comptime SortedKeys = NSJSONWritingOptions(UInt(1 << 1))
    comptime FragmentsAllowed = NSJSONWritingOptions(UInt(1 << 2))
    comptime WithoutEscapingSlashes = NSJSONWritingOptions(UInt(1 << 3))

    @staticmethod
    def empty() -> NSJSONWritingOptions:
        return NSJSONWritingOptions(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: NSJSONWritingOptions) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: NSJSONWritingOptions) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: NSJSONWritingOptions) -> NSJSONWritingOptions:
        return NSJSONWritingOptions(self.value | other.value)

    def __and__(self, other: NSJSONWritingOptions) -> NSJSONWritingOptions:
        return NSJSONWritingOptions(self.value & other.value)

    def __xor__(self, other: NSJSONWritingOptions) -> NSJSONWritingOptions:
        return NSJSONWritingOptions(self.value ^ other.value)

    def __invert__(self) -> NSJSONWritingOptions:
        return NSJSONWritingOptions(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSJSONWritingOptions(", self.value, ")")


@fieldwise_init
struct NSDecodingFailurePolicy(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSDecodingFailurePolicy(Int)`."""

    var value: Int

    comptime RaiseException = NSDecodingFailurePolicy(Int(0))
    comptime SetErrorAndReturn = NSDecodingFailurePolicy(Int(1))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSDecodingFailurePolicy(", self.value, ")")


@fieldwise_init
struct NSItemProviderRepresentationVisibility(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSItemProviderRepresentationVisibility(Int)`."""

    var value: Int

    comptime All = NSItemProviderRepresentationVisibility(Int(0))
    comptime Team = NSItemProviderRepresentationVisibility(Int(1))
    comptime Group = NSItemProviderRepresentationVisibility(Int(2))
    comptime OwnProcess = NSItemProviderRepresentationVisibility(Int(3))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSItemProviderRepresentationVisibility(", self.value, ")")


@fieldwise_init
struct NSItemProviderFileOptions(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `NSItemProviderFileOptions(Int)`."""

    var value: Int

    comptime OpenInPlace = NSItemProviderFileOptions(Int(1))

    @staticmethod
    def empty() -> NSItemProviderFileOptions:
        return NSItemProviderFileOptions(0)

    def bits(self) -> Int:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: NSItemProviderFileOptions) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: NSItemProviderFileOptions) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: NSItemProviderFileOptions) -> NSItemProviderFileOptions:
        return NSItemProviderFileOptions(self.value | other.value)

    def __and__(self, other: NSItemProviderFileOptions) -> NSItemProviderFileOptions:
        return NSItemProviderFileOptions(self.value & other.value)

    def __xor__(self, other: NSItemProviderFileOptions) -> NSItemProviderFileOptions:
        return NSItemProviderFileOptions(self.value ^ other.value)

    def __invert__(self) -> NSItemProviderFileOptions:
        return NSItemProviderFileOptions(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSItemProviderFileOptions(", self.value, ")")
