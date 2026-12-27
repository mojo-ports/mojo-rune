# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/trace.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""motion-lint JSONL traces, written from what was actually presented (post-snap, post-mask), with
exact "this was animated on purpose" intent bits.

Deviations: the trace buffers every line in memory (`MotionTrace.contents()`, upstream's `SharedBuffer`)
and `flush()` appends the buffer to the file it was opened with (`from_env` / `to_file`), instead of
holding a `Write`; names and namespaces are owned `String`s; `format_args!` events are plain `String`s;
`f64` / `f32` text is Rust's `Display` (shortest round trip, never an exponent).
"""
from std.math import floor, isfinite, isnan, nan
from std.os import getenv
from rune_motion.props import NodeId, PropId
from rune_motion.props import prop_FRAME, prop_TRAVEL, prop_OFFSET, prop_ROTATION, prop_SCROLL, prop_OPACITY
from rune_motion.props import prop_SCALE, prop_BLUR, prop_RADIUS, prop_FILL, prop_MASK, prop_PRESENCE, prop_PRESENCE_OPACITY
from rune_motion.math import round_away
from rune_motion.scene_types import Presented
from rune_motion.store import MotionEvent
from rune_motion.value import Rect

comptime Slots12 = SIMD[DType.float32, 16]  # `[f32; 12]` (lanes 12..16 unused)

comptime INTENT_INDEX_MIN_INTENTS = 4
comptime INTENT_INDEX_MIN_PRESENTED = 16


def round64(x: Float64) -> Float64:
    """Rust `f64::round`: half away from zero."""
    var a = abs(x)
    var f = floor(a)
    var r = f + 1.0 if a - f >= 0.5 else f
    return -r if x < 0.0 else r


def _expand_exponent(s: String) -> String:
    """Rewrites `1e-05` / `1.5e+16` as plain decimal digits (Rust `Display` never prints an exponent)."""
    var bytes = s.as_bytes()
    var epos = -1
    for i in range(len(bytes)):
        if bytes[i] == 101:  # 'e'
            epos = i
            break
    if epos < 0:
        return s
    var neg = False
    var digits = String()
    var int_len = 0
    var seen_dot = False
    for i in range(epos):
        var c = bytes[i]
        if c == 45:  # '-'
            neg = True
        elif c == 46:  # '.'
            seen_dot = True
        else:
            digits += chr(Int(c))
            if not seen_dot:
                int_len += 1
    var exp = 0
    var eneg = False
    for i in range(epos + 1, len(bytes)):
        var c = bytes[i]
        if c == 45:
            eneg = True
        elif c >= 48 and c <= 57:
            exp = exp * 10 + Int(c) - 48
    if eneg:
        exp = -exp
    var point = int_len + exp
    var nd = digits.byte_length()
    var out: String
    if point <= 0:
        out = String("0.") + String("0") * (-point) + digits
    elif point >= nd:
        out = digits + String("0") * (point - nd)
    else:
        var head = String()
        var tail = String()
        var db = digits.as_bytes()
        for i in range(nd):
            if i < point:
                head += chr(Int(db[i]))
            else:
                tail += chr(Int(db[i]))
        out = head + String(".") + tail
    if neg:
        var pre = String("-")
        pre += out
        return pre
    return out


def fmt_float(s_in: String) -> String:
    """Strips Mojo's trailing `.0` and expands exponents, giving Rust's `Display` for a float."""
    var s = _expand_exponent(s_in)
    if s.endswith(".0"):
        var bytes = s.as_bytes()
        var out = String()
        for i in range(len(bytes) - 2):
            out += chr(Int(bytes[i]))
        return out
    return s


def fmt64(v: Float64) -> String:
    if isnan(v):
        return "NaN"
    return fmt_float(String(v))


def fmt32(v: Float32) -> String:
    if isnan(v):
        return "NaN"
    return fmt_float(String(v))


def json_str(s: String) -> String:
    """`JsonStr`: quotes `s`, escaping `"`, `\\`, newlines and control characters."""
    var out = String('"')
    for cp in s.codepoints():
        var c = Int(cp)
        if c == 34:
            out += '\\"'
        elif c == 92:
            out += "\\\\"
        elif c == 10:
            out += "\\n"
        elif c < 0x20:
            var hex = String("0123456789abcdef")
            out += "\\u00" + String(hex[byte = c >> 4 : (c >> 4) + 1]) + String(hex[byte = c & 15 : (c & 15) + 1])
        else:
            out += String(cp)
    out += '"'
    return out^


def finite_f32(v: Float32, fallback: Float32) -> Float32:
    return v if isfinite(v) else fallback


def r2(v: Float32) -> Float64:
    if not isfinite(v):
        return 0.0
    return round64(Float64(v) * 100.0) / 100.0


def r3(v: Float64) -> Float64:
    if not isfinite(v):
        return 0.0
    var out = round64(v * 1000.0) / 1000.0
    return out if isfinite(out) else v


@fieldwise_init
struct Channel(Copyable):
    var name: String
    var kind: String
    var value: Optional[Float64]
    var previous: Optional[Float64]
    var described: Bool
    var has_owner: Bool
    var owner: UInt32
    var unit: String


struct TraceChannels(Copyable, Defaultable):
    """Delta-encoded motion-lint scalar channels. Values hold until sampled again or removed."""
    var ids: Dict[String, Int]
    var channels: List[Channel]

    def __init__(out self):
        self.ids = Dict[String, Int]()
        self.channels = List[Channel]()

    def sample(mut self, name: String, kind: String, value: Float32):
        """`kind` is `position`, `level`, or `phase`. Non-finite samples are ignored."""
        if not isfinite(value):
            return
        debug_assert(kind == "position" or kind == "level" or kind == "phase", "unknown trace channel kind")
        var i: Int
        var found = self.ids.get(name)
        if found:
            i = found.value()
        else:
            i = len(self.channels)
            self.ids[name] = i
            self.channels.append(
                Channel(name, kind, Optional[Float64](), Optional[Float64](), False, False, 0, String(""))
            )
        if self.channels[i].kind != kind:
            self.channels[i].kind = kind
            self.channels[i].described = False
        self.channels[i].value = Optional[Float64](round64(Float64(value) * 1e4) / 1e4)

    def remove(mut self, name: String):
        var found = self.ids.get(name)
        if found:
            self.channels[found.value()].value = Optional[Float64]()

    def set_owner(mut self, name: String, owner: UInt32, unit: String):
        """Associates an effect channel with its element for visibility gating."""
        var found = self.ids.get(name)
        if found:
            ref channel = self.channels[found.value()]
            if not (channel.has_owner and channel.owner == owner and channel.unit == unit):
                channel.has_owner = True
                channel.owner = owner
                channel.unit = unit
                channel.described = False

    def write_json(mut self, mut line: String):
        """Appends optional `cm`, `c`, and `cg` fields to an open JSON object."""
        if len(self.channels) == 0:
            return
        var metas = String()
        var values = String()
        var gone = String()
        for i in range(len(self.channels)):
            var id = i + 1
            ref channel = self.channels[i]
            if channel.value:
                var value = channel.value.value()
                if not channel.described:
                    if metas.byte_length() > 0:
                        metas += ","
                    metas += String('{"id":', id, ',"name":', json_str(channel.name), ',"kind":', json_str(channel.kind))
                    if channel.has_owner:
                        metas += String(', "owner":', channel.owner, ',"unit":', json_str(channel.unit))
                    metas += "}"
                    channel.described = True
                var changed = True
                if channel.previous:
                    changed = channel.previous.value() != value
                if changed:
                    if values.byte_length() > 0:
                        values += ","
                    values += String("[", id, ",", fmt64(value), "]")
            elif channel.previous:
                if gone.byte_length() > 0:
                    gone += ","
                gone += String(id)
            channel.previous = channel.value
        if metas.byte_length() > 0:
            line += String(',"cm":[', metas, "]")
        if values.byte_length() > 0:
            line += String(',"c":[', values, "]")
        if gone.byte_length() > 0:
            line += String(',"cg":[', gone, "]")


# motion-lint element flag bits (`trace::flags`).
struct flags:
    comptime ANIMATED: UInt32 = 1
    comptime ANCESTOR_ANIMATED: UInt32 = 2
    comptime SCROLLING: UInt32 = 4
    comptime CLIPPED: UInt32 = 8
    comptime FILTERED: UInt32 = 16
    comptime LOOPING: UInt32 = 32
    comptime BLANK: UInt32 = 64
    comptime FLYING: UInt32 = 128


struct Intent:
    """motion-lint intent classes: in flags at `<< 8` (own) and `<< 16` (ancestor)."""
    comptime POSITION: UInt32 = 1
    comptime SIZE: UInt32 = 2
    comptime OPACITY: UInt32 = 4
    comptime SHAPE: UInt32 = 8
    comptime TRANSITION: UInt32 = 16
    comptime REVEAL: UInt32 = 32
    comptime CONTENTS: UInt32 = 64

    @staticmethod
    def for_prop(p: PropId) -> UInt32:
        """The intent class a built-in property's animation declares."""
        if p == prop_FRAME().id or p == prop_TRAVEL().id:
            return Intent.POSITION | Intent.SIZE
        if p == prop_OFFSET().id or p == prop_ROTATION().id or p == prop_SCROLL().id:
            return Intent.POSITION
        if p == prop_OPACITY().id:
            return Intent.OPACITY
        if p == prop_SCALE().id:
            return Intent.SIZE | Intent.TRANSITION
        if p == prop_BLUR().id:
            return Intent.TRANSITION
        if p == prop_RADIUS().id:
            return Intent.SHAPE
        if p == prop_FILL().id:
            return Intent.CONTENTS
        if p == prop_MASK().id:
            return Intent.REVEAL
        if p == prop_PRESENCE().id or p == prop_PRESENCE_OPACITY().id:
            return Intent.TRANSITION | Intent.OPACITY
        return Intent.CONTENTS


@fieldwise_init
struct TraceHeader(Copyable):
    var launch: String
    var width: Float32
    var height: Float32
    var hz: Float32
    var scale: Float32


@fieldwise_init
struct IntentRecord(Copyable, ImplicitlyCopyable):
    """`(NodeId, u32, f32)`: who, intent bits, seconds."""
    var node: NodeId
    var bits: UInt32
    var secs: Float32


@fieldwise_init
struct Described(Copyable, Equatable):
    """A traced element's optional name and namespace (class, host)."""
    var has_name: Bool
    var name: String
    var has_ns: Bool
    var cls: String
    var host: String

    def __eq__(self, o: Self) -> Bool:
        return (
            self.has_name == o.has_name and self.name == o.name and self.has_ns == o.has_ns
            and self.cls == o.cls and self.host == o.host
        )


def same_slots(a: Slots12, b: Slots12) -> Bool:
    for k in range(12):
        if not (a[k] == b[k] or (isnan(a[k]) and isnan(b[k]))):
            return False
    return True


def write_intent(mut line: String, k: Int, id: UInt32, rect: Rect, bits: UInt32, secs: Float32):
    if k > 0:
        line += ","
    var dur_ms = finite_f32(round_away(secs * 1000.0), 0.0)
    line += String("[", id, ",", fmt64(r2(rect.x)), ",", fmt64(r2(rect.y)), ",", fmt64(r2(rect.w)), ",")
    line += String(fmt64(r2(rect.h)), ",", bits, ",", fmt32(dur_ms), "]")


struct MotionTrace(Movable):
    """Writes one JSONL line per frame. Only elements whose presented state changed are written;
    unmounted ones go in `g`."""
    var buf: String
    var path: String
    var written: Int  # bytes of `buf` already appended to `path`
    var next_id: UInt32
    var ids: Dict[UInt64, UInt32]
    var states: Dict[UInt32, Slots12]
    var has_last_t: Bool
    var last_t: Float64
    var hz: Float64
    var time_scale: Float32
    var names: Dict[UInt64, String]
    var described: Dict[UInt64, Described]
    var namespaces: Dict[UInt64, Tuple[String, String]]
    var class_: String
    var host_: String
    var channels: TraceChannels
    var events: List[String]

    def __init__(out self, header: TraceHeader):
        var width = finite_f32(header.width, 0.0)
        var height = finite_f32(header.height, 0.0)
        var hz = header.hz if (isfinite(header.hz) and header.hz > 0.0) else Float32(60.0)
        var scale = finite_f32(header.scale, 1.0)
        self.buf = String('{"type":"header","launch":', json_str(header.launch))
        self.buf += String(',"width":', fmt32(width), ',"height":', fmt32(height), ',"hz":', fmt32(hz))
        self.buf += String(',"scale":', fmt32(scale), ',"platform":"rune","units":"pt","clock":"virtual"}\n')
        self.path = String()
        self.written = 0
        self.next_id = 1
        self.ids = Dict[UInt64, UInt32]()
        self.states = Dict[UInt32, Slots12]()
        self.has_last_t = False
        self.last_t = 0.0
        self.hz = max(Float64(hz), 1.0)
        self.time_scale = 1.0
        self.names = Dict[UInt64, String]()
        self.described = Dict[UInt64, Described]()
        self.namespaces = Dict[UInt64, Tuple[String, String]]()
        self.class_ = "rune"
        self.host_ = "scene"
        self.channels = TraceChannels()
        self.events = List[String]()

    @staticmethod
    def in_memory(header: TraceHeader) -> MotionTrace:
        """An in-memory trace; read it back with `contents()`."""
        return MotionTrace(header)

    @staticmethod
    def to_file(header: TraceHeader, path: String) -> MotionTrace:
        var t = MotionTrace(header)
        t.path = path
        with open(path, "w") as f:  # File::create truncates
            f.write(String(""))
        return t^

    @staticmethod
    def from_env(header: TraceHeader) -> Optional[MotionTrace]:
        """Opens `$RUNE_MOTION_TRACE` if it is set."""
        var path = getenv("RUNE_MOTION_TRACE")
        if path.byte_length() == 0:
            return Optional[MotionTrace]()
        return Optional[MotionTrace](MotionTrace.to_file(header, path))

    def contents(self) -> String:
        return self.buf

    def set_time_scale(mut self, sc: Float32):
        """The clock's time scale, written as `sc`. Non-finite values fall back to `1.0`."""
        self.time_scale = finite_f32(sc, 1.0)

    def host(var self, host: String) -> MotionTrace:
        self.host_ = host
        return self^

    def class_name(var self, class_: String) -> MotionTrace:
        """The comparison class (upstream `class`)."""
        self.class_ = class_
        return self^

    def namespace(mut self, node: NodeId, namespace: Optional[Tuple[String, String]]) -> Bool:
        """Overrides this node's class and host; `None` restores the writer's defaults. True if changed."""
        if namespace:
            var ns = namespace.value()
            var old = self.namespaces.get(node.v)
            self.namespaces[node.v] = ns
            if old:
                return not (old.value()[0] == ns[0] and old.value()[1] == ns[1])
            return True
        if node.v in self.namespaces:
            _ = self.namespaces.pop(node.v, (String(), String()))
            return True
        return False

    def name(mut self, node: NodeId, name: Optional[String]) -> Bool:
        """Stable display name, independent of reconciliation identity. `None` restores the NodeId."""
        if name:
            var old = self.names.get(node.v)
            self.names[node.v] = name.value()
            if old:
                return old.value() != name.value()
            return True
        if node.v in self.names:
            _ = self.names.pop(node.v, String())
            return True
        return False

    def channel(mut self, name: String, kind: String, value: Float32):
        self.channels.sample(name, kind, value)

    def remove_channel(mut self, name: String):
        self.channels.remove(name)

    def event(mut self, text: String):
        """Recorded once, on the next frame."""
        self.events.append(text)

    def id(mut self, node: NodeId) -> UInt32:
        var found = self.ids.get(node.v)
        if found:
            return found.value()
        var id = self.next_id
        self.next_id += 1
        self.ids[node.v] = id
        return id

    def frame(
        mut self,
        t: Float64,
        presented: List[Presented],
        gone: List[NodeId],
        events: List[MotionEvent],
        intents: List[IntentRecord],
    ):
        """Writes one frame. `t` is animation time in seconds."""
        var raw_t_ms = t * 1000.0
        var t_ms = raw_t_ms if isfinite(raw_t_ms) else 0.0
        var step_ms = 1000.0 / self.hz
        var n: UInt64 = 1
        if self.has_last_t:
            var frames = (t_ms - self.last_t) / step_ms
            if isfinite(frames):
                var rf = max(round64(frames), 1.0)
                n = UInt64(rf) if rf < 1.8e19 else UInt64.max_finite
        self.has_last_t = True
        self.last_t = t_ms
        var line = String('{"t":', fmt64(r3(t_ms)), ',"n":', n, ',"sc":', fmt32(self.time_scale))
        if len(events) > 0 or len(self.events) > 0:
            line += ',"ev":['
            for k in range(len(events)):
                if k > 0:
                    line += ","
                match events[k]:
                    case MotionEvent.Settled(_, node, prop):
                        line += String('"settled ', node.v, ":", prop.v, '"')
                    case MotionEvent.Completed(token, _, _, finished):
                        line += String('"completed #', token, "" if finished else " (replaced)", '"')
            for k in range(len(self.events)):
                if k > 0 or len(events) > 0:
                    line += ","
                line += json_str(self.events[k])
            self.events.clear()
            line += "]"
        var metas = String()
        var elems = String()
        for idx in range(len(presented)):
            ref p = presented[idx]
            var id = self.id(p.node)
            var name = self.names.get(p.node.v)
            var namespace = self.namespaces.get(p.node.v)
            var d = Described(
                Bool(name),
                name.value() if name else String(),
                Bool(namespace),
                namespace.value()[0] if namespace else String(),
                namespace.value()[1] if namespace else String(),
            )
            var prev_d = self.described.get(p.node.v)
            self.described[p.node.v] = d.copy()
            if (not prev_d) or prev_d.value() != d:
                if metas.byte_length() > 0:
                    metas += ","
                var cls = namespace.value()[0] if namespace else self.class_
                var host = namespace.value()[1] if namespace else self.host_
                metas += String('{"id":', id, ',"cls":', json_str(cls), ',"nm":')
                if name:
                    metas += json_str(name.value())
                else:
                    metas += String('"', p.node.v, '"')
                metas += String(',"host":', json_str(host))
                if p.parent:
                    var pv = self.id(p.parent.value())
                    metas += String(',"pv":', pv)
                metas += "}"
            var r = p.rect
            var ins = p.mask.inset.v
            var s = Slots12(0)
            s[0] = r.x
            s[1] = r.y
            s[2] = r.w
            s[3] = r.h
            s[4] = p.opacity
            s[5] = p.radius.v[0]
            s[6] = Float32(p.flags)
            s[7] = nan[DType.float32]()
            if ins[0] > 0.25 or ins[1] > 0.25 or ins[2] > 0.25 or ins[3] > 0.25:
                s[7] = r.x + ins[0]
                s[8] = r.y + ins[1]
                s[9] = max(r.w - ins[0] - ins[2], Float32(0.0))
                s[10] = max(r.h - ins[1] - ins[3], Float32(0.0))
            var rounded = Slots12(0)
            for k in range(12):
                rounded[k] = s[k] if isnan(s[k]) else round_away(s[k] * 100.0) / 100.0
            var old = self.states.get(id)
            if old and same_slots(old.value(), rounded):
                continue
            self.states[id] = rounded
            if elems.byte_length() > 0:
                elems += ","
            elems += String("[", id, ",", fmt64(r2(r.x)), ",", fmt64(r2(r.y)), ",", fmt64(r2(r.w)), ",", fmt64(r2(r.h)))
            elems += String(",", fmt64(r3(Float64(p.opacity))), ",", fmt64(r2(p.radius.v[0])), ",", p.flags)
            if not isnan(s[7]):
                elems += String(",", fmt64(r2(s[7])), ",", fmt64(r2(s[8])), ",", fmt64(r2(s[9])), ",", fmt64(r2(s[10])))
            elems += "]"
        if len(intents) > 0:
            line += ',"ai":['
            for k in range(len(intents)):
                var rec = intents[k]
                var id = self.id(rec.node)
                var rect = Rect()
                for j in range(len(presented)):
                    if presented[j].node == rec.node:
                        rect = presented[j].rect
                        break
                write_intent(line, k, id, rect, rec.bits, rec.secs)
            line += "]"
        if metas.byte_length() > 0:
            line += String(',"m":[', metas, "]")
        if elems.byte_length() > 0:
            line += String(',"e":[', elems, "]")
        if len(gone) > 0:
            var wrote = False
            for gi in range(len(gone)):
                var node = gone[gi]
                _ = self.described.pop(node.v, Described(False, String(), False, String(), String()))
                _ = self.names.pop(node.v, String())
                _ = self.namespaces.pop(node.v, Tuple[String, String](String(), String()))
                var found = self.ids.pop(node.v, UInt32(0))
                if not found:
                    continue
                _ = self.states.pop(found, Slots12(0))
                if wrote:
                    line += ","
                else:
                    line += ',"g":['
                    wrote = True
                line += String(found)
            if wrote:
                line += "]"
        self.channels.write_json(line)
        line += "}"
        self.buf += line
        self.buf += "\n"

    def flush(mut self):
        """Appends everything buffered since the last flush to the file, if one was given."""
        if self.path.byte_length() == 0:
            return
        var all = self.buf
        var fresh = String(all[byte = self.written :])
        with open(self.path, "a") as f:
            f.write(fresh)
        self.written = all.byte_length()
