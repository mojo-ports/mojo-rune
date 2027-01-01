# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/used.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Monotonic latches set by `El` and `Tx` builders when an optional subsystem is constructed.

Upstream keeps one process-wide `AtomicBool` per subsystem so `el` never references the hooks it needs. This port
is single-threaded: one `ElUsed` value, owned by the host, holds the same latches as `Bool` fields. Each latch only
goes from false to true.

Deviations:
- The `AtomicBool` statics become `ElUsed` fields. The `mark_*` functions are methods on `ElUsed`.
- Upstream marks that also call `rune_core::render_used::mark_layer_isolation` (and the WGSL compiler latch) take the
  host's `RenderUsed` as a `mut` argument, so the same latch flips there.
- The upstream `cfg` gates are not applied. The port has no `cfg`: every latch exists on every target. Each
  `*_used` query answers the same way the upstream query does on macOS with the default features, which is the
  target this port builds for. The gated marks (static HTML snapshot, file dialog, popup menu, app drag, drag-out,
  TIFF-to-PNG, edit, video) are plain latches here.
- The `Ordering` arguments have no port: there are no threads.
"""
from rune_core.render_used import RenderUsed


struct ElUsed(Movable):
    """The `USED_*` latches of upstream `el/used.rs`, one field each."""

    var edit: Bool
    var grid: Bool
    var icon: Bool
    var selection: Bool
    var shader: Bool
    var vector: Bool
    var video: Bool
    var virtual_rows: Bool
    var clipboard: Bool
    var drag_out: Bool
    var tiff_to_png: Bool
    var static_html_snapshot: Bool
    var file_dialog: Bool
    var popup_menu: Bool
    var share: Bool
    var auth_session: Bool
    var user_presence: Bool
    var payment: Bool
    var native_view: Bool
    var app_drag: Bool
    var text_gradient: Bool
    var subtree_capture: Bool
    var retained_region: Bool
    var elements_read: Bool
    var frame_capture: Bool
    var virtual_grid: Bool

    def __init__(out self):
        self.edit = False
        self.grid = False
        self.icon = False
        self.selection = False
        self.shader = False
        self.vector = False
        self.video = False
        self.virtual_rows = False
        self.clipboard = False
        self.drag_out = False
        self.tiff_to_png = False
        self.static_html_snapshot = False
        self.file_dialog = False
        self.popup_menu = False
        self.share = False
        self.auth_session = False
        self.user_presence = False
        self.payment = False
        self.native_view = False
        self.app_drag = False
        self.text_gradient = False
        self.subtree_capture = False
        self.retained_region = False
        self.elements_read = False
        self.frame_capture = False
        self.virtual_grid = False

    # Marks. The ones that also set a render latch take the host's `RenderUsed`.

    def mark_edit(mut self, mut render: RenderUsed):
        self.edit = True
        render.mark_layer_isolation()

    def mark_grid(mut self):
        self.grid = True

    def mark_icon(mut self):
        self.icon = True

    def mark_selection(mut self, mut render: RenderUsed):
        self.selection = True
        render.mark_layer_isolation()

    def mark_shader(mut self, mut render: RenderUsed):
        self.shader = True
        render.mark_wgsl_compiler()

    def mark_vector(mut self):
        self.vector = True

    def mark_video(mut self):
        self.video = True

    def mark_virtual(mut self, mut render: RenderUsed):
        self.virtual_rows = True
        render.mark_layer_isolation()

    def mark_clipboard(mut self):
        self.clipboard = True

    def mark_drag_out(mut self):
        self.drag_out = True

    def mark_tiff_to_png(mut self):
        self.tiff_to_png = True

    def mark_static_html_snapshot(mut self):
        self.static_html_snapshot = True

    def mark_file_dialog(mut self):
        self.file_dialog = True

    def mark_popup_menu(mut self, mut render: RenderUsed):
        self.popup_menu = True
        render.mark_layer_isolation()

    def mark_share(mut self):
        self.share = True

    def mark_auth_session(mut self):
        self.auth_session = True

    def mark_user_presence(mut self):
        self.user_presence = True

    def mark_payment(mut self):
        self.payment = True

    def mark_native_view(mut self):
        self.native_view = True

    def mark_app_drag(mut self):
        self.app_drag = True

    def mark_text_gradient(mut self):
        self.text_gradient = True

    def mark_subtree_capture(mut self):
        self.subtree_capture = True

    def mark_retained_region(mut self, mut render: RenderUsed):
        self.retained_region = True
        render.mark_layer_isolation()

    def mark_elements_read(mut self):
        self.elements_read = True

    def mark_frame_capture(mut self):
        self.frame_capture = True

    def mark_virtual_grid(mut self):
        self.virtual_grid = True

    # Queries. The ones that fold in a parent latch follow upstream's `||` order.

    def selection_used(self) -> Bool:
        return self.edit or self.selection

    def clipboard_used(self) -> Bool:
        return self.clipboard or self.selection_used()

    def drag_out_used(self) -> Bool:
        return self.drag_out or self.selection_used()

    def file_dialog_used(self) -> Bool:
        return self.file_dialog

    def popup_menu_used(self) -> Bool:
        return self.popup_menu or self.selection_used()

    def share_used(self) -> Bool:
        return self.share

    def auth_session_used(self) -> Bool:
        return self.auth_session

    def user_presence_used(self) -> Bool:
        return self.user_presence

    def payment_used(self) -> Bool:
        return self.payment

    def app_drag_used(self) -> Bool:
        return self.app_drag

    def text_gradient_used(self) -> Bool:
        return self.text_gradient

    def subtree_capture_used(self) -> Bool:
        return self.subtree_capture

    def retained_region_used(self) -> Bool:
        return self.retained_region

    def elements_read_used(self) -> Bool:
        return self.elements_read

    def frame_capture_used(self) -> Bool:
        return self.frame_capture

    def virtual_grid_used(self) -> Bool:
        return self.virtual_grid
