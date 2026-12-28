# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/core_video/types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `core_video/types.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""




comptime CVReturn = Int32
comptime CVOptionFlags = UInt64
comptime OSType = UInt32
comptime kCVReturnSuccess = CVReturn(0)
comptime kCVReturnFirst = CVReturn(-6660)
comptime kCVReturnError = CVReturn(kCVReturnFirst)
comptime kCVReturnInvalidArgument = CVReturn(-6661)
comptime kCVReturnAllocationFailed = CVReturn(-6662)
comptime kCVReturnUnsupported = CVReturn(-6663)
comptime kCVReturnInvalidDisplay = CVReturn(-6670)
comptime kCVReturnDisplayLinkAlreadyRunning = CVReturn(-6671)
comptime kCVReturnDisplayLinkNotRunning = CVReturn(-6672)
comptime kCVReturnDisplayLinkCallbacksNotSet = CVReturn(-6673)
comptime kCVReturnInvalidPixelFormat = CVReturn(-6680)
comptime kCVReturnInvalidSize = CVReturn(-6681)
comptime kCVReturnInvalidPixelBufferAttributes = CVReturn(-6682)
comptime kCVReturnPixelBufferNotOpenGLCompatible = CVReturn(-6683)
comptime kCVReturnPixelBufferNotMetalCompatible = CVReturn(-6684)
comptime kCVReturnWouldExceedAllocationThreshold = CVReturn(-6689)
comptime kCVReturnPoolAllocationFailed = CVReturn(-6690)
comptime kCVReturnInvalidPoolAttributes = CVReturn(-6691)
comptime kCVReturnRetry = CVReturn(-6692)
comptime kCVReturnLast = CVReturn(-6699)
comptime kCVPixelFormatType_32ARGB = UInt32(0x00000020)
comptime kCVPixelFormatType_32BGRA = UInt32(0x42475241)
comptime kCVPixelFormatType_32ABGR = UInt32(0x41424752)
comptime kCVPixelFormatType_32RGBA = UInt32(0x52474241)
comptime kCVPixelFormatType_64RGBAHalf = UInt32(0x52476841)
comptime kCVPixelFormatType_128RGBAFloat = UInt32(0x52476641)
comptime kCVPixelFormatType_OneComponent8 = UInt32(0x4c303038)
comptime kCVPixelFormatType_TwoComponent8 = UInt32(0x32433038)
comptime kCVPixelFormatType_OneComponent16Half = UInt32(0x4c303068)
comptime kCVPixelFormatType_TwoComponent16Half = UInt32(0x32433068)
comptime kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange = UInt32(0x34323076)
comptime kCVPixelFormatType_420YpCbCr8BiPlanarFullRange = UInt32(0x34323066)
comptime kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange = UInt32(0x78343230)
comptime kCVPixelFormatType_420YpCbCr10BiPlanarFullRange = UInt32(0x78663230)

