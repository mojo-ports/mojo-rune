# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/core_media/types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `core_media/types.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.core_media.sys import (CMTimeCompare, CMTimeConvertScale, CMTimeGetSeconds, CMTimeMake, CMTimeMakeWithEpoch, CMTimeMakeWithSeconds, CMTimeRangeContainsTime, CMTimeRangeEqual, CMTimeRangeFromTimeToTime, CMTimeRangeGetEnd, CMTimeRangeMake)


comptime OSStatus = Int32
comptime FourCharCode = UInt32
comptime CMItemCount = Int
comptime CMItemIndex = Int
comptime CMPersistentTrackID = Int32
comptime kCMPersistentTrackID_Invalid = CMPersistentTrackID(0)
comptime CMMediaType = UInt32
comptime kCMMediaType_Video = CMMediaType(0x76696465)
comptime kCMMediaType_Audio = CMMediaType(0x736f756e)
comptime kCMMediaType_Muxed = CMMediaType(0x6d757878)
comptime kCMMediaType_Text = CMMediaType(0x74657874)
comptime kCMMediaType_ClosedCaption = CMMediaType(0x636c6370)
comptime kCMMediaType_Subtitle = CMMediaType(0x7362746c)
comptime kCMMediaType_TimeCode = CMMediaType(0x746d6364)
comptime kCMMediaType_Metadata = CMMediaType(0x6d657461)
comptime kCMFormatDescriptionError_InvalidParameter = Int32(-12710)
comptime kCMFormatDescriptionError_AllocationFailed = Int32(-12711)
comptime kCMFormatDescriptionError_ValueNotAvailable = Int32(-12718)
comptime kCMSampleBufferError_AllocationFailed = Int32(-12730)
comptime kCMSampleBufferError_RequiredParameterMissing = Int32(-12731)
comptime kCMSampleBufferError_AlreadyHasDataBuffer = Int32(-12732)
comptime kCMSampleBufferError_BufferNotReady = Int32(-12733)
comptime kCMSampleBufferError_SampleIndexOutOfRange = Int32(-12734)
comptime kCMSampleBufferError_Invalidated = Int32(-12744)
comptime kCMBlockBufferNoErr = Int32(0)
comptime kCMBlockBufferBadOffsetParameterErr = Int32(-12703)
comptime kCMBlockBufferBadLengthParameterErr = Int32(-12704)
comptime kCMTimeMaxTimescale = UInt32(0x7fffffff)
comptime CMTimeValue = Int64
comptime CMTimeScale = Int32
comptime CMTimeEpoch = Int64

