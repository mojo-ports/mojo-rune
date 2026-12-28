# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/foundation/object.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`NSObject` and `NSNull`."""

from rune_objc.cf.string import NSString
from rune_objc.foundation.types import NSKeyValueObservingOptions, NSTimeInterval
from rune_objc.macros import borrowed, ns_str, objc_new, owned
from rune_objc.retained import Retained
from rune_objc.runtime.dispatch import send, send_v
from rune_objc.runtime.mod import NIL, AnyObject, ObjcObject, sel
from rune_objc.sel import require_class


@fieldwise_init
struct NSObject(ObjcObject):
    """Upstream `NSObject`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr
    @staticmethod
    def new() -> Retained[Self]:
        return objc_new[Self]("NSObject")

    def responds_to_selector(self, selector: String) -> Bool:
        return send[Bool](self.ptr, "respondsToSelector:", sel(selector))

    def is_kind_of_class(self, cls: Int) -> Bool:
        return send[Bool](self.ptr, "isKindOfClass:", cls)

    def is_equal(self, other: Int) -> Bool:
        """`other` is an object pointer or `0` (upstream `Option<&AnyObject>`)."""
        return send[Bool](self.ptr, "isEqual:", other)

    def hash(self) -> UInt:
        return send[UInt](self.ptr, "hash")

    def description(self) -> NSString:
        return ns_str(send[Int](self.ptr, "description"), "NSObject.description")

    def objc_class(self) -> Optional[Int]:
        var c = send[Int](self.ptr, "class")
        if c == NIL:
            return None
        return c

    def copy_object(self) -> Retained[AnyObject]:
        """Upstream `NSObject::copy` (renamed: `copy` is Mojo's `Copyable` method name)."""
        return owned[AnyObject](send[Int](self.ptr, "copy"), "NSObject.copy")

    def add_observer_for_key_path(self, observer: Int, key_path: NSString, options: NSKeyValueObservingOptions, context: Int):
        send_v(self.ptr, "addObserver:forKeyPath:options:context:", observer, key_path.as_objc_ptr(), options.value, context)

    def remove_observer_for_key_path(self, observer: Int, key_path: NSString):
        send_v(self.ptr, "removeObserver:forKeyPath:", observer, key_path.as_objc_ptr())

    def remove_observer_for_key_path_context(self, observer: Int, key_path: NSString, context: Int):
        send_v(self.ptr, "removeObserver:forKeyPath:context:", observer, key_path.as_objc_ptr(), context)

    def perform_selector_with_object_after_delay(self, selector: String, object: Int, delay: NSTimeInterval):
        send_v(self.ptr, "performSelector:withObject:afterDelay:", sel(selector), object, delay)

    @staticmethod
    def cancel_previous_perform_requests(target: Int, selector: String, object: Int):
        send_v(require_class("NSObject"), "cancelPreviousPerformRequestsWithTarget:selector:object:", target, sel(selector), object)


@fieldwise_init
struct NSNull(ObjcObject):
    """Upstream `NSNull` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def null() -> Retained[NSNull]:
        return borrowed[NSNull](send[Int](require_class("NSNull"), "null"), "+[NSNull null]")
