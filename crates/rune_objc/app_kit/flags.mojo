# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/app_kit/flags.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `app_kit/flags.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.app_kit.enums import (NSEventType)



@fieldwise_init
struct NSApplicationPresentationOptions(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `NSApplicationPresentationOptions(UInt)`."""

    var value: UInt

    comptime Default = NSApplicationPresentationOptions(UInt(0))
    comptime AutoHideDock = NSApplicationPresentationOptions(UInt(1 << 0))
    comptime HideDock = NSApplicationPresentationOptions(UInt(1 << 1))
    comptime AutoHideMenuBar = NSApplicationPresentationOptions(UInt(1 << 2))
    comptime HideMenuBar = NSApplicationPresentationOptions(UInt(1 << 3))
    comptime DisableAppleMenu = NSApplicationPresentationOptions(UInt(1 << 4))
    comptime DisableProcessSwitching = NSApplicationPresentationOptions(UInt(1 << 5))
    comptime DisableForceQuit = NSApplicationPresentationOptions(UInt(1 << 6))
    comptime DisableSessionTermination = NSApplicationPresentationOptions(UInt(1 << 7))
    comptime DisableHideApplication = NSApplicationPresentationOptions(UInt(1 << 8))
    comptime DisableMenuBarTransparency = NSApplicationPresentationOptions(UInt(1 << 9))
    comptime FullScreen = NSApplicationPresentationOptions(UInt(1 << 10))
    comptime AutoHideToolbar = NSApplicationPresentationOptions(UInt(1 << 11))
    comptime DisableCursorLocationAssistance = NSApplicationPresentationOptions(UInt(1 << 12))

    @staticmethod
    def empty() -> NSApplicationPresentationOptions:
        return NSApplicationPresentationOptions(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: NSApplicationPresentationOptions) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: NSApplicationPresentationOptions) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: NSApplicationPresentationOptions) -> NSApplicationPresentationOptions:
        return NSApplicationPresentationOptions(self.value | other.value)

    def __and__(self, other: NSApplicationPresentationOptions) -> NSApplicationPresentationOptions:
        return NSApplicationPresentationOptions(self.value & other.value)

    def __xor__(self, other: NSApplicationPresentationOptions) -> NSApplicationPresentationOptions:
        return NSApplicationPresentationOptions(self.value ^ other.value)

    def __invert__(self) -> NSApplicationPresentationOptions:
        return NSApplicationPresentationOptions(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSApplicationPresentationOptions(", self.value, ")")

@fieldwise_init
struct NSAutoresizingMaskOptions(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `NSAutoresizingMaskOptions(UInt)`."""

    var value: UInt

    comptime ViewNotSizable = NSAutoresizingMaskOptions(UInt(0))
    comptime ViewMinXMargin = NSAutoresizingMaskOptions(UInt(1))
    comptime ViewWidthSizable = NSAutoresizingMaskOptions(UInt(2))
    comptime ViewMaxXMargin = NSAutoresizingMaskOptions(UInt(4))
    comptime ViewMinYMargin = NSAutoresizingMaskOptions(UInt(8))
    comptime ViewHeightSizable = NSAutoresizingMaskOptions(UInt(16))
    comptime ViewMaxYMargin = NSAutoresizingMaskOptions(UInt(32))

    @staticmethod
    def empty() -> NSAutoresizingMaskOptions:
        return NSAutoresizingMaskOptions(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: NSAutoresizingMaskOptions) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: NSAutoresizingMaskOptions) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: NSAutoresizingMaskOptions) -> NSAutoresizingMaskOptions:
        return NSAutoresizingMaskOptions(self.value | other.value)

    def __and__(self, other: NSAutoresizingMaskOptions) -> NSAutoresizingMaskOptions:
        return NSAutoresizingMaskOptions(self.value & other.value)

    def __xor__(self, other: NSAutoresizingMaskOptions) -> NSAutoresizingMaskOptions:
        return NSAutoresizingMaskOptions(self.value ^ other.value)

    def __invert__(self) -> NSAutoresizingMaskOptions:
        return NSAutoresizingMaskOptions(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSAutoresizingMaskOptions(", self.value, ")")

@fieldwise_init
struct NSBitmapFormat(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `NSBitmapFormat(UInt)`."""

    var value: UInt

    comptime AlphaFirst = NSBitmapFormat(UInt(1 << 0))
    comptime AlphaNonpremultiplied = NSBitmapFormat(UInt(1 << 1))
    comptime FloatingPointSamples = NSBitmapFormat(UInt(1 << 2))
    comptime SixteenBitLittleEndian = NSBitmapFormat(UInt(1 << 8))
    comptime ThirtyTwoBitLittleEndian = NSBitmapFormat(UInt(1 << 9))
    comptime SixteenBitBigEndian = NSBitmapFormat(UInt(1 << 10))
    comptime ThirtyTwoBitBigEndian = NSBitmapFormat(UInt(1 << 11))

    @staticmethod
    def empty() -> NSBitmapFormat:
        return NSBitmapFormat(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: NSBitmapFormat) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: NSBitmapFormat) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: NSBitmapFormat) -> NSBitmapFormat:
        return NSBitmapFormat(self.value | other.value)

    def __and__(self, other: NSBitmapFormat) -> NSBitmapFormat:
        return NSBitmapFormat(self.value & other.value)

    def __xor__(self, other: NSBitmapFormat) -> NSBitmapFormat:
        return NSBitmapFormat(self.value ^ other.value)

    def __invert__(self) -> NSBitmapFormat:
        return NSBitmapFormat(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSBitmapFormat(", self.value, ")")

@fieldwise_init
struct NSCursorFrameResizeDirections(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `NSCursorFrameResizeDirections(UInt)`."""

    var value: UInt

    comptime Inward = NSCursorFrameResizeDirections(UInt(1 << 0))
    comptime Outward = NSCursorFrameResizeDirections(UInt(1 << 1))
    comptime All = NSCursorFrameResizeDirections(UInt((1 << 0) | (1 << 1)))

    @staticmethod
    def empty() -> NSCursorFrameResizeDirections:
        return NSCursorFrameResizeDirections(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: NSCursorFrameResizeDirections) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: NSCursorFrameResizeDirections) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: NSCursorFrameResizeDirections) -> NSCursorFrameResizeDirections:
        return NSCursorFrameResizeDirections(self.value | other.value)

    def __and__(self, other: NSCursorFrameResizeDirections) -> NSCursorFrameResizeDirections:
        return NSCursorFrameResizeDirections(self.value & other.value)

    def __xor__(self, other: NSCursorFrameResizeDirections) -> NSCursorFrameResizeDirections:
        return NSCursorFrameResizeDirections(self.value ^ other.value)

    def __invert__(self) -> NSCursorFrameResizeDirections:
        return NSCursorFrameResizeDirections(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSCursorFrameResizeDirections(", self.value, ")")

@fieldwise_init
struct NSDragOperation(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `NSDragOperation(UInt)`."""

    var value: UInt

    comptime None_ = NSDragOperation(UInt(0))
    comptime Copy = NSDragOperation(UInt(1))
    comptime Link = NSDragOperation(UInt(2))
    comptime Generic = NSDragOperation(UInt(4))
    comptime Private = NSDragOperation(UInt(8))
    comptime Move = NSDragOperation(UInt(16))
    comptime Delete = NSDragOperation(UInt(32))
    comptime Every = NSDragOperation(UInt(UInt.max))
    comptime All_Obsolete = NSDragOperation(UInt(15))
    comptime All = NSDragOperation(UInt(15))

    @staticmethod
    def empty() -> NSDragOperation:
        return NSDragOperation(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: NSDragOperation) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: NSDragOperation) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: NSDragOperation) -> NSDragOperation:
        return NSDragOperation(self.value | other.value)

    def __and__(self, other: NSDragOperation) -> NSDragOperation:
        return NSDragOperation(self.value & other.value)

    def __xor__(self, other: NSDragOperation) -> NSDragOperation:
        return NSDragOperation(self.value ^ other.value)

    def __invert__(self) -> NSDragOperation:
        return NSDragOperation(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSDragOperation(", self.value, ")")

@fieldwise_init
struct NSEventMask(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `NSEventMask(UInt64)`."""

    var value: UInt64

    comptime LeftMouseDown = NSEventMask(UInt64(1 << NSEventType.LeftMouseDown.value))
    comptime LeftMouseUp = NSEventMask(UInt64(1 << NSEventType.LeftMouseUp.value))
    comptime RightMouseDown = NSEventMask(UInt64(1 << NSEventType.RightMouseDown.value))
    comptime RightMouseUp = NSEventMask(UInt64(1 << NSEventType.RightMouseUp.value))
    comptime MouseMoved = NSEventMask(UInt64(1 << NSEventType.MouseMoved.value))
    comptime LeftMouseDragged = NSEventMask(UInt64(1 << NSEventType.LeftMouseDragged.value))
    comptime RightMouseDragged = NSEventMask(UInt64(1 << NSEventType.RightMouseDragged.value))
    comptime MouseEntered = NSEventMask(UInt64(1 << NSEventType.MouseEntered.value))
    comptime MouseExited = NSEventMask(UInt64(1 << NSEventType.MouseExited.value))
    comptime KeyDown = NSEventMask(UInt64(1 << NSEventType.KeyDown.value))
    comptime KeyUp = NSEventMask(UInt64(1 << NSEventType.KeyUp.value))
    comptime FlagsChanged = NSEventMask(UInt64(1 << NSEventType.FlagsChanged.value))
    comptime AppKitDefined = NSEventMask(UInt64(1 << NSEventType.AppKitDefined.value))
    comptime SystemDefined = NSEventMask(UInt64(1 << NSEventType.SystemDefined.value))
    comptime ApplicationDefined = NSEventMask(UInt64(1 << NSEventType.ApplicationDefined.value))
    comptime Periodic = NSEventMask(UInt64(1 << NSEventType.Periodic.value))
    comptime CursorUpdate = NSEventMask(UInt64(1 << NSEventType.CursorUpdate.value))
    comptime Rotate = NSEventMask(UInt64(1 << NSEventType.Rotate.value))
    comptime BeginGesture = NSEventMask(UInt64(1 << NSEventType.BeginGesture.value))
    comptime EndGesture = NSEventMask(UInt64(1 << NSEventType.EndGesture.value))
    comptime ScrollWheel = NSEventMask(UInt64(1 << NSEventType.ScrollWheel.value))
    comptime TabletPoint = NSEventMask(UInt64(1 << NSEventType.TabletPoint.value))
    comptime TabletProximity = NSEventMask(UInt64(1 << NSEventType.TabletProximity.value))
    comptime OtherMouseDown = NSEventMask(UInt64(1 << NSEventType.OtherMouseDown.value))
    comptime OtherMouseUp = NSEventMask(UInt64(1 << NSEventType.OtherMouseUp.value))
    comptime OtherMouseDragged = NSEventMask(UInt64(1 << NSEventType.OtherMouseDragged.value))
    comptime Gesture = NSEventMask(UInt64(1 << NSEventType.Gesture.value))
    comptime Magnify = NSEventMask(UInt64(1 << NSEventType.Magnify.value))
    comptime Swipe = NSEventMask(UInt64(1 << NSEventType.Swipe.value))
    comptime SmartMagnify = NSEventMask(UInt64(1 << NSEventType.SmartMagnify.value))
    comptime QuickLook = NSEventMask(UInt64(1 << NSEventType.QuickLook.value))
    comptime Pressure = NSEventMask(UInt64(1 << NSEventType.Pressure.value))
    comptime DirectTouch = NSEventMask(UInt64(1 << NSEventType.DirectTouch.value))
    comptime ChangeMode = NSEventMask(UInt64(1 << NSEventType.ChangeMode.value))
    comptime MouseCancelled = NSEventMask(UInt64(1 << NSEventType.MouseCancelled.value))
    comptime Any = NSEventMask(UInt64(UInt64.max))

    @staticmethod
    def empty() -> NSEventMask:
        return NSEventMask(0)

    def bits(self) -> UInt64:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: NSEventMask) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: NSEventMask) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: NSEventMask) -> NSEventMask:
        return NSEventMask(self.value | other.value)

    def __and__(self, other: NSEventMask) -> NSEventMask:
        return NSEventMask(self.value & other.value)

    def __xor__(self, other: NSEventMask) -> NSEventMask:
        return NSEventMask(self.value ^ other.value)

    def __invert__(self) -> NSEventMask:
        return NSEventMask(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSEventMask(", self.value, ")")

    @staticmethod
    def from_type(ty: NSEventType) -> NSEventMask:
        return NSEventMask(UInt64(1) << UInt64(ty.value))

@fieldwise_init
struct NSEventModifierFlags(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `NSEventModifierFlags(UInt)`."""

    var value: UInt

    comptime CapsLock = NSEventModifierFlags(UInt(1 << 16))
    comptime Shift = NSEventModifierFlags(UInt(1 << 17))
    comptime Control = NSEventModifierFlags(UInt(1 << 18))
    comptime Option = NSEventModifierFlags(UInt(1 << 19))
    comptime Command = NSEventModifierFlags(UInt(1 << 20))
    comptime NumericPad = NSEventModifierFlags(UInt(1 << 21))
    comptime Help = NSEventModifierFlags(UInt(1 << 22))
    comptime Function = NSEventModifierFlags(UInt(1 << 23))
    comptime DeviceIndependentFlagsMask = NSEventModifierFlags(UInt(0xffff0000))

    @staticmethod
    def empty() -> NSEventModifierFlags:
        return NSEventModifierFlags(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: NSEventModifierFlags) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: NSEventModifierFlags) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: NSEventModifierFlags) -> NSEventModifierFlags:
        return NSEventModifierFlags(self.value | other.value)

    def __and__(self, other: NSEventModifierFlags) -> NSEventModifierFlags:
        return NSEventModifierFlags(self.value & other.value)

    def __xor__(self, other: NSEventModifierFlags) -> NSEventModifierFlags:
        return NSEventModifierFlags(self.value ^ other.value)

    def __invert__(self) -> NSEventModifierFlags:
        return NSEventModifierFlags(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSEventModifierFlags(", self.value, ")")

@fieldwise_init
struct NSEventPhase(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `NSEventPhase(UInt)`."""

    var value: UInt

    comptime None_ = NSEventPhase(UInt(0))
    comptime Began = NSEventPhase(UInt(1 << 0))
    comptime Stationary = NSEventPhase(UInt(1 << 1))
    comptime Changed = NSEventPhase(UInt(1 << 2))
    comptime Ended = NSEventPhase(UInt(1 << 3))
    comptime Cancelled = NSEventPhase(UInt(1 << 4))
    comptime MayBegin = NSEventPhase(UInt(1 << 5))

    @staticmethod
    def empty() -> NSEventPhase:
        return NSEventPhase(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: NSEventPhase) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: NSEventPhase) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: NSEventPhase) -> NSEventPhase:
        return NSEventPhase(self.value | other.value)

    def __and__(self, other: NSEventPhase) -> NSEventPhase:
        return NSEventPhase(self.value & other.value)

    def __xor__(self, other: NSEventPhase) -> NSEventPhase:
        return NSEventPhase(self.value ^ other.value)

    def __invert__(self) -> NSEventPhase:
        return NSEventPhase(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSEventPhase(", self.value, ")")

@fieldwise_init
struct NSTrackingAreaOptions(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `NSTrackingAreaOptions(UInt)`."""

    var value: UInt

    comptime MouseEnteredAndExited = NSTrackingAreaOptions(UInt(0x01))
    comptime MouseMoved = NSTrackingAreaOptions(UInt(0x02))
    comptime CursorUpdate = NSTrackingAreaOptions(UInt(0x04))
    comptime ActiveWhenFirstResponder = NSTrackingAreaOptions(UInt(0x10))
    comptime ActiveInKeyWindow = NSTrackingAreaOptions(UInt(0x20))
    comptime ActiveInActiveApp = NSTrackingAreaOptions(UInt(0x40))
    comptime ActiveAlways = NSTrackingAreaOptions(UInt(0x80))
    comptime AssumeInside = NSTrackingAreaOptions(UInt(0x100))
    comptime InVisibleRect = NSTrackingAreaOptions(UInt(0x200))
    comptime EnabledDuringMouseDrag = NSTrackingAreaOptions(UInt(0x400))

    @staticmethod
    def empty() -> NSTrackingAreaOptions:
        return NSTrackingAreaOptions(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: NSTrackingAreaOptions) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: NSTrackingAreaOptions) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: NSTrackingAreaOptions) -> NSTrackingAreaOptions:
        return NSTrackingAreaOptions(self.value | other.value)

    def __and__(self, other: NSTrackingAreaOptions) -> NSTrackingAreaOptions:
        return NSTrackingAreaOptions(self.value & other.value)

    def __xor__(self, other: NSTrackingAreaOptions) -> NSTrackingAreaOptions:
        return NSTrackingAreaOptions(self.value ^ other.value)

    def __invert__(self) -> NSTrackingAreaOptions:
        return NSTrackingAreaOptions(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSTrackingAreaOptions(", self.value, ")")

@fieldwise_init
struct NSWindowCollectionBehavior(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `NSWindowCollectionBehavior(UInt)`."""

    var value: UInt

    comptime Default = NSWindowCollectionBehavior(UInt(0))
    comptime CanJoinAllSpaces = NSWindowCollectionBehavior(UInt(1 << 0))
    comptime MoveToActiveSpace = NSWindowCollectionBehavior(UInt(1 << 1))
    comptime Managed = NSWindowCollectionBehavior(UInt(1 << 2))
    comptime Transient = NSWindowCollectionBehavior(UInt(1 << 3))
    comptime Stationary = NSWindowCollectionBehavior(UInt(1 << 4))
    comptime ParticipatesInCycle = NSWindowCollectionBehavior(UInt(1 << 5))
    comptime IgnoresCycle = NSWindowCollectionBehavior(UInt(1 << 6))
    comptime FullScreenPrimary = NSWindowCollectionBehavior(UInt(1 << 7))
    comptime FullScreenAuxiliary = NSWindowCollectionBehavior(UInt(1 << 8))
    comptime FullScreenNone = NSWindowCollectionBehavior(UInt(1 << 9))
    comptime FullScreenAllowsTiling = NSWindowCollectionBehavior(UInt(1 << 11))
    comptime FullScreenDisallowsTiling = NSWindowCollectionBehavior(UInt(1 << 12))
    comptime Primary = NSWindowCollectionBehavior(UInt(1 << 16))
    comptime Auxiliary = NSWindowCollectionBehavior(UInt(1 << 17))
    comptime CanJoinAllApplications = NSWindowCollectionBehavior(UInt(1 << 18))

    @staticmethod
    def empty() -> NSWindowCollectionBehavior:
        return NSWindowCollectionBehavior(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: NSWindowCollectionBehavior) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: NSWindowCollectionBehavior) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: NSWindowCollectionBehavior) -> NSWindowCollectionBehavior:
        return NSWindowCollectionBehavior(self.value | other.value)

    def __and__(self, other: NSWindowCollectionBehavior) -> NSWindowCollectionBehavior:
        return NSWindowCollectionBehavior(self.value & other.value)

    def __xor__(self, other: NSWindowCollectionBehavior) -> NSWindowCollectionBehavior:
        return NSWindowCollectionBehavior(self.value ^ other.value)

    def __invert__(self) -> NSWindowCollectionBehavior:
        return NSWindowCollectionBehavior(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSWindowCollectionBehavior(", self.value, ")")

@fieldwise_init
struct NSWindowOcclusionState(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `NSWindowOcclusionState(UInt)`."""

    var value: UInt

    comptime Visible = NSWindowOcclusionState(UInt(1 << 1))

    @staticmethod
    def empty() -> NSWindowOcclusionState:
        return NSWindowOcclusionState(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: NSWindowOcclusionState) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: NSWindowOcclusionState) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: NSWindowOcclusionState) -> NSWindowOcclusionState:
        return NSWindowOcclusionState(self.value | other.value)

    def __and__(self, other: NSWindowOcclusionState) -> NSWindowOcclusionState:
        return NSWindowOcclusionState(self.value & other.value)

    def __xor__(self, other: NSWindowOcclusionState) -> NSWindowOcclusionState:
        return NSWindowOcclusionState(self.value ^ other.value)

    def __invert__(self) -> NSWindowOcclusionState:
        return NSWindowOcclusionState(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSWindowOcclusionState(", self.value, ")")

@fieldwise_init
struct NSWindowStyleMask(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `NSWindowStyleMask(UInt)`."""

    var value: UInt

    comptime Borderless = NSWindowStyleMask(UInt(0))
    comptime Titled = NSWindowStyleMask(UInt(1 << 0))
    comptime Closable = NSWindowStyleMask(UInt(1 << 1))
    comptime Miniaturizable = NSWindowStyleMask(UInt(1 << 2))
    comptime Resizable = NSWindowStyleMask(UInt(1 << 3))
    comptime UtilityWindow = NSWindowStyleMask(UInt(1 << 4))
    comptime DocModalWindow = NSWindowStyleMask(UInt(1 << 6))
    comptime NonactivatingPanel = NSWindowStyleMask(UInt(1 << 7))
    comptime TexturedBackground = NSWindowStyleMask(UInt(1 << 8))
    comptime UnifiedTitleAndToolbar = NSWindowStyleMask(UInt(1 << 12))
    comptime HUDWindow = NSWindowStyleMask(UInt(1 << 13))
    comptime FullScreen = NSWindowStyleMask(UInt(1 << 14))
    comptime FullSizeContentView = NSWindowStyleMask(UInt(1 << 15))

    @staticmethod
    def empty() -> NSWindowStyleMask:
        return NSWindowStyleMask(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: NSWindowStyleMask) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: NSWindowStyleMask) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: NSWindowStyleMask) -> NSWindowStyleMask:
        return NSWindowStyleMask(self.value | other.value)

    def __and__(self, other: NSWindowStyleMask) -> NSWindowStyleMask:
        return NSWindowStyleMask(self.value & other.value)

    def __xor__(self, other: NSWindowStyleMask) -> NSWindowStyleMask:
        return NSWindowStyleMask(self.value ^ other.value)

    def __invert__(self) -> NSWindowStyleMask:
        return NSWindowStyleMask(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSWindowStyleMask(", self.value, ")")

