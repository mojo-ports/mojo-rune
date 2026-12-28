# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/core_text/types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `core_text/types.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""




comptime CGGlyph = UInt16
comptime CTFontTableTag = UInt32
comptime kCTFontTableGlyf = CTFontTableTag(0x676c7966)
comptime kCTFontTableCFF = CTFontTableTag(0x43464620)
comptime kCTFontTableCFF2 = CTFontTableTag(0x43464632)
comptime kCTFontTableHvgl = CTFontTableTag(0x6876676c)

@fieldwise_init
struct CTFontTableOptions(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `CTFontTableOptions(UInt32)`."""

    var value: UInt32

    comptime NoOptions = CTFontTableOptions(UInt32(0))
    comptime ExcludeSynthetic = CTFontTableOptions(UInt32(1 << 0))

    @staticmethod
    def empty() -> CTFontTableOptions:
        return CTFontTableOptions(0)

    def bits(self) -> UInt32:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: CTFontTableOptions) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: CTFontTableOptions) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: CTFontTableOptions) -> CTFontTableOptions:
        return CTFontTableOptions(self.value | other.value)

    def __and__(self, other: CTFontTableOptions) -> CTFontTableOptions:
        return CTFontTableOptions(self.value & other.value)

    def __xor__(self, other: CTFontTableOptions) -> CTFontTableOptions:
        return CTFontTableOptions(self.value ^ other.value)

    def __invert__(self) -> CTFontTableOptions:
        return CTFontTableOptions(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CTFontTableOptions(", self.value, ")")
comptime kCTFontClassMaskShift = UInt32(28)

@fieldwise_init
struct CTFontSymbolicTraits(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `CTFontSymbolicTraits(UInt32)`."""

    var value: UInt32

    comptime TraitItalic = CTFontSymbolicTraits(UInt32(1 << 0))
    comptime TraitBold = CTFontSymbolicTraits(UInt32(1 << 1))
    comptime TraitExpanded = CTFontSymbolicTraits(UInt32(1 << 5))
    comptime TraitCondensed = CTFontSymbolicTraits(UInt32(1 << 6))
    comptime TraitMonoSpace = CTFontSymbolicTraits(UInt32(1 << 10))
    comptime TraitVertical = CTFontSymbolicTraits(UInt32(1 << 11))
    comptime TraitUIOptimized = CTFontSymbolicTraits(UInt32(1 << 12))
    comptime TraitColorGlyphs = CTFontSymbolicTraits(UInt32(1 << 13))
    comptime TraitComposite = CTFontSymbolicTraits(UInt32(1 << 14))
    comptime TraitClassMask = CTFontSymbolicTraits(UInt32(15 << kCTFontClassMaskShift))
    comptime ItalicTrait = CTFontSymbolicTraits(UInt32(1 << 0))
    comptime BoldTrait = CTFontSymbolicTraits(UInt32(1 << 1))
    comptime ExpandedTrait = CTFontSymbolicTraits(UInt32(1 << 5))
    comptime CondensedTrait = CTFontSymbolicTraits(UInt32(1 << 6))
    comptime MonoSpaceTrait = CTFontSymbolicTraits(UInt32(1 << 10))
    comptime VerticalTrait = CTFontSymbolicTraits(UInt32(1 << 11))
    comptime UIOptimizedTrait = CTFontSymbolicTraits(UInt32(1 << 12))
    comptime ColorGlyphsTrait = CTFontSymbolicTraits(UInt32(1 << 13))
    comptime CompositeTrait = CTFontSymbolicTraits(UInt32(1 << 14))
    comptime ClassMaskTrait = CTFontSymbolicTraits(UInt32(15 << kCTFontClassMaskShift))

    @staticmethod
    def empty() -> CTFontSymbolicTraits:
        return CTFontSymbolicTraits(0)

    def bits(self) -> UInt32:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: CTFontSymbolicTraits) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: CTFontSymbolicTraits) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: CTFontSymbolicTraits) -> CTFontSymbolicTraits:
        return CTFontSymbolicTraits(self.value | other.value)

    def __and__(self, other: CTFontSymbolicTraits) -> CTFontSymbolicTraits:
        return CTFontSymbolicTraits(self.value & other.value)

    def __xor__(self, other: CTFontSymbolicTraits) -> CTFontSymbolicTraits:
        return CTFontSymbolicTraits(self.value ^ other.value)

    def __invert__(self) -> CTFontSymbolicTraits:
        return CTFontSymbolicTraits(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CTFontSymbolicTraits(", self.value, ")")

@fieldwise_init
struct CTFontStylisticClass(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `CTFontStylisticClass(UInt32)`."""

    var value: UInt32

    comptime ClassUnknown = CTFontStylisticClass(UInt32(0 << kCTFontClassMaskShift))
    comptime ClassOldStyleSerifs = CTFontStylisticClass(UInt32(1 << kCTFontClassMaskShift))
    comptime ClassTransitionalSerifs = CTFontStylisticClass(UInt32(2 << kCTFontClassMaskShift))
    comptime ClassModernSerifs = CTFontStylisticClass(UInt32(3 << kCTFontClassMaskShift))
    comptime ClassClarendonSerifs = CTFontStylisticClass(UInt32(4 << kCTFontClassMaskShift))
    comptime ClassSlabSerifs = CTFontStylisticClass(UInt32(5 << kCTFontClassMaskShift))
    comptime ClassFreeformSerifs = CTFontStylisticClass(UInt32(7 << kCTFontClassMaskShift))
    comptime ClassSansSerif = CTFontStylisticClass(UInt32(8 << kCTFontClassMaskShift))
    comptime ClassOrnamentals = CTFontStylisticClass(UInt32(9 << kCTFontClassMaskShift))
    comptime ClassScripts = CTFontStylisticClass(UInt32(10 << kCTFontClassMaskShift))
    comptime ClassSymbolic = CTFontStylisticClass(UInt32(12 << kCTFontClassMaskShift))

    @staticmethod
    def empty() -> CTFontStylisticClass:
        return CTFontStylisticClass(0)

    def bits(self) -> UInt32:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: CTFontStylisticClass) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: CTFontStylisticClass) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: CTFontStylisticClass) -> CTFontStylisticClass:
        return CTFontStylisticClass(self.value | other.value)

    def __and__(self, other: CTFontStylisticClass) -> CTFontStylisticClass:
        return CTFontStylisticClass(self.value & other.value)

    def __xor__(self, other: CTFontStylisticClass) -> CTFontStylisticClass:
        return CTFontStylisticClass(self.value ^ other.value)

    def __invert__(self) -> CTFontStylisticClass:
        return CTFontStylisticClass(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CTFontStylisticClass(", self.value, ")")

@fieldwise_init
struct CTFontOrientation(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `CTFontOrientation(UInt32)`."""

    var value: UInt32

    comptime Default = CTFontOrientation(UInt32(0))
    comptime Horizontal = CTFontOrientation(UInt32(1))
    comptime Vertical = CTFontOrientation(UInt32(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CTFontOrientation(", self.value, ")")

@fieldwise_init
struct CTFontUIFontType(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `CTFontUIFontType(UInt32)`."""

    var value: UInt32

    comptime None_ = CTFontUIFontType(UInt32(UInt32.max))
    comptime User = CTFontUIFontType(UInt32(0))
    comptime UserFixedPitch = CTFontUIFontType(UInt32(1))
    comptime System = CTFontUIFontType(UInt32(2))
    comptime EmphasizedSystem = CTFontUIFontType(UInt32(3))
    comptime SmallSystem = CTFontUIFontType(UInt32(4))
    comptime SmallEmphasizedSystem = CTFontUIFontType(UInt32(5))
    comptime MiniSystem = CTFontUIFontType(UInt32(6))
    comptime MiniEmphasizedSystem = CTFontUIFontType(UInt32(7))
    comptime Views = CTFontUIFontType(UInt32(8))
    comptime Application = CTFontUIFontType(UInt32(9))
    comptime Label = CTFontUIFontType(UInt32(10))
    comptime MenuTitle = CTFontUIFontType(UInt32(11))
    comptime MenuItem = CTFontUIFontType(UInt32(12))
    comptime MenuItemMark = CTFontUIFontType(UInt32(13))
    comptime MenuItemCmdKey = CTFontUIFontType(UInt32(14))
    comptime WindowTitle = CTFontUIFontType(UInt32(15))
    comptime PushButton = CTFontUIFontType(UInt32(16))
    comptime UtilityWindowTitle = CTFontUIFontType(UInt32(17))
    comptime AlertHeader = CTFontUIFontType(UInt32(18))
    comptime SystemDetail = CTFontUIFontType(UInt32(19))
    comptime EmphasizedSystemDetail = CTFontUIFontType(UInt32(20))
    comptime Toolbar = CTFontUIFontType(UInt32(21))
    comptime SmallToolbar = CTFontUIFontType(UInt32(22))
    comptime Message = CTFontUIFontType(UInt32(23))
    comptime Palette = CTFontUIFontType(UInt32(24))
    comptime ToolTip = CTFontUIFontType(UInt32(25))
    comptime ControlContent = CTFontUIFontType(UInt32(26))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CTFontUIFontType(", self.value, ")")

@fieldwise_init
struct CTFontOptions(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `CTFontOptions(UInt)`."""

    var value: UInt

    comptime Default = CTFontOptions(UInt(0))
    comptime PreventAutoActivation = CTFontOptions(UInt(1 << 0))
    comptime PreventAutoDownload = CTFontOptions(UInt(1 << 1))
    comptime PreferSystemFont = CTFontOptions(UInt(1 << 2))

    @staticmethod
    def empty() -> CTFontOptions:
        return CTFontOptions(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: CTFontOptions) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: CTFontOptions) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: CTFontOptions) -> CTFontOptions:
        return CTFontOptions(self.value | other.value)

    def __and__(self, other: CTFontOptions) -> CTFontOptions:
        return CTFontOptions(self.value & other.value)

    def __xor__(self, other: CTFontOptions) -> CTFontOptions:
        return CTFontOptions(self.value ^ other.value)

    def __invert__(self) -> CTFontOptions:
        return CTFontOptions(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CTFontOptions(", self.value, ")")

@fieldwise_init
struct CTFontManagerScope(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `CTFontManagerScope(UInt32)`."""

    var value: UInt32

    comptime None_ = CTFontManagerScope(UInt32(0))
    comptime Process = CTFontManagerScope(UInt32(1))
    comptime Persistent = CTFontManagerScope(UInt32(2))
    comptime Session = CTFontManagerScope(UInt32(3))
    comptime User = CTFontManagerScope(UInt32(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CTFontManagerScope(", self.value, ")")

@fieldwise_init
struct CTRunStatus(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `CTRunStatus(UInt32)`."""

    var value: UInt32

    comptime NoStatus = CTRunStatus(UInt32(0))
    comptime RightToLeft = CTRunStatus(UInt32(1 << 0))
    comptime NonMonotonic = CTRunStatus(UInt32(1 << 1))
    comptime HasNonIdentityMatrix = CTRunStatus(UInt32(1 << 2))

    @staticmethod
    def empty() -> CTRunStatus:
        return CTRunStatus(0)

    def bits(self) -> UInt32:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: CTRunStatus) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: CTRunStatus) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: CTRunStatus) -> CTRunStatus:
        return CTRunStatus(self.value | other.value)

    def __and__(self, other: CTRunStatus) -> CTRunStatus:
        return CTRunStatus(self.value & other.value)

    def __xor__(self, other: CTRunStatus) -> CTRunStatus:
        return CTRunStatus(self.value ^ other.value)

    def __invert__(self) -> CTRunStatus:
        return CTRunStatus(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CTRunStatus(", self.value, ")")

@fieldwise_init
struct CTLineBoundsOptions(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `CTLineBoundsOptions(UInt)`."""

    var value: UInt

    comptime ExcludeTypographicLeading = CTLineBoundsOptions(UInt(1 << 0))
    comptime ExcludeTypographicShifts = CTLineBoundsOptions(UInt(1 << 1))
    comptime UseHangingPunctuation = CTLineBoundsOptions(UInt(1 << 2))
    comptime UseGlyphPathBounds = CTLineBoundsOptions(UInt(1 << 3))
    comptime UseOpticalBounds = CTLineBoundsOptions(UInt(1 << 4))
    comptime IncludeLanguageExtents = CTLineBoundsOptions(UInt(1 << 5))

    @staticmethod
    def empty() -> CTLineBoundsOptions:
        return CTLineBoundsOptions(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: CTLineBoundsOptions) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: CTLineBoundsOptions) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: CTLineBoundsOptions) -> CTLineBoundsOptions:
        return CTLineBoundsOptions(self.value | other.value)

    def __and__(self, other: CTLineBoundsOptions) -> CTLineBoundsOptions:
        return CTLineBoundsOptions(self.value & other.value)

    def __xor__(self, other: CTLineBoundsOptions) -> CTLineBoundsOptions:
        return CTLineBoundsOptions(self.value ^ other.value)

    def __invert__(self) -> CTLineBoundsOptions:
        return CTLineBoundsOptions(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CTLineBoundsOptions(", self.value, ")")


def is_supported_outline_table_tag(tag: CTFontTableTag) -> Bool:
    return tag == kCTFontTableGlyf or tag == kCTFontTableCFF or tag == kCTFontTableCFF2 or tag == kCTFontTableHvgl


def has_supported_outline_tags(tags: List[CTFontTableTag]) -> Bool:
    """Deviation: takes a `List` (upstream `impl IntoIterator`)."""
    for t in tags:
        if is_supported_outline_table_tag(t):
            return True
    return False

