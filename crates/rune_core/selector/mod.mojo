# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/selector.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Explicit-runtime public API for owned and ad-hoc reactive selectors.

Mojo has no thread-local read context, so every selector operation takes the owning
SelectorRuntime. A Selector clone shares its token; call release(runtime) on each owner when it is
disposed so the final handle bumps the runtime epoch. The value type must be Copyable for the
current Arc backend. Key types implement Hashable and are folded with Rune's FxHasher.
"""

from std.hash import Hasher
from rune_core.fx import FxHasher
from rune_core.selector.inner import (
    SelectorHandle,
    SelectorRuntime,
    SelectorToken,
    new_selector,
)
from rune_port_rt.arc import Arc, Weak
from rune_port_rt.dyn_fn import (
    DynFn1Mut1Raises,
    DynFn2Raises,
    RcDynFn2Raises,
)


def _hash_key[Key: Hashable](key: Key) -> UInt64:
    var hasher = FxHasher()
    key.__hash__(hasher)
    return hasher.finish()


def _equal_values[T: Copyable & Deinitable & Equatable](a: T, b: T) -> Bool:
    return a == b


def _equatable[T: Copyable & Deinitable & Equatable]() -> RcDynFn2Raises[T, T, Bool]:
    var raw = DynFn2Raises[T, T, Bool](_equal_values[T])
    return RcDynFn2Raises[T, T, Bool](raw^)


@fieldwise_init
struct SelectorInvalidator[T: Copyable & Deinitable](Copyable):
    """Weak invalidation handle. It never keeps the selector's strong token alive."""

    var selector_id: UInt64
    var target: Weak[SelectorToken[Self.T]]

    def id(self) -> UInt64:
        return self.selector_id

    def invalidate(mut self, mut runtime: SelectorRuntime) raises -> Bool:
        var live = self.target.upgrade()
        if not live or runtime.is_released(self.selector_id):
            return False
        var token = live.value().get()
        if token.id != self.selector_id:
            return False
        token.inner[].invalidate(runtime)
        return True

    def is_alive(mut self, runtime: SelectorRuntime) -> Bool:
        return self.target.strong_count() > 0 and not runtime.is_released(self.selector_id)

    def clone(mut self) -> SelectorInvalidator[Self.T]:
        return SelectorInvalidator[Self.T](self.id, self.target.copy())


