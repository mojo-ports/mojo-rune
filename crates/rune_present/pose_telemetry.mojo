# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/pose/telemetry.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Exact rejection reasons and separate 16-byte content vs bounded scroll-chrome payload telemetry
for the GPU pose-only retained scroll fast path.

Deviations: the `[u64; N]` counter arrays are `List[Int]` (u64 counters held in `Int`, saturating at
Int.max instead of u64::MAX); `ALL` is `all()` returning a list; `as_str` returns `String`;
`checked_delta_since` returns `Optional[PoseTelemetry]`; enum discriminant is `idx()`.
"""
from rune_core.pacing_time import saturating_add

enum PoseRejectReason(Copyable, ImplicitlyCopyable, Equatable):
    case NoArmedLayer
    case MultipleRetainedLayers
    case NonDirectCompositing
    case OutsidePaintedCoverage
    case AmbiguousOuterClip
    case FractionalOuterClip
    case EnclosingLayer
    case InnerLayersOrEffects
    case ResourceBudgetExceeded
    case UnrelatedDirtyOrCommit
    case ScrollChainHandoff
    case UnsupportedSubtree
    case GenerationMismatch
    case ViewportOrDpiChanged
    case AtlasOrBindingChanged
    case CompositorOrEffectPass
    case PostCompositeOverlay
    case SurfaceOrDeviceLost
    case SubmitFailed
    case EmptyOrClippedOut
    case DragOrResizeActive
    case WheelHandlerOrModifier

    comptime COUNT: Int = 22

    def idx(self) -> Int:
        match self:
            case PoseRejectReason.NoArmedLayer:
                return 0
            case PoseRejectReason.MultipleRetainedLayers:
                return 1
            case PoseRejectReason.NonDirectCompositing:
                return 2
            case PoseRejectReason.OutsidePaintedCoverage:
                return 3
            case PoseRejectReason.AmbiguousOuterClip:
                return 4
            case PoseRejectReason.FractionalOuterClip:
                return 5
            case PoseRejectReason.EnclosingLayer:
                return 6
            case PoseRejectReason.InnerLayersOrEffects:
                return 7
            case PoseRejectReason.ResourceBudgetExceeded:
                return 8
            case PoseRejectReason.UnrelatedDirtyOrCommit:
                return 9
            case PoseRejectReason.ScrollChainHandoff:
                return 10
            case PoseRejectReason.UnsupportedSubtree:
                return 11
            case PoseRejectReason.GenerationMismatch:
                return 12
            case PoseRejectReason.ViewportOrDpiChanged:
                return 13
            case PoseRejectReason.AtlasOrBindingChanged:
                return 14
            case PoseRejectReason.CompositorOrEffectPass:
                return 15
            case PoseRejectReason.PostCompositeOverlay:
                return 16
            case PoseRejectReason.SurfaceOrDeviceLost:
                return 17
            case PoseRejectReason.SubmitFailed:
                return 18
            case PoseRejectReason.EmptyOrClippedOut:
                return 19
            case PoseRejectReason.DragOrResizeActive:
                return 20
            case PoseRejectReason.WheelHandlerOrModifier:
                return 21

    def as_str(self) -> String:
        match self:
            case PoseRejectReason.NoArmedLayer:
                return "no_armed_layer"
            case PoseRejectReason.MultipleRetainedLayers:
                return "multiple_retained_layers"
            case PoseRejectReason.NonDirectCompositing:
                return "non_direct_compositing"
            case PoseRejectReason.OutsidePaintedCoverage:
                return "outside_painted_coverage"
            case PoseRejectReason.AmbiguousOuterClip:
                return "ambiguous_outer_clip"
            case PoseRejectReason.FractionalOuterClip:
                return "fractional_outer_clip"
            case PoseRejectReason.EnclosingLayer:
                return "enclosing_layer"
            case PoseRejectReason.InnerLayersOrEffects:
                return "inner_layers_or_effects"
            case PoseRejectReason.ResourceBudgetExceeded:
                return "resource_budget_exceeded"
            case PoseRejectReason.UnrelatedDirtyOrCommit:
                return "unrelated_dirty_or_commit"
            case PoseRejectReason.ScrollChainHandoff:
                return "scroll_chain_handoff"
            case PoseRejectReason.UnsupportedSubtree:
                return "unsupported_subtree"
            case PoseRejectReason.GenerationMismatch:
                return "generation_mismatch"
            case PoseRejectReason.ViewportOrDpiChanged:
                return "viewport_or_dpi_changed"
            case PoseRejectReason.AtlasOrBindingChanged:
                return "atlas_or_binding_changed"
            case PoseRejectReason.CompositorOrEffectPass:
                return "compositor_or_effect_pass"
            case PoseRejectReason.PostCompositeOverlay:
                return "post_composite_overlay"
            case PoseRejectReason.SurfaceOrDeviceLost:
                return "surface_or_device_lost"
            case PoseRejectReason.SubmitFailed:
                return "submit_failed"
            case PoseRejectReason.EmptyOrClippedOut:
                return "empty_or_clipped_out"
            case PoseRejectReason.DragOrResizeActive:
                return "drag_or_resize_active"
            case PoseRejectReason.WheelHandlerOrModifier:
                return "wheel_handler_or_modifier"

    @staticmethod
    def all() -> List[PoseRejectReason]:
        var v = List[PoseRejectReason]()
        v.append(PoseRejectReason.NoArmedLayer)
        v.append(PoseRejectReason.MultipleRetainedLayers)
        v.append(PoseRejectReason.NonDirectCompositing)
        v.append(PoseRejectReason.OutsidePaintedCoverage)
        v.append(PoseRejectReason.AmbiguousOuterClip)
        v.append(PoseRejectReason.FractionalOuterClip)
        v.append(PoseRejectReason.EnclosingLayer)
        v.append(PoseRejectReason.InnerLayersOrEffects)
        v.append(PoseRejectReason.ResourceBudgetExceeded)
        v.append(PoseRejectReason.UnrelatedDirtyOrCommit)
        v.append(PoseRejectReason.ScrollChainHandoff)
        v.append(PoseRejectReason.UnsupportedSubtree)
        v.append(PoseRejectReason.GenerationMismatch)
        v.append(PoseRejectReason.ViewportOrDpiChanged)
        v.append(PoseRejectReason.AtlasOrBindingChanged)
        v.append(PoseRejectReason.CompositorOrEffectPass)
        v.append(PoseRejectReason.PostCompositeOverlay)
        v.append(PoseRejectReason.SurfaceOrDeviceLost)
        v.append(PoseRejectReason.SubmitFailed)
        v.append(PoseRejectReason.EmptyOrClippedOut)
        v.append(PoseRejectReason.DragOrResizeActive)
        v.append(PoseRejectReason.WheelHandlerOrModifier)
        return v^


enum PoseNoArmedReason(Copyable, ImplicitlyCopyable, Equatable):
    case NotCaptured
    case NotScrollable
    case NoDirectSurface
    case NotYetCommitted
    case Invalidated
    case Reconciling
    case Disabled
    case Other

    comptime COUNT: Int = 8

    def idx(self) -> Int:
        match self:
            case PoseNoArmedReason.NotCaptured:
                return 0
            case PoseNoArmedReason.NotScrollable:
                return 1
            case PoseNoArmedReason.NoDirectSurface:
                return 2
            case PoseNoArmedReason.NotYetCommitted:
                return 3
            case PoseNoArmedReason.Invalidated:
                return 4
            case PoseNoArmedReason.Reconciling:
                return 5
            case PoseNoArmedReason.Disabled:
                return 6
            case PoseNoArmedReason.Other:
                return 7

    def as_str(self) -> String:
        match self:
            case PoseNoArmedReason.NotCaptured:
                return "not_captured"
            case PoseNoArmedReason.NotScrollable:
                return "not_scrollable"
            case PoseNoArmedReason.NoDirectSurface:
                return "no_direct_surface"
            case PoseNoArmedReason.NotYetCommitted:
                return "not_yet_committed"
            case PoseNoArmedReason.Invalidated:
                return "invalidated"
            case PoseNoArmedReason.Reconciling:
                return "reconciling"
            case PoseNoArmedReason.Disabled:
                return "disabled"
            case PoseNoArmedReason.Other:
                return "other"

    @staticmethod
    def all() -> List[PoseNoArmedReason]:
        var v = List[PoseNoArmedReason]()
        v.append(PoseNoArmedReason.NotCaptured)
        v.append(PoseNoArmedReason.NotScrollable)
        v.append(PoseNoArmedReason.NoDirectSurface)
        v.append(PoseNoArmedReason.NotYetCommitted)
        v.append(PoseNoArmedReason.Invalidated)
        v.append(PoseNoArmedReason.Reconciling)
        v.append(PoseNoArmedReason.Disabled)
        v.append(PoseNoArmedReason.Other)
        return v^


enum PoseDirtySubreason(Copyable, ImplicitlyCopyable, Equatable):
    case ViewDirty
    case LayoutDirty
    case StyleOrPaintDirty
    case TextOrCaretDirty
    case ImageOrAtlasDirty
    case AnimationActive
    case InputOrFocusDirty
    case HoverOrCursorDirty
    case VirtualWindowShift
    case OverlayOrPopupDirty
    case Other

    comptime COUNT: Int = 11

    def idx(self) -> Int:
        match self:
            case PoseDirtySubreason.ViewDirty:
                return 0
            case PoseDirtySubreason.LayoutDirty:
                return 1
            case PoseDirtySubreason.StyleOrPaintDirty:
                return 2
            case PoseDirtySubreason.TextOrCaretDirty:
                return 3
            case PoseDirtySubreason.ImageOrAtlasDirty:
                return 4
            case PoseDirtySubreason.AnimationActive:
                return 5
            case PoseDirtySubreason.InputOrFocusDirty:
                return 6
            case PoseDirtySubreason.HoverOrCursorDirty:
                return 7
            case PoseDirtySubreason.VirtualWindowShift:
                return 8
            case PoseDirtySubreason.OverlayOrPopupDirty:
                return 9
            case PoseDirtySubreason.Other:
                return 10

    def as_str(self) -> String:
        match self:
            case PoseDirtySubreason.ViewDirty:
                return "view_dirty"
            case PoseDirtySubreason.LayoutDirty:
                return "layout_dirty"
            case PoseDirtySubreason.StyleOrPaintDirty:
                return "style_or_paint_dirty"
            case PoseDirtySubreason.TextOrCaretDirty:
                return "text_or_caret_dirty"
            case PoseDirtySubreason.ImageOrAtlasDirty:
                return "image_or_atlas_dirty"
            case PoseDirtySubreason.AnimationActive:
                return "animation_active"
            case PoseDirtySubreason.InputOrFocusDirty:
                return "input_or_focus_dirty"
            case PoseDirtySubreason.HoverOrCursorDirty:
                return "hover_or_cursor_dirty"
            case PoseDirtySubreason.VirtualWindowShift:
                return "virtual_window_shift"
            case PoseDirtySubreason.OverlayOrPopupDirty:
                return "overlay_or_popup_dirty"
            case PoseDirtySubreason.Other:
                return "other"

    @staticmethod
    def all() -> List[PoseDirtySubreason]:
        var v = List[PoseDirtySubreason]()
        v.append(PoseDirtySubreason.ViewDirty)
        v.append(PoseDirtySubreason.LayoutDirty)
        v.append(PoseDirtySubreason.StyleOrPaintDirty)
        v.append(PoseDirtySubreason.TextOrCaretDirty)
        v.append(PoseDirtySubreason.ImageOrAtlasDirty)
        v.append(PoseDirtySubreason.AnimationActive)
        v.append(PoseDirtySubreason.InputOrFocusDirty)
        v.append(PoseDirtySubreason.HoverOrCursorDirty)
        v.append(PoseDirtySubreason.VirtualWindowShift)
        v.append(PoseDirtySubreason.OverlayOrPopupDirty)
        v.append(PoseDirtySubreason.Other)
        return v^


def _zeros(n: Int) -> List[Int]:
    var v = List[Int]()
    for _ in range(n):
        v.append(0)
    return v^


struct PoseTelemetry(Copyable):
    var wheel_frames_total: Int
    var pose_only_frames: Int
    var pose_only_16b_writes: Int
    var pose_only_bytes_written: Int
    var pose_chrome_frames: Int
    var pose_chrome_quad_writes: Int
    var pose_chrome_bytes_written: Int
    var rejected_total: Int
    var rejections: List[Int]
    var no_armed_subreasons: List[Int]
    var dirty_subreasons: List[Int]
    var blocking_anim_sources_mask: Int
    var arms_committed: Int
    var zero_yield_suppressions: Int

    def __init__(out self):
        self.wheel_frames_total = 0
        self.pose_only_frames = 0
        self.pose_only_16b_writes = 0
        self.pose_only_bytes_written = 0
        self.pose_chrome_frames = 0
        self.pose_chrome_quad_writes = 0
        self.pose_chrome_bytes_written = 0
        self.rejected_total = 0
        self.rejections = _zeros(PoseRejectReason.COUNT)
        self.no_armed_subreasons = _zeros(PoseNoArmedReason.COUNT)
        self.dirty_subreasons = _zeros(PoseDirtySubreason.COUNT)
        self.blocking_anim_sources_mask = 0
        self.arms_committed = 0
        self.zero_yield_suppressions = 0

    def record_wheel_frame(mut self):
        self.wheel_frames_total = saturating_add(self.wheel_frames_total, 1)

    def total_pose_payload_bytes(self) -> Int:
        return saturating_add(self.pose_only_bytes_written, self.pose_chrome_bytes_written)

    def record_rejected(mut self, reason: PoseRejectReason):
        self.rejected_total = saturating_add(self.rejected_total, 1)
        var i = reason.idx()
        self.rejections[i] = saturating_add(self.rejections[i], 1)

    def record_no_armed_subreason(mut self, reason: PoseNoArmedReason):
        var i = reason.idx()
        self.no_armed_subreasons[i] = saturating_add(self.no_armed_subreasons[i], 1)

    def record_dirty_subreason(mut self, reason: PoseDirtySubreason):
        var i = reason.idx()
        self.dirty_subreasons[i] = saturating_add(self.dirty_subreasons[i], 1)

    def record_blocking_anim_sources(mut self, mask: Int):
        self.blocking_anim_sources_mask = self.blocking_anim_sources_mask | (mask & 0xFFFF)

    def record_arm_committed(mut self):
        self.arms_committed = saturating_add(self.arms_committed, 1)

    def record_zero_yield_suppression(mut self):
        self.zero_yield_suppressions = saturating_add(self.zero_yield_suppressions, 1)

    def merge_subcounters(mut self, other: PoseTelemetry):
        self.arms_committed = saturating_add(self.arms_committed, other.arms_committed)
        self.zero_yield_suppressions = saturating_add(self.zero_yield_suppressions, other.zero_yield_suppressions)
        self.blocking_anim_sources_mask = self.blocking_anim_sources_mask | other.blocking_anim_sources_mask
        for i in range(PoseNoArmedReason.COUNT):
            self.no_armed_subreasons[i] = saturating_add(self.no_armed_subreasons[i], other.no_armed_subreasons[i])
        for i in range(PoseDirtySubreason.COUNT):
            self.dirty_subreasons[i] = saturating_add(self.dirty_subreasons[i], other.dirty_subreasons[i])

    def rejection_count(self, reason: PoseRejectReason) -> Int:
        return self.rejections[reason.idx()]

    def no_armed_subreason_count(self, reason: PoseNoArmedReason) -> Int:
        return self.no_armed_subreasons[reason.idx()]

    def dirty_subreason_count(self, reason: PoseDirtySubreason) -> Int:
        return self.dirty_subreasons[reason.idx()]

    def admission_rate(self) -> Float64:
        var total = saturating_add(self.pose_only_frames, self.rejected_total)
        if total == 0:
            return 0.0
        return Float64(self.pose_only_frames) / Float64(total)

    def is_monotonic_from(self, prev: PoseTelemetry) -> Bool:
        if (
            self.wheel_frames_total < prev.wheel_frames_total
            or self.pose_only_frames < prev.pose_only_frames
            or self.pose_only_16b_writes < prev.pose_only_16b_writes
            or self.pose_only_bytes_written < prev.pose_only_bytes_written
            or self.pose_chrome_frames < prev.pose_chrome_frames
            or self.pose_chrome_quad_writes < prev.pose_chrome_quad_writes
            or self.pose_chrome_bytes_written < prev.pose_chrome_bytes_written
            or self.rejected_total < prev.rejected_total
            or self.arms_committed < prev.arms_committed
            or self.zero_yield_suppressions < prev.zero_yield_suppressions
        ):
            return False
        for i in range(PoseRejectReason.COUNT):
            if self.rejections[i] < prev.rejections[i]:
                return False
        for i in range(PoseNoArmedReason.COUNT):
            if self.no_armed_subreasons[i] < prev.no_armed_subreasons[i]:
                return False
        for i in range(PoseDirtySubreason.COUNT):
            if self.dirty_subreasons[i] < prev.dirty_subreasons[i]:
                return False
        return True

    def checked_delta_since(self, baseline: PoseTelemetry) -> Optional[PoseTelemetry]:
        if not self.is_monotonic_from(baseline):
            return Optional[PoseTelemetry]()
        var d = PoseTelemetry()
        d.wheel_frames_total = self.wheel_frames_total - baseline.wheel_frames_total
        d.pose_only_frames = self.pose_only_frames - baseline.pose_only_frames
        d.pose_only_16b_writes = self.pose_only_16b_writes - baseline.pose_only_16b_writes
        d.pose_only_bytes_written = self.pose_only_bytes_written - baseline.pose_only_bytes_written
        d.pose_chrome_frames = self.pose_chrome_frames - baseline.pose_chrome_frames
        d.pose_chrome_quad_writes = self.pose_chrome_quad_writes - baseline.pose_chrome_quad_writes
        d.pose_chrome_bytes_written = self.pose_chrome_bytes_written - baseline.pose_chrome_bytes_written
        d.rejected_total = self.rejected_total - baseline.rejected_total
        for i in range(PoseRejectReason.COUNT):
            d.rejections[i] = self.rejections[i] - baseline.rejections[i]
        for i in range(PoseNoArmedReason.COUNT):
            d.no_armed_subreasons[i] = self.no_armed_subreasons[i] - baseline.no_armed_subreasons[i]
        for i in range(PoseDirtySubreason.COUNT):
            d.dirty_subreasons[i] = self.dirty_subreasons[i] - baseline.dirty_subreasons[i]
        d.blocking_anim_sources_mask = self.blocking_anim_sources_mask
        d.arms_committed = self.arms_committed - baseline.arms_committed
        d.zero_yield_suppressions = self.zero_yield_suppressions - baseline.zero_yield_suppressions
        return Optional[PoseTelemetry](d^)
