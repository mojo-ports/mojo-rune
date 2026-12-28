# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/app_kit/statics.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `app_kit/statics.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.runtime.mod import (global_ptr)


def NSAboutPanelOptionApplicationIcon() -> Int:
    return global_ptr("NSAboutPanelOptionApplicationIcon")


def NSAboutPanelOptionApplicationName() -> Int:
    return global_ptr("NSAboutPanelOptionApplicationName")


def NSAboutPanelOptionApplicationVersion() -> Int:
    return global_ptr("NSAboutPanelOptionApplicationVersion")


def NSAboutPanelOptionCredits() -> Int:
    return global_ptr("NSAboutPanelOptionCredits")


def NSAboutPanelOptionVersion() -> Int:
    return global_ptr("NSAboutPanelOptionVersion")


def NSAppearanceNameAqua() -> Int:
    return global_ptr("NSAppearanceNameAqua")


def NSCalibratedRGBColorSpace() -> Int:
    return global_ptr("NSCalibratedRGBColorSpace")


def NSDeviceRGBColorSpace() -> Int:
    return global_ptr("NSDeviceRGBColorSpace")


def NSCharacterEncodingDocumentAttribute() -> Int:
    return global_ptr("NSCharacterEncodingDocumentAttribute")


def NSDocumentTypeDocumentAttribute() -> Int:
    return global_ptr("NSDocumentTypeDocumentAttribute")


def NSFontAttributeName() -> Int:
    return global_ptr("NSFontAttributeName")


def NSForegroundColorAttributeName() -> Int:
    return global_ptr("NSForegroundColorAttributeName")


def NSHTMLTextDocumentType() -> Int:
    return global_ptr("NSHTMLTextDocumentType")


def NSFontTextStyleBody() -> Int:
    return global_ptr("NSFontTextStyleBody")


def NSPasteboardTypeFileURL() -> Int:
    return global_ptr("NSPasteboardTypeFileURL")


def NSPasteboardTypeHTML() -> Int:
    return global_ptr("NSPasteboardTypeHTML")


def NSPasteboardTypePNG() -> Int:
    return global_ptr("NSPasteboardTypePNG")


def NSPasteboardTypeRTF() -> Int:
    return global_ptr("NSPasteboardTypeRTF")


def NSPasteboardTypeString() -> Int:
    return global_ptr("NSPasteboardTypeString")


def NSPasteboardTypeTIFF() -> Int:
    return global_ptr("NSPasteboardTypeTIFF")


def NSPasteboardTypeURL() -> Int:
    return global_ptr("NSPasteboardTypeURL")


def NSPrintCopies() -> Int:
    return global_ptr("NSPrintCopies")


def NSApplicationDidChangeScreenParametersNotification() -> Int:
    return global_ptr("NSApplicationDidChangeScreenParametersNotification")


def NSMenuDidBeginTrackingNotification() -> Int:
    return global_ptr("NSMenuDidBeginTrackingNotification")


def NSMenuDidEndTrackingNotification() -> Int:
    return global_ptr("NSMenuDidEndTrackingNotification")


def NSPreferredScrollerStyleDidChangeNotification() -> Int:
    return global_ptr("NSPreferredScrollerStyleDidChangeNotification")


def NSViewFrameDidChangeNotification() -> Int:
    return global_ptr("NSViewFrameDidChangeNotification")


def NSWindowDidChangeBackingPropertiesNotification() -> Int:
    return global_ptr("NSWindowDidChangeBackingPropertiesNotification")


def NSWindowDidChangeScreenNotification() -> Int:
    return global_ptr("NSWindowDidChangeScreenNotification")


def NSWindowDidDeminiaturizeNotification() -> Int:
    return global_ptr("NSWindowDidDeminiaturizeNotification")


def NSWindowDidMiniaturizeNotification() -> Int:
    return global_ptr("NSWindowDidMiniaturizeNotification")


def NSWindowDidResignKeyNotification() -> Int:
    return global_ptr("NSWindowDidResignKeyNotification")


def NSWindowWillCloseNotification() -> Int:
    return global_ptr("NSWindowWillCloseNotification")


