# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/support.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""LCD support derived from outline and renderer capabilities.

Rust installs process-global callbacks for dual-source blending and outline state. Mojo keeps those
facts in an explicit value so multiple renderers cannot overwrite one another's state.
"""

from rune_paint.atlas import OutlineSupport
from rune_text_types.tt_raster import SmoothingSupport


struct RasterSupportState(Copyable):
    """Renderer capabilities used to decide whether horizontal LCD masks can be drawn.
    """

    var outlines: OutlineSupport
    var dual_source: Optional[Bool]

    def __init__(out self):
        self.outlines = OutlineSupport.Untried
        self.dual_source = Optional[Bool]()

    def lcd_ok(self) -> Bool:
        if not self.dual_source or not self.dual_source.value():
            return False
        return self.outlines.queues_fills()

    def note_dual_source(mut self, yes: Bool):
        self.dual_source = Optional[Bool](yes)

    def note_outlines(mut self, support: OutlineSupport):
        if support != OutlineSupport.MasksOnly:
            self.outlines = support


def install_raster_type_hooks():
    """No global callback registry is needed for explicit `RasterSupportState` values.
    """
    pass


def note_dual_source(mut state: RasterSupportState, yes: Bool):
    state.note_dual_source(yes)


def with_dual_source_for_test(
    state: RasterSupportState, yes: Bool
) -> RasterSupportState:
    """Returns an isolated test state with the requested dual-source capability.
    """
    var isolated = state.copy()
    isolated.note_dual_source(yes)
    return isolated^


def lcd_ok(outlines: OutlineSupport, dual_source: Optional[Bool]) -> Bool:
    """Whether outline masks can be batched and the renderer can blend LCD channels.
    """
    if not dual_source or not dual_source.value():
        return False
    return outlines.queues_fills()


def note_outlines(mut state: RasterSupportState, support: OutlineSupport):
    state.note_outlines(support)
