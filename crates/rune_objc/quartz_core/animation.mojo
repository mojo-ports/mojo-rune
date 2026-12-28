# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/quartz_core/animation.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `quartz_core/animation.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.cf.values import (CFData)
from rune_objc.macros import (maybe_borrowed, responds_to)
from rune_objc.quartz_core.sys import (CAFrameRateRange)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (ObjcObject)
from rune_objc.sel import (lookup_class, require_class)


@fieldwise_init
struct CATransaction(ObjcObject):
    """Upstream `CATransaction`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def begin():
        send_v(require_class("CATransaction"), "begin")

    @staticmethod
    def commit():
        send_v(require_class("CATransaction"), "commit")

    @staticmethod
    def flush():
        send_v(require_class("CATransaction"), "flush")

    @staticmethod
    def animation_duration() -> Float64:
        return send[Float64](require_class("CATransaction"), "animationDuration")

    @staticmethod
    def set_animation_duration(duration: Float64):
        send_v(require_class("CATransaction"), "setAnimationDuration:", duration)

    @staticmethod
    def disable_actions() -> Bool:
        return send[Bool](require_class("CATransaction"), "disableActions")

    @staticmethod
    def set_disable_actions(flag: Bool):
        send_v(require_class("CATransaction"), "setDisableActions:", flag)


@fieldwise_init
struct CAEDRMetadata(ObjcObject):
    """Upstream `CAEDRMetadata`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def is_available() -> Bool:
        var cls_opt = lookup_class("CAEDRMetadata")
        if not cls_opt:
            return False
        if not responds_to(cls_opt.value(), "isAvailable"):
            return False
        return send[Bool](cls_opt.value(), "isAvailable")

    @staticmethod
    def hdr10_with_min_max(min_luminance: Float32, max_luminance: Float32, optical_output_scale: Float32) -> Optional[Retained[CAEDRMetadata]]:
        var cls_opt = lookup_class("CAEDRMetadata")
        if not cls_opt:
            return None
        if not responds_to(cls_opt.value(), "HDR10MetadataWithMinLuminance:maxLuminance:opticalOutputScale:"):
            return None
        return maybe_borrowed[Self](send[Int](cls_opt.value(), "HDR10MetadataWithMinLuminance:maxLuminance:opticalOutputScale:", min_luminance, max_luminance, optical_output_scale))

    @staticmethod
    def hdr10_with_display_info(display_info: Int, content_info: Int, optical_output_scale: Float32) -> Optional[Retained[CAEDRMetadata]]:
        var cls_opt = lookup_class("CAEDRMetadata")
        if not cls_opt:
            return None
        if not responds_to(cls_opt.value(), "HDR10MetadataWithDisplayInfo:contentInfo:opticalOutputScale:"):
            return None
        return maybe_borrowed[Self](send[Int](cls_opt.value(), "HDR10MetadataWithDisplayInfo:contentInfo:opticalOutputScale:", display_info, content_info, optical_output_scale))

    @staticmethod
    def hlg() -> Optional[Retained[CAEDRMetadata]]:
        var cls_opt = lookup_class("CAEDRMetadata")
        if not cls_opt:
            return None
        if not responds_to(cls_opt.value(), "HLGMetadata"):
            return None
        return maybe_borrowed[Self](send[Int](cls_opt.value(), "HLGMetadata"))

    @staticmethod
    def hlg_with_ambient_viewing_environment(data: CFData) -> Optional[Retained[CAEDRMetadata]]:
        var cls_opt = lookup_class("CAEDRMetadata")
        if not cls_opt:
            return None
        if not responds_to(cls_opt.value(), "HLGMetadataWithAmbientViewingEnvironment:"):
            return None
        return maybe_borrowed[Self](send[Int](cls_opt.value(), "HLGMetadataWithAmbientViewingEnvironment:", data.as_ptr()))


@fieldwise_init
struct CADisplayLink(ObjcObject):
    """Upstream `CADisplayLink`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_target_selector(target: Int, selector: Int) -> Optional[Retained[CADisplayLink]]:
        var cls_opt = lookup_class("CADisplayLink")
        if not cls_opt:
            return None
        return maybe_borrowed[Self](send[Int](cls_opt.value(), "displayLinkWithTarget:selector:", target, selector))

    def add_to_run_loop(self, run_loop: Int, mode: Int):
        send_v(self.ptr, "addToRunLoop:forMode:", run_loop, mode)

    def remove_from_run_loop(self, run_loop: Int, mode: Int):
        send_v(self.ptr, "removeFromRunLoop:forMode:", run_loop, mode)

    def invalidate(self):
        send_v(self.ptr, "invalidate")

    def timestamp(self) -> Float64:
        return send[Float64](self.ptr, "timestamp")

    def duration(self) -> Float64:
        return send[Float64](self.ptr, "duration")

    def target_timestamp(self) -> Float64:
        return send[Float64](self.ptr, "targetTimestamp")

    def is_paused(self) -> Bool:
        return send[Bool](self.ptr, "isPaused")

    def set_paused(self, paused: Bool):
        send_v(self.ptr, "setPaused:", paused)

    def set_preferred_frame_rate_range(self, range: CAFrameRateRange):
        send_v(self.ptr, "setPreferredFrameRateRange:", range)

    def preferred_frame_rate_range(self) -> CAFrameRateRange:
        return send[CAFrameRateRange](self.ptr, "preferredFrameRateRange")

    def set_preferred_frames_per_second(self, fps: Int):
        send_v(self.ptr, "setPreferredFramesPerSecond:", fps)


def class_responds(cls: Int, selector: Int) -> Bool:
    """`+[cls respondsToSelector:]` (queries the metaclass)."""
    return send[Bool](cls, "respondsToSelector:", selector)

