# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/tests/app_kit.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`Weak`, Foundation spell types and the headless AppKit tests (all six upstream tests).

Deviations: `size_of::<Option<Weak<_>>>()` is checked as `size_of[Weak[_]]()` (Mojo `Optional`
has no niche); `autoreleasepool(|| ..)` is `with AutoreleasePool():`; the compile-time signature
checks bind the functions to typed `var`s; the 85 `NSString` globals are functions.
"""

from std.ffi import external_call
from std.sys.info import size_of
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_objc.app_kit.mod import *
from rune_objc.cf.string import NSString
from rune_objc.foundation.strings import (
    NSData, NSOrthography, NSTextCheckingResult, NSTextCheckingType, NSTextCheckingTypes,
)
from rune_objc.macros import owned
from rune_objc.retained import AutoreleasePool, Retained, Weak
from rune_objc.runtime.dispatch import send
from rune_objc.runtime.mod import pool_pop, pool_push, AnyObject, NSRect, NSSize, ObjcObject, RefType, expect
from rune_objc.sel import require_class


def assert_objc_object[T: ObjcObject]():
    pass


def assert_ref_type[T: RefType]():
    pass


def _weak_pair() raises -> Tuple[Weak[AnyObject], Weak[AnyObject]]:
    var pool = pool_push()
    var strong = owned[AnyObject](send[Int](require_class("NSObject"), "new"), "+[NSObject new]")
    var weak = Weak[AnyObject](strong)
    var weak_ref = Weak[AnyObject](strong[])
    var _weak_from_ref = Weak[AnyObject](strong[])
    var _weak_from_ret = Weak[AnyObject](strong)
    var weak_moved = weak^

    var loaded = expect(weak_moved.load(), "live weak load")
    assert_equal(loaded.as_ptr(), strong.as_ptr())
    assert_equal(expect(weak_ref.load(), "weak_ref load").as_ptr(), strong.as_ptr())

    var weak_cloned = weak_moved.copy()
    assert_equal(expect(weak_cloned.load(), "cloned load").as_ptr(), strong.as_ptr())

    _ = loaded^
    _ = weak_ref^
    _ = strong^
    pool_pop(pool)
    return (weak_moved^, weak_cloned^)


def test_weak_empty_move_clone_and_zeroing() raises:
    assert_objc_object[AnyObject]()
    assert_equal(size_of[Weak[AnyObject]](), size_of[Int]())

    var empty = Weak[AnyObject]()
    assert_false(Bool(empty.load()))
    assert_false(Bool(empty.copy().load()))

    var pair = _weak_pair()
    assert_false(Bool(pair[0].load()))
    assert_false(Bool(pair[1].load()))
    assert_false(Bool(pair[0].copy().load()))


def test_foundation_spell_types_abi() raises:
    assert_ref_type[NSTextCheckingResult]()
    assert_ref_type[NSOrthography]()
    assert_objc_object[NSTextCheckingResult]()
    assert_objc_object[NSOrthography]()

    assert_equal(size_of[NSTextCheckingType](), size_of[UInt64]())
    assert_equal(size_of[NSTextCheckingTypes](), size_of[UInt64]())
    assert_equal(NSTextCheckingType.Orthography.bits(), 1 << 0)
    assert_equal(NSTextCheckingType.Spelling.bits(), 1 << 1)
    assert_equal(NSTextCheckingType.Grammar.bits(), 1 << 2)
    assert_equal(NSTextCheckingType.TransitInformation.bits(), 1 << 12)
    var combined = NSTextCheckingType.Spelling | NSTextCheckingType.Grammar
    assert_true(combined.contains(NSTextCheckingType.Spelling))
    assert_true(combined.contains(NSTextCheckingType.Grammar))
    assert_false(combined.contains(NSTextCheckingType.Link))


def test_app_kit_abi_constants_statics_and_headless_objects() raises:
    assert_objc_object[NSApplication]()
    assert_objc_object[NSWindow]()
    assert_objc_object[NSView]()
    assert_ref_type[NSAccessibilityCustomAction]()
    assert_ref_type[NSAccessibilityElement]()
    assert_ref_type[NSAlert]()
    assert_ref_type[NSAnimationContext]()
    assert_ref_type[NSAppearance]()
    assert_ref_type[NSApplication]()
    assert_ref_type[NSBitmapImageRep]()
    assert_ref_type[NSButton]()
    assert_ref_type[NSColor]()
    assert_ref_type[NSColorSpace]()
    assert_ref_type[NSControl]()
    assert_ref_type[NSCursor]()
    assert_ref_type[NSDockTile]()
    assert_ref_type[NSDraggingItem]()
    assert_ref_type[NSDraggingSession]()
    assert_ref_type[NSEvent]()
    assert_ref_type[NSFilePromiseProvider]()
    assert_ref_type[NSFont]()
    assert_ref_type[NSGraphicsContext]()
    assert_ref_type[NSHapticFeedbackManager]()
    assert_ref_type[NSImage]()
    assert_ref_type[NSImageRep]()
    assert_ref_type[NSImageView]()
    assert_ref_type[NSMenu]()
    assert_ref_type[NSMenuItem]()
    assert_ref_type[NSOpenPanel]()
    assert_ref_type[NSPanel]()
    assert_ref_type[NSPasteboard]()
    assert_ref_type[NSPasteboardItem]()
    assert_ref_type[NSPopUpButton]()
    assert_ref_type[NSPrintInfo]()
    assert_ref_type[NSPrintOperation]()
    assert_ref_type[NSResponder]()
    assert_ref_type[NSRunningApplication]()
    assert_ref_type[NSSavePanel]()
    assert_ref_type[NSScreen]()
    assert_ref_type[NSScroller]()
    assert_ref_type[NSSharingService]()
    assert_ref_type[NSSharingServicePicker]()
    assert_ref_type[NSSpellChecker]()
    assert_ref_type[NSStackView]()
    assert_ref_type[NSStatusBar]()
    assert_ref_type[NSStatusBarButton]()
    assert_ref_type[NSStatusItem]()
    assert_ref_type[NSText]()
    assert_ref_type[NSTextField]()
    assert_ref_type[NSTextInputContext]()
    assert_ref_type[NSTextStorage]()
    assert_ref_type[NSTextView]()
    assert_ref_type[NSTrackingArea]()
    assert_ref_type[NSView]()
    assert_ref_type[NSWindow]()
    assert_ref_type[NSWorkspace]()
    assert_ref_type[NSWorkspaceOpenConfiguration]()

    assert_equal(size_of[NSEventSubtype](), size_of[Int16]())
    assert_equal(size_of[NSEventMask](), size_of[UInt64]())
    assert_equal(size_of[NSWindowStyleMask](), size_of[UInt]())
    assert_equal(size_of[NSWindowLevel](), size_of[Int]())
    assert_equal(NSControlStateValueOff, 0)
    assert_equal(NSControlStateValueOn, 1)
    assert_equal(NSModalResponseCancel, 0)
    assert_equal(NSModalResponseOK, 1)
    assert_equal(NSVariableStatusItemLength, -1.0)
    assert_equal(NSAppKitVersionNumber10_12, 1504.0)
    assert_true(NSWindowFullScreenButton == NSWindowButton(7))
    assert_equal(NSAccessibilityPriorityLevel.High.value, 90)
    assert_equal(NSApplicationActivationPolicy.Accessory.value, 1)
    assert_equal(NSBackingStoreType.Buffered.value, 2)
    assert_equal(NSDisplayGamut.P3.value, 2)
    assert_equal(NSEventType.ScrollWheel.value, 22)
    assert_true(NSEventMask.from_type(NSEventType.KeyDown) == NSEventMask.KeyDown)
    assert_equal(NSEventMask.Any.bits(), UInt64.max)
    assert_equal(NSEventModifierFlags.Command.bits(), 1 << 20)
    assert_equal(NSDragOperation.Every.bits(), UInt.max)
    assert_equal(NSWindowOcclusionState.Visible.bits(), 1 << 1)
    assert_equal(NSWindowStyleMask.NonactivatingPanel.bits(), 1 << 7)
    assert_equal(NSWindowStyleMask.FullSizeContentView.bits(), 1 << 15)
    assert_equal(NSWindowOrderingMode.Below.value, -1)
    assert_equal(NSVisualEffectMaterial.UnderWindowBackground.value, 21)
    assert_equal(NSImageResizingMode.Stretch.value, 0)
    assert_equal(NSImageResizingMode.Tile.value, 1)

    # Signature checks (no WindowServer call).
    var _f1: def(NSWindow, NSString) thin -> None = NSWindow.set_tabbing_identifier
    var _f2: def(NSScreen) thin -> Optional[Float64] = NSScreen.maximum_potential_edr_color_component_value
    var _f3: def(NSScreen) thin -> Optional[Float64] = NSScreen.maximum_reference_edr_color_component_value
    var _f4: def() thin -> Retained[NSApplication] = NSApplication.shared_application
    var _f5: def() thin -> Retained[NSAlert] = NSAlert.new
    var _f6: def() thin -> Retained[NSMenu] = NSMenu.new
    var _f7: def() thin -> Retained[NSMenuItem] = NSMenuItem.new
    var _f8: def() thin -> Retained[NSSavePanel] = NSSavePanel.save_panel
    var _f9: def() thin -> Retained[NSOpenPanel] = NSOpenPanel.open_panel
    var _f10: def(NSRect) thin -> Retained[NSView] = NSView.with_frame
    var _post: def(Int, Int) thin -> None = NSAccessibilityPostNotification
    var _post_info: def(Int, Int, Int) thin -> None = NSAccessibilityPostNotificationWithUserInfo

    assert_true(NSAppKitVersionNumber() > NSAppKitVersionNumber10_12)
    var _weight = NSFontWeightRegular()
    var globals: List[Int] = [
        NSAboutPanelOptionApplicationIcon(),
        NSAboutPanelOptionApplicationName(),
        NSAboutPanelOptionApplicationVersion(),
        NSAboutPanelOptionCredits(),
        NSAboutPanelOptionVersion(),
        NSAccessibilityAnnouncementKey(),
        NSAccessibilityAnnouncementRequestedNotification(),
        NSAccessibilityButtonRole(),
        NSAccessibilityCellRole(),
        NSAccessibilityCheckBoxRole(),
        NSAccessibilityColorWellRole(),
        NSAccessibilityComboBoxRole(),
        NSAccessibilityDialogSubrole(),
        NSAccessibilityFocusedUIElementChangedNotification(),
        NSAccessibilityGroupRole(),
        NSAccessibilityImageRole(),
        NSAccessibilityIncrementorRole(),
        NSAccessibilityLevelIndicatorRole(),
        NSAccessibilityLinkRole(),
        NSAccessibilityListRole(),
        NSAccessibilityMarkedMisspelledTextAttribute(),
        NSAccessibilityMenuBarRole(),
        NSAccessibilityMenuItemRole(),
        NSAccessibilityMenuRole(),
        NSAccessibilityMisspelledTextAttribute(),
        NSAccessibilityOutlineRole(),
        NSAccessibilityOutlineRowSubrole(),
        NSAccessibilityPopUpButtonRole(),
        NSAccessibilityPriorityKey(),
        NSAccessibilityProgressIndicatorRole(),
        NSAccessibilityRadioButtonRole(),
        NSAccessibilityRadioGroupRole(),
        NSAccessibilityRowCollapsedNotification(),
        NSAccessibilityRowExpandedNotification(),
        NSAccessibilityRowRole(),
        NSAccessibilityScrollAreaRole(),
        NSAccessibilityScrollBarRole(),
        NSAccessibilitySearchFieldSubrole(),
        NSAccessibilitySecureTextFieldSubrole(),
        NSAccessibilitySelectedRowsChangedNotification(),
        NSAccessibilitySelectedTextChangedNotification(),
        NSAccessibilitySliderRole(),
        NSAccessibilitySplitterRole(),
        NSAccessibilityStaticTextRole(),
        NSAccessibilitySwitchSubrole(),
        NSAccessibilityTabButtonSubrole(),
        NSAccessibilityTabGroupRole(),
        NSAccessibilityTableRole(),
        NSAccessibilityTextAreaRole(),
        NSAccessibilityTextFieldRole(),
        NSAccessibilityTitleChangedNotification(),
        NSAccessibilityToggleSubrole(),
        NSAccessibilityToolbarRole(),
        NSAccessibilityUIElementDestroyedNotification(),
        NSAccessibilityUnknownRole(),
        NSAccessibilityValueChangedNotification(),
        NSAccessibilityWindowRole(),
        NSAppearanceNameAqua(),
        NSApplicationDidChangeScreenParametersNotification(),
        NSCalibratedRGBColorSpace(),
        NSCharacterEncodingDocumentAttribute(),
        NSDeviceRGBColorSpace(),
        NSDocumentTypeDocumentAttribute(),
        NSFontAttributeName(),
        NSFontTextStyleBody(),
        NSForegroundColorAttributeName(),
        NSHTMLTextDocumentType(),
        NSMenuDidBeginTrackingNotification(),
        NSMenuDidEndTrackingNotification(),
        NSPasteboardTypeFileURL(),
        NSPasteboardTypeHTML(),
        NSPasteboardTypePNG(),
        NSPasteboardTypeRTF(),
        NSPasteboardTypeString(),
        NSPasteboardTypeTIFF(),
        NSPasteboardTypeURL(),
        NSPreferredScrollerStyleDidChangeNotification(),
        NSPrintCopies(),
        NSViewFrameDidChangeNotification(),
        NSWindowDidChangeBackingPropertiesNotification(),
        NSWindowDidChangeScreenNotification(),
        NSWindowDidDeminiaturizeNotification(),
        NSWindowDidMiniaturizeNotification(),
        NSWindowDidResignKeyNotification(),
        NSWindowWillCloseNotification(),
    ]
    assert_equal(len(globals), 85)
    for g in globals:
        assert_true(g != 0)

    _ = require_class("NSApplication")
    _ = require_class("NSWindow")
    _ = require_class("NSPanel")
    _ = require_class("NSSavePanel")
    _ = require_class("NSOpenPanel")
    _ = require_class("NSView")
    _ = require_class("NSSpellChecker")
    _ = require_class("NSAccessibilityElement")
    _ = require_class("NSWorkspaceOpenConfiguration")

    with AutoreleasePool():
        var cur = NSRunningApplication.current_application()
        var pid = cur[].process_identifier()
        var expected = Int32(external_call["getpid", Int32]())
        assert_true(pid == expected or pid == -1)

        var _clear = NSColor.clear_color()
        var color = NSColor.with_srgb(0.25, 0.5, 0.75, 1.0)
        var _space = color[].color_space()
        var _srgb = NSColorSpace.srgb()
        var _ext = NSColorSpace.extended_srgb()
        var _dev = NSColorSpace.device_rgb()
        var _p3 = NSColorSpace.display_p3()

        var item = NSPasteboardItem.new()
        var key = NSString.from_str("public.utf8-plain-text")
        var val = NSString.from_str("rune")
        assert_true(item[].set_string_for_type(val, key))
        assert_equal(expect(item[].string_for_type(key), "string for type").to_string_utf8(), "rune")

        var cfg = NSWorkspaceOpenConfiguration.configuration()
        cfg[].set_activates(False)

        var font_size = NSFont.system_font_size()
        assert_true(font_size > 0.0)

        var img = NSImage.with_size(NSSize(16.0, 16.0))
        assert_true(img[].size() == NSSize(16.0, 16.0))
        img[].set_template(True)
        assert_true(img[].is_template())
        _ = color^
        _ = item^
        _ = cfg^


def test_app_kit_core_graphics_bridge() raises:
    with AutoreleasePool():
        var color = NSColor.with_srgb(1.0, 0.0, 0.0, 1.0)
        var _cg = color[].cg_color()
        var srgb = NSColorSpace.srgb()
        assert_true(Bool(srgb[].cg_color_space()))
        _ = color^
        _ = srgb^


def test_app_kit_core_text_bridge() raises:
    with AutoreleasePool():
        var font = NSFont.system_font_of_size(14.0)
        var _ct = font[].to_ct_font()
        _ = font^


def test_app_kit_foundation_bridge() raises:
    with AutoreleasePool():
        var item = NSPasteboardItem.new()
        var ty = expect(NSString.retain_ptr(NSPasteboardTypeString()), "pb type")
        var data = NSData.with_bytes([UInt8(ord("h")), UInt8(ord("e")), UInt8(ord("l")), UInt8(ord("l")), UInt8(ord("o"))])
        assert_true(item[].set_data_for_type(data[], ty))
        var back = expect(item[].data_for_type(ty), "round-trip data")
        var bytes = back[].to_vec()
        assert_equal(len(bytes), 5)
        assert_equal(bytes[0], UInt8(ord("h")))
        assert_equal(bytes[4], UInt8(ord("o")))
        assert_equal(item[].types()[].count(), 1)
        _ = item^
        _ = data^


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
