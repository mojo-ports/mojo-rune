# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/foundation/notifications.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`NSNotification`, `NSNotificationCenter`, `NSOperationQueue`.

Blocks: an `NSNotificationBlock` invoke is `def(block: Int, note: Int) abi("C")`; an
`NSOperationBlock` invoke is `def(block: Int) abi("C")` (see `block.mojo`).
"""

from rune_objc.block import RcBlock
from rune_objc.cf.string import NSString
from rune_objc.foundation.collections import NSDictionary
from rune_objc.macros import borrowed, maybe_borrowed, ns_str, objc_new, opt_ns_str
from rune_objc.retained import Retained
from rune_objc.runtime.dispatch import send, send_v
from rune_objc.runtime.mod import AnyObject, ObjcObject, sel
from rune_objc.sel import require_class


@fieldwise_init
struct NSNotification(ObjcObject):
    """Upstream `NSNotification` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def name(self) -> NSString:
        return ns_str(send[Int](self.ptr, "name"), "NSNotification.name")

    def object(self) -> Optional[Retained[AnyObject]]:
        return maybe_borrowed[AnyObject](send[Int](self.ptr, "object"))

    def user_info(self) -> Optional[Retained[NSDictionary]]:
        return maybe_borrowed[NSDictionary](send[Int](self.ptr, "userInfo"))


@fieldwise_init
struct NSNotificationCenter(ObjcObject):
    """Upstream `NSNotificationCenter` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr
    @staticmethod
    def new() -> Retained[Self]:
        return objc_new[Self]("NSNotificationCenter")

    @staticmethod
    def default_center() -> Retained[NSNotificationCenter]:
        return borrowed[NSNotificationCenter](send[Int](require_class("NSNotificationCenter"), "defaultCenter"), "+[NSNotificationCenter defaultCenter]")

    def add_observer_selector(self, observer: Int, selector: String, name: Optional[NSString], object: Int):
        send_v(self.ptr, "addObserver:selector:name:object:", observer, sel(selector), opt_ns_str(name), object)

    def add_observer_for_name(self, name: Optional[NSString], object: Int, queue: Int, block: RcBlock) -> Retained[AnyObject]:
        var raw = send[Int](self.ptr, "addObserverForName:object:queue:usingBlock:", opt_ns_str(name), object, queue, block.as_ptr())
        return borrowed[AnyObject](raw, "NSNotificationCenter.addObserverForName:object:queue:usingBlock:")

    def remove_observer(self, observer: Int):
        send_v(self.ptr, "removeObserver:", observer)

    def remove_observer_name_object(self, observer: Int, name: Optional[NSString], object: Int):
        send_v(self.ptr, "removeObserver:name:object:", observer, opt_ns_str(name), object)

    def post_notification_name(self, name: NSString, object: Int, user_info: Int):
        send_v(self.ptr, "postNotificationName:object:userInfo:", name.as_objc_ptr(), object, user_info)


@fieldwise_init
struct NSOperationQueue(ObjcObject):
    """Upstream `NSOperationQueue` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr
    @staticmethod
    def new() -> Retained[Self]:
        return objc_new[Self]("NSOperationQueue")

    @staticmethod
    def main_queue() -> Retained[NSOperationQueue]:
        return borrowed[NSOperationQueue](send[Int](require_class("NSOperationQueue"), "mainQueue"), "+[NSOperationQueue mainQueue]")

    @staticmethod
    def current_queue() -> Optional[Retained[NSOperationQueue]]:
        return maybe_borrowed[NSOperationQueue](send[Int](require_class("NSOperationQueue"), "currentQueue"))

    def add_operation_with_block(self, block: RcBlock):
        send_v(self.ptr, "addOperationWithBlock:", block.as_ptr())
