# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/app_kit/statics_a11y.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `app_kit/statics_a11y.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.runtime.mod import (global_ptr)


def NSAccessibilityAnnouncementKey() -> Int:
    return global_ptr("NSAccessibilityAnnouncementKey")


def NSAccessibilityPriorityKey() -> Int:
    return global_ptr("NSAccessibilityPriorityKey")


def NSAccessibilityAnnouncementRequestedNotification() -> Int:
    return global_ptr("NSAccessibilityAnnouncementRequestedNotification")


def NSAccessibilityFocusedUIElementChangedNotification() -> Int:
    return global_ptr("NSAccessibilityFocusedUIElementChangedNotification")


def NSAccessibilityRowCollapsedNotification() -> Int:
    return global_ptr("NSAccessibilityRowCollapsedNotification")


def NSAccessibilityRowExpandedNotification() -> Int:
    return global_ptr("NSAccessibilityRowExpandedNotification")


def NSAccessibilitySelectedRowsChangedNotification() -> Int:
    return global_ptr("NSAccessibilitySelectedRowsChangedNotification")


def NSAccessibilitySelectedTextChangedNotification() -> Int:
    return global_ptr("NSAccessibilitySelectedTextChangedNotification")


def NSAccessibilityTitleChangedNotification() -> Int:
    return global_ptr("NSAccessibilityTitleChangedNotification")


def NSAccessibilityUIElementDestroyedNotification() -> Int:
    return global_ptr("NSAccessibilityUIElementDestroyedNotification")


def NSAccessibilityValueChangedNotification() -> Int:
    return global_ptr("NSAccessibilityValueChangedNotification")


def NSAccessibilityMarkedMisspelledTextAttribute() -> Int:
    return global_ptr("NSAccessibilityMarkedMisspelledTextAttribute")


def NSAccessibilityMisspelledTextAttribute() -> Int:
    return global_ptr("NSAccessibilityMisspelledTextAttribute")


def NSAccessibilityButtonRole() -> Int:
    return global_ptr("NSAccessibilityButtonRole")


def NSAccessibilityCellRole() -> Int:
    return global_ptr("NSAccessibilityCellRole")


def NSAccessibilityCheckBoxRole() -> Int:
    return global_ptr("NSAccessibilityCheckBoxRole")


def NSAccessibilityColorWellRole() -> Int:
    return global_ptr("NSAccessibilityColorWellRole")


def NSAccessibilityComboBoxRole() -> Int:
    return global_ptr("NSAccessibilityComboBoxRole")


def NSAccessibilityGroupRole() -> Int:
    return global_ptr("NSAccessibilityGroupRole")


def NSAccessibilityImageRole() -> Int:
    return global_ptr("NSAccessibilityImageRole")


def NSAccessibilityIncrementorRole() -> Int:
    return global_ptr("NSAccessibilityIncrementorRole")


def NSAccessibilityLevelIndicatorRole() -> Int:
    return global_ptr("NSAccessibilityLevelIndicatorRole")


def NSAccessibilityLinkRole() -> Int:
    return global_ptr("NSAccessibilityLinkRole")


def NSAccessibilityListRole() -> Int:
    return global_ptr("NSAccessibilityListRole")


def NSAccessibilityMenuBarRole() -> Int:
    return global_ptr("NSAccessibilityMenuBarRole")


def NSAccessibilityMenuItemRole() -> Int:
    return global_ptr("NSAccessibilityMenuItemRole")


def NSAccessibilityMenuRole() -> Int:
    return global_ptr("NSAccessibilityMenuRole")


def NSAccessibilityOutlineRole() -> Int:
    return global_ptr("NSAccessibilityOutlineRole")


def NSAccessibilityPopUpButtonRole() -> Int:
    return global_ptr("NSAccessibilityPopUpButtonRole")


def NSAccessibilityProgressIndicatorRole() -> Int:
    return global_ptr("NSAccessibilityProgressIndicatorRole")


def NSAccessibilityRadioButtonRole() -> Int:
    return global_ptr("NSAccessibilityRadioButtonRole")


def NSAccessibilityRadioGroupRole() -> Int:
    return global_ptr("NSAccessibilityRadioGroupRole")


def NSAccessibilityRowRole() -> Int:
    return global_ptr("NSAccessibilityRowRole")


def NSAccessibilityScrollAreaRole() -> Int:
    return global_ptr("NSAccessibilityScrollAreaRole")


def NSAccessibilityScrollBarRole() -> Int:
    return global_ptr("NSAccessibilityScrollBarRole")


def NSAccessibilitySliderRole() -> Int:
    return global_ptr("NSAccessibilitySliderRole")


def NSAccessibilitySplitterRole() -> Int:
    return global_ptr("NSAccessibilitySplitterRole")


def NSAccessibilityStaticTextRole() -> Int:
    return global_ptr("NSAccessibilityStaticTextRole")


def NSAccessibilityTabGroupRole() -> Int:
    return global_ptr("NSAccessibilityTabGroupRole")


def NSAccessibilityTableRole() -> Int:
    return global_ptr("NSAccessibilityTableRole")


def NSAccessibilityTextAreaRole() -> Int:
    return global_ptr("NSAccessibilityTextAreaRole")


def NSAccessibilityTextFieldRole() -> Int:
    return global_ptr("NSAccessibilityTextFieldRole")


def NSAccessibilityToolbarRole() -> Int:
    return global_ptr("NSAccessibilityToolbarRole")


def NSAccessibilityUnknownRole() -> Int:
    return global_ptr("NSAccessibilityUnknownRole")


def NSAccessibilityWindowRole() -> Int:
    return global_ptr("NSAccessibilityWindowRole")


def NSAccessibilityDialogSubrole() -> Int:
    return global_ptr("NSAccessibilityDialogSubrole")


def NSAccessibilityOutlineRowSubrole() -> Int:
    return global_ptr("NSAccessibilityOutlineRowSubrole")


def NSAccessibilitySearchFieldSubrole() -> Int:
    return global_ptr("NSAccessibilitySearchFieldSubrole")


def NSAccessibilitySecureTextFieldSubrole() -> Int:
    return global_ptr("NSAccessibilitySecureTextFieldSubrole")


def NSAccessibilitySwitchSubrole() -> Int:
    return global_ptr("NSAccessibilitySwitchSubrole")


def NSAccessibilityTabButtonSubrole() -> Int:
    return global_ptr("NSAccessibilityTabButtonSubrole")


def NSAccessibilityToggleSubrole() -> Int:
    return global_ptr("NSAccessibilityToggleSubrole")


