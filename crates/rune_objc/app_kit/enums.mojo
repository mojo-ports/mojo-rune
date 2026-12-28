# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/app_kit/enums.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `app_kit/enums.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.retained import (Retained)



@fieldwise_init
struct NSAccessibilityOrientation(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSAccessibilityOrientation(Int)`."""

    var value: Int

    comptime Unknown = NSAccessibilityOrientation(Int(0))
    comptime Vertical = NSAccessibilityOrientation(Int(1))
    comptime Horizontal = NSAccessibilityOrientation(Int(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSAccessibilityOrientation(", self.value, ")")

@fieldwise_init
struct NSAccessibilityPriorityLevel(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSAccessibilityPriorityLevel(Int)`."""

    var value: Int

    comptime Low = NSAccessibilityPriorityLevel(Int(10))
    comptime Medium = NSAccessibilityPriorityLevel(Int(50))
    comptime High = NSAccessibilityPriorityLevel(Int(90))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSAccessibilityPriorityLevel(", self.value, ")")

@fieldwise_init
struct NSAlertStyle(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSAlertStyle(UInt)`."""

    var value: UInt

    comptime Warning = NSAlertStyle(UInt(0))
    comptime Informational = NSAlertStyle(UInt(1))
    comptime Critical = NSAlertStyle(UInt(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSAlertStyle(", self.value, ")")

@fieldwise_init
struct NSApplicationActivationPolicy(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSApplicationActivationPolicy(Int)`."""

    var value: Int

    comptime Regular = NSApplicationActivationPolicy(Int(0))
    comptime Accessory = NSApplicationActivationPolicy(Int(1))
    comptime Prohibited = NSApplicationActivationPolicy(Int(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSApplicationActivationPolicy(", self.value, ")")

@fieldwise_init
struct NSBackingStoreType(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSBackingStoreType(UInt)`."""

    var value: UInt

    comptime Retained = NSBackingStoreType(UInt(0))
    comptime Nonretained = NSBackingStoreType(UInt(1))
    comptime Buffered = NSBackingStoreType(UInt(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSBackingStoreType(", self.value, ")")

@fieldwise_init
struct NSCellImagePosition(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSCellImagePosition(UInt)`."""

    var value: UInt

    comptime NoImage = NSCellImagePosition(UInt(0))
    comptime ImageOnly = NSCellImagePosition(UInt(1))
    comptime ImageLeft = NSCellImagePosition(UInt(2))
    comptime ImageRight = NSCellImagePosition(UInt(3))
    comptime ImageBelow = NSCellImagePosition(UInt(4))
    comptime ImageAbove = NSCellImagePosition(UInt(5))
    comptime ImageOverlaps = NSCellImagePosition(UInt(6))
    comptime ImageLeading = NSCellImagePosition(UInt(7))
    comptime ImageTrailing = NSCellImagePosition(UInt(8))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSCellImagePosition(", self.value, ")")

@fieldwise_init
struct NSCursorFrameResizePosition(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSCursorFrameResizePosition(UInt)`."""

    var value: UInt

    comptime Top = NSCursorFrameResizePosition(UInt(1 << 0))
    comptime Left = NSCursorFrameResizePosition(UInt(1 << 1))
    comptime Bottom = NSCursorFrameResizePosition(UInt(1 << 2))
    comptime Right = NSCursorFrameResizePosition(UInt(1 << 3))
    comptime TopLeft = NSCursorFrameResizePosition(UInt((1 << 0) | (1 << 1)))
    comptime TopRight = NSCursorFrameResizePosition(UInt((1 << 0) | (1 << 3)))
    comptime BottomLeft = NSCursorFrameResizePosition(UInt((1 << 2) | (1 << 1)))
    comptime BottomRight = NSCursorFrameResizePosition(UInt((1 << 2) | (1 << 3)))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSCursorFrameResizePosition(", self.value, ")")

@fieldwise_init
struct NSDisplayGamut(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSDisplayGamut(Int)`."""

    var value: Int

    comptime SRGB = NSDisplayGamut(Int(1))
    comptime P3 = NSDisplayGamut(Int(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSDisplayGamut(", self.value, ")")

@fieldwise_init
struct NSDraggingContext(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSDraggingContext(Int)`."""

    var value: Int

    comptime OutsideApplication = NSDraggingContext(Int(0))
    comptime WithinApplication = NSDraggingContext(Int(1))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSDraggingContext(", self.value, ")")

@fieldwise_init
struct NSDraggingFormation(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSDraggingFormation(Int)`."""

    var value: Int

    comptime Default = NSDraggingFormation(Int(0))
    comptime None_ = NSDraggingFormation(Int(1))
    comptime Pile = NSDraggingFormation(Int(2))
    comptime List = NSDraggingFormation(Int(3))
    comptime Stack = NSDraggingFormation(Int(4))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSDraggingFormation(", self.value, ")")

@fieldwise_init
struct NSEventSubtype(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSEventSubtype(Int16)`."""

    var value: Int16

    comptime WindowExposed = NSEventSubtype(Int16(0))
    comptime ApplicationActivated = NSEventSubtype(Int16(1))
    comptime ApplicationDeactivated = NSEventSubtype(Int16(2))
    comptime WindowMoved = NSEventSubtype(Int16(4))
    comptime ScreenChanged = NSEventSubtype(Int16(8))
    comptime PowerOff = NSEventSubtype(Int16(1))
    comptime MouseEvent = NSEventSubtype(Int16(0))
    comptime TabletPoint = NSEventSubtype(Int16(1))
    comptime TabletProximity = NSEventSubtype(Int16(2))
    comptime Touch = NSEventSubtype(Int16(3))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSEventSubtype(", self.value, ")")

@fieldwise_init
struct NSEventType(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSEventType(UInt)`."""

    var value: UInt

    comptime LeftMouseDown = NSEventType(UInt(1))
    comptime LeftMouseUp = NSEventType(UInt(2))
    comptime RightMouseDown = NSEventType(UInt(3))
    comptime RightMouseUp = NSEventType(UInt(4))
    comptime MouseMoved = NSEventType(UInt(5))
    comptime LeftMouseDragged = NSEventType(UInt(6))
    comptime RightMouseDragged = NSEventType(UInt(7))
    comptime MouseEntered = NSEventType(UInt(8))
    comptime MouseExited = NSEventType(UInt(9))
    comptime KeyDown = NSEventType(UInt(10))
    comptime KeyUp = NSEventType(UInt(11))
    comptime FlagsChanged = NSEventType(UInt(12))
    comptime AppKitDefined = NSEventType(UInt(13))
    comptime SystemDefined = NSEventType(UInt(14))
    comptime ApplicationDefined = NSEventType(UInt(15))
    comptime Periodic = NSEventType(UInt(16))
    comptime CursorUpdate = NSEventType(UInt(17))
    comptime Rotate = NSEventType(UInt(18))
    comptime BeginGesture = NSEventType(UInt(19))
    comptime EndGesture = NSEventType(UInt(20))
    comptime ScrollWheel = NSEventType(UInt(22))
    comptime TabletPoint = NSEventType(UInt(23))
    comptime TabletProximity = NSEventType(UInt(24))
    comptime OtherMouseDown = NSEventType(UInt(25))
    comptime OtherMouseUp = NSEventType(UInt(26))
    comptime OtherMouseDragged = NSEventType(UInt(27))
    comptime Gesture = NSEventType(UInt(29))
    comptime Magnify = NSEventType(UInt(30))
    comptime Swipe = NSEventType(UInt(31))
    comptime SmartMagnify = NSEventType(UInt(32))
    comptime QuickLook = NSEventType(UInt(33))
    comptime Pressure = NSEventType(UInt(34))
    comptime DirectTouch = NSEventType(UInt(37))
    comptime ChangeMode = NSEventType(UInt(38))
    comptime MouseCancelled = NSEventType(UInt(40))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSEventType(", self.value, ")")

@fieldwise_init
struct NSHapticFeedbackPattern(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSHapticFeedbackPattern(Int)`."""

    var value: Int

    comptime Generic = NSHapticFeedbackPattern(Int(0))
    comptime Alignment = NSHapticFeedbackPattern(Int(1))
    comptime LevelChange = NSHapticFeedbackPattern(Int(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSHapticFeedbackPattern(", self.value, ")")

@fieldwise_init
struct NSHapticFeedbackPerformanceTime(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSHapticFeedbackPerformanceTime(UInt)`."""

    var value: UInt

    comptime Default = NSHapticFeedbackPerformanceTime(UInt(0))
    comptime Now = NSHapticFeedbackPerformanceTime(UInt(1))
    comptime DrawCompleted = NSHapticFeedbackPerformanceTime(UInt(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSHapticFeedbackPerformanceTime(", self.value, ")")

@fieldwise_init
struct NSImageResizingMode(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSImageResizingMode(Int)`."""

    var value: Int

    comptime Stretch = NSImageResizingMode(Int(0))
    comptime Tile = NSImageResizingMode(Int(1))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSImageResizingMode(", self.value, ")")

@fieldwise_init
struct NSImageScaling(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSImageScaling(UInt)`."""

    var value: UInt

    comptime ScaleProportionallyDown = NSImageScaling(UInt(0))
    comptime ScaleAxesIndependently = NSImageScaling(UInt(1))
    comptime ScaleNone = NSImageScaling(UInt(2))
    comptime ScaleProportionallyUpOrDown = NSImageScaling(UInt(3))
    comptime NSScaleProportionally = NSImageScaling(UInt(0))
    comptime NSScaleToFit = NSImageScaling(UInt(1))
    comptime NSScaleNone = NSImageScaling(UInt(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSImageScaling(", self.value, ")")

@fieldwise_init
struct NSLayoutAttribute(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSLayoutAttribute(Int)`."""

    var value: Int

    comptime NotAnAttribute = NSLayoutAttribute(Int(0))
    comptime Left = NSLayoutAttribute(Int(1))
    comptime Right = NSLayoutAttribute(Int(2))
    comptime Top = NSLayoutAttribute(Int(3))
    comptime Bottom = NSLayoutAttribute(Int(4))
    comptime Leading = NSLayoutAttribute(Int(5))
    comptime Trailing = NSLayoutAttribute(Int(6))
    comptime Width = NSLayoutAttribute(Int(7))
    comptime Height = NSLayoutAttribute(Int(8))
    comptime CenterX = NSLayoutAttribute(Int(9))
    comptime CenterY = NSLayoutAttribute(Int(10))
    comptime LastBaseline = NSLayoutAttribute(Int(11))
    comptime Baseline = NSLayoutAttribute(Int(11))
    comptime FirstBaseline = NSLayoutAttribute(Int(12))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSLayoutAttribute(", self.value, ")")

@fieldwise_init
struct NSPaperOrientation(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSPaperOrientation(Int)`."""

    var value: Int

    comptime Portrait = NSPaperOrientation(Int(0))
    comptime Landscape = NSPaperOrientation(Int(1))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSPaperOrientation(", self.value, ")")

@fieldwise_init
struct NSRequestUserAttentionType(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSRequestUserAttentionType(UInt)`."""

    var value: UInt

    comptime CriticalRequest = NSRequestUserAttentionType(UInt(0))
    comptime InformationalRequest = NSRequestUserAttentionType(UInt(10))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSRequestUserAttentionType(", self.value, ")")

@fieldwise_init
struct NSScrollerStyle(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSScrollerStyle(Int)`."""

    var value: Int

    comptime Legacy = NSScrollerStyle(Int(0))
    comptime Overlay = NSScrollerStyle(Int(1))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSScrollerStyle(", self.value, ")")

@fieldwise_init
struct NSUserInterfaceLayoutOrientation(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSUserInterfaceLayoutOrientation(Int)`."""

    var value: Int

    comptime Horizontal = NSUserInterfaceLayoutOrientation(Int(0))
    comptime Vertical = NSUserInterfaceLayoutOrientation(Int(1))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSUserInterfaceLayoutOrientation(", self.value, ")")

@fieldwise_init
struct NSVisualEffectMaterial(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSVisualEffectMaterial(Int)`."""

    var value: Int

    comptime AppearanceBased = NSVisualEffectMaterial(Int(0))
    comptime Light = NSVisualEffectMaterial(Int(1))
    comptime Dark = NSVisualEffectMaterial(Int(2))
    comptime Titlebar = NSVisualEffectMaterial(Int(3))
    comptime Selection = NSVisualEffectMaterial(Int(4))
    comptime Menu = NSVisualEffectMaterial(Int(5))
    comptime Popover = NSVisualEffectMaterial(Int(6))
    comptime Sidebar = NSVisualEffectMaterial(Int(7))
    comptime MediumLight = NSVisualEffectMaterial(Int(8))
    comptime UltraDark = NSVisualEffectMaterial(Int(9))
    comptime HeaderView = NSVisualEffectMaterial(Int(10))
    comptime Sheet = NSVisualEffectMaterial(Int(11))
    comptime WindowBackground = NSVisualEffectMaterial(Int(12))
    comptime HUDWindow = NSVisualEffectMaterial(Int(13))
    comptime FullScreenUI = NSVisualEffectMaterial(Int(15))
    comptime ToolTip = NSVisualEffectMaterial(Int(17))
    comptime ContentBackground = NSVisualEffectMaterial(Int(18))
    comptime UnderWindowBackground = NSVisualEffectMaterial(Int(21))
    comptime UnderPageBackground = NSVisualEffectMaterial(Int(22))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSVisualEffectMaterial(", self.value, ")")

@fieldwise_init
struct NSWindowAnimationBehavior(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSWindowAnimationBehavior(Int)`."""

    var value: Int

    comptime Default = NSWindowAnimationBehavior(Int(0))
    comptime None_ = NSWindowAnimationBehavior(Int(2))
    comptime DocumentWindow = NSWindowAnimationBehavior(Int(3))
    comptime UtilityWindow = NSWindowAnimationBehavior(Int(4))
    comptime AlertPanel = NSWindowAnimationBehavior(Int(5))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSWindowAnimationBehavior(", self.value, ")")

@fieldwise_init
struct NSWindowButton(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSWindowButton(UInt)`."""

    var value: UInt

    comptime CloseButton = NSWindowButton(UInt(0))
    comptime MiniaturizeButton = NSWindowButton(UInt(1))
    comptime ZoomButton = NSWindowButton(UInt(2))
    comptime ToolbarButton = NSWindowButton(UInt(3))
    comptime DocumentIconButton = NSWindowButton(UInt(4))
    comptime DocumentVersionsButton = NSWindowButton(UInt(6))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSWindowButton(", self.value, ")")

@fieldwise_init
struct NSWindowOrderingMode(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSWindowOrderingMode(Int)`."""

    var value: Int

    comptime Above = NSWindowOrderingMode(Int(1))
    comptime Below = NSWindowOrderingMode(Int(-1))
    comptime Out = NSWindowOrderingMode(Int(0))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSWindowOrderingMode(", self.value, ")")

@fieldwise_init
struct NSWindowSharingType(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSWindowSharingType(UInt)`."""

    var value: UInt

    comptime None_ = NSWindowSharingType(UInt(0))
    comptime ReadOnly = NSWindowSharingType(UInt(1))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSWindowSharingType(", self.value, ")")

@fieldwise_init
struct NSWindowTabbingMode(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSWindowTabbingMode(Int)`."""

    var value: Int

    comptime Automatic = NSWindowTabbingMode(Int(0))
    comptime Preferred = NSWindowTabbingMode(Int(1))
    comptime Disallowed = NSWindowTabbingMode(Int(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSWindowTabbingMode(", self.value, ")")

@fieldwise_init
struct NSWindowTitleVisibility(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `NSWindowTitleVisibility(Int)`."""

    var value: Int

    comptime Visible = NSWindowTitleVisibility(Int(0))
    comptime Hidden = NSWindowTitleVisibility(Int(1))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSWindowTitleVisibility(", self.value, ")")