struct Selector[T: Copyable & Deinitable](Movable):
    """Shared cached selector with explicit runtime ownership.

    Use new(runtime) for a call-site cache or computed(runtime, closure) for a repeatable source.
    Closures receive the runtime so their Tracked and nested Selector reads are recorded.
    """

    var handle: SelectorHandle[Self.T]

    def __init__(out self, var handle: SelectorHandle[Self.T]):
        self.handle = handle^

    @staticmethod
    def new(mut runtime: SelectorRuntime) -> Self:
        return Self(new_selector[Self.T](runtime, None, None))

    @staticmethod
    def computed(
        mut runtime: SelectorRuntime,
        var compute: DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T],
    ) -> Self where conforms_to(Self.T, Equatable):
        var eq = Optional[RcDynFn2Raises[Self.T, Self.T, Bool]](_equatable[Self.T]())
        var source = Optional[DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T]](compute^)
        return Self(new_selector[Self.T](runtime, source^, eq^))

    @staticmethod
    def computed_named(
        mut runtime: SelectorRuntime,
        var label: String,
        var compute: DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T],
    ) -> Self where conforms_to(Self.T, Equatable):
        var eq = Optional[RcDynFn2Raises[Self.T, Self.T, Bool]](_equatable[Self.T]())
        var source = Optional[DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T]](compute^)
        return Self(new_selector[Self.T](runtime, source^, eq^, Optional[String](label^)))

    @staticmethod
    def computed_with_eq(
        mut runtime: SelectorRuntime,
        var compute: DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T],
        var compare: DynFn2Raises[Self.T, Self.T, Bool],
    ) -> Self:
        var eq = Optional[RcDynFn2Raises[Self.T, Self.T, Bool]](
            RcDynFn2Raises[Self.T, Self.T, Bool](compare^)
        )
        var source = Optional[DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T]](compute^)
        return Self(new_selector[Self.T](runtime, source^, eq^))

    @staticmethod
    def computed_always(
        mut runtime: SelectorRuntime,
        var compute: DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T],
    ) -> Self:
        var source = Optional[DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T]](compute^)
        return Self(new_selector[Self.T](runtime, source^, None))

    def clone(mut self) -> Selector[Self.T]:
        return Selector[Self.T](self.handle.clone())

    def ptr_eq(ref self, other: Self) -> Bool:
        return self.handle.ptr_eq(other.handle)

    def id(self) -> UInt64:
        return self.handle.id()

    def label(self) -> Optional[String]:
        return self.handle.label()

    def revision(self) -> UInt64:
        return self.handle.revision()

    def evaluations(self) -> UInt64:
        return self.handle.evaluations()

    def validations(self) -> UInt64:
        return self.handle.validations()

    def cutoffs(self) -> UInt64:
        return self.handle.cutoffs()

    def dep_count(self) -> Int:
        return self.handle.dep_count()

    def peek(self) -> Optional[Arc[Self.T]]:
        return self.handle.peek()

    def invalidator(mut self) -> SelectorInvalidator[Self.T]:
        return SelectorInvalidator[Self.T](self.id(), self.handle.weak.copy())

    def invalidate(mut self, mut runtime: SelectorRuntime):
        self.handle.invalidate(runtime)

    def clear(mut self, mut runtime: SelectorRuntime) raises:
        self.handle.clear(runtime)

    def is_dirty(mut self, mut runtime: SelectorRuntime) raises -> Bool:
        return self.handle.is_dirty(runtime)

    def release(mut self, mut runtime: SelectorRuntime):
        """Explicitly notify the runtime when this owner is disposed."""
        self.handle.release(runtime)

    def read(mut self, mut runtime: SelectorRuntime) raises -> Arc[Self.T]:
        var result = self.handle.read_computed(runtime)
        return Arc[Self.T](copy=result[0])

    def revalidate(mut self, mut runtime: SelectorRuntime) raises -> Bool:
        return self.handle.revalidate(runtime)

    def _eval_adhoc(
        mut self,
        mut runtime: SelectorRuntime,
        key: UInt64,
        var compute: DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T],
        var eq: Optional[RcDynFn2Raises[Self.T, Self.T, Bool]],
    ) raises -> Arc[Self.T]:
        if self.handle.is_computed():
            raise Error("Selector::get* requires Selector::new(); use read() on Selector::computed*")
        var source = compute^
        var result = self.handle.eval_adhoc(runtime, key, source, eq^)
        return Arc[Self.T](copy=result[0])

    def get(
        mut self,
        mut runtime: SelectorRuntime,
        var compute: DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T],
    ) raises -> Arc[Self.T]:
        return self._eval_adhoc(runtime, 0, compute^, None)

    def get_or_compute[Key: Hashable](
        mut self,
        mut runtime: SelectorRuntime,
        key: Key,
        var compute: DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T],
    ) raises -> Arc[Self.T]:
        return self._eval_adhoc(runtime, _hash_key(key), compute^, None)

    def get_eq(
        mut self,
        mut runtime: SelectorRuntime,
        var compute: DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T],
    ) raises -> Arc[Self.T] where conforms_to(Self.T, Equatable):
        var eq = Optional[RcDynFn2Raises[Self.T, Self.T, Bool]](_equatable[Self.T]())
        return self._eval_adhoc(runtime, 0, compute^, eq^)

    def get_or_compute_eq[Key: Hashable](
        mut self,
        mut runtime: SelectorRuntime,
        key: Key,
        var compute: DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T],
    ) raises -> Arc[Self.T] where conforms_to(Self.T, Equatable):
        var eq = Optional[RcDynFn2Raises[Self.T, Self.T, Bool]](_equatable[Self.T]())
        return self._eval_adhoc(runtime, _hash_key(key), compute^, eq^)

    def get_with_eq(
        mut self,
        mut runtime: SelectorRuntime,
        var compute: DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T],
        var compare: DynFn2Raises[Self.T, Self.T, Bool],
    ) raises -> Arc[Self.T]:
        var eq = Optional[RcDynFn2Raises[Self.T, Self.T, Bool]](
            RcDynFn2Raises[Self.T, Self.T, Bool](compare^)
        )
        return self._eval_adhoc(runtime, 0, compute^, eq^)

    def get_or_compute_with_eq[Key: Hashable](
        mut self,
        mut runtime: SelectorRuntime,
        key: Key,
        var compute: DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T],
        var compare: DynFn2Raises[Self.T, Self.T, Bool],
    ) raises -> Arc[Self.T]:
        var eq = Optional[RcDynFn2Raises[Self.T, Self.T, Bool]](
            RcDynFn2Raises[Self.T, Self.T, Bool](compare^)
        )
        return self._eval_adhoc(runtime, _hash_key(key), compute^, eq^)
