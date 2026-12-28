# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/av_foundation/types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `av_foundation/types.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""





@fieldwise_init
struct AVAssetReferenceRestrictions(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `AVAssetReferenceRestrictions(UInt)`."""

    var value: UInt

    comptime ForbidNone = AVAssetReferenceRestrictions(UInt(0))
    comptime ForbidRemoteReferenceToLocal = AVAssetReferenceRestrictions(UInt(1 << 0))
    comptime ForbidLocalReferenceToRemote = AVAssetReferenceRestrictions(UInt(1 << 1))
    comptime ForbidCrossSiteReference = AVAssetReferenceRestrictions(UInt(1 << 2))
    comptime ForbidLocalReferenceToLocal = AVAssetReferenceRestrictions(UInt(1 << 3))
    comptime ForbidAll = AVAssetReferenceRestrictions(UInt(0xFFFF))
    comptime DefaultPolicy = AVAssetReferenceRestrictions(UInt(1 << 1))

    @staticmethod
    def empty() -> AVAssetReferenceRestrictions:
        return AVAssetReferenceRestrictions(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: AVAssetReferenceRestrictions) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: AVAssetReferenceRestrictions) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: AVAssetReferenceRestrictions) -> AVAssetReferenceRestrictions:
        return AVAssetReferenceRestrictions(self.value | other.value)

    def __and__(self, other: AVAssetReferenceRestrictions) -> AVAssetReferenceRestrictions:
        return AVAssetReferenceRestrictions(self.value & other.value)

    def __xor__(self, other: AVAssetReferenceRestrictions) -> AVAssetReferenceRestrictions:
        return AVAssetReferenceRestrictions(self.value ^ other.value)

    def __invert__(self) -> AVAssetReferenceRestrictions:
        return AVAssetReferenceRestrictions(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("AVAssetReferenceRestrictions(", self.value, ")")

@fieldwise_init
struct AVAssetReaderStatus(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `AVAssetReaderStatus(Int)`."""

    var value: Int

    comptime Unknown = AVAssetReaderStatus(Int(0))
    comptime Reading = AVAssetReaderStatus(Int(1))
    comptime Completed = AVAssetReaderStatus(Int(2))
    comptime Failed = AVAssetReaderStatus(Int(3))
    comptime Cancelled = AVAssetReaderStatus(Int(4))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("AVAssetReaderStatus(", self.value, ")")

@fieldwise_init
struct AVPlayerStatus(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `AVPlayerStatus(Int)`."""

    var value: Int

    comptime Unknown = AVPlayerStatus(Int(0))
    comptime ReadyToPlay = AVPlayerStatus(Int(1))
    comptime Failed = AVPlayerStatus(Int(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("AVPlayerStatus(", self.value, ")")

@fieldwise_init
struct AVPlayerTimeControlStatus(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `AVPlayerTimeControlStatus(Int)`."""

    var value: Int

    comptime Paused = AVPlayerTimeControlStatus(Int(0))
    comptime WaitingToPlayAtSpecifiedRate = AVPlayerTimeControlStatus(Int(1))
    comptime Playing = AVPlayerTimeControlStatus(Int(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("AVPlayerTimeControlStatus(", self.value, ")")

@fieldwise_init
struct AVPlayerActionAtItemEnd(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `AVPlayerActionAtItemEnd(Int)`."""

    var value: Int

    comptime Advance = AVPlayerActionAtItemEnd(Int(0))
    comptime Pause = AVPlayerActionAtItemEnd(Int(1))
    comptime None_ = AVPlayerActionAtItemEnd(Int(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("AVPlayerActionAtItemEnd(", self.value, ")")

@fieldwise_init
struct AVPlayerItemStatus(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `AVPlayerItemStatus(Int)`."""

    var value: Int

    comptime Unknown = AVPlayerItemStatus(Int(0))
    comptime ReadyToPlay = AVPlayerItemStatus(Int(1))
    comptime Failed = AVPlayerItemStatus(Int(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("AVPlayerItemStatus(", self.value, ")")

@fieldwise_init
struct AVAuthorizationStatus(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `AVAuthorizationStatus(Int)`."""

    var value: Int

    comptime NotDetermined = AVAuthorizationStatus(Int(0))
    comptime Restricted = AVAuthorizationStatus(Int(1))
    comptime Denied = AVAuthorizationStatus(Int(2))
    comptime Authorized = AVAuthorizationStatus(Int(3))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("AVAuthorizationStatus(", self.value, ")")

@fieldwise_init
struct AVCaptureDevicePosition(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `AVCaptureDevicePosition(Int)`."""

    var value: Int

    comptime Unspecified = AVCaptureDevicePosition(Int(0))
    comptime Back = AVCaptureDevicePosition(Int(1))
    comptime Front = AVCaptureDevicePosition(Int(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("AVCaptureDevicePosition(", self.value, ")")

@fieldwise_init
struct AVAudioQuality(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `AVAudioQuality(Int)`."""

    var value: Int

    comptime Min = AVAudioQuality(Int(0))
    comptime Low = AVAudioQuality(Int(0x20))
    comptime Medium = AVAudioQuality(Int(0x40))
    comptime High = AVAudioQuality(Int(0x60))
    comptime Max = AVAudioQuality(Int(0x7F))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("AVAudioQuality(", self.value, ")")

@fieldwise_init
struct AVAudioSessionSetActiveOptions(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `AVAudioSessionSetActiveOptions(UInt)`."""

    var value: UInt

    comptime NotifyOthersOnDeactivation = AVAudioSessionSetActiveOptions(UInt(1))

    @staticmethod
    def empty() -> AVAudioSessionSetActiveOptions:
        return AVAudioSessionSetActiveOptions(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: AVAudioSessionSetActiveOptions) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: AVAudioSessionSetActiveOptions) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: AVAudioSessionSetActiveOptions) -> AVAudioSessionSetActiveOptions:
        return AVAudioSessionSetActiveOptions(self.value | other.value)

    def __and__(self, other: AVAudioSessionSetActiveOptions) -> AVAudioSessionSetActiveOptions:
        return AVAudioSessionSetActiveOptions(self.value & other.value)

    def __xor__(self, other: AVAudioSessionSetActiveOptions) -> AVAudioSessionSetActiveOptions:
        return AVAudioSessionSetActiveOptions(self.value ^ other.value)

    def __invert__(self) -> AVAudioSessionSetActiveOptions:
        return AVAudioSessionSetActiveOptions(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("AVAudioSessionSetActiveOptions(", self.value, ")")

@fieldwise_init
struct AVAudioSessionCategoryOptions(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `AVAudioSessionCategoryOptions(UInt)`."""

    var value: UInt

    comptime MixWithOthers = AVAudioSessionCategoryOptions(UInt(0x1))
    comptime DuckOthers = AVAudioSessionCategoryOptions(UInt(0x2))
    comptime AllowBluetooth = AVAudioSessionCategoryOptions(UInt(0x4))
    comptime AllowBluetoothHFP = AVAudioSessionCategoryOptions(UInt(0x4))
    comptime DefaultToSpeaker = AVAudioSessionCategoryOptions(UInt(0x8))
    comptime InterruptSpokenAudioAndMixWithOthers = AVAudioSessionCategoryOptions(UInt(0x11))

    @staticmethod
    def empty() -> AVAudioSessionCategoryOptions:
        return AVAudioSessionCategoryOptions(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: AVAudioSessionCategoryOptions) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: AVAudioSessionCategoryOptions) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: AVAudioSessionCategoryOptions) -> AVAudioSessionCategoryOptions:
        return AVAudioSessionCategoryOptions(self.value | other.value)

    def __and__(self, other: AVAudioSessionCategoryOptions) -> AVAudioSessionCategoryOptions:
        return AVAudioSessionCategoryOptions(self.value & other.value)

    def __xor__(self, other: AVAudioSessionCategoryOptions) -> AVAudioSessionCategoryOptions:
        return AVAudioSessionCategoryOptions(self.value ^ other.value)

    def __invert__(self) -> AVAudioSessionCategoryOptions:
        return AVAudioSessionCategoryOptions(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("AVAudioSessionCategoryOptions(", self.value, ")")

@fieldwise_init
struct AVAudioSessionInterruptionType(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `AVAudioSessionInterruptionType(UInt)`."""

    var value: UInt

    comptime Ended = AVAudioSessionInterruptionType(UInt(0))
    comptime Began = AVAudioSessionInterruptionType(UInt(1))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("AVAudioSessionInterruptionType(", self.value, ")")

@fieldwise_init
struct AVAudioSessionInterruptionOptions(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `AVAudioSessionInterruptionOptions(UInt)`."""

    var value: UInt

    comptime ShouldResume = AVAudioSessionInterruptionOptions(UInt(1))

    @staticmethod
    def empty() -> AVAudioSessionInterruptionOptions:
        return AVAudioSessionInterruptionOptions(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: AVAudioSessionInterruptionOptions) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: AVAudioSessionInterruptionOptions) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: AVAudioSessionInterruptionOptions) -> AVAudioSessionInterruptionOptions:
        return AVAudioSessionInterruptionOptions(self.value | other.value)

    def __and__(self, other: AVAudioSessionInterruptionOptions) -> AVAudioSessionInterruptionOptions:
        return AVAudioSessionInterruptionOptions(self.value & other.value)

    def __xor__(self, other: AVAudioSessionInterruptionOptions) -> AVAudioSessionInterruptionOptions:
        return AVAudioSessionInterruptionOptions(self.value ^ other.value)

    def __invert__(self) -> AVAudioSessionInterruptionOptions:
        return AVAudioSessionInterruptionOptions(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("AVAudioSessionInterruptionOptions(", self.value, ")")

@fieldwise_init
struct AVAudioSessionRouteChangeReason(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `AVAudioSessionRouteChangeReason(UInt)`."""

    var value: UInt

    comptime Unknown = AVAudioSessionRouteChangeReason(UInt(0))
    comptime NewDeviceAvailable = AVAudioSessionRouteChangeReason(UInt(1))
    comptime OldDeviceUnavailable = AVAudioSessionRouteChangeReason(UInt(2))
    comptime CategoryChange = AVAudioSessionRouteChangeReason(UInt(3))
    comptime Override = AVAudioSessionRouteChangeReason(UInt(4))
    comptime WakeFromSleep = AVAudioSessionRouteChangeReason(UInt(6))
    comptime NoSuitableRouteForCategory = AVAudioSessionRouteChangeReason(UInt(7))
    comptime RouteConfigurationChange = AVAudioSessionRouteChangeReason(UInt(8))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("AVAudioSessionRouteChangeReason(", self.value, ")")
comptime AVBoolCompletionBlock = Int  # Block<dyn Fn(BOOL) + 'static>

