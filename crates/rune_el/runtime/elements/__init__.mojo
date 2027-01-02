# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime/elements/mod.rs (part)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Package shim for runtime/elements: re-exports the inspect and text_hit modules. Other element modules
(part 89.12 and parts 90.x) are added here as they are ported."""
from .inspect import *
from .text_hit import *
from .info import *
