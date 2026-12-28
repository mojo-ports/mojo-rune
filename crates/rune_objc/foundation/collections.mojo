# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/foundation/collections.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`NSArray`, `NSMutableArray`, `NSDictionary`, `NSMutableDictionary`, `NSSet`, `NSMutableSet`.
Object arguments are raw pointers (`x.as_ptr()`); pointer slices are `List[Int]`."""

from std.os import abort

from rune_objc.cf.string import NSString
from rune_objc.macros import alloc, borrowed, objc_new, owned
from rune_objc.retained import Retained
from rune_objc.runtime.dispatch import send, send_v
from rune_objc.runtime.mod import NIL, AnyObject, ObjcObject


def _list_ptr(values: List[Int]) -> Int:
    return Int(values.unsafe_ptr()) if len(values) > 0 else 0


@fieldwise_init
struct NSArray(ObjcObject):
    """Upstream `NSArray` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr
    @staticmethod
    def new() -> Retained[Self]:
        return objc_new[Self]("NSArray")

    @staticmethod
    def from_ptrs(objects: List[Int]) -> Retained[NSArray]:
        var raw = send[Int](alloc("NSArray"), "initWithObjects:count:", _list_ptr(objects), len(objects))
        _ = len(objects)
        return owned[NSArray](raw, "NSArray.initWithObjects:count:")

    def count(self) -> Int:
        return send[Int](self.ptr, "count")

    def is_empty(self) -> Bool:
        return self.count() == 0

    def object_at_index(self, index: Int) -> Optional[Retained[AnyObject]]:
        if index < 0 or index >= self.count():
            return None
        return Retained[AnyObject].retain_raw(send[Int](self.ptr, "objectAtIndex:", index))

    def to_vec(self) -> List[Retained[AnyObject]]:
        var out = List[Retained[AnyObject]]()
        for i in range(self.count()):
            var item = self.object_at_index(i)
            if item:
                out.append(item.take())
        return out^

    def contains_object(self, object: Int) -> Bool:
        return send[Bool](self.ptr, "containsObject:", object)


@fieldwise_init
struct NSMutableArray(ObjcObject):
    """Upstream `NSMutableArray` (derefs to `NSArray`: `x.view[NSArray]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr
    @staticmethod
    def new() -> Retained[Self]:
        return objc_new[Self]("NSMutableArray")

    @staticmethod
    def with_capacity(capacity: Int) -> Retained[NSMutableArray]:
        return owned[NSMutableArray](send[Int](alloc("NSMutableArray"), "initWithCapacity:", capacity), "NSMutableArray.initWithCapacity:")

    def add_object(self, object: Int):
        send_v(self.ptr, "addObject:", object)

    def insert_object_at_index(self, object: Int, index: Int):
        send_v(self.ptr, "insertObject:atIndex:", object, index)

    def remove_object_at_index(self, index: Int):
        send_v(self.ptr, "removeObjectAtIndex:", index)

    def remove_last_object(self):
        send_v(self.ptr, "removeLastObject")

    def remove_all_objects(self):
        send_v(self.ptr, "removeAllObjects")

    def count(self) -> Int:
        return self.view[NSArray]().count()

    def object_at_index(self, index: Int) -> Optional[Retained[AnyObject]]:
        return self.view[NSArray]().object_at_index(index)


@fieldwise_init
struct NSDictionary(ObjcObject):
    """Upstream `NSDictionary` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr
    @staticmethod
    def new() -> Retained[Self]:
        return objc_new[Self]("NSDictionary")

    @staticmethod
    def from_pairs(keys: List[Int], values: List[Int]) -> Retained[NSDictionary]:
        if len(keys) != len(values):
            abort("NSDictionary keys and values must have equal length")
        var raw = send[Int](alloc("NSDictionary"), "initWithObjects:forKeys:count:", _list_ptr(values), _list_ptr(keys), len(keys))
        _ = len(keys)
        _ = len(values)
        return owned[NSDictionary](raw, "NSDictionary.initWithObjects:forKeys:count:")

    def count(self) -> Int:
        return send[Int](self.ptr, "count")

    def is_empty(self) -> Bool:
        return self.count() == 0

    def object_for_key(self, key: Int) -> Optional[Retained[AnyObject]]:
        if key == NIL:
            return None
        return Retained[AnyObject].retain_raw(send[Int](self.ptr, "objectForKey:", key))

    def object_for_str_key(self, key: NSString) -> Optional[Retained[AnyObject]]:
        return self.object_for_key(key.as_objc_ptr())

    def all_keys(self) -> Retained[NSArray]:
        return borrowed[NSArray](send[Int](self.ptr, "allKeys"), "NSDictionary.allKeys")

    def all_values(self) -> Retained[NSArray]:
        return borrowed[NSArray](send[Int](self.ptr, "allValues"), "NSDictionary.allValues")


@fieldwise_init
struct NSMutableDictionary(ObjcObject):
    """Upstream `NSMutableDictionary` (derefs to `NSDictionary`: `x.view[NSDictionary]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr
    @staticmethod
    def new() -> Retained[Self]:
        return objc_new[Self]("NSMutableDictionary")

    @staticmethod
    def with_capacity(capacity: Int) -> Retained[NSMutableDictionary]:
        return owned[NSMutableDictionary](send[Int](alloc("NSMutableDictionary"), "initWithCapacity:", capacity), "NSMutableDictionary.initWithCapacity:")

    def set_object_for_key(self, object: Int, key: Int):
        send_v(self.ptr, "setObject:forKey:", object, key)

    def set_object_for_str_key(self, object: Int, key: NSString):
        self.set_object_for_key(object, key.as_objc_ptr())

    def remove_object_for_key(self, key: Int):
        send_v(self.ptr, "removeObjectForKey:", key)

    def remove_all_objects(self):
        send_v(self.ptr, "removeAllObjects")


@fieldwise_init
struct NSSet(ObjcObject):
    """Upstream `NSSet` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr
    @staticmethod
    def new() -> Retained[Self]:
        return objc_new[Self]("NSSet")

    def count(self) -> Int:
        return send[Int](self.ptr, "count")

    def is_empty(self) -> Bool:
        return self.count() == 0

    def all_objects(self) -> Retained[NSArray]:
        return borrowed[NSArray](send[Int](self.ptr, "allObjects"), "NSSet.allObjects")

    def any_object(self) -> Optional[Retained[AnyObject]]:
        return Retained[AnyObject].retain_raw(send[Int](self.ptr, "anyObject"))

    def contains_object(self, object: Int) -> Bool:
        return send[Bool](self.ptr, "containsObject:", object)


@fieldwise_init
struct NSMutableSet(ObjcObject):
    """Upstream `NSMutableSet` (derefs to `NSSet`: `x.view[NSSet]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr
    @staticmethod
    def new() -> Retained[Self]:
        return objc_new[Self]("NSMutableSet")

    @staticmethod
    def with_capacity(capacity: Int) -> Retained[NSMutableSet]:
        return owned[NSMutableSet](send[Int](alloc("NSMutableSet"), "initWithCapacity:", capacity), "NSMutableSet.initWithCapacity:")

    def add_object(self, object: Int):
        send_v(self.ptr, "addObject:", object)

    def remove_object(self, object: Int):
        send_v(self.ptr, "removeObject:", object)

    def remove_all_objects(self):
        send_v(self.ptr, "removeAllObjects")

    def count(self) -> Int:
        return self.view[NSSet]().count()

    def contains_object(self, object: Int) -> Bool:
        return self.view[NSSet]().contains_object(object)
