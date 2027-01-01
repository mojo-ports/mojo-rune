# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/rare/mod.rs (ElCold, ElRare),
# crates/rune-el/src/el/rare/cold.rs (the `Empty` defaults), crates/rune-el/src/el/scroll.rs (ScrollEdges,
# the `scroll_margin` and anchor setters).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cold element storage: `ElCold` and `ElRare`, and `ScrollEdges`, the scroll fields of `ElRare`.

Upstream `ElCold` holds an `Rc`-shared `ElRare` (`Cold<ElRare>`) and about 100 rarely set fields. This port keeps the
subset below, with upstream defaults. Stored as data only; nothing reads it yet.

Not ported, with the reason:
- `ScrollEdges.fade_style` (`FadeStyle`, with stops and end fades) and `drag_auto_scroll` (`DragAutoScroll`): not in
  rune_el yet. `El::scroll_fade` and `El::drag_auto_scroll` are not ported.
- `ElRare`: the other ~90 fields (motion, growth, virtual lists, portals, live regions, native views, ...).
- `ElCold`: `focus`, `memo`, `input`, `a11y`, `label`, `help`, `scroll`, `scroll_axes`, `help_side`, and the
  debug-only source fields. `label` lives on `ElNode` and `motion` on `ElNode`; neither moved here.
"""
from rune_core.color_matrix import ColorMatrix
from rune_motion.curve import Anim
from rune_motion.spring import Spring
from rune_motion.transition import Transition
from rune_text_types.tt_direction import Direction


comptime ANCHOR_VIEWPORT: UInt8 = 1
comptime ANCHOR_OFF_TOP: UInt8 = 2
comptime ALWAYS_BOUNCE_X: UInt8 = 1
comptime ALWAYS_BOUNCE_Y: UInt8 = 2
comptime ALWAYS_BOUNCE_BOTH: UInt8 = 3
comptime KEEP_UNDER_REDUCED_MOTION: UInt8 = 4


enum ElOverscroll(Copyable, ImplicitlyCopyable, Equatable):
    """`OverscrollBehavior`: the default is `Auto`."""

    case Auto
    case Contain
    case None_


enum ElKeyboardDismiss(Copyable, ImplicitlyCopyable, Equatable):
    """`KeyboardDismissMode`: the default is `None`."""

    case None_
    case OnDrag
    case Interactive


struct ScrollEdges(Copyable, ImplicitlyCopyable):
    """`ScrollEdges` without `fade_style` and `drag_auto_scroll` (see the module docs)."""

    var fade: Float32
    var margin: Float32
    var anchor: UInt8
    var no_anchor: Bool
    var resize_proportion: Bool
    var x_wheel: Bool
    var overscroll_x: ElOverscroll
    var overscroll_y: ElOverscroll
    var keyboard_dismiss: ElKeyboardDismiss
    var always_bounce: UInt8

    def __init__(out self):
        self.fade = 0.0
        self.margin = 0.0
        self.anchor = 0
        self.no_anchor = False
        self.resize_proportion = False
        self.x_wheel = False
        self.overscroll_x = ElOverscroll.Auto
        self.overscroll_y = ElOverscroll.Auto
        self.keyboard_dismiss = ElKeyboardDismiss.None_
        self.always_bounce = 0

    def set_margin(mut self, pts: Float32):
        """`scroll_margin`: negative clamps to 0 (Rust `f32::max`, so NaN also gives 0)."""
        self.margin = pts if pts > 0.0 else Float32(0.0)

    def anchor_viewport(mut self):
        """`scroll_anchor`."""
        self.anchor = self.anchor | ANCHOR_VIEWPORT
        self.no_anchor = False

    def anchor_off_top(mut self):
        """`scroll_anchor_off_top`."""
        self.anchor = self.anchor | ANCHOR_OFF_TOP
        self.no_anchor = False

    def no_anchor_set(mut self):
        """`no_scroll_anchor`: clears the anchor bits and sets `no_anchor`."""
        self.anchor = 0
        self.no_anchor = True


struct ElRare(Copyable):
    """The rare fields this port stores: the scroll edges, and the stored fields of the backdrop, delay, child-exit,
    direction and growth parts (86.31). Stored as data only; the runtime that reads them is not ported."""

    var scroll_edges: ScrollEdges
    # backdrop.mojo: `backdrop_blur` sigma (points, `0` is off) and the colour matrix applied with it.
    var backdrop_blur: Float32
    var backdrop_color_matrix: Optional[ColorMatrix]
    # delay.mojo: seconds the entrance and the exit wait.
    var enter_delay: Float32
    var exit_delay: Float32
    # child_exit.mojo: the exit a parent gives its removed children, and the override curves.
    var child_exit: Optional[Transition]
    var child_exit_motion: Optional[Anim]
    var child_exit_opacity_motion: Optional[Anim]
    var keep_own_exit: Bool
    # direction.mojo: the element's own direction, `unmirrored`, and `mirror_in_rtl`.
    var dir: Optional[Direction]
    var unmirrored: Bool
    var mirror_in_rtl: Bool
    # growth.mojo: streaming and whole-arrival flags, the joined row face, adaptive stream clearance, fold glide.
    var streaming: Bool
    var whole: Bool
    var joined_row_face: Optional[String]
    var adaptive_stream: Optional[Float32]
    var fold_glide: Optional[Spring]
    var fold_feather: Optional[Float32]

    def __init__(out self):
        self.scroll_edges = ScrollEdges()
        self.backdrop_blur = 0.0
        self.backdrop_color_matrix = Optional[ColorMatrix]()
        self.enter_delay = 0.0
        self.exit_delay = 0.0
        self.child_exit = Optional[Transition]()
        self.child_exit_motion = Optional[Anim]()
        self.child_exit_opacity_motion = Optional[Anim]()
        self.keep_own_exit = False
        self.dir = Optional[Direction]()
        self.unmirrored = False
        self.mirror_in_rtl = False
        self.streaming = False
        self.whole = False
        self.joined_row_face = Optional[String]()
        self.adaptive_stream = Optional[Float32]()
        self.fold_glide = Optional[Spring]()
        self.fold_feather = Optional[Float32]()


struct ElCold(Copyable):
    """The cold fields this port stores, with upstream defaults; `rare` is the `ElRare` part."""

    var rare: ElRare
    var time_scale: Float32
    var trace_name: Optional[String]
    var help_cut: Bool
    var help_open: Bool
    var selection_enabled: Optional[Bool]
    var trailing_space_on_double_click: Optional[Bool]
    var freeze_while_selected: Optional[Bool]

    def __init__(out self):
        self.rare = ElRare()
        self.time_scale = 1.0
        self.trace_name = Optional[String]()
        self.help_cut = False
        self.help_open = False
        self.selection_enabled = Optional[Bool]()
        self.trailing_space_on_double_click = Optional[Bool]()
        self.freeze_while_selected = Optional[Bool]()
