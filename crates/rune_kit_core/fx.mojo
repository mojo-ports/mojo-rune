# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-kit-core/src/fx.rs (part 141.1).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Non-generic effect decorator (`El -> El`), subset: identity and plain function pointer.

Ported (141.1): `Fx` with the `Identity` and `Fn` variants, `from_fn`, `identity`, `is_identity`
and `apply` for the function-pointer variant.

Not ported (Mojo 1.3 has no closures or trait objects, and no threads):
- `Fx::new`, the `Rc<dyn Fn>` variant, and `then` (which builds a closure): needs closures.
- `Fx::slot` (needs `El::effect`, not in rune_el/element.mojo yet).
- `Fx::named`, the runtime registry (`install`, `uninstall`, `apply(name)`, `FxClient`,
  `generation`): needs process-wide `RwLock`/`Mutex`/`Weak` state and waker callbacks, which
  belong to the runtime (rune-runtime) port."""

from rune_el.element import El


struct Fx[S: AnyType](Copyable, ImplicitlyCopyable):
    """Identity (no effect) or a plain function pointer `El -> El`."""

    var is_fn: Bool
    var f: def(var El[Self.S]) thin -> El[Self.S]

    def __init__(out self):
        """The identity effect (`Fx::identity`, also `Default`)."""
        self.is_fn = False
        self.f = Self._passthrough

    @staticmethod
    def _passthrough(var el: El[Self.S]) -> El[Self.S]:
        return el^

    @staticmethod
    def from_fn(f: def(var El[Self.S]) thin -> El[Self.S]) -> Self:
        """`Fx::from_fn`: wraps a plain function pointer."""
        var out = Self()
        out.is_fn = True
        out.f = f
        return out^

    def is_identity(self) -> Bool:
        return not self.is_fn

    def apply(self, var el: El[Self.S]) -> El[Self.S]:
        """`Fx::apply`: identity returns `el`; the fn variant calls the pointer."""
        return self.f(el^)
