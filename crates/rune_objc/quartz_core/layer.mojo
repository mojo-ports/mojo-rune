# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/quartz_core/layer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `quartz_core/layer.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.cf.mod import (CfRef)
from rune_objc.cf.string import (NSString)
from rune_objc.cf.values import (CFArray, CFDictionary)
from rune_objc.core_graphics.wrappers import (CGColor)
from rune_objc.macros import (maybe_borrowed, maybe_ns_str, objc_new, opt_ns_str)
from rune_objc.quartz_core.sys import (CAAutoresizingMask, CACornerMask)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (AnyObject, CGPoint, CGRect, ObjcObject)


@fieldwise_init
struct CALayer(ObjcObject):
    """Upstream `CALayer`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new() -> Retained[CALayer]:
        return objc_new[CALayer]("CALayer")

    def bounds(self) -> CGRect:
        return send[CGRect](self.ptr, "bounds")

    def set_bounds(self, bounds: CGRect):
        send_v(self.ptr, "setBounds:", bounds)

    def frame(self) -> CGRect:
        return send[CGRect](self.ptr, "frame")

    def set_frame(self, frame: CGRect):
        send_v(self.ptr, "setFrame:", frame)

    def position(self) -> CGPoint:
        return send[CGPoint](self.ptr, "position")

    def set_position(self, position: CGPoint):
        send_v(self.ptr, "setPosition:", position)

    def z_position(self) -> Float64:
        return send[Float64](self.ptr, "zPosition")

    def set_z_position(self, z_position: Float64):
        send_v(self.ptr, "setZPosition:", z_position)

    def is_hidden(self) -> Bool:
        return send[Bool](self.ptr, "isHidden")

    def set_hidden(self, hidden: Bool):
        send_v(self.ptr, "setHidden:", hidden)

    def is_geometry_flipped(self) -> Bool:
        return send[Bool](self.ptr, "isGeometryFlipped")

    def set_geometry_flipped(self, flipped: Bool):
        send_v(self.ptr, "setGeometryFlipped:", flipped)

    def is_opaque(self) -> Bool:
        return send[Bool](self.ptr, "isOpaque")

    def set_opaque(self, opaque: Bool):
        send_v(self.ptr, "setOpaque:", opaque)

    def contents_scale(self) -> Float64:
        return send[Float64](self.ptr, "contentsScale")

    def set_contents_scale(self, scale: Float64):
        send_v(self.ptr, "setContentsScale:", scale)

    def contents_gravity(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "contentsGravity"))

    def set_contents_gravity(self, gravity: Int):
        send_v(self.ptr, "setContentsGravity:", gravity)

    def contents(self) -> Optional[Retained[AnyObject]]:
        return maybe_borrowed[AnyObject](send[Int](self.ptr, "contents"))

    def set_contents(self, contents: Int):
        send_v(self.ptr, "setContents:", contents)

    def set_needs_display_on_bounds_change(self, flag: Bool):
        send_v(self.ptr, "setNeedsDisplayOnBoundsChange:", flag)

    def masks_to_bounds(self) -> Bool:
        return send[Bool](self.ptr, "masksToBounds")

    def set_masks_to_bounds(self, flag: Bool):
        send_v(self.ptr, "setMasksToBounds:", flag)

    def corner_radius(self) -> Float64:
        return send[Float64](self.ptr, "cornerRadius")

    def set_corner_radius(self, radius: Float64):
        send_v(self.ptr, "setCornerRadius:", radius)

    def set_masked_corners(self, mask: CACornerMask):
        send_v(self.ptr, "setMaskedCorners:", mask)

    def set_corner_curve(self, curve: Int):
        send_v(self.ptr, "setCornerCurve:", curve)

    def opacity(self) -> Float32:
        return send[Float32](self.ptr, "opacity")

    def set_opacity(self, opacity: Float32):
        send_v(self.ptr, "setOpacity:", opacity)

    def set_autoresizing_mask(self, mask: CAAutoresizingMask):
        send_v(self.ptr, "setAutoresizingMask:", mask)

    def background_color(self) -> Optional[CfRef[CGColor]]:
        return CfRef[CGColor].from_get_rule(send[Int](self.ptr, "backgroundColor"))

    def set_background_color(self, color: Int):
        send_v(self.ptr, "setBackgroundColor:", color)

    def superlayer(self) -> Optional[Retained[CALayer]]:
        return maybe_borrowed[CALayer](send[Int](self.ptr, "superlayer"))

    def sublayers(self) -> Optional[CfRef[CFArray]]:
        return CfRef[CFArray].from_get_rule(send[Int](self.ptr, "sublayers"))

    def add_sublayer(self, layer: CALayer):
        send_v(self.ptr, "addSublayer:", layer.as_ptr())

    def insert_sublayer_at_index(self, layer: CALayer, index: UInt32):
        send_v(self.ptr, "insertSublayer:atIndex:", layer.as_ptr(), index)

    def insert_sublayer_below(self, layer: CALayer, sibling: Int):
        send_v(self.ptr, "insertSublayer:below:", layer.as_ptr(), sibling)

    def insert_sublayer_above(self, layer: CALayer, sibling: Int):
        send_v(self.ptr, "insertSublayer:above:", layer.as_ptr(), sibling)

    def remove_from_superlayer(self):
        send_v(self.ptr, "removeFromSuperlayer")

    def mask(self) -> Optional[Retained[CALayer]]:
        return maybe_borrowed[CALayer](send[Int](self.ptr, "mask"))

    def set_mask(self, mask: Int):
        send_v(self.ptr, "setMask:", mask)

    def delegate(self) -> Optional[Retained[AnyObject]]:
        return maybe_borrowed[AnyObject](send[Int](self.ptr, "delegate"))

    def set_delegate(self, delegate: Int):
        send_v(self.ptr, "setDelegate:", delegate)

    def actions(self) -> Optional[CfRef[CFDictionary]]:
        return CfRef[CFDictionary].from_get_rule(send[Int](self.ptr, "actions"))

    def set_actions(self, actions: Int):
        send_v(self.ptr, "setActions:", actions)

    def add_animation(self, animation: Int, key: Optional[NSString]):
        send_v(self.ptr, "addAnimation:forKey:", animation, opt_ns_str(key))

    def remove_animation_for_key(self, key: NSString):
        send_v(self.ptr, "removeAnimationForKey:", key.as_objc_ptr())

    def remove_all_animations(self):
        send_v(self.ptr, "removeAllAnimations")

    def animation_for_key(self, key: NSString) -> Optional[Retained[AnyObject]]:
        return maybe_borrowed[AnyObject](send[Int](self.ptr, "animationForKey:", key.as_objc_ptr()))

    def convert_rect_to_layer(self, rect: CGRect, layer: Int) -> CGRect:
        return send[CGRect](self.ptr, "convertRect:toLayer:", rect, layer)

