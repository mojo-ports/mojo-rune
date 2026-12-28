# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/render_used.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Monotonic latches recording which optional render subsystems were constructed.

Upstream uses process-wide `AtomicBool`s so `el` never calls `rune-render` or `rune-gpu` directly.
This port is single-threaded: one `RenderUsed` value owned by the host replaces the statics. Each
latch only ever goes from false to true, except that the image-upload hook is one-shot.
"""


def _no_hook():
    pass


struct RenderUsed(Movable):
    var layer_isolation: Bool
    var layer_effects: Bool
    var effect_warm: Bool
    var backdrop_blur: Bool
    var element_shader: Bool
    var image: Bool
    var image_upload: Bool
    var block_image: Bool
    var wgsl_compiler: Bool
    var has_on_image_upload: Bool
    var on_image_upload: def() thin

    def __init__(out self):
        self.layer_isolation = False
        self.layer_effects = False
        self.effect_warm = False
        self.backdrop_blur = False
        self.element_shader = False
        self.image = False
        self.image_upload = False
        self.block_image = False
        self.wgsl_compiler = False
        self.has_on_image_upload = False
        self.on_image_upload = _no_hook

    def mark_layer_isolation(mut self):
        self.layer_isolation = True

    def layer_isolation_used(self) -> Bool:
        return self.layer_isolation

    def mark_layer_effects(mut self):
        self.layer_effects = True

    def layer_effects_used(self) -> Bool:
        return self.layer_effects

    def mark_effect_warm(mut self):
        self.effect_warm = True

    def effect_warm_used(self) -> Bool:
        return self.effect_warm

    def mark_backdrop_blur(mut self):
        self.backdrop_blur = True

    def backdrop_blur_used(self) -> Bool:
        return self.backdrop_blur

    def mark_element_shader(mut self):
        self.element_shader = True

    def element_shader_used(self) -> Bool:
        return self.element_shader

    def mark_image(mut self):
        self.image = True

    def image_used(self) -> Bool:
        return self.image

    def register_on_image_upload(mut self, hook: def() thin):
        """Set the one-shot hook. Runs now if image upload was already marked; otherwise on mark."""
        if self.has_on_image_upload:
            return
        self.has_on_image_upload = True
        self.on_image_upload = hook
        if self.image_upload:
            hook()

    def mark_image_upload(mut self):
        """Marks upload used (implies image) and runs the registered hook once the latch first flips."""
        self.image = True
        if not self.image_upload:
            self.image_upload = True
            if self.has_on_image_upload:
                self.on_image_upload()
        elif self.has_on_image_upload:
            self.on_image_upload()

    def image_upload_used(self) -> Bool:
        return self.image_upload

    def mark_block_image(mut self):
        self.image = True
        self.block_image = True

    def block_image_used(self) -> Bool:
        return self.block_image

    def mark_wgsl_compiler(mut self):
        self.wgsl_compiler = True

    def wgsl_compiler_used(self) -> Bool:
        return self.wgsl_compiler