@fieldwise_init
struct CMTimeFlags(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `CMTimeFlags(UInt32)`."""

    var value: UInt32

    comptime Valid = CMTimeFlags(UInt32(1 << 0))
    comptime HasBeenRounded = CMTimeFlags(UInt32(1 << 1))
    comptime PositiveInfinity = CMTimeFlags(UInt32(1 << 2))
    comptime NegativeInfinity = CMTimeFlags(UInt32(1 << 3))
    comptime Indefinite = CMTimeFlags(UInt32(1 << 4))
    comptime ImpliedValueFlagsMask = CMTimeFlags(UInt32((1 << 2) | (1 << 3) | (1 << 4)))

    @staticmethod
    def empty() -> CMTimeFlags:
        return CMTimeFlags(0)

    def bits(self) -> UInt32:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: CMTimeFlags) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: CMTimeFlags) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: CMTimeFlags) -> CMTimeFlags:
        return CMTimeFlags(self.value | other.value)

    def __and__(self, other: CMTimeFlags) -> CMTimeFlags:
        return CMTimeFlags(self.value & other.value)

    def __xor__(self, other: CMTimeFlags) -> CMTimeFlags:
        return CMTimeFlags(self.value ^ other.value)

    def __invert__(self) -> CMTimeFlags:
        return CMTimeFlags(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CMTimeFlags(", self.value, ")")

@fieldwise_init
struct CMTimeRoundingMethod(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `CMTimeRoundingMethod(UInt32)`."""

    var value: UInt32

    comptime RoundHalfAwayFromZero = CMTimeRoundingMethod(UInt32(1))
    comptime RoundTowardZero = CMTimeRoundingMethod(UInt32(2))
    comptime RoundAwayFromZero = CMTimeRoundingMethod(UInt32(3))
    comptime QuickTime = CMTimeRoundingMethod(UInt32(4))
    comptime RoundTowardPositiveInfinity = CMTimeRoundingMethod(UInt32(5))
    comptime RoundTowardNegativeInfinity = CMTimeRoundingMethod(UInt32(6))
    comptime Default = CMTimeRoundingMethod(UInt32(1))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CMTimeRoundingMethod(", self.value, ")")


@fieldwise_init
struct CMTime(ImplicitlyCopyable, Movable, Equatable, Writable):
    """Upstream `#[repr(C)]` `CMTime` (same field order and C layout)."""

    var value: Int64
    var timescale: Int32
    var flags: CMTimeFlags
    var epoch: Int64

    comptime ZERO = CMTime(value=0, timescale=1, flags=CMTimeFlags.Valid, epoch=0)

    comptime INVALID = CMTime(value=0, timescale=0, flags=CMTimeFlags.empty(), epoch=0)

    comptime INDEFINITE = CMTime(value=0, timescale=0, flags=CMTimeFlags.Valid | CMTimeFlags.Indefinite, epoch=0)

    comptime POSITIVE_INFINITY = CMTime(value=0, timescale=0, flags=CMTimeFlags.Valid | CMTimeFlags.PositiveInfinity, epoch=0)

    comptime NEGATIVE_INFINITY = CMTime(value=0, timescale=0, flags=CMTimeFlags.Valid | CMTimeFlags.NegativeInfinity, epoch=0)

    def __eq__(self, other: Self) -> Bool:
        return self.value == other.value and self.timescale == other.timescale and self.flags == other.flags and self.epoch == other.epoch

    def __ne__(self, other: Self) -> Bool:
        return not self == other

    def write_to[W: Writer](self, mut writer: W):
        writer.write("CMTime(")
        writer.write("value=", self.value)
        writer.write(", timescale=", self.timescale)
        writer.write(", flags=", self.flags)
        writer.write(", epoch=", self.epoch)
        writer.write(")")

    @staticmethod
    def make(value: Int64, timescale: Int32) -> Self:
        return CMTimeMake(value, timescale)

    @staticmethod
    def with_epoch(value: Int64, timescale: Int32, epoch: Int64) -> Self:
        return CMTimeMakeWithEpoch(value, timescale, epoch)

    @staticmethod
    def with_seconds(seconds: Float64, preferred_timescale: Int32) -> Self:
        return CMTimeMakeWithSeconds(seconds, preferred_timescale)

    def seconds(self) -> Float64:
        return CMTimeGetSeconds(self)

    def compare(self, other: Self) -> Int32:
        return CMTimeCompare(self, other)

    def convert_scale(self, new_timescale: Int32, method: CMTimeRoundingMethod) -> Self:
        return CMTimeConvertScale(self, new_timescale, method)

    def is_valid(self) -> Bool:
        return (self.flags.value & CMTimeFlags.Valid.value) != 0

    def is_invalid(self) -> Bool:
        return not self.is_valid()

    def is_positive_infinity(self) -> Bool:
        return self.is_valid() and (self.flags.value & CMTimeFlags.PositiveInfinity.value) != 0

    def is_negative_infinity(self) -> Bool:
        return self.is_valid() and (self.flags.value & CMTimeFlags.NegativeInfinity.value) != 0

    def is_indefinite(self) -> Bool:
        return self.is_valid() and (self.flags.value & CMTimeFlags.Indefinite.value) != 0

    def is_numeric(self) -> Bool:
        return (self.flags.value & (CMTimeFlags.Valid.value | CMTimeFlags.ImpliedValueFlagsMask.value)) == CMTimeFlags.Valid.value

    def has_been_rounded(self) -> Bool:
        return self.is_numeric() and (self.flags.value & CMTimeFlags.HasBeenRounded.value) != 0


@fieldwise_init
struct CMTimeRange(ImplicitlyCopyable, Movable, Equatable, Writable):
    """Upstream `#[repr(C)]` `CMTimeRange` (same field order and C layout)."""

    var start: CMTime
    var duration: CMTime

    def __eq__(self, other: Self) -> Bool:
        return self.start == other.start and self.duration == other.duration

    def __ne__(self, other: Self) -> Bool:
        return not self == other

    def write_to[W: Writer](self, mut writer: W):
        writer.write("CMTimeRange(")
        writer.write("start=", self.start)
        writer.write(", duration=", self.duration)
        writer.write(")")

    @staticmethod
    def new(start: CMTime, duration: CMTime) -> Self:
        return CMTimeRangeMake(start, duration)

    @staticmethod
    def from_time_to_time(start: CMTime, end: CMTime) -> Self:
        return CMTimeRangeFromTimeToTime(start, end)

    def end(self) -> CMTime:
        return CMTimeRangeGetEnd(self)

    def contains_time(self, time: CMTime) -> Bool:
        return CMTimeRangeContainsTime(self, time) != 0

    def equal(self, other: Self) -> Bool:
        return CMTimeRangeEqual(self, other) != 0

    def is_valid(self) -> Bool:
        return self.start.is_valid() and self.duration.is_valid() and self.duration.epoch == 0 and self.duration.value >= 0

    def is_invalid(self) -> Bool:
        return not self.is_valid()

    def is_indefinite(self) -> Bool:
        return self.is_valid() and (self.start.is_indefinite() or self.duration.is_indefinite())


@fieldwise_init
struct CMVideoDimensions(ImplicitlyCopyable, Movable, Equatable, Writable):
    """Upstream `#[repr(C)]` `CMVideoDimensions` (same field order and C layout)."""

    var width: Int32
    var height: Int32

    def __eq__(self, other: Self) -> Bool:
        return self.width == other.width and self.height == other.height

    def __ne__(self, other: Self) -> Bool:
        return not self == other

    def write_to[W: Writer](self, mut writer: W):
        writer.write("CMVideoDimensions(")
        writer.write("width=", self.width)
        writer.write(", height=", self.height)
        writer.write(")")

    @staticmethod
    def new(width: Int32, height: Int32) -> Self:
        return CMVideoDimensions(width=width, height=height)


@fieldwise_init
struct CMSampleTimingInfo(ImplicitlyCopyable, Movable, Equatable, Writable):
    """Upstream `#[repr(C)]` `CMSampleTimingInfo` (same field order and C layout)."""

    var duration: CMTime
    var presentationTimeStamp: CMTime
    var decodeTimeStamp: CMTime

    def __eq__(self, other: Self) -> Bool:
        return self.duration == other.duration and self.presentationTimeStamp == other.presentationTimeStamp and self.decodeTimeStamp == other.decodeTimeStamp

    def __ne__(self, other: Self) -> Bool:
        return not self == other

    def write_to[W: Writer](self, mut writer: W):
        writer.write("CMSampleTimingInfo(")
        writer.write("duration=", self.duration)
        writer.write(", presentationTimeStamp=", self.presentationTimeStamp)
        writer.write(", decodeTimeStamp=", self.decodeTimeStamp)
        writer.write(")")

