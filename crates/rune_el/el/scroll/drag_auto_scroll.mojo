# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/scroll/drag_auto_scroll.rs (DragAutoScroll).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Edge auto-scroll configuration for scroll viewports during drags.

`DragAutoScroll` is already ported in `shared_types_86_50.mojo` (part 86.50), next to the other handler value types
it is defined with. This module re-exports it under the upstream file's name, so the scroll parts import it from here.
"""
from rune_el.shared_types_86_50 import DragAutoScroll, clamp_non_neg_finite, default_max_zone_fraction
