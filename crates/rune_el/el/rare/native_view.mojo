# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/rare/native_view.rs (HostedNativeViewSlot).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Type-erased runtime capabilities of a hosted native-view slot (part 86.37).

Only the trait is ported here. Upstream's `HostedNativeView` wrapper (an `Rc<dyn HostedNativeViewSlot>` with
`downcast_ref` through `dyn Any`) is not ported: Mojo has no `dyn Any`, so a concrete slot is handed to its
consumers as a generic parameter `V: HostedNativeViewSlot` instead. The `Any` supertrait maps to `AnyType`.
The rune-shell implementation of this trait is not part of rune_el.
"""


trait HostedNativeViewSlot(AnyType):
    """Runtime capabilities of a hosted native-view slot (`NativeViewInner` in `rune`)."""

    def takes_tab_focus(self) -> Bool:
        """Whether the slot participates in keyboard Tab navigation."""
        ...

    def has_windows_hwnd_child(self) -> Bool:
        """Whether the slot currently hosts a classic Win32 child `HWND` (forces `Above` placement)."""
        ...

    def under_supported(self) -> Bool:
        """Whether the host target supports placing the slot beneath Rune's canvas."""
        ...

    def under_runtime_gated(self) -> Bool:
        """Whether `Under` placement must be gated on the live window's `native_view_under_supported`
        capability at paint time (Linux/desktop Unix). Defaults to `False`."""
        return False
