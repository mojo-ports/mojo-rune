# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-headless/src/swipe_row.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Headless row swipe-actions state machine and key helpers.

Coordinates swipe-to-reveal action trays across a list with at most one open row at a time,
partial-reveal threshold and velocity flick snapping, full-swipe first-action commit with a
hysteresis-guarded haptic latch, and an open context-menu anchor.

Stepped deterministically via `SwipeState.step` with zero wall-clock calls (`now` seconds are
supplied by the caller).

Deviations from upstream, forced by Mojo 1.3:
- Rust's enums with payloads (`SwipePhase`, `SwipeEvent`, `SwipeEffect`) are structs with a `kind`
  tag and the payload fields; `Option` payloads are `Optional`.
- Side (`SwipeSide`) is a small struct with `leading()` and `trailing()` constructors.
- Builder methods are `with_*` because Mojo fields and methods cannot share a name.
- The two closures (`clamp_mag`, `settle_side`) become helper functions and methods.
- `SwipeState::open_row` and `context_menu_for` return the id or point as `Optional`, not a
  reference; `open_side` is a separate accessor for the side.
- The `SwipeRowBounds::new` constructor is `SwipeRowBounds.make`.
"""

from std.math import inf, isfinite, isnan
from rune_core.machine import Effects
from rune_headless.grip import Point


comptime DEFAULT_ACTION_WIDTH: Float32 = 76.0
comptime DEFAULT_REVEAL_THRESHOLD: Float32 = 0.45
comptime DEFAULT_FULL_SWIPE_FRACTION: Float32 = 0.62
comptime DEFAULT_FULL_SWIPE_HYSTERESIS: Float32 = 0.06
comptime DEFAULT_SWIPE_VELOCITY: Float32 = 300.0
comptime DEFAULT_OVERSWIPE_LIMIT: Float32 = 48.0

comptime MIN_VELOCITY_DT: Float64 = 1e-4
comptime STALE_VELOCITY_DT: Float64 = 0.12
comptime FLICK_COMMIT_STALE_VELOCITY_DT: Float64 = 0.08
comptime VELOCITY_EMA_ALPHA: Float32 = 0.65
comptime FULL_SWIPE_TRAY_CLEARANCE: Float32 = 24.0
comptime MAX_FULL_SWIPE_FRACTION: Float32 = 0.90
comptime F32_EPS: Float32 = 1.1920928955078125e-07

comptime PHASE_CLOSED = 0
comptime PHASE_DRAGGING = 1
comptime PHASE_OPEN = 2

comptime EV_DRAG_START = 0
comptime EV_DRAG_MOVE = 1
comptime EV_DRAG_END = 2
comptime EV_DRAG_CANCEL = 3
comptime EV_OPEN = 4
comptime EV_CLOSE = 5
comptime EV_CLOSE_ROW = 6
comptime EV_OPEN_CONTEXT_MENU = 7
comptime EV_CLOSE_CONTEXT_MENU = 8

comptime FX_OPENED = 0
comptime FX_CLOSED = 1
comptime FX_FULL_SWIPE_ARMED = 2
comptime FX_FULL_SWIPE_DISARMED = 3
comptime FX_COMMITTED = 4
comptime FX_CONTEXT_MENU_OPENED = 5
comptime FX_CONTEXT_MENU_CLOSED = 6


def finite_nonneg(v: Float32, fallback: Float32) -> Float32:
    if isfinite(v):
        return max(v, 0.0)
    return fallback


def finite_pos(v: Float32) -> Optional[Float32]:
    if isfinite(v) and v > 0.0:
        return Optional[Float32](v)
    return None


def finite_clamp(v: Float32, lo: Float32, hi: Float32, fb: Float32) -> Float32:
    if isfinite(v):
        return min(max(v, lo), hi)
    return fb


def finite_time(now: Float64) -> Float64:
    if isfinite(now):
        return now
    return 0.0


def finite_delta(v: Float32) -> Float32:
    if isfinite(v):
        return v
    return 0.0


def _rubber_band(excess: Float32, limit: Float32) -> Float32:
    if not isfinite(excess) or excess <= 0.0 or limit <= 0.0:
        return 0.0
    return (excess * limit) / (excess + limit)


def swipe_content_key(key: String) -> String:
    """Standard swipe row sliding foreground content key: `{key}-content`."""
    return key + "-content"


def swipe_action_key(row_key: String, action_id: String) -> String:
    """Standard revealed swipe action button key: `{row_key}-action-{action_id}`."""
    return row_key + "-action-" + action_id


def swipe_menu_key(key: String) -> String:
    """Standard companion context-menu overlay key: `{key}-context-menu`."""
    return key + "-context-menu"


@fieldwise_init
struct SwipeSide(Copyable, ImplicitlyCopyable, Equatable):
    """Which edge of a row hosts a revealed swipe action tray. Leading is revealed by a positive
    logical offset, trailing by a negative one."""
    var raw: Int

    @staticmethod
    def leading() -> SwipeSide:
        return SwipeSide(0)

    @staticmethod
    def trailing() -> SwipeSide:
        return SwipeSide(1)

    def __eq__(self, o: SwipeSide) -> Bool:
        return self.raw == o.raw


def _opt_side_is(s: Optional[SwipeSide], side: SwipeSide) -> Bool:
    return Bool(s) and s.value() == side


def _opt_side_eq(a: Optional[SwipeSide], b: Optional[SwipeSide]) -> Bool:
    if Bool(a) != Bool(b):
        return False
    if not Bool(a):
        return True
    return a.value() == b.value()


struct SwipeConfig(Copyable, ImplicitlyCopyable):
    """Thresholds and defaults for `SwipeState`."""
    var action_width: Float32
    var reveal_threshold: Float32
    var full_swipe_fraction: Float32
    var full_swipe_hysteresis: Float32
    var flick_velocity: Float32
    var leading_full_swipe: Bool
    var trailing_full_swipe: Bool
    var overswipe_limit: Float32

    def __init__(out self):
        self.action_width = DEFAULT_ACTION_WIDTH
        self.reveal_threshold = DEFAULT_REVEAL_THRESHOLD
        self.full_swipe_fraction = DEFAULT_FULL_SWIPE_FRACTION
        self.full_swipe_hysteresis = DEFAULT_FULL_SWIPE_HYSTERESIS
        self.flick_velocity = DEFAULT_SWIPE_VELOCITY
        self.leading_full_swipe = True
        self.trailing_full_swipe = True
        self.overswipe_limit = DEFAULT_OVERSWIPE_LIMIT

    @staticmethod
    def default() -> SwipeConfig:
        return SwipeConfig()

    def with_action_width(self, width: Float32) -> SwipeConfig:
        var c = self.copy()
        c.action_width = max(finite_nonneg(width, DEFAULT_ACTION_WIDTH), 1.0)
        return c^

    def with_reveal_threshold(self, fraction: Float32) -> SwipeConfig:
        var c = self.copy()
        c.reveal_threshold = finite_clamp(fraction, 0.05, 0.95, DEFAULT_REVEAL_THRESHOLD)
        return c^

    def with_full_swipe_fraction(self, fraction: Float32) -> SwipeConfig:
        var c = self.copy()
        c.full_swipe_fraction = finite_clamp(
            fraction, 0.25, MAX_FULL_SWIPE_FRACTION, DEFAULT_FULL_SWIPE_FRACTION
        )
        return c^

    def with_full_swipe_hysteresis(self, fraction: Float32) -> SwipeConfig:
        var c = self.copy()
        c.full_swipe_hysteresis = finite_clamp(fraction, 0.0, 0.25, DEFAULT_FULL_SWIPE_HYSTERESIS)
        return c^

    def with_flick_velocity(self, velocity: Float32) -> SwipeConfig:
        var c = self.copy()
        c.flick_velocity = finite_nonneg(velocity, DEFAULT_SWIPE_VELOCITY)
        return c^

    def with_leading_full_swipe(self, enabled: Bool) -> SwipeConfig:
        var c = self.copy()
        c.leading_full_swipe = enabled
        return c^

    def with_trailing_full_swipe(self, enabled: Bool) -> SwipeConfig:
        var c = self.copy()
        c.trailing_full_swipe = enabled
        return c^

    def with_overswipe_limit(self, points: Float32) -> SwipeConfig:
        var c = self.copy()
        c.overswipe_limit = finite_nonneg(points, DEFAULT_OVERSWIPE_LIMIT)
        return c^


struct SwipeRowBounds(Copyable, ImplicitlyCopyable):
    """Per-row width and enabled action tray geometry supplied during a swipe gesture."""
    var row_width: Float32
    var leading_width: Float32
    var trailing_width: Float32
    var leading_full_swipe: Bool
    var trailing_full_swipe: Bool

    def __init__(out self):
        self.row_width = 0.0
        self.leading_width = 0.0
        self.trailing_width = 0.0
        self.leading_full_swipe = False
        self.trailing_full_swipe = False

    @staticmethod
    def make(row_width: Float32, leading_count: Int, trailing_count: Int, config: SwipeConfig) -> SwipeRowBounds:
        """Builds sanitized bounds from `row_width`, action counts, and `config`."""
        var w = finite_nonneg(row_width, 0.0)
        var r = SwipeRowBounds()
        r.row_width = w
        r.leading_width = min(Float32(leading_count) * config.action_width, w)
        r.trailing_width = min(Float32(trailing_count) * config.action_width, w)
        r.leading_full_swipe = config.leading_full_swipe and leading_count > 0 and w > 0.0
        r.trailing_full_swipe = config.trailing_full_swipe and trailing_count > 0 and w > 0.0
        return r^

    def tray_width(self, side: SwipeSide) -> Float32:
        if side == SwipeSide.leading():
            return finite_nonneg(self.leading_width, 0.0)
        return finite_nonneg(self.trailing_width, 0.0)

    def allows_full_swipe(self, side: SwipeSide) -> Bool:
        var w = finite_nonneg(self.row_width, 0.0)
        if side == SwipeSide.leading():
            return self.leading_full_swipe and self.leading_width > 0.0 and w > 0.0
        return self.trailing_full_swipe and self.trailing_width > 0.0 and w > 0.0

    def full_swipe_distance(self, config: SwipeConfig, side: SwipeSide) -> Float32:
        """Positive swipe magnitude where full-swipe arms on `side`."""
        var w = finite_nonneg(self.row_width, 0.0)
        if w <= 0.0:
            return inf[DType.float32]()
        var cap = w * MAX_FULL_SWIPE_FRACTION
        var min_past_tray = min(self.tray_width(side) + FULL_SWIPE_TRAY_CLEARANCE, cap)
        return min(max(w * config.full_swipe_fraction, min_past_tray), cap)

    def full_swipe_disarm_distance(self, config: SwipeConfig, side: SwipeSide) -> Float32:
        """Positive swipe magnitude below which an armed full-swipe disarms (with hysteresis)."""
        var w = finite_nonneg(self.row_width, 0.0)
        var arm = self.full_swipe_distance(config, side)
        return max(arm - w * config.full_swipe_hysteresis, min(self.tray_width(side), arm))


struct SwipePhase[Id: ImplicitlyCopyable & Equatable & Deinitable](Copyable):
    """Active swipe phase across a list of rows keyed by `Id`. `kind` is one of PHASE_CLOSED,
    PHASE_DRAGGING, PHASE_OPEN. `side` is the open side, or the side a drag started on."""
    var kind: Int
    var id: Optional[Self.Id]
    var offset: Float32
    var start_offset: Float32
    var side: Optional[SwipeSide]
    var velocity: Float32
    var armed: Optional[SwipeSide]

    def __init__(out self):
        self.kind = PHASE_CLOSED
        self.id = None
        self.offset = 0.0
        self.start_offset = 0.0
        self.side = None
        self.velocity = 0.0
        self.armed = None


@fieldwise_init
struct SwipeContextMenu[Id: ImplicitlyCopyable & Equatable & Deinitable](Copyable):
    """Open context-menu anchor stored inside `SwipeState`."""
    var id: Self.Id
    var point: Point


struct SwipeEvent[Id: ImplicitlyCopyable & Equatable & Deinitable](Copyable):
    """Events fed into `SwipeState.step`. Build with the static constructors."""
    var kind: Int
    var id: Optional[Self.Id]
    var logical_dx: Float32
    var bounds: SwipeRowBounds
    var now: Float64
    var side: Optional[SwipeSide]
    var width: Float32
    var point: Point

    def __init__(out self):
        self.kind = EV_CLOSE
        self.id = None
        self.logical_dx = 0.0
        self.bounds = SwipeRowBounds()
        self.now = 0.0
        self.side = None
        self.width = 0.0
        self.point = Point(0.0, 0.0)

    @staticmethod
    def drag_start(id: Self.Id, bounds: SwipeRowBounds, now: Float64) -> SwipeEvent[Self.Id]:
        var e = SwipeEvent[Self.Id]()
        e.kind = EV_DRAG_START
        e.id = Optional[Self.Id](id)
        e.bounds = bounds
        e.now = now
        return e^

    @staticmethod
    def drag_move(id: Self.Id, logical_dx: Float32, bounds: SwipeRowBounds, now: Float64) -> SwipeEvent[Self.Id]:
        var e = SwipeEvent[Self.Id]()
        e.kind = EV_DRAG_MOVE
        e.id = Optional[Self.Id](id)
        e.logical_dx = logical_dx
        e.bounds = bounds
        e.now = now
        return e^

    @staticmethod
    def drag_end(id: Self.Id, logical_dx: Float32, bounds: SwipeRowBounds, now: Float64) -> SwipeEvent[Self.Id]:
        var e = SwipeEvent[Self.Id]()
        e.kind = EV_DRAG_END
        e.id = Optional[Self.Id](id)
        e.logical_dx = logical_dx
        e.bounds = bounds
        e.now = now
        return e^

    @staticmethod
    def drag_cancel(id: Self.Id) -> SwipeEvent[Self.Id]:
        var e = SwipeEvent[Self.Id]()
        e.kind = EV_DRAG_CANCEL
        e.id = Optional[Self.Id](id)
        return e^

    @staticmethod
    def open(id: Self.Id, side: SwipeSide, width: Float32) -> SwipeEvent[Self.Id]:
        var e = SwipeEvent[Self.Id]()
        e.kind = EV_OPEN
        e.id = Optional[Self.Id](id)
        e.side = Optional[SwipeSide](side)
        e.width = width
        return e^

    @staticmethod
    def close() -> SwipeEvent[Self.Id]:
        var e = SwipeEvent[Self.Id]()
        e.kind = EV_CLOSE
        return e^

    @staticmethod
    def close_row(id: Self.Id) -> SwipeEvent[Self.Id]:
        var e = SwipeEvent[Self.Id]()
        e.kind = EV_CLOSE_ROW
        e.id = Optional[Self.Id](id)
        return e^

    @staticmethod
    def open_context_menu(id: Self.Id, point: Point) -> SwipeEvent[Self.Id]:
        var e = SwipeEvent[Self.Id]()
        e.kind = EV_OPEN_CONTEXT_MENU
        e.id = Optional[Self.Id](id)
        e.point = point
        return e^

    @staticmethod
    def close_context_menu() -> SwipeEvent[Self.Id]:
        var e = SwipeEvent[Self.Id]()
        e.kind = EV_CLOSE_CONTEXT_MENU
        return e^


@fieldwise_init
struct SwipeEffect[Id: ImplicitlyCopyable & Equatable & Deinitable](Copyable, Equatable):
    """Side effects emitted by `SwipeState.step`. `kind` is one of the FX_* constants; `side` is
    set for the side-carrying kinds."""
    var kind: Int
    var id: Self.Id
    var side: Optional[SwipeSide]

    @staticmethod
    def opened(id: Self.Id, side: SwipeSide) -> SwipeEffect[Self.Id]:
        return SwipeEffect[Self.Id](FX_OPENED, id, Optional[SwipeSide](side))

    @staticmethod
    def closed(id: Self.Id) -> SwipeEffect[Self.Id]:
        return SwipeEffect[Self.Id](FX_CLOSED, id, None)

    @staticmethod
    def full_swipe_armed(id: Self.Id, side: SwipeSide) -> SwipeEffect[Self.Id]:
        return SwipeEffect[Self.Id](FX_FULL_SWIPE_ARMED, id, Optional[SwipeSide](side))

    @staticmethod
    def full_swipe_disarmed(id: Self.Id, side: SwipeSide) -> SwipeEffect[Self.Id]:
        return SwipeEffect[Self.Id](FX_FULL_SWIPE_DISARMED, id, Optional[SwipeSide](side))

    @staticmethod
    def committed(id: Self.Id, side: SwipeSide) -> SwipeEffect[Self.Id]:
        return SwipeEffect[Self.Id](FX_COMMITTED, id, Optional[SwipeSide](side))

    @staticmethod
    def context_menu_opened(id: Self.Id) -> SwipeEffect[Self.Id]:
        return SwipeEffect[Self.Id](FX_CONTEXT_MENU_OPENED, id, None)

    @staticmethod
    def context_menu_closed(id: Self.Id) -> SwipeEffect[Self.Id]:
        return SwipeEffect[Self.Id](FX_CONTEXT_MENU_CLOSED, id, None)

    def __eq__(self, o: SwipeEffect[Self.Id]) -> Bool:
        return self.kind == o.kind and self.id == o.id and _opt_side_eq(self.side, o.side)


def _clamp_mag(bounds: SwipeRowBounds, row_w: Float32, mag: Float32, side: SwipeSide, limit: Float32) -> Float32:
    var tray = bounds.tray_width(side)
    if tray <= 0.0:
        return 0.0
    if bounds.allows_full_swipe(side):
        return min(mag, row_w)
    if mag > tray:
        return tray + _rubber_band(mag - tray, limit)
    return mag


struct SwipeState[Id: ImplicitlyCopyable & Equatable & Deinitable](Copyable):
    """App-owned list-level swipe state machine: single open row, drag offset, commit-haptic
    latch, and open context-menu anchor."""
    var config: SwipeConfig
    var phase: SwipePhase[Self.Id]
    var menu: Optional[SwipeContextMenu[Self.Id]]
    var reduced_motion: Bool
    var last_dx: Float32
    var last_time: Float64
    var last_move_time: Float64
    var has_velocity: Bool
    var flick_commit_velocity: Float32
    var has_flick_velocity: Bool
    var full_swipe_distance: Optional[Float32]
    var full_swipe_flick_velocity: Optional[Float32]
    var full_swipe_flick_min_distance: Float32

    def __init__(out self):
        self.config = SwipeConfig()
        self.phase = SwipePhase[Self.Id]()
        self.menu = None
        self.reduced_motion = False
        self.last_dx = 0.0
        self.last_time = 0.0
        self.last_move_time = 0.0
        self.has_velocity = False
        self.flick_commit_velocity = 0.0
        self.has_flick_velocity = False
        self.full_swipe_distance = None
        self.full_swipe_flick_velocity = None
        self.full_swipe_flick_min_distance = 0.0

    @staticmethod
    def with_config(config: SwipeConfig) -> SwipeState[Self.Id]:
        var s = SwipeState[Self.Id]()
        s.config = config
        return s^

    def set_config(mut self, config: SwipeConfig):
        self.config = config

    def set_reduced_motion(mut self, reduced: Bool):
        self.reduced_motion = reduced

    def set_full_swipe_distance(mut self, points: Optional[Float32]):
        """Sets an explicit full-swipe commit distance in logical points, or clears it. `None`,
        non-finite, or `<= 0.0` restores the default fraction and tray floor."""
        if points:
            self.full_swipe_distance = finite_pos(points.value())
        else:
            self.full_swipe_distance = None

    def with_full_swipe_distance(self, points: Float32) -> SwipeState[Self.Id]:
        var s = self.copy()
        s.set_full_swipe_distance(Optional[Float32](points))
        return s^

    def full_swipe_distance_for(self, bounds: SwipeRowBounds, side: SwipeSide) -> Float32:
        """Effective positive swipe magnitude where full-swipe arms on `side` for `bounds`."""
        if not Bool(self.full_swipe_distance):
            return bounds.full_swipe_distance(self.config, side)
        var dist = self.full_swipe_distance.value()
        var w = finite_nonneg(bounds.row_width, 0.0)
        if w <= 0.0:
            return inf[DType.float32]()
        return min(dist, w)

    def full_swipe_disarm_distance_for(self, bounds: SwipeRowBounds, side: SwipeSide) -> Float32:
        """Effective positive swipe magnitude below which an armed full-swipe disarms on `side`."""
        if not Bool(self.full_swipe_distance):
            return bounds.full_swipe_disarm_distance(self.config, side)
        var arm = self.full_swipe_distance_for(bounds, side)
        if not isfinite(arm):
            return inf[DType.float32]()
        var hyst = finite_clamp(self.config.full_swipe_hysteresis, 0.0, 0.25, DEFAULT_FULL_SWIPE_HYSTERESIS)
        return max(arm * (1.0 - hyst), 0.0)

    def set_full_swipe_flick(mut self, velocity: Optional[Float32], min_distance: Float32):
        """Enables flick-to-commit on release when signed velocity is at least `velocity` (pt/s)
        and travel toward the side is at least `min_distance`. `None`, a non-finite or `<= 0.0`
        velocity, or a non-finite `min_distance` disables it; negative `min_distance` clamps to 0."""
        var v = Optional[Float32]()
        if velocity:
            v = finite_pos(velocity.value())
        if Bool(v) and isfinite(min_distance):
            self.full_swipe_flick_velocity = v
            self.full_swipe_flick_min_distance = max(min_distance, 0.0)
        else:
            self.full_swipe_flick_velocity = None
            self.full_swipe_flick_min_distance = 0.0

    def with_full_swipe_flick(self, velocity: Float32, min_distance: Float32) -> SwipeState[Self.Id]:
        var s = self.copy()
        s.set_full_swipe_flick(Optional[Float32](velocity), min_distance)
        return s^

    def _reset_velocity(mut self):
        self.last_dx = 0.0
        self.last_time = 0.0
        self.last_move_time = 0.0
        self.has_velocity = False
        self.flick_commit_velocity = 0.0
        self.has_flick_velocity = False

    def _record_velocity(mut self, dx: Float32, now: Float64, prev_v: Float32) -> Float32:
        var dt = now - self.last_time
        var delta = dx - self.last_dx
        if isnan(dt) or dt < 0.0:
            return prev_v
        var since_last_move = now - self.last_move_time
        if dt > STALE_VELOCITY_DT or since_last_move > STALE_VELOCITY_DT:
            self.has_velocity = False
        if dt > FLICK_COMMIT_STALE_VELOCITY_DT or since_last_move > FLICK_COMMIT_STALE_VELOCITY_DT:
            self.flick_commit_velocity = 0.0
            self.has_flick_velocity = False
        var v: Float32 = 0.0
        if dt >= MIN_VELOCITY_DT and abs(delta) > F32_EPS:
            var inst = delta / Float32(dt)
            var blended = inst
            if self.has_velocity:
                blended = VELOCITY_EMA_ALPHA * inst + (1.0 - VELOCITY_EMA_ALPHA) * prev_v
            if self.has_flick_velocity:
                self.flick_commit_velocity = (
                    VELOCITY_EMA_ALPHA * inst + (1.0 - VELOCITY_EMA_ALPHA) * self.flick_commit_velocity
                )
            else:
                self.flick_commit_velocity = inst
            self.has_velocity = True
            self.has_flick_velocity = True
            self.last_move_time = now
            v = blended
        elif self.has_velocity:
            v = prev_v
        if abs(delta) > F32_EPS or dt >= MIN_VELOCITY_DT:
            self.last_dx = dx
            self.last_time = now
        return v

    def _clamp_offset(self, raw: Float32, bounds: SwipeRowBounds) -> Float32:
        var row_w = finite_nonneg(bounds.row_width, 0.0)
        var limit = self.config.overswipe_limit
        if raw > 0.0:
            return _clamp_mag(bounds, row_w, raw, SwipeSide.leading(), limit)
        if raw < 0.0:
            return -_clamp_mag(bounds, row_w, -raw, SwipeSide.trailing(), limit)
        return 0.0

    def _id_is(self, opt: Optional[Self.Id], id: Self.Id) -> Bool:
        return Bool(opt) and opt.value() == id

    def is_open(self, id: Self.Id) -> Bool:
        return self.phase.kind == PHASE_OPEN and self._id_is(self.phase.id, id)

    def is_dragging(self, id: Self.Id) -> Bool:
        return self.phase.kind == PHASE_DRAGGING and self._id_is(self.phase.id, id)

    def open_row(self) -> Optional[Self.Id]:
        if self.phase.kind == PHASE_OPEN:
            return self.phase.id
        return None

    def open_side(self) -> Optional[SwipeSide]:
        if self.phase.kind == PHASE_OPEN:
            return self.phase.side
        return None

    def offset_for(self, id: Self.Id) -> Float32:
        if (self.phase.kind == PHASE_DRAGGING or self.phase.kind == PHASE_OPEN) and self._id_is(self.phase.id, id):
            return self.phase.offset
        return 0.0

    def physical_offset_for(self, id: Self.Id, rtl: Bool) -> Float32:
        var off = self.offset_for(id)
        if rtl:
            return -off
        return off

    def armed_side(self, id: Self.Id) -> Optional[SwipeSide]:
        if self.phase.kind == PHASE_DRAGGING and self._id_is(self.phase.id, id):
            return self.phase.armed
        return None

    def context_menu(self) -> Optional[SwipeContextMenu[Self.Id]]:
        return self.menu.copy()

    def context_menu_for(self, id: Self.Id) -> Optional[Point]:
        if Bool(self.menu) and self.menu.value().id == id:
            return Optional[Point](self.menu.value().point)
        return None

    def close(mut self) -> Effects[SwipeEffect[Self.Id]]:
        return self.step(SwipeEvent[Self.Id].close())

    def close_row(mut self, id: Self.Id) -> Effects[SwipeEffect[Self.Id]]:
        return self.step(SwipeEvent[Self.Id].close_row(id))

    def open_context_menu(mut self, id: Self.Id, point: Point) -> Effects[SwipeEffect[Self.Id]]:
        return self.step(SwipeEvent[Self.Id].open_context_menu(id, point))

    def close_context_menu(mut self) -> Effects[SwipeEffect[Self.Id]]:
        return self.step(SwipeEvent[Self.Id].close_context_menu())

    def _settle_side(self, bounds: SwipeRowBounds, side: SwipeSide, mag: Float32, signed_v: Float32) -> Optional[Float32]:
        var tray = bounds.tray_width(side)
        if tray <= 0.0:
            return None
        var flick = self.config.flick_velocity
        var open_it = signed_v >= flick or (signed_v > -flick and mag >= tray * self.config.reveal_threshold)
        if open_it:
            return Optional[Float32](tray)
        return None

    def _flick_commit_side(
        self, offset: Float32, start_offset: Float32, fresh_v: Float32, bounds: SwipeRowBounds
    ) -> Optional[SwipeSide]:
        if not Bool(self.full_swipe_flick_velocity):
            return None
        var commit_v = self.full_swipe_flick_velocity.value()
        if not isfinite(fresh_v):
            return None
        if offset > 0.0:
            return self._flick_side_check(
                bounds, SwipeSide.leading(), offset, offset - start_offset, fresh_v, commit_v
            )
        if offset < 0.0:
            return self._flick_side_check(
                bounds, SwipeSide.trailing(), -offset, start_offset - offset, -fresh_v, commit_v
            )
        return None

    def _flick_side_check(
        self,
        bounds: SwipeRowBounds,
        side: SwipeSide,
        mag: Float32,
        signed_delta: Float32,
        signed_v: Float32,
        commit_v: Float32,
    ) -> Optional[SwipeSide]:
        if (
            bounds.allows_full_swipe(side)
            and signed_v >= commit_v
            and min(mag, signed_delta) >= self.full_swipe_flick_min_distance
        ):
            return Optional[SwipeSide](side)
        return None

    def _latch_thresholds(self, bounds: SwipeRowBounds, side: SwipeSide, start_offset: Float32) -> Tuple[Float32, Float32]:
        var base_arm = self.full_swipe_distance_for(bounds, side)
        var start_mag = max(start_offset, 0.0) if side == SwipeSide.leading() else max(-start_offset, 0.0)
        if start_mag < base_arm or not isfinite(base_arm):
            return (base_arm, self.full_swipe_disarm_distance_for(bounds, side))
        # Drag began already at or past `base_arm` on `side`: require deliberate outward travel.
        var w = finite_nonneg(bounds.row_width, 0.0)
        var arm = min(start_mag + base_arm, w)
        if arm <= start_mag:
            return (inf[DType.float32](), inf[DType.float32]())
        var hyst = finite_clamp(self.config.full_swipe_hysteresis, 0.0, 0.25, DEFAULT_FULL_SWIPE_HYSTERESIS)
        return (arm, max(arm * (1.0 - hyst), start_mag))

    def _update_latch(
        self,
        id: Self.Id,
        offset: Float32,
        start_offset: Float32,
        bounds: SwipeRowBounds,
        current: Optional[SwipeSide],
        mut fx: Effects[SwipeEffect[Self.Id]],
    ) -> Optional[SwipeSide]:
        var armed = current.copy()
        if Bool(armed):
            var side = armed.value()
            var disarm = self._latch_thresholds(bounds, side, start_offset)[1]
            var mag = offset if side == SwipeSide.leading() else -offset
            if not bounds.allows_full_swipe(side) or mag < disarm:
                fx.push(SwipeEffect[Self.Id].full_swipe_disarmed(id, side))
                armed = None
        if not Bool(armed):
            var has_cand = False
            var side = SwipeSide.leading()
            var mag: Float32 = 0.0
            if offset > 0.0:
                has_cand = True
                side = SwipeSide.leading()
                mag = offset
            elif offset < 0.0:
                has_cand = True
                side = SwipeSide.trailing()
                mag = -offset
            if has_cand and bounds.allows_full_swipe(side):
                if mag >= self._latch_thresholds(bounds, side, start_offset)[0]:
                    fx.push(SwipeEffect[Self.Id].full_swipe_armed(id, side))
                    armed = Optional[SwipeSide](side)
        return armed

    def step(mut self, ev: SwipeEvent[Self.Id]) -> Effects[SwipeEffect[Self.Id]]:
        """Advances the state machine deterministically on `ev`."""
        var fx = Effects[SwipeEffect[Self.Id]].none()

        if ev.kind == EV_DRAG_START:
            var ident = ev.id.value()
            if Bool(self.menu):
                fx.push(SwipeEffect[Self.Id].context_menu_closed(self.menu.value().id))
                self.menu = None
            var start_offset: Float32 = 0.0
            var start_side = Optional[SwipeSide]()
            if self.phase.kind == PHASE_OPEN and self._id_is(self.phase.id, ident):
                start_offset = self.phase.offset
                start_side = self.phase.side.copy()
            elif self.phase.kind == PHASE_OPEN or self.phase.kind == PHASE_DRAGGING:
                fx.push(SwipeEffect[Self.Id].closed(self.phase.id.value()))
            var t = finite_time(ev.now)
            var p = SwipePhase[Self.Id]()
            p.kind = PHASE_DRAGGING
            p.id = Optional[Self.Id](ident)
            p.offset = start_offset
            p.start_offset = start_offset
            p.side = start_side^
            self.phase = p^
            self.last_dx = 0.0
            self.last_time = t
            self.last_move_time = t
            self.has_velocity = False
            self.flick_commit_velocity = 0.0
            self.has_flick_velocity = False
            return fx^

        if ev.kind == EV_DRAG_MOVE:
            if self.phase.kind != PHASE_DRAGGING or not self._id_is(self.phase.id, ev.id.value()):
                return fx^
            var ident = ev.id.value()
            var start_offset = self.phase.start_offset
            var start_side = self.phase.side.copy()
            var velocity = self.phase.velocity
            var armed = self.phase.armed.copy()
            var dx = finite_delta(ev.logical_dx)
            var t = finite_time(ev.now)
            var next_v = self._record_velocity(dx, t, velocity)
            var offset = self._clamp_offset(start_offset + dx, ev.bounds)
            var new_armed = self._update_latch(ident, offset, start_offset, ev.bounds, armed, fx)
            var p = SwipePhase[Self.Id]()
            p.kind = PHASE_DRAGGING
            p.id = Optional[Self.Id](ident)
            p.offset = offset
            p.start_offset = start_offset
            p.side = start_side^
            p.velocity = next_v
            p.armed = new_armed^
            self.phase = p^
            return fx^

        if ev.kind == EV_DRAG_END:
            if self.phase.kind != PHASE_DRAGGING or not self._id_is(self.phase.id, ev.id.value()):
                return fx^
            var ident = ev.id.value()
            var start_offset = self.phase.start_offset
            var start_side = self.phase.side.copy()
            var velocity = self.phase.velocity
            var armed = self.phase.armed.copy()
            var dx = finite_delta(ev.logical_dx)
            var t = finite_time(ev.now)
            var pause_before_release = t - self.last_move_time
            var paused_before_release = pause_before_release > STALE_VELOCITY_DT
            var paused_for_flick_commit = pause_before_release > FLICK_COMMIT_STALE_VELOCITY_DT
            var next_v = self._record_velocity(dx, t, velocity)
            var since_move = t - self.last_move_time
            var fresh_v: Float32 = 0.0
            if not paused_before_release and self.has_velocity and since_move <= STALE_VELOCITY_DT:
                fresh_v = next_v
            var flick_commit_v: Float32 = 0.0
            if (
                not paused_for_flick_commit
                and self.has_flick_velocity
                and since_move <= FLICK_COMMIT_STALE_VELOCITY_DT
            ):
                flick_commit_v = self.flick_commit_velocity
            self._reset_velocity()
            var offset = self._clamp_offset(start_offset + dx, ev.bounds)
            var new_armed = self._update_latch(ident, offset, start_offset, ev.bounds, armed, fx)
            if Bool(new_armed):
                var side = new_armed.value()
                self.phase = SwipePhase[Self.Id]()
                fx.push(SwipeEffect[Self.Id].committed(ident, side))
                return fx^
            var flick_side = self._flick_commit_side(offset, start_offset, flick_commit_v, ev.bounds)
            if Bool(flick_side):
                var side = flick_side.value()
                self.phase = SwipePhase[Self.Id]()
                fx.push(SwipeEffect[Self.Id].full_swipe_armed(ident, side))
                fx.push(SwipeEffect[Self.Id].committed(ident, side))
                return fx^
            if offset > 0.0:
                var w = self._settle_side(ev.bounds, SwipeSide.leading(), offset, fresh_v)
                if Bool(w):
                    var p = SwipePhase[Self.Id]()
                    p.kind = PHASE_OPEN
                    p.id = Optional[Self.Id](ident)
                    p.offset = w.value()
                    p.side = Optional[SwipeSide](SwipeSide.leading())
                    self.phase = p^
                    if not _opt_side_is(start_side, SwipeSide.leading()):
                        fx.push(SwipeEffect[Self.Id].opened(ident, SwipeSide.leading()))
                    return fx^
            if offset < 0.0:
                var w = self._settle_side(ev.bounds, SwipeSide.trailing(), -offset, -fresh_v)
                if Bool(w):
                    var p = SwipePhase[Self.Id]()
                    p.kind = PHASE_OPEN
                    p.id = Optional[Self.Id](ident)
                    p.offset = -w.value()
                    p.side = Optional[SwipeSide](SwipeSide.trailing())
                    self.phase = p^
                    if not _opt_side_is(start_side, SwipeSide.trailing()):
                        fx.push(SwipeEffect[Self.Id].opened(ident, SwipeSide.trailing()))
                    return fx^
            self.phase = SwipePhase[Self.Id]()
            if Bool(start_side):
                fx.push(SwipeEffect[Self.Id].closed(ident))
            return fx^

        if ev.kind == EV_DRAG_CANCEL:
            if self.phase.kind != PHASE_DRAGGING or not self._id_is(self.phase.id, ev.id.value()):
                return fx^
            var ident = ev.id.value()
            var start_offset = self.phase.start_offset
            var start_side = self.phase.side.copy()
            var armed = self.phase.armed.copy()
            self._reset_velocity()
            if Bool(armed):
                fx.push(SwipeEffect[Self.Id].full_swipe_disarmed(ident, armed.value()))
            var p = SwipePhase[Self.Id]()
            if Bool(start_side):
                p.kind = PHASE_OPEN
                p.id = Optional[Self.Id](ident)
                p.offset = start_offset
                p.side = start_side^
            self.phase = p^
            return fx^

        if ev.kind == EV_OPEN:
            var ident = ev.id.value()
            var side = ev.side.value()
            var w = finite_nonneg(ev.width, 0.0)
            if w <= 0.0:
                return self.close_row(ident)
            var same = self.phase.kind == PHASE_OPEN and self._id_is(self.phase.id, ident) and _opt_side_is(self.phase.side, side)
            if (self.phase.kind == PHASE_OPEN or self.phase.kind == PHASE_DRAGGING) and not self._id_is(self.phase.id, ident):
                fx.push(SwipeEffect[Self.Id].closed(self.phase.id.value()))
            self._reset_velocity()
            var offset = w if side == SwipeSide.leading() else -w
            var p = SwipePhase[Self.Id]()
            p.kind = PHASE_OPEN
            p.id = Optional[Self.Id](ident)
            p.offset = offset
            p.side = Optional[SwipeSide](side)
            self.phase = p^
            if not same:
                fx.push(SwipeEffect[Self.Id].opened(ident, side))
            return fx^

        if ev.kind == EV_CLOSE:
            self._reset_velocity()
            var was_kind = self.phase.kind
            var old_id = self.phase.id.copy()
            self.phase = SwipePhase[Self.Id]()
            if (was_kind == PHASE_OPEN or was_kind == PHASE_DRAGGING) and Bool(old_id):
                return Effects[SwipeEffect[Self.Id]].one(SwipeEffect[Self.Id].closed(old_id.value()))
            return fx^

        if ev.kind == EV_CLOSE_ROW:
            var ident = ev.id.value()
            var hit = (self.phase.kind == PHASE_OPEN or self.phase.kind == PHASE_DRAGGING) and self._id_is(self.phase.id, ident)
            if hit:
                self._reset_velocity()
                self.phase = SwipePhase[Self.Id]()
                return Effects[SwipeEffect[Self.Id]].one(SwipeEffect[Self.Id].closed(ident))
            return fx^

        if ev.kind == EV_OPEN_CONTEXT_MENU:
            var ident = ev.id.value()
            var pt = Point(finite_delta(ev.point.x), finite_delta(ev.point.y))
            if self.phase.kind == PHASE_OPEN or self.phase.kind == PHASE_DRAGGING:
                var old = self.phase.id.value()
                self._reset_velocity()
                fx.push(SwipeEffect[Self.Id].closed(old))
            self.phase = SwipePhase[Self.Id]()
            if Bool(self.menu):
                var prev_id = self.menu.value().id
                self.menu = Optional[SwipeContextMenu[Self.Id]](SwipeContextMenu[Self.Id](ident, pt))
                if prev_id != ident:
                    fx.push(SwipeEffect[Self.Id].context_menu_closed(prev_id))
            else:
                self.menu = Optional[SwipeContextMenu[Self.Id]](SwipeContextMenu[Self.Id](ident, pt))
            fx.push(SwipeEffect[Self.Id].context_menu_opened(ident))
            return fx^

        # EV_CLOSE_CONTEXT_MENU
        if Bool(self.menu):
            var prev_id = self.menu.value().id
            self.menu = None
            return Effects[SwipeEffect[Self.Id]].one(SwipeEffect[Self.Id].context_menu_closed(prev_id))
        return fx^
