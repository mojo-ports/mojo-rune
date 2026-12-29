# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/platform/embed/options.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Configuration options, error type, and composite alpha selection for the embedded LayerHost.

Deviations:
- `LayerHostOptions` (Copy, Default, PartialEq) keeps `frame_latency: Option<u32>` as a `has_latency`
  flag plus a `latency` value. Its builders take and return `self` by value, as the Rust ones do.
- `EmbedError` is a struct with a kind tag (0 = TransparentUnsupported, 1 = Surface) and a message.
  Rust `From<EmbedError> for String` is `String(err)` here, and `Debug` is `debug_text()`.
- `select_embed_alpha_mode` raises `EmbedError`. The `LayerHost` type itself is not ported yet, so the
  doc links to it are plain text.
"""

from rune_gpu.gpu_surface import CompositeAlphaMode


comptime EMBED_ERR_TRANSPARENT_UNSUPPORTED = 0
comptime EMBED_ERR_SURFACE = 1


struct LayerHostOptions(Copyable, ImplicitlyCopyable, Defaultable, Equatable):
    """Options configuring an embedded LayerHost surface.

    Defaults to an opaque surface (`transparent == false`) with the platform's default swap-chain
    frame latency (`has_latency == false`, i.e. 3 drawables / swapchain buffers).
    """

    var transparent_on: Bool
    var has_latency: Bool
    var latency: UInt32

    def __init__(out self):
        self.transparent_on = False
        self.has_latency = False
        self.latency = 0

    @staticmethod
    def new() -> LayerHostOptions:
        return LayerHostOptions()

    @staticmethod
    def default() -> LayerHostOptions:
        return LayerHostOptions()

    def __eq__(self, other: LayerHostOptions) -> Bool:
        if self.transparent_on != other.transparent_on:
            return False
        if self.has_latency != other.has_latency:
            return False
        return (not self.has_latency) or self.latency == other.latency

    def transparent(var self, transparent: Bool) -> LayerHostOptions:
        """Requests a transparent swapchain surface (`false` by default)."""
        self.transparent_on = transparent
        return self^

    def is_transparent(self) -> Bool:
        """Whether a transparent swapchain surface was requested."""
        return self.transparent_on

    def frame_latency(var self, frames: UInt32) -> LayerHostOptions:
        """Caps the swap chain's frame latency: `1` gives 2 drawables, anything else 3, so the
        value is clamped to `1..=2`. The default keeps the platform value (3 drawables)."""
        var clamped: UInt32 = 1 if frames <= 1 else 2
        self.has_latency = True
        self.latency = clamped
        return self^

    def requested_frame_latency(self) -> Optional[UInt32]:
        """Explicit swap-chain frame latency requested via `frame_latency`, if any."""
        if self.has_latency:
            return Optional[UInt32](self.latency)
        return None

    def debug_text(self) -> String:
        """Rust derived `Debug`."""
        var latency_text = String("None")
        if self.has_latency:
            latency_text = "Some(" + String(self.latency) + ")"
        var transparent_text = String("false")
        if self.transparent_on:
            transparent_text = "true"
        return (
            "LayerHostOptions { transparent: "
            + transparent_text
            + ", frame_latency: "
            + latency_text
            + " }"
        )


struct EmbedError(Copyable, ImplicitlyCopyable):
    """Failure constructing or configuring an embedded LayerHost surface."""

    var kind: Int
    var message: String

    def __init__(out self, kind: Int, var message: String):
        self.kind = kind
        self.message = message^

    @staticmethod
    def transparent_unsupported() -> EmbedError:
        """The caller requested a transparent surface, but no transparent alpha mode is supported."""
        return EmbedError(EMBED_ERR_TRANSPARENT_UNSUPPORTED, "")

    @staticmethod
    def surface(var message: String) -> EmbedError:
        """GPU initialization, surface creation, or surface configuration failed."""
        return EmbedError(EMBED_ERR_SURFACE, message^)

    def display(self) -> String:
        """Rust `Display`."""
        if self.kind == EMBED_ERR_TRANSPARENT_UNSUPPORTED:
            return "embedded surface does not support transparent alpha compositing"
        return self.message

    def debug_text(self) -> String:
        """Rust derived `Debug`."""
        if self.kind == EMBED_ERR_TRANSPARENT_UNSUPPORTED:
            return "TransparentUnsupported"
        return 'Surface("' + self.message + '")'

    def __str__(self) -> String:
        return self.display()


def select_embed_alpha_mode(
    transparent: Bool, supported: List[CompositeAlphaMode]
) raises EmbedError -> CompositeAlphaMode:
    """Selects the swapchain composite alpha mode for an embedded surface.

    - When `transparent` is false: Opaque when advertised, else Auto.
    - When `transparent` is true: PreMultiplied, then PostMultiplied. Raises
      `EmbedError.transparent_unsupported()` when neither is supported.
    """
    if not transparent:
        for m in supported:
            if m == CompositeAlphaMode.Opaque:
                return CompositeAlphaMode.Opaque
        return CompositeAlphaMode.Auto
    for m in supported:
        if m == CompositeAlphaMode.PreMultiplied:
            return CompositeAlphaMode.PreMultiplied
    for m in supported:
        if m == CompositeAlphaMode.PostMultiplied:
            return CompositeAlphaMode.PostMultiplied
    raise EmbedError.transparent_unsupported()
