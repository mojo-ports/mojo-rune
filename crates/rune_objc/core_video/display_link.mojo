# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/core_video/display_link.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `core_video/display_link.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from std.sys.info import size_of
from rune_objc.cf.mod import (CfStatusResult)
from rune_objc.core_video.sys import (CVDisplayLinkCreateWithActiveCGDisplays, CVDisplayLinkCreateWithCGDisplay, CVDisplayLinkCreateWithCGDisplays, CVDisplayLinkGetActualOutputVideoRefreshPeriod, CVDisplayLinkGetCurrentCGDisplay, CVDisplayLinkGetCurrentTime, CVDisplayLinkGetNominalOutputVideoRefreshPeriod, CVDisplayLinkGetOutputVideoLatency, CVDisplayLinkGetTypeID, CVDisplayLinkIsRunning, CVDisplayLinkSetCurrentCGDisplay, CVDisplayLinkSetOutputCallback, CVDisplayLinkStart, CVDisplayLinkStop, CVDisplayLinkTranslateTime)
from rune_objc.core_video.types import (CVReturn, CVTime, CVTimeStamp)
from rune_objc.runtime.mod import (RefType, addr_of, box_value, calloc, free, peek)


@fieldwise_init
struct CVDisplayLink(RefType):
    """Upstream `CVDisplayLink`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def cf_type_id() -> UInt:
        return CVDisplayLinkGetTypeID()

    @staticmethod
    def create_with_active_cg_displays() -> CfStatusResult[CVDisplayLink]:
        var raw = 0
        var status = CVDisplayLinkCreateWithActiveCGDisplays(addr_of(raw))
        return CfStatusResult[CVDisplayLink].of(status, raw)

    @staticmethod
    def create_with_cg_display(display_id: UInt32) -> CfStatusResult[CVDisplayLink]:
        var raw = 0
        var status = CVDisplayLinkCreateWithCGDisplay(display_id, addr_of(raw))
        return CfStatusResult[CVDisplayLink].of(status, raw)

    @staticmethod
    def create_with_cg_displays(displays: List[UInt32]) -> CfStatusResult[CVDisplayLink]:
        var p = Int(displays.unsafe_ptr()) if len(displays) else 0
        var raw = 0
        var status = CVDisplayLinkCreateWithCGDisplays(p, len(displays), addr_of(raw))
        return CfStatusResult[CVDisplayLink].of(status, raw)

    def set_current_cg_display(self, display_id: UInt32) -> Int32:
        return CVDisplayLinkSetCurrentCGDisplay(self.ptr, display_id)

    def current_cg_display(self) -> UInt32:
        return CVDisplayLinkGetCurrentCGDisplay(self.ptr)

    def set_output_callback(self, callback: Int, user_info: Int) -> Int32:
        return CVDisplayLinkSetOutputCallback(self.ptr, callback, user_info)

    def start(self) -> Int32:
        return CVDisplayLinkStart(self.ptr)

    def stop(self) -> Int32:
        return CVDisplayLinkStop(self.ptr)

    def is_running(self) -> Bool:
        return CVDisplayLinkIsRunning(self.ptr) != 0

    def nominal_output_video_refresh_period(self) -> CVTime:
        return CVDisplayLinkGetNominalOutputVideoRefreshPeriod(self.ptr)

    def output_video_latency(self) -> CVTime:
        return CVDisplayLinkGetOutputVideoLatency(self.ptr)

    def actual_output_video_refresh_period(self) -> Float64:
        return CVDisplayLinkGetActualOutputVideoRefreshPeriod(self.ptr)

    def current_time(self) -> Tuple[CVReturn, CVTimeStamp]:
        """Deviation: `(status, stamp)`; the stamp is meaningful when status is `kCVReturnSuccess`."""
        var p = calloc(1, size_of[CVTimeStamp]())
        var status = CVDisplayLinkGetCurrentTime(self.ptr, p)
        var out = peek[CVTimeStamp](p)
        free(p)
        return (status, out)

    def translate_time(self, in_time: CVTimeStamp, mut out_time: CVTimeStamp) -> CVReturn:
        var pin = box_value(in_time)
        var pout = box_value(out_time)
        var status = CVDisplayLinkTranslateTime(self.ptr, pin, pout)
        out_time = peek[CVTimeStamp](pout)
        free(pin)
        free(pout)
        return status

