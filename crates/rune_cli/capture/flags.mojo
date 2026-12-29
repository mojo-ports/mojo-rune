# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/capture/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Header flag bits of the `.runecap` v1 format, in their own module.

capture/types.mojo reads these bits from `RunecapHeader`, and capture/mod.mojo's header parser
returns `RunecapHeader`. Keeping the bits here, with no imports, breaks that cycle: both files
import this module and neither imports the other's constants.
"""

comptime HEADER_FLAG_PRIVACY_STRICT: UInt16 = 1 << 0
comptime HEADER_FLAG_TRUNCATED: UInt16 = 1 << 1
comptime HEADER_FLAGS_KNOWN: UInt16 = HEADER_FLAG_PRIVACY_STRICT | HEADER_FLAG_TRUNCATED
