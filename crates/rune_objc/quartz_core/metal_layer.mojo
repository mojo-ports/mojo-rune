# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/quartz_core/metal_layer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `quartz_core/metal_layer.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.cf.mod import (CfRef)
from rune_objc.cf.string import (NSString)
from rune_objc.cf.values import (CFArray, CFDictionary)
from rune_objc.core_graphics.wrappers import (CGColor, CGColorSpace)
from rune_objc.macros import (borrowed, maybe_borrowed, objc_new, responds_to)
from rune_objc.metal.device import (MTLDevice)
from rune_objc.metal.formats import (MTLPixelFormat)
from rune_objc.metal.resources import (MTLTexture)
from rune_objc.quartz_core.animation import (CAEDRMetadata)
from rune_objc.quartz_core.layer import (CALayer)
from rune_objc.quartz_core.sys import (CAAutoresizingMask, CACornerMask)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (AnyObject, CGPoint, CGRect, CGSize, ObjcObject)


@fieldwise_init
struct CAMetalLayer(ObjcObject):
    """Upstream `CAMetalLayer` (derefs to `CALayer`: use `x.view[CALayer]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new() -> Retained[CAMetalLayer]:
        return objc_new[CAMetalLayer]("CAMetalLayer")

    def device(self) -> Optional[Retained[MTLDevice]]:
        return maybe_borrowed[MTLDevice](send[Int](self.ptr, "device"))

    def set_device(self, device: Int):
        send_v(self.ptr, "setDevice:", device)

    def preferred_device(self) -> Optional[Retained[MTLDevice]]:
        return maybe_borrowed[MTLDevice](send[Int](self.ptr, "preferredDevice"))

    def pixel_format(self) -> MTLPixelFormat:
        return send[MTLPixelFormat](self.ptr, "pixelFormat")

    def set_pixel_format(self, format: MTLPixelFormat):
        send_v(self.ptr, "setPixelFormat:", format)

    def framebuffer_only(self) -> Bool:
        return send[Bool](self.ptr, "framebufferOnly")

    def set_framebuffer_only(self, flag: Bool):
        send_v(self.ptr, "setFramebufferOnly:", flag)

    def drawable_size(self) -> CGSize:
        return send[CGSize](self.ptr, "drawableSize")

    def set_drawable_size(self, size: CGSize):
        send_v(self.ptr, "setDrawableSize:", size)

    def next_drawable(self) -> Optional[Retained[CAMetalDrawable]]:
        return maybe_borrowed[CAMetalDrawable](send[Int](self.ptr, "nextDrawable"))

    def maximum_drawable_count(self) -> UInt:
        return send[UInt](self.ptr, "maximumDrawableCount")

    def set_maximum_drawable_count(self, count: UInt):
        send_v(self.ptr, "setMaximumDrawableCount:", count)

    def presents_with_transaction(self) -> Bool:
        return send[Bool](self.ptr, "presentsWithTransaction")

    def set_presents_with_transaction(self, flag: Bool):
        send_v(self.ptr, "setPresentsWithTransaction:", flag)

    def colorspace(self) -> Optional[CfRef[CGColorSpace]]:
        return CfRef[CGColorSpace].from_get_rule(send[Int](self.ptr, "colorspace"))

    def set_colorspace(self, space: Int):
        send_v(self.ptr, "setColorspace:", space)

    def wants_extended_dynamic_range_content(self) -> Bool:
        if not responds_to(self.ptr, "wantsExtendedDynamicRangeContent"):
            return False
        return send[Bool](self.ptr, "wantsExtendedDynamicRangeContent")

    def set_wants_extended_dynamic_range_content(self, flag: Bool):
        if not responds_to(self.ptr, "setWantsExtendedDynamicRangeContent:"):
            return
        send_v(self.ptr, "setWantsExtendedDynamicRangeContent:", flag)

    def edr_metadata(self) -> Optional[Retained[CAEDRMetadata]]:
        if not responds_to(self.ptr, "EDRMetadata"):
            return None
        return maybe_borrowed[CAEDRMetadata](send[Int](self.ptr, "EDRMetadata"))

    def set_edr_metadata(self, metadata: Int):
        if not responds_to(self.ptr, "setEDRMetadata:"):
            return
        send_v(self.ptr, "setEDRMetadata:", metadata)

    def display_sync_enabled(self) -> Bool:
        return send[Bool](self.ptr, "displaySyncEnabled")

    def set_display_sync_enabled(self, enabled: Bool):
        send_v(self.ptr, "setDisplaySyncEnabled:", enabled)

    def allows_next_drawable_timeout(self) -> Bool:
        return send[Bool](self.ptr, "allowsNextDrawableTimeout")

    def set_allows_next_drawable_timeout(self, allowed: Bool):
        send_v(self.ptr, "setAllowsNextDrawableTimeout:", allowed)

    def bounds(self) -> CGRect:
        """Forwarded to `CALayer` (upstream `Deref`)."""
        return self.view[CALayer]().bounds()

    def set_bounds(self, bounds: CGRect):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().set_bounds(bounds)

    def frame(self) -> CGRect:
        """Forwarded to `CALayer` (upstream `Deref`)."""
        return self.view[CALayer]().frame()

    def set_frame(self, frame: CGRect):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().set_frame(frame)

    def position(self) -> CGPoint:
        """Forwarded to `CALayer` (upstream `Deref`)."""
        return self.view[CALayer]().position()

    def set_position(self, position: CGPoint):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().set_position(position)

    def z_position(self) -> Float64:
        """Forwarded to `CALayer` (upstream `Deref`)."""
        return self.view[CALayer]().z_position()

    def set_z_position(self, z_position: Float64):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().set_z_position(z_position)

    def is_hidden(self) -> Bool:
        """Forwarded to `CALayer` (upstream `Deref`)."""
        return self.view[CALayer]().is_hidden()

    def set_hidden(self, hidden: Bool):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().set_hidden(hidden)

    def is_geometry_flipped(self) -> Bool:
        """Forwarded to `CALayer` (upstream `Deref`)."""
        return self.view[CALayer]().is_geometry_flipped()

    def set_geometry_flipped(self, flipped: Bool):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().set_geometry_flipped(flipped)

    def is_opaque(self) -> Bool:
        """Forwarded to `CALayer` (upstream `Deref`)."""
        return self.view[CALayer]().is_opaque()

    def set_opaque(self, opaque: Bool):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().set_opaque(opaque)

    def contents_scale(self) -> Float64:
        """Forwarded to `CALayer` (upstream `Deref`)."""
        return self.view[CALayer]().contents_scale()

    def set_contents_scale(self, scale: Float64):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().set_contents_scale(scale)

    def contents_gravity(self) -> Optional[NSString]:
        """Forwarded to `CALayer` (upstream `Deref`)."""
        return self.view[CALayer]().contents_gravity()

    def set_contents_gravity(self, gravity: Int):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().set_contents_gravity(gravity)

    def contents(self) -> Optional[Retained[AnyObject]]:
        """Forwarded to `CALayer` (upstream `Deref`)."""
        return self.view[CALayer]().contents()

    def set_contents(self, contents: Int):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().set_contents(contents)

    def set_needs_display_on_bounds_change(self, flag: Bool):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().set_needs_display_on_bounds_change(flag)

    def masks_to_bounds(self) -> Bool:
        """Forwarded to `CALayer` (upstream `Deref`)."""
        return self.view[CALayer]().masks_to_bounds()

    def set_masks_to_bounds(self, flag: Bool):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().set_masks_to_bounds(flag)

    def corner_radius(self) -> Float64:
        """Forwarded to `CALayer` (upstream `Deref`)."""
        return self.view[CALayer]().corner_radius()

    def set_corner_radius(self, radius: Float64):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().set_corner_radius(radius)

    def set_masked_corners(self, mask: CACornerMask):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().set_masked_corners(mask)

    def set_corner_curve(self, curve: Int):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().set_corner_curve(curve)

    def opacity(self) -> Float32:
        """Forwarded to `CALayer` (upstream `Deref`)."""
        return self.view[CALayer]().opacity()

    def set_opacity(self, opacity: Float32):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().set_opacity(opacity)

    def set_autoresizing_mask(self, mask: CAAutoresizingMask):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().set_autoresizing_mask(mask)

    def background_color(self) -> Optional[CfRef[CGColor]]:
        """Forwarded to `CALayer` (upstream `Deref`)."""
        return self.view[CALayer]().background_color()

    def set_background_color(self, color: Int):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().set_background_color(color)

    def superlayer(self) -> Optional[Retained[CALayer]]:
        """Forwarded to `CALayer` (upstream `Deref`)."""
        return self.view[CALayer]().superlayer()

    def sublayers(self) -> Optional[CfRef[CFArray]]:
        """Forwarded to `CALayer` (upstream `Deref`)."""
        return self.view[CALayer]().sublayers()

    def add_sublayer(self, layer: CALayer):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().add_sublayer(layer)

    def insert_sublayer_at_index(self, layer: CALayer, index: UInt32):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().insert_sublayer_at_index(layer, index)

    def insert_sublayer_below(self, layer: CALayer, sibling: Int):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().insert_sublayer_below(layer, sibling)

    def insert_sublayer_above(self, layer: CALayer, sibling: Int):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().insert_sublayer_above(layer, sibling)

    def remove_from_superlayer(self):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().remove_from_superlayer()

    def mask(self) -> Optional[Retained[CALayer]]:
        """Forwarded to `CALayer` (upstream `Deref`)."""
        return self.view[CALayer]().mask()

    def set_mask(self, mask: Int):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().set_mask(mask)

    def delegate(self) -> Optional[Retained[AnyObject]]:
        """Forwarded to `CALayer` (upstream `Deref`)."""
        return self.view[CALayer]().delegate()

    def set_delegate(self, delegate: Int):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().set_delegate(delegate)

    def actions(self) -> Optional[CfRef[CFDictionary]]:
        """Forwarded to `CALayer` (upstream `Deref`)."""
        return self.view[CALayer]().actions()

    def set_actions(self, actions: Int):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().set_actions(actions)

    def add_animation(self, animation: Int, key: Optional[NSString]):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().add_animation(animation, key)

    def remove_animation_for_key(self, key: NSString):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().remove_animation_for_key(key)

    def remove_all_animations(self):
        """Forwarded to `CALayer` (upstream `Deref`)."""
        self.view[CALayer]().remove_all_animations()

    def animation_for_key(self, key: NSString) -> Optional[Retained[AnyObject]]:
        """Forwarded to `CALayer` (upstream `Deref`)."""
        return self.view[CALayer]().animation_for_key(key)

    def convert_rect_to_layer(self, rect: CGRect, layer: Int) -> CGRect:
        """Forwarded to `CALayer` (upstream `Deref`)."""
        return self.view[CALayer]().convert_rect_to_layer(rect, layer)


@fieldwise_init
struct CAMetalDrawable(ObjcObject):
    """Upstream `CAMetalDrawable`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def texture(self) -> Retained[MTLTexture]:
        return borrowed[MTLTexture](send[Int](self.ptr, "texture"), "CAMetalDrawable.texture returned NULL")

    def layer(self) -> Retained[CAMetalLayer]:
        return borrowed[CAMetalLayer](send[Int](self.ptr, "layer"), "CAMetalDrawable.layer returned NULL")