@fieldwise_init
struct CVSMPTETimeType(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `CVSMPTETimeType(UInt32)`."""

    var value: UInt32

    comptime Type24 = CVSMPTETimeType(UInt32(0))
    comptime Type25 = CVSMPTETimeType(UInt32(1))
    comptime Type30Drop = CVSMPTETimeType(UInt32(2))
    comptime Type30 = CVSMPTETimeType(UInt32(3))
    comptime Type2997 = CVSMPTETimeType(UInt32(4))
    comptime Type2997Drop = CVSMPTETimeType(UInt32(5))
    comptime Type60 = CVSMPTETimeType(UInt32(6))
    comptime Type5994 = CVSMPTETimeType(UInt32(7))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CVSMPTETimeType(", self.value, ")")

@fieldwise_init
struct CVSMPTETimeFlags(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `CVSMPTETimeFlags(UInt32)`."""

    var value: UInt32

    comptime Valid = CVSMPTETimeFlags(UInt32(1 << 0))
    comptime Running = CVSMPTETimeFlags(UInt32(1 << 1))

    @staticmethod
    def empty() -> CVSMPTETimeFlags:
        return CVSMPTETimeFlags(0)

    def bits(self) -> UInt32:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: CVSMPTETimeFlags) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: CVSMPTETimeFlags) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: CVSMPTETimeFlags) -> CVSMPTETimeFlags:
        return CVSMPTETimeFlags(self.value | other.value)

    def __and__(self, other: CVSMPTETimeFlags) -> CVSMPTETimeFlags:
        return CVSMPTETimeFlags(self.value & other.value)

    def __xor__(self, other: CVSMPTETimeFlags) -> CVSMPTETimeFlags:
        return CVSMPTETimeFlags(self.value ^ other.value)

    def __invert__(self) -> CVSMPTETimeFlags:
        return CVSMPTETimeFlags(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CVSMPTETimeFlags(", self.value, ")")

@fieldwise_init
struct CVTimeFlags(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `CVTimeFlags(Int32)`."""

    var value: Int32

    comptime IsIndefinite = CVTimeFlags(Int32(1 << 0))

    @staticmethod
    def empty() -> CVTimeFlags:
        return CVTimeFlags(0)

    def bits(self) -> Int32:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: CVTimeFlags) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: CVTimeFlags) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: CVTimeFlags) -> CVTimeFlags:
        return CVTimeFlags(self.value | other.value)

    def __and__(self, other: CVTimeFlags) -> CVTimeFlags:
        return CVTimeFlags(self.value & other.value)

    def __xor__(self, other: CVTimeFlags) -> CVTimeFlags:
        return CVTimeFlags(self.value ^ other.value)

    def __invert__(self) -> CVTimeFlags:
        return CVTimeFlags(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CVTimeFlags(", self.value, ")")

@fieldwise_init
struct CVTimeStampFlags(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `CVTimeStampFlags(UInt64)`."""

    var value: UInt64

    comptime VideoTimeValid = CVTimeStampFlags(UInt64(1 << 0))
    comptime HostTimeValid = CVTimeStampFlags(UInt64(1 << 1))
    comptime SMPTETimeValid = CVTimeStampFlags(UInt64(1 << 2))
    comptime VideoRefreshPeriodValid = CVTimeStampFlags(UInt64(1 << 3))
    comptime RateScalarValid = CVTimeStampFlags(UInt64(1 << 4))
    comptime TopField = CVTimeStampFlags(UInt64(1 << 16))
    comptime BottomField = CVTimeStampFlags(UInt64(1 << 17))
    comptime VideoHostTimeValid = CVTimeStampFlags(UInt64((1 << 0) | (1 << 1)))
    comptime IsInterlaced = CVTimeStampFlags(UInt64((1 << 16) | (1 << 17)))

    @staticmethod
    def empty() -> CVTimeStampFlags:
        return CVTimeStampFlags(0)

    def bits(self) -> UInt64:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: CVTimeStampFlags) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: CVTimeStampFlags) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: CVTimeStampFlags) -> CVTimeStampFlags:
        return CVTimeStampFlags(self.value | other.value)

    def __and__(self, other: CVTimeStampFlags) -> CVTimeStampFlags:
        return CVTimeStampFlags(self.value & other.value)

    def __xor__(self, other: CVTimeStampFlags) -> CVTimeStampFlags:
        return CVTimeStampFlags(self.value ^ other.value)

    def __invert__(self) -> CVTimeStampFlags:
        return CVTimeStampFlags(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CVTimeStampFlags(", self.value, ")")

@fieldwise_init
struct CVAttachmentMode(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `CVAttachmentMode(UInt32)`."""

    var value: UInt32

    comptime ShouldNotPropagate = CVAttachmentMode(UInt32(0))
    comptime ShouldPropagate = CVAttachmentMode(UInt32(1))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CVAttachmentMode(", self.value, ")")

@fieldwise_init
struct CVPixelBufferLockFlags(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `CVPixelBufferLockFlags(CVOptionFlags)`."""

    var value: CVOptionFlags

    comptime ReadOnly = CVPixelBufferLockFlags(CVOptionFlags(0x00000001))

    @staticmethod
    def empty() -> CVPixelBufferLockFlags:
        return CVPixelBufferLockFlags(0)

    def bits(self) -> CVOptionFlags:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: CVPixelBufferLockFlags) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: CVPixelBufferLockFlags) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: CVPixelBufferLockFlags) -> CVPixelBufferLockFlags:
        return CVPixelBufferLockFlags(self.value | other.value)

    def __and__(self, other: CVPixelBufferLockFlags) -> CVPixelBufferLockFlags:
        return CVPixelBufferLockFlags(self.value & other.value)

    def __xor__(self, other: CVPixelBufferLockFlags) -> CVPixelBufferLockFlags:
        return CVPixelBufferLockFlags(self.value ^ other.value)

    def __invert__(self) -> CVPixelBufferLockFlags:
        return CVPixelBufferLockFlags(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CVPixelBufferLockFlags(", self.value, ")")


@fieldwise_init
struct CVSMPTETime(ImplicitlyCopyable, Movable, Equatable, Writable):
    """Upstream `#[repr(C)]` `CVSMPTETime` (same field order and C layout)."""

    var subframes: Int16
    var subframeDivisor: Int16
    var counter: UInt32
    var type_: UInt32
    var flags: UInt32
    var hours: Int16
    var minutes: Int16
    var seconds: Int16
    var frames: Int16

    def __eq__(self, other: Self) -> Bool:
        return self.subframes == other.subframes and self.subframeDivisor == other.subframeDivisor and self.counter == other.counter and self.type_ == other.type_ and self.flags == other.flags and self.hours == other.hours and self.minutes == other.minutes and self.seconds == other.seconds and self.frames == other.frames

    def __ne__(self, other: Self) -> Bool:
        return not self == other

    def write_to[W: Writer](self, mut writer: W):
        writer.write("CVSMPTETime(")
        writer.write("subframes=", self.subframes)
        writer.write(", subframeDivisor=", self.subframeDivisor)
        writer.write(", counter=", self.counter)
        writer.write(", type_=", self.type_)
        writer.write(", flags=", self.flags)
        writer.write(", hours=", self.hours)
        writer.write(", minutes=", self.minutes)
        writer.write(", seconds=", self.seconds)
        writer.write(", frames=", self.frames)
        writer.write(")")


@fieldwise_init
struct CVTime(ImplicitlyCopyable, Movable, Equatable, Writable):
    """Upstream `#[repr(C)]` `CVTime` (same field order and C layout)."""

    var timeValue: Int64
    var timeScale: Int32
    var flags: Int32

    def __eq__(self, other: Self) -> Bool:
        return self.timeValue == other.timeValue and self.timeScale == other.timeScale and self.flags == other.flags

    def __ne__(self, other: Self) -> Bool:
        return not self == other

    def write_to[W: Writer](self, mut writer: W):
        writer.write("CVTime(")
        writer.write("timeValue=", self.timeValue)
        writer.write(", timeScale=", self.timeScale)
        writer.write(", flags=", self.flags)
        writer.write(")")


@fieldwise_init
struct CVTimeStamp(ImplicitlyCopyable, Movable, Equatable, Writable):
    """Upstream `#[repr(C)]` `CVTimeStamp` (same field order and C layout)."""

    var version: UInt32
    var videoTimeScale: Int32
    var videoTime: Int64
    var hostTime: UInt64
    var rateScalar: Float64
    var videoRefreshPeriod: Int64
    var smpteTime: CVSMPTETime
    var flags: UInt64
    var reserved: UInt64

    def __eq__(self, other: Self) -> Bool:
        return self.version == other.version and self.videoTimeScale == other.videoTimeScale and self.videoTime == other.videoTime and self.hostTime == other.hostTime and self.rateScalar == other.rateScalar and self.videoRefreshPeriod == other.videoRefreshPeriod and self.smpteTime == other.smpteTime and self.flags == other.flags and self.reserved == other.reserved

    def __ne__(self, other: Self) -> Bool:
        return not self == other

    def write_to[W: Writer](self, mut writer: W):
        writer.write("CVTimeStamp(")
        writer.write("version=", self.version)
        writer.write(", videoTimeScale=", self.videoTimeScale)
        writer.write(", videoTime=", self.videoTime)
        writer.write(", hostTime=", self.hostTime)
        writer.write(", rateScalar=", self.rateScalar)
        writer.write(", videoRefreshPeriod=", self.videoRefreshPeriod)
        writer.write(", smpteTime=", self.smpteTime)
        writer.write(", flags=", self.flags)
        writer.write(", reserved=", self.reserved)
        writer.write(")")

