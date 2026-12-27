# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Registration failures for dynamic icons."""


union DynamicIconError:
    case InvalidSvg(String)
    case ExceedsByteBudget(UInt, UInt)
    case ZeroCapacity()

    def display(self) -> String:
        match self:
            case DynamicIconError.InvalidSvg(message):
                return "invalid icon SVG: " + message
            case DynamicIconError.ExceedsByteBudget(bytes, max_bytes):
                return "dynamic icon size " + String(bytes) + " bytes exceeds cache budget " + String(max_bytes) + " bytes"
            case DynamicIconError.ZeroCapacity():
                return "dynamic icon cache capacity is zero"
