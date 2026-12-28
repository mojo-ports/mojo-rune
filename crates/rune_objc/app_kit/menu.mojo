# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/app_kit/menu.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `app_kit/menu.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.app_kit.flags import (NSEventModifierFlags)
from rune_objc.app_kit.sys import (NSStatusBarButton)
from rune_objc.cf.string import (NSString)
from rune_objc.foundation.collections import (NSArray)
from rune_objc.macros import (alloc, borrowed, maybe_borrowed, ns_str, opt_ns_str, owned)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (AnyObject, NSPoint, ObjcObject)
from rune_objc.sel import (require_class)


@fieldwise_init
struct NSMenu(ObjcObject):
    """Upstream `NSMenu` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new() -> Retained[NSMenu]:
        return owned[Self](send[Int](require_class("NSMenu"), "new"), "+[NSMenu new] returned NULL")

    @staticmethod
    def with_title(title: NSString) -> Retained[NSMenu]:
        return owned[Self](send[Int](alloc("NSMenu"), "initWithTitle:", title.as_objc_ptr()), "NSMenu.initWithTitle: failed")

    def title(self) -> NSString:
        return ns_str(send[Int](self.ptr, "title"), "NSMenu.title returned NULL")

    def set_title(self, title: NSString):
        send_v(self.ptr, "setTitle:", title.as_objc_ptr())

    def set_delegate(self, delegate: Int):
        send_v(self.ptr, "setDelegate:", delegate)

    def set_autoenables_items(self, autoenables: Bool):
        send_v(self.ptr, "setAutoenablesItems:", autoenables)

    def number_of_items(self) -> Int:
        return send[Int](self.ptr, "numberOfItems")

    def item_array(self) -> Retained[NSArray]:
        return borrowed[NSArray](send[Int](self.ptr, "itemArray"), "NSMenu.itemArray returned NULL")

    def item_at_index(self, index: Int) -> Optional[Retained[NSMenuItem]]:
        if index < 0 or index >= self.number_of_items():
            return None
        return maybe_borrowed[NSMenuItem](send[Int](self.ptr, "itemAtIndex:", index))

    def add_item(self, item: NSMenuItem):
        send_v(self.ptr, "addItem:", item.as_ptr())

    def insert_item_at_index(self, item: NSMenuItem, index: Int):
        send_v(self.ptr, "insertItem:atIndex:", item.as_ptr(), index)

    def remove_item(self, item: NSMenuItem):
        send_v(self.ptr, "removeItem:", item.as_ptr())

    def remove_all_items(self):
        send_v(self.ptr, "removeAllItems")

    def pop_up_menu(self, item: Int, location: NSPoint, view: Int) -> Bool:
        return send[Bool](self.ptr, "popUpMenuPositioningItem:atLocation:inView:", item, location, view)

    def cancel_tracking(self):
        send_v(self.ptr, "cancelTracking")

    def cancel_tracking_without_animation(self):
        send_v(self.ptr, "cancelTrackingWithoutAnimation")

    def update(self):
        send_v(self.ptr, "update")


@fieldwise_init
struct NSMenuItem(ObjcObject):
    """Upstream `NSMenuItem` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new() -> Retained[NSMenuItem]:
        return owned[Self](send[Int](require_class("NSMenuItem"), "new"), "+[NSMenuItem new] returned NULL")

    @staticmethod
    def separator_item() -> Retained[NSMenuItem]:
        return borrowed[Self](send[Int](require_class("NSMenuItem"), "separatorItem"), "+[NSMenuItem separatorItem] returned NULL")

    @staticmethod
    def with_title_action_key_equivalent(title: NSString, action: Optional[Int], key_equivalent: NSString) -> Retained[NSMenuItem]:
        return owned[Self](send[Int](alloc("NSMenuItem"), "initWithTitle:action:keyEquivalent:", title.as_objc_ptr(), action, key_equivalent.as_objc_ptr()), "NSMenuItem.initWithTitle:action:keyEquivalent: failed")

    def title(self) -> NSString:
        return ns_str(send[Int](self.ptr, "title"), "NSMenuItem.title returned NULL")

    def set_title(self, title: NSString):
        send_v(self.ptr, "setTitle:", title.as_objc_ptr())

    def set_attributed_title(self, title: Int):
        send_v(self.ptr, "setAttributedTitle:", title)

    def submenu(self) -> Optional[Retained[NSMenu]]:
        return maybe_borrowed[NSMenu](send[Int](self.ptr, "submenu"))

    def set_submenu(self, submenu: Int):
        send_v(self.ptr, "setSubmenu:", submenu)

    def set_enabled(self, enabled: Bool):
        send_v(self.ptr, "setEnabled:", enabled)

    def set_hidden(self, hidden: Bool):
        send_v(self.ptr, "setHidden:", hidden)

    def state(self) -> Int:
        return send[Int](self.ptr, "state")

    def set_state(self, state: Int):
        send_v(self.ptr, "setState:", state)

    def set_target(self, target: Int):
        send_v(self.ptr, "setTarget:", target)

    def set_action(self, action: Optional[Int]):
        send_v(self.ptr, "setAction:", action)

    def tag(self) -> Int:
        return send[Int](self.ptr, "tag")

    def set_tag(self, tag: Int):
        send_v(self.ptr, "setTag:", tag)

    def key_equivalent(self) -> NSString:
        return ns_str(send[Int](self.ptr, "keyEquivalent"), "NSMenuItem.keyEquivalent returned NULL")

    def set_key_equivalent_modifier_mask(self, mask: NSEventModifierFlags):
        send_v(self.ptr, "setKeyEquivalentModifierMask:", mask)

    def set_image(self, image: Int):
        send_v(self.ptr, "setImage:", image)

    def set_tool_tip(self, tip: Optional[NSString]):
        send_v(self.ptr, "setToolTip:", opt_ns_str(tip))

    def represented_object(self) -> Optional[Retained[AnyObject]]:
        return maybe_borrowed[AnyObject](send[Int](self.ptr, "representedObject"))

    def set_represented_object(self, object: Int):
        send_v(self.ptr, "setRepresentedObject:", object)

    def is_separator_item(self) -> Bool:
        return send[Bool](self.ptr, "isSeparatorItem")


@fieldwise_init
struct NSStatusBar(ObjcObject):
    """Upstream `NSStatusBar` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def system_status_bar() -> Retained[NSStatusBar]:
        return borrowed[Self](send[Int](require_class("NSStatusBar"), "systemStatusBar"), "+[NSStatusBar systemStatusBar] returned NULL")

    def status_item_with_length(self, length: Float64) -> Retained[NSStatusItem]:
        return borrowed[NSStatusItem](send[Int](self.ptr, "statusItemWithLength:", length), "NSStatusBar.statusItemWithLength: returned NULL")

    def remove_status_item(self, item: NSStatusItem):
        send_v(self.ptr, "removeStatusItem:", item.as_ptr())


@fieldwise_init
struct NSStatusItem(ObjcObject):
    """Upstream `NSStatusItem` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def button(self) -> Optional[Retained[NSStatusBarButton]]:
        return maybe_borrowed[NSStatusBarButton](send[Int](self.ptr, "button"))

    def set_menu(self, menu: Int):
        send_v(self.ptr, "setMenu:", menu)

    def set_visible(self, visible: Bool):
        send_v(self.ptr, "setVisible:", visible)

