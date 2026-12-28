# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/hint/record.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Reusable flat outline command buffer used by the light vertical autohinter.

Deviations:
- Rust `Vec<(f32, f32)>` points are `List[XY]`; `contours: Vec<(usize, usize)>` is two parallel
  lists `contour_start` and `contour_end`.
- Rust `RecordSink<'a>` borrows the buffer; here it owns it (`buf`), and the caller reads it back.
- Rust `try_push` out-of-memory handling is not modelled: Mojo lists abort on allocation failure,
  so the `oom` flag is dropped.
- `emit_recorded` takes the sink by `mut` and computes the control-polygon bounding box inline
  (Rust `BboxSink`), using `include_bbox`.
"""
from rune_font.outline import OutlineSink, Rect, include_bbox

comptime CMD_MOVE: UInt8 = 0
comptime CMD_LINE: UInt8 = 1
comptime CMD_QUAD: UInt8 = 2
comptime CMD_CURVE: UInt8 = 3
comptime CMD_CLOSE: UInt8 = 4


@fieldwise_init
struct XY(Copyable, ImplicitlyCopyable):
    var x: Float32
    var y: Float32


struct RecordedOutline(Copyable):
    var points: List[XY]
    var on_curve: List[Bool]
    var cmds: List[UInt8]
    var contour_start: List[Int]
    var contour_end: List[Int]

    def __init__(out self):
        self.points = List[XY]()
        self.on_curve = List[Bool]()
        self.cmds = List[UInt8]()
        self.contour_start = List[Int]()
        self.contour_end = List[Int]()

    def clear(mut self):
        self.points.clear()
        self.on_curve.clear()
        self.cmds.clear()
        self.contour_start.clear()
        self.contour_end.clear()


struct RecordSink(OutlineSink, Copyable):
    var buf: RecordedOutline
    var start: Int

    def __init__(out self):
        self.buf = RecordedOutline()
        self.start = 0

    def pt(mut self, x: Float32, y: Float32, on: Bool):
        self.buf.points.append(XY(x, y))
        self.buf.on_curve.append(on)

    def cmd(mut self, c: UInt8):
        self.buf.cmds.append(c)

    def flush(mut self):
        var n = len(self.buf.points)
        if self.start < n:
            self.buf.contour_start.append(self.start)
            self.buf.contour_end.append(n)
        self.start = n

    def move_to(mut self, x: Float32, y: Float32):
        self.flush()
        self.pt(x, y, True)
        self.cmd(CMD_MOVE)

    def line_to(mut self, x: Float32, y: Float32):
        self.pt(x, y, True)
        self.cmd(CMD_LINE)

    def quad_to(mut self, cx: Float32, cy: Float32, x: Float32, y: Float32):
        self.pt(cx, cy, False)
        self.pt(x, y, True)
        self.cmd(CMD_QUAD)

    def curve_to(mut self, a: Float32, b: Float32, c: Float32, d: Float32, x: Float32, y: Float32):
        self.pt(a, b, False)
        self.pt(c, d, False)
        self.pt(x, y, True)
        self.cmd(CMD_CURVE)

    def close(mut self):
        self.flush()
        self.cmd(CMD_CLOSE)


def emit_recorded[S: OutlineSink](buf: RecordedOutline, mut sink: S) -> Optional[Rect]:
    """Re-emits a recorded outline into `sink` and returns its control-polygon bounding box."""
    var bbox = Optional[Rect]()
    var pi = 0
    for c in buf.cmds:
        if c == CMD_MOVE or c == CMD_LINE:
            var has = pi < len(buf.points)
            var p = buf.points[pi] if has else XY(0.0, 0.0)
            pi += 1
            if has:
                include_bbox(bbox, p.x, p.y)
                if c == CMD_MOVE:
                    sink.move_to(p.x, p.y)
                else:
                    sink.line_to(p.x, p.y)
        elif c == CMD_QUAD:
            var h1 = pi < len(buf.points)
            var a = buf.points[pi] if h1 else XY(0.0, 0.0)
            pi += 1
            var h2 = pi < len(buf.points)
            var b = buf.points[pi] if h2 else XY(0.0, 0.0)
            pi += 1
            if h1 and h2:
                include_bbox(bbox, a.x, a.y)
                include_bbox(bbox, b.x, b.y)
                sink.quad_to(a.x, a.y, b.x, b.y)
        elif c == CMD_CURVE:
            var h1 = pi < len(buf.points)
            var a = buf.points[pi] if h1 else XY(0.0, 0.0)
            pi += 1
            var h2 = pi < len(buf.points)
            var b = buf.points[pi] if h2 else XY(0.0, 0.0)
            pi += 1
            var h3 = pi < len(buf.points)
            var d = buf.points[pi] if h3 else XY(0.0, 0.0)
            pi += 1
            if h1 and h2 and h3:
                include_bbox(bbox, a.x, a.y)
                include_bbox(bbox, b.x, b.y)
                include_bbox(bbox, d.x, d.y)
                sink.curve_to(a.x, a.y, b.x, b.y, d.x, d.y)
        else:
            sink.close()
    return bbox
