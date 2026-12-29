# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/parse.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded JSON parsing for Bodymovin documents, the lowering budget context, and Bézier path
decoding, from parse.rs and the `LowerCtx` of anim.rs.

Ported here (78.8): `parse_bounded_json`, `parse_bezier_path`, and `LowerCtx` (the shared
lowering budget and deduplicated warning collector). The JsonObj accessors (`obj_get`, `field_*`,
`val_f32`, `srgb_array_to_color`, `parse_vec2`) are imported from `shared_types_78_6` (78.6).

Deviations:
- `LowerCtx` lives here, not in anim.rs. anim.mojo is still the 78.7 stub, and parse.rs,
  compose.rs and lower.rs all need it, so putting it in this owned file breaks the
  anim -> compose -> parse -> anim cycle at the file level.
- Rust `Result<_, LottieError>` is `Optional[_]` plus `mut err: LottieError` (or, for the
  counters, a `Bool` with the failure stored in `LowerCtx.error`). `NO_ERROR` (from
  `dotlottie/data_uri`) marks success. Mojo `raises` cannot carry `LottieError` here: the
  assertion helpers in `std.testing` raise `Error`, which does not convert to it.
- `parse_bounded_json` maps the rune_json `JsonError` kinds to the Lottie error codes. It
  uses `node_to_value` from `rune_json.cursor` (the Tape-to-Value builder).
