# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/foundation/errors.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`NSError`."""

from rune_objc.cf.string import NSString
from rune_objc.foundation.collections import NSDictionary
from rune_objc.macros import alloc, borrowed, maybe_ns_str, ns_str, owned
from rune_objc.retained import Retained
from rune_objc.runtime.dispatch import send
from rune_objc.runtime.mod import ObjcObject


@fieldwise_init
struct NSError(ObjcObject):
    """Upstream `NSError` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_domain_code_user_info(domain: NSString, code: Int, user_info: Int = 0) -> Retained[NSError]:
        """`user_info` is an `NSDictionary *` or `0`."""
        var raw = send[Int](alloc("NSError"), "initWithDomain:code:userInfo:", domain.as_objc_ptr(), code, user_info)
        return owned[NSError](raw, "NSError.initWithDomain:code:userInfo:")

    def domain(self) -> NSString:
        return ns_str(send[Int](self.ptr, "domain"), "NSError.domain")

    def code(self) -> Int:
        return send[Int](self.ptr, "code")

    def user_info(self) -> Retained[NSDictionary]:
        return borrowed[NSDictionary](send[Int](self.ptr, "userInfo"), "NSError.userInfo")

    def localized_description(self) -> NSString:
        return ns_str(send[Int](self.ptr, "localizedDescription"), "NSError.localizedDescription")

    def localized_failure_reason(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "localizedFailureReason"))

    def localized_recovery_suggestion(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "localizedRecoverySuggestion"))
