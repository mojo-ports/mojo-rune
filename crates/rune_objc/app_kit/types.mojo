# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/app_kit/types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `app_kit/types.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.cf.string import (NSString)


comptime NSAppKitVersion = Float64
comptime NSControlStateValue = Int
comptime NSFontWeight = Float64
comptime NSModalResponse = Int
comptime NSTrackingRectTag = Int
comptime NSWindowLevel = Int
comptime NSAboutPanelOptionKey = NSString
comptime NSAccessibilityNotificationName = NSString
comptime NSAccessibilityNotificationUserInfoKey = NSString
comptime NSAccessibilityRole = NSString
comptime NSAccessibilitySubrole = NSString
comptime NSAppearanceName = NSString
comptime NSAttributedStringKey = NSString
comptime NSAttributedStringDocumentAttributeKey = NSString
comptime NSAttributedStringDocumentType = NSString
comptime NSColorSpaceName = NSString
comptime NSFontTextStyle = NSString
comptime NSFontTextStyleOptionKey = NSString
comptime NSNotificationName = NSString
comptime NSPasteboardType = NSString
comptime NSPrintInfoAttributeKey = NSString
comptime NSRunLoopMode = NSString
comptime NSAnimationContextCompletion = Int  # Block<dyn Fn() + 'static>
comptime NSEventLocalMonitorHandler = Int  # Block<dyn Fn(NonNull<NSEvent>) -> *mut NSEvent + 'static>
comptime NSEventGlobalMonitorHandler = Int  # Block<dyn Fn(NonNull<NSEvent>) + 'static>
comptime NSSavePanelCompletion = Int  # Block<dyn Fn(NSModalResponse) + 'static>
comptime NSWorkspaceOpenCompletion = Int  # Block<dyn Fn(*mut NSRunningApplication, *mut NSError) + 'static>
comptime NSSpellCheckerCompletion = Int  # Block<dyn Fn(NSInteger, NonNull<NSArray>, NonNull<NSOrthography>, NSInteger) + 'static>