"""

from rune_json.cursor import node_to_value
from rune_json.error import JsonErrorKind
from rune_json.parser import ParseOptions, parse_with
from rune_json.value import Value
from rune_shape.path import Path

from rune_vector.lottie.dotlottie.data_uri import no_error
from rune_vector.lottie.limits import (
    ERR_INVALID_JSON,
    LottieError,
    LottieLimits,
    LottieWarning,
)
from rune_vector.lottie.shared_types_78_6 import (
    Vec2F,
    field_array,
    field_bool,
    parse_vec2,
)


def _utf8_valid(bytes: List[UInt8]) -> Bool:
    """RFC 3629 well-formedness check (no overlongs, surrogates, or code points above U+10FFFF)."""
    var i = 0
    var n = len(bytes)
    while i < n:
        var b = Int(bytes[i])
        if b < 0x80:
            i += 1
            continue
        var need: Int
        var lo = 0x80
        var hi = 0xBF
        if b >= 0xC2 and b <= 0xDF:
            need = 1
        elif b == 0xE0:
            need = 2
            lo = 0xA0
        elif b >= 0xE1 and b <= 0xEC:
            need = 2
        elif b == 0xED:
            need = 2
            hi = 0x9F
        elif b >= 0xEE and b <= 0xEF:
            need = 2
        elif b == 0xF0:
            need = 3
            lo = 0x90
        elif b >= 0xF1 and b <= 0xF3:
            need = 3
        elif b == 0xF4:
            need = 3
            hi = 0x8F
        else:
            return False
        if i + need > n - 1:
            return False
        var k = 1
        while k <= need:
            var c = Int(bytes[i + k])
            var low = 0x80
            var high = 0xBF
            if k == 1:
                low = lo
                high = hi
            if c < low or c > high:
                return False
            k += 1
        i += need + 1
    return True


@fieldwise_init
struct LowerCtx(Copyable, Movable):
    """Shared lowering budget and deduplicated warning collector.

    `error` holds the failure from the last `count_*` call that returned False (`NO_ERROR`
    otherwise)."""

    var limits: LottieLimits
    var layers_seen: Int
    var shapes_seen: Int
    var keys_seen: Int
    var vertices_seen: Int
    var walk_steps: Int
    var max_walk_steps: Int
    var warnings: List[LottieWarning]
    var error: LottieError

    @staticmethod
    def new(limits: LottieLimits) -> LowerCtx:
        var a = limits.max_shapes * 16
        var b = limits.max_layers * 16
        var max_walk = 4096
        if a > max_walk:
            max_walk = a
        if b > max_walk:
            max_walk = b
        return LowerCtx(
            limits,
            0,
            0,
            0,
            0,
            0,
            max_walk,
            List[LottieWarning](),
            no_error(),
        )

    def count_layers(mut self, n: Int) -> Bool:
        if n > self.limits.max_layers - self.layers_seen:
            self.error = LottieError.layer_limit_exceeded(self.limits.max_layers)
            return False
        self.layers_seen += n
        return True

    def count_walk_steps(mut self, n: Int) -> Bool:
        if n > self.max_walk_steps - self.walk_steps:
            self.error = LottieError.shape_limit_exceeded(self.limits.max_shapes)
            return False
        self.walk_steps += n
        return True

    def count_shape(mut self) -> Bool:
        return self.count_shapes(1)

    def count_shapes(mut self, n: Int) -> Bool:
        if n > self.limits.max_shapes - self.shapes_seen:
            self.error = LottieError.shape_limit_exceeded(self.limits.max_shapes)
            return False
        self.shapes_seen += n
        return True

    def count_keyframes(mut self, n: Int) -> Bool:
        if n > self.limits.max_total_keyframes - self.keys_seen:
            self.error = LottieError.keyframe_limit_exceeded(self.limits.max_total_keyframes)
            return False
        self.keys_seen += n
        return True

    def count_vertices(mut self, n: Int) -> Bool:
        if n > self.limits.max_total_vertices - self.vertices_seen:
            self.error = LottieError.vertex_limit_exceeded(self.limits.max_total_vertices)
            return False
        self.vertices_seen += n
        return True

    def warn(mut self, kind: Int, detail: String):
        """Records one warning per kind; repeats only bump `count`."""
        for i in range(len(self.warnings)):
            if self.warnings[i].kind == kind:
                self.warnings[i].count += 1
                return
        self.warnings.append(LottieWarning(kind, 1, detail))

    def into_warnings(var self) -> List[LottieWarning]:
        return self.warnings^


def parse_bounded_json(bytes: List[UInt8], limits: LottieLimits, mut err: LottieError) -> Optional[Value]:
    """Parses UTF-8 JSON bytes into a `Value`, enforcing byte size, nesting depth and value count.

    On failure returns None and sets `err`."""
    if len(bytes) > limits.max_bytes:
        err = LottieError.input_too_large(len(bytes), limits.max_bytes)
        return None
    if not _utf8_valid(bytes):
        err = LottieError.invalid_json("input is not valid UTF-8")
        return None
    var options = ParseOptions().with_max_depth(limits.max_json_depth).with_max_values(
        limits.max_json_values
    )
    try:
        var tape = parse_with(bytes, options)
        return Optional[Value](node_to_value(tape, 0))
    except e:
        if e.kind == JsonErrorKind.MaxDepthExceeded:
            err = LottieError.json_depth_exceeded(limits.max_json_depth)
        elif e.kind == JsonErrorKind.MaxValuesExceeded:
            err = LottieError.json_node_limit_exceeded(limits.max_json_values)
        else:
            err = LottieError(ERR_INVALID_JSON, "invalid lottie JSON: " + String(e))
        return None


def _last_point_count(path: Path) -> Int:
    var n = len(path.subpaths)
    if n == 0:
        return 0
    return len(path.subpaths[n - 1].points)


def parse_bezier_path(val: Value, reverse: Bool, mut ctx: LowerCtx) -> Optional[Path]:
    """Converts a Bodymovin Bézier shape object (`{ v, i, o, c }`) into a flattened `Path`.

    Returns None only on a budget failure (`ctx.error` is set). Malformed input gives an empty
    path, as upstream does."""
    var obj: Value
    if val.is_object():
        obj = val.copy()
    elif val.is_array() and len(val.items) > 0 and val.items[0].is_object():
        obj = val.items[0].copy()
    else:
        return Optional[Path](Path())

    var verts_opt = field_array(obj, "v")
    if not verts_opt:
        return Optional[Path](Path())
    var verts_raw = verts_opt.value().copy()
    if len(verts_raw) > ctx.limits.max_vertices:
        ctx.error = LottieError.vertex_limit_exceeded(ctx.limits.max_vertices)
        return None
    if len(verts_raw) == 0:
        return Optional[Path](Path())
    if not ctx.count_vertices(len(verts_raw)):
        return None
    var closed = field_bool(obj, "c")
    var ins_raw = field_array(obj, "i")
    var outs_raw = field_array(obj, "o")
    var ins_list = ins_raw.value().copy() if ins_raw else List[Value]()
    var outs_list = outs_raw.value().copy() if outs_raw else List[Value]()

    var verts = List[Vec2F]()
    var ins = List[Vec2F]()
    var outs = List[Vec2F]()
    for idx in range(len(verts_raw)):
        var v_opt = parse_vec2(verts_raw[idx])
        if not v_opt:
            return Optional[Path](Path())
        var ti = Vec2F(0.0, 0.0)
        if idx < len(ins_list):
            var t = parse_vec2(ins_list[idx])
            if t:
                ti = t.value()
        var to = Vec2F(0.0, 0.0)
        if idx < len(outs_list):
            var t2 = parse_vec2(outs_list[idx])
            if t2:
                to = t2.value()
        verts.append(v_opt.value())
        ins.append(ti)
        outs.append(to)

    if reverse and len(verts) > 1:
        verts.reverse()
        ins.reverse()
        outs.reverse()
        var swap = ins.copy()
        ins = outs.copy()
        outs = swap^

    var n = len(verts)
    var path = Path().move_to(verts[0])
    var seg_count = n - 1
    if closed and n > 1:
        seg_count = n
    if seg_count < 0:
        seg_count = 0
    for idx in range(seg_count):
        var nxt = (idx + 1) % n
        var p0 = verts[idx]
        var p1 = verts[nxt]
        var o = outs[idx]
        var i = ins[nxt]
        var is_line = (
            abs(o[0]) <= 1e-6 and abs(o[1]) <= 1e-6 and abs(i[0]) <= 1e-6 and abs(i[1]) <= 1e-6
        )
        if is_line:
            path = path^.line_to(p1)
        else:
            var c1 = Vec2F(p0[0] + o[0], p0[1] + o[1])
            var c2 = Vec2F(p1[0] + i[0], p1[1] + i[1])
            var before = _last_point_count(path)
            path = path^.cubic_to(c1, c2, p1)
            var after = _last_point_count(path)
            var extra = after - before - 1
            if extra < 0:
                extra = 0
            if extra > 0:
                if not ctx.count_vertices(extra):
                    return None
    if closed:
        path = path^.close()
    return Optional[Path](path^)
