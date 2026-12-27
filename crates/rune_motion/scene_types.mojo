# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Public value types of the scene (`scene.rs`): Phase, Mount, Travel, LayoutAnim, NodeSpec, Mask,
Presented, Handover, FrameOutput.

They live in their own file so `trace.mojo` (which writes `Presented`) and `scene.mojo` (which owns a
`MotionTrace`) do not import each other. `LayoutAnim`'s `INSTANT` comparison (`anim == LayoutAnim::INSTANT`
upstream) is `LayoutAnim.eq_instant()`.
"""
from rune_motion.curve import Anim, Blend, Curve, Velocity
from rune_motion.props import NodeId
from rune_motion.spring import Spring, SpringPair
from rune_motion.store import MotionEvent
from rune_motion.transition import Transition
from rune_motion.value import Color, Corners, Rect, Sides, Transform, Vec2

comptime WIDTH_LEAD: Float32 = 0.78


union Phase(Copyable, ImplicitlyCopyable):
    """Where a node is in its life."""
    case Entering()
    case Present()
    case Exiting(UInt32)  # generation guards against stale exits

    def __eq__(self, o: Self) -> Bool:
        match self:
            case Phase.Entering():
                return o.is_entering()
            case Phase.Present():
                return o.is_present()
            case Phase.Exiting(g):
                match o:
                    case Phase.Exiting(h):
                        return g == h
                    case _:
                        return False

    def is_entering(self) -> Bool:
        match self:
            case Phase.Entering():
                return True
            case _:
                return False

    def is_present(self) -> Bool:
        match self:
            case Phase.Present():
                return True
            case _:
                return False

    def is_exiting(self) -> Bool:
        match self:
            case Phase.Exiting(_):
                return True
            case _:
                return False

    def generation(self) -> UInt32:
        match self:
            case Phase.Exiting(g):
                return g
            case _:
                return 0


enum Mount(Copyable, ImplicitlyCopyable, Equatable):
    """Whether an insert is part of the first build (no animation) or a later change."""
    case Initial
    case Animated


enum Travel(Copyable, ImplicitlyCopyable, Equatable):
    """The coordinate space layout motion is tracked in."""
    case Parent
    case Screen


struct LeadPair(Copyable):
    var lead: Anim
    var trail: Anim

    def __init__(out self, lead: Anim, trail: Anim):
        self.lead = lead.copy()
        self.trail = trail.copy()


def anim_is_const_instant(a: Anim) -> Bool:
    """`a == Anim::INSTANT` (structural equality with the INSTANT constant)."""
    var curve_instant = False
    match a.curve:
        case Curve.Instant():
            curve_instant = True
        case _:
            pass
    var blend_auto = a.blend == Blend.Auto
    var vel_inherit = False
    match a.velocity:
        case Velocity.Inherit():
            vel_inherit = True
        case _:
            pass
    return (
        curve_instant and a.delay == 0.0 and blend_auto and vel_inherit and a.token == 0
        and (not a.preserve_reduced_easing) and (not a.rest_within)
    )


struct LayoutAnim(Copyable):
    """How a frame change animates: per-axis curves, directional edge lead, and travel space."""
    var x: Anim
    var y: Anim
    var lead: Optional[LeadPair]
    var travel: Travel

    def __init__(out self, x: Anim, y: Anim, lead: Optional[LeadPair], travel: Travel):
        self.x = x.copy()
        self.y = y.copy()
        self.lead = lead.copy()
        self.travel = travel

    @staticmethod
    def new(anim: Anim) -> LayoutAnim:
        return LayoutAnim(anim, anim, Optional[LeadPair](), Travel.Parent)

    @staticmethod
    def from_spring(s: Spring) -> LayoutAnim:
        return LayoutAnim.new(Anim.from_spring(s))

    @staticmethod
    def from_spring_pair(p: SpringPair) -> LayoutAnim:
        return LayoutAnim.new(Anim.from_spring(p.enter))

    @staticmethod
    def axes(x: Anim, y: Anim) -> LayoutAnim:
        return LayoutAnim(x, y, Optional[LeadPair](), Travel.Parent)

    def width_leads(var self) -> LayoutAnim:
        """The X axis springs faster (duration x 0.78)."""
        match self.x.curve:
            case Curve.Spring(s):
                self.x.curve = Curve.Spring(Spring(s.duration * WIDTH_LEAD, s.bounce))
            case _:
                pass
        return self^

    def with_lead(var self, lead: Anim, trail: Anim) -> LayoutAnim:
        self.lead = Optional[LeadPair](LeadPair(lead, trail))
        return self^

    def screen(var self) -> LayoutAnim:
        self.travel = Travel.Screen
        return self^

    @staticmethod
    def INSTANT() -> LayoutAnim:
        return LayoutAnim(Anim.INSTANT(), Anim.INSTANT(), Optional[LeadPair](), Travel.Parent)

    def eq_instant(self) -> Bool:
        """`self == LayoutAnim::INSTANT`."""
        return (
            anim_is_const_instant(self.x) and anim_is_const_instant(self.y) and (not self.lead)
            and self.travel == Travel.Parent
        )

    def is_instant(self) -> Bool:
        if not (self.x.is_instant() and self.y.is_instant()):
            return False
        if self.lead:
            return self.lead.value().lead.is_instant() and self.lead.value().trail.is_instant()
        return True


struct NodeSpec(Copyable):
    """What the app side sends when a keyed node appears."""
    var parent: Optional[NodeId]
    var frame: Rect
    var opacity: Float32
    var radius: Corners
    var fill: Color
    var transition: Transition

    def __init__(out self, frame: Rect):
        self.parent = Optional[NodeId]()
        self.frame = frame
        self.opacity = 1.0
        self.radius = Corners()
        self.fill = Color.TRANSPARENT()
        self.transition = Transition.opacity()

    def with_parent(var self, parent: NodeId) -> NodeSpec:
        self.parent = Optional[NodeId](parent)
        return self^

    def with_opacity(var self, o: Float32) -> NodeSpec:
        self.opacity = o
        return self^

    def with_radius(var self, r: Corners) -> NodeSpec:
        self.radius = r
        return self^

    def with_fill(var self, c: Color) -> NodeSpec:
        self.fill = c
        return self^

    def with_transition(var self, t: Transition) -> NodeSpec:
        self.transition = t
        return self^


@fieldwise_init
struct Mask(Copyable, ImplicitlyCopyable, Defaultable, Equatable):
    """A soft clip: how far each side is pulled in, and how wide the gradient ramp on that side is."""
    var inset: Sides
    var feather: Sides

    def __init__(out self):
        self.inset = Sides()
        self.feather = Sides()

    def is_none(self) -> Bool:
        return self.inset == Sides() and self.feather == Sides()


@fieldwise_init
struct Presented(Copyable, ImplicitlyCopyable):
    """Everything the renderer needs to draw one node this frame."""
    var node: NodeId
    var parent: Optional[NodeId]
    var rect: Rect
    var opacity: Float32
    var transform: Transform
    var anchor: Vec2
    var blur: Float32
    var radius: Corners
    var fill: Color
    var mask: Mask
    var phase: Phase
    var in_flow: Bool
    var flags: UInt32
    var draw: Float32

    def affine(self) -> SIMD[DType.float32, 8]:
        return self.transform.to_affine(self.anchor)


@fieldwise_init
struct Handover(Copyable, ImplicitlyCopyable):
    """One matched-geometry handover: `from_` left the scene and `to` took over from `start` to `end`."""
    var from_: NodeId
    var to: NodeId
    var start: Rect
    var end: Rect
