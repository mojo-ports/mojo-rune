# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/app_kit/consts.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `app_kit/consts.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.app_kit.enums import (NSWindowButton)
from rune_objc.app_kit.types import (NSAppKitVersion, NSControlStateValue, NSFontWeight, NSModalResponse)
from rune_objc.runtime.mod import (global_value)


comptime NSAppKitVersionNumber10_12 = NSAppKitVersion(1504.0)
comptime NSControlStateValueOff = NSControlStateValue(0)
comptime NSControlStateValueOn = NSControlStateValue(1)
comptime NSModalResponseCancel = NSModalResponse(0)
comptime NSModalResponseOK = NSModalResponse(1)
comptime NSVariableStatusItemLength = Float64(-1.0)
comptime NSWindowFullScreenButton = NSWindowButton(7)


def NSAppKitVersionNumber() -> NSAppKitVersion:
    return global_value[NSAppKitVersion]("NSAppKitVersionNumber")


def NSFontWeightRegular() -> NSFontWeight:
    return global_value[NSFontWeight]("NSFontWeightRegular")


