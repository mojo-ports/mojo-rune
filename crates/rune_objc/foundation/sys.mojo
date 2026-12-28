# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/foundation/sys.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`FoundationResult` and the Foundation `NSString *` globals.

Deviation: the opaque types are defined with their methods (`object.mojo`, `strings.mojo`, ...);
globals are functions that read the exported pointer (`dlsym`). `FoundationResult[T]` is a
struct (`ok` or `err`) because Mojo has no `Result`.
"""

from rune_objc.foundation.errors import NSError
from rune_objc.retained import Retained
from rune_objc.cf.mod import CfRef
from rune_objc.runtime.mod import ObjcObject, RefType, global_ptr


struct FoundationResult[T: ObjcObject](Movable):
    """Upstream `Result<Retained<T>, Option<Retained<NSError>>>`."""

    var ok: Optional[Retained[Self.T]]
    var err: Optional[Retained[NSError]]

    def __init__(out self, var ok: Optional[Retained[Self.T]], var err: Optional[Retained[NSError]]):
        self.ok = ok^
        self.err = err^

    def is_ok(self) -> Bool:
        return Bool(self.ok)

    def is_err(self) -> Bool:
        return not self.ok


def finish_retained_err[T: ObjcObject](raw: Int, err: Int) -> FoundationResult[T]:
    var obj = Retained[T].from_retained(raw)
    if obj:
        return FoundationResult[T](obj^, None)
    return FoundationResult[T](None, Retained[NSError].retain_raw(err))


def finish_autoreleased_err[T: ObjcObject](raw: Int, err: Int) -> FoundationResult[T]:
    var obj = Retained[T].retain_raw(raw)
    if obj:
        return FoundationResult[T](obj^, None)
    return FoundationResult[T](None, Retained[NSError].retain_raw(err))


def NSKeyValueChangeKindKey() -> Int:
    return global_ptr("NSKeyValueChangeKindKey")


def NSKeyValueChangeNewKey() -> Int:
    return global_ptr("NSKeyValueChangeNewKey")


def NSKeyValueChangeOldKey() -> Int:
    return global_ptr("NSKeyValueChangeOldKey")


def NSKeyValueChangeIndexesKey() -> Int:
    return global_ptr("NSKeyValueChangeIndexesKey")


def NSKeyValueChangeNotificationIsPriorKey() -> Int:
    return global_ptr("NSKeyValueChangeNotificationIsPriorKey")


def NSCocoaErrorDomain() -> Int:
    return global_ptr("NSCocoaErrorDomain")


def NSPOSIXErrorDomain() -> Int:
    return global_ptr("NSPOSIXErrorDomain")


def NSOSStatusErrorDomain() -> Int:
    return global_ptr("NSOSStatusErrorDomain")


def NSMachErrorDomain() -> Int:
    return global_ptr("NSMachErrorDomain")


def NSUnderlyingErrorKey() -> Int:
    return global_ptr("NSUnderlyingErrorKey")


def NSLocalizedDescriptionKey() -> Int:
    return global_ptr("NSLocalizedDescriptionKey")


def NSLocalizedFailureReasonErrorKey() -> Int:
    return global_ptr("NSLocalizedFailureReasonErrorKey")


def NSLocalizedRecoverySuggestionErrorKey() -> Int:
    return global_ptr("NSLocalizedRecoverySuggestionErrorKey")


def NSCurrentLocaleDidChangeNotification() -> Int:
    return global_ptr("NSCurrentLocaleDidChangeNotification")


def NSSystemClockDidChangeNotification() -> Int:
    return global_ptr("NSSystemClockDidChangeNotification")


struct UnitResult(Movable):
    """Upstream `FoundationResult<()>` / `MetalResult<()>`: success, or the `NSError` if any."""

    var failed: Bool
    var err: Optional[Retained[NSError]]

    def __init__(out self, failed: Bool, var err: Optional[Retained[NSError]]):
        self.failed = failed
        self.err = err^

    def is_ok(self) -> Bool:
        return not self.failed

    def is_err(self) -> Bool:
        return self.failed


def finish_bool_err(ok: Bool, err: Int) -> UnitResult:
    """Upstream `finish_bool_err` (`av_foundation/sys.rs`, `metal/objects.rs`)."""
    if ok:
        return UnitResult(False, None)
    return UnitResult(True, Retained[NSError].retain_raw(err))


struct CfFoundationResult[T: RefType](Movable):
    """Upstream `FoundationResult<CfRef<T>>`: a CF object, or the `NSError` if any."""

    var ok: Optional[CfRef[Self.T]]
    var err: Optional[Retained[NSError]]

    def __init__(out self, var ok: Optional[CfRef[Self.T]], var err: Optional[Retained[NSError]]):
        self.ok = ok^
        self.err = err^

    def is_ok(self) -> Bool:
        return Bool(self.ok)

    def is_err(self) -> Bool:
        return not self.ok


def finish_cf_create_err[T: RefType](raw: Int, err: Int) -> CfFoundationResult[T]:
    """Upstream `finish_cf_create_err` (`av_foundation/sys.rs`): `raw` is +1 or null."""
    var obj = CfRef[T].from_create_rule(raw)
    if obj:
        return CfFoundationResult[T](obj^, None)
    return CfFoundationResult[T](None, Retained[NSError].retain_raw(err))
