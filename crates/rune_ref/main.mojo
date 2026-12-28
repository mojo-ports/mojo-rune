# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-ref/src/main.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# `rune-ref` command line: render a scene (seeded or read from JSON), print the frame hash, and
# optionally save the scene, blame a pixel, or inspect a pixel's attribution as JSON.
#
# Deviations: stdout and the save file receive the whole pretty JSON as one string (no streaming
# `JsonSink`). `--diff` needs the GPU backend, which is not ported (keep as a marker), so the
# default build returns the same error the Rust build without `--features gpu` returns.

from std.pathlib import Path
from std.sys import argv

from rune_ref.blame.scan import blame_pixel
from rune_ref.generate import seeded
from rune_ref.json import scene_from_slice, to_string
from rune_ref.lib import Frame, Scene
from rune_ref.validate import validate


struct Xy(Copyable, Movable):
    var x: UInt32
    var y: UInt32

    def __init__(out self, x: UInt32, y: UInt32):
        self.x = x
        self.y = y


def takes_value(arg: String) -> Bool:
    return (
        arg == "--scene"
        or arg == "--seed"
        or arg == "--save"
        or arg == "--blame"
        or arg == "--inspect-pixel"
    )


def flag_index(args: List[String], flag: String) -> Optional[Int]:
    """Where `flag` stands in `args`, skipping each value-taking flag's value."""
    var i = 0
    while i < len(args):
        if args[i] == flag:
            return i
        i += 2 if takes_value(args[i]) else 1
    return None


def flag_value(args: List[String], flag: String) -> Optional[String]:
    var idx = flag_index(args, flag)
    if not idx.__bool__():
        return None
    var at = idx.value() + 1
    if at < len(args):
        return args[at]
    return None


def has_flag(args: List[String], flag: String) -> Bool:
    return flag_index(args, flag).__bool__()


def parse_u32(text: String) raises -> UInt32:
    var n = Int(text)
    if n < 0 or n > 4294967295:
        raise Error("invalid u32: " + text)
    return UInt32(n)


def parse_xy(text: String) raises -> Xy:
    """`x,y` pair (Rust `--blame expects x,y`)."""
    var comma = -1
    var bytes = text.as_bytes()
    for i in range(len(bytes)):
        if bytes[i] == 44:
            comma = i
            break
    if comma < 0:
        raise Error("--blame expects x,y")
    var x = parse_u32(String(unsafe_from_utf8=bytes[0:comma]))
    var y = parse_u32(String(unsafe_from_utf8=bytes[comma + 1 :]))
    return Xy(x, y)


struct Outputs(Copyable, Movable):
    var save: Optional[String]
    var blame: Optional[Xy]
    var inspect_pixel: Optional[Xy]
    var diff: Bool

    def __init__(
        out self,
        var save: Optional[String],
        var blame: Optional[Xy],
        var inspect_pixel: Optional[Xy],
        diff: Bool,
    ):
        self.save = save^
        self.blame = blame^
        self.inspect_pixel = inspect_pixel^
        self.diff = diff

    @staticmethod
    def parse(args: List[String]) raises -> Outputs:
        var blame: Optional[Xy] = None
        var blame_text = flag_value(args, "--blame")
        if blame_text.__bool__():
            blame = parse_xy(blame_text.value())
        var inspect: Optional[Xy] = None
        var inspect_text = flag_value(args, "--inspect-pixel")
        if inspect_text.__bool__():
            inspect = parse_xy(inspect_text.value())
        return Outputs(flag_value(args, "--save"), blame^, inspect^, has_flag(args, "--diff"))

    def needs_provenance(self, gpu_enabled: Bool) -> Bool:
        return self.blame.__bool__() or (gpu_enabled and self.diff)

    def validate_blame(self, scene: Scene) raises:
        var points = List[Xy]()
        if self.blame.__bool__():
            points.append(self.blame.value().copy())
        if self.inspect_pixel.__bool__():
            points.append(self.inspect_pixel.value().copy())
        for pt in points:
            if pt.x >= scene.width or pt.y >= scene.height:
                raise Error("pixel outside viewport")


def write_text_file(path: String, text: String) raises:
    with open(path, "w") as f:
        f.write(text)


def main() raises:
    var raw = argv()
    var args = List[String]()
    for i in range(1, len(raw)):
        args.append(String(raw[i]))
    var outputs = Outputs.parse(args)
    var scene: Scene
    var scene_path = flag_value(args, "--scene")
    if scene_path.__bool__():
        scene = scene_from_slice(Path(scene_path.value()).read_bytes())
    else:
        var seed_text = flag_value(args, "--seed")
        var seed = UInt64(0)
        if seed_text.__bool__():
            seed = UInt64(Int(seed_text.value()))
        scene = seeded(seed, 8)

    if outputs.inspect_pixel.__bool__() and not outputs.save.__bool__() and not outputs.blame.__bool__() and not outputs.diff:
        var pt = outputs.inspect_pixel.value().copy()
        outputs.validate_blame(scene)
        var report = blame_pixel(scene, pt.x, pt.y)
        print(to_string(report, True))
        return

    var problem = validate(scene)
    if problem != "":
        raise Error(problem)
    outputs.validate_blame(scene)
    var frame = Frame.new(scene.width, scene.height, outputs.needs_provenance(False))
    frame.render(scene)
    print("blake3=" + frame.hash())
    if outputs.save.__bool__():
        write_text_file(outputs.save.value(), to_string(scene, True))
    if outputs.blame.__bool__():
        var pt = outputs.blame.value().copy()
        var hit = frame.blame(scene, pt.x, pt.y)
        if hit.__bool__():
            var p = scene.primitives[hit.value()].copy()
            print(
                "node="
                + String(p.node)
                + " source="
                + p.source
                + " kind="
                + String(Int(p.params[1]))
            )
        else:
            print("clear")
    if outputs.inspect_pixel.__bool__():
        var pt = outputs.inspect_pixel.value().copy()
        var report = blame_pixel(scene, pt.x, pt.y)
        print(to_string(report, True))
    if outputs.diff:
        # The GPU backend is not ported; this matches the Rust build without `--features gpu`.
        raise Error("--diff requires --features gpu")
