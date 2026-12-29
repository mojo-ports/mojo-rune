# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/platform/embed/options.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the same lines as src/main.rs, through rune.platform.embed.options."""
from rune_gpu.gpu_surface import CompositeAlphaMode
from rune.platform.embed.options import LayerHostOptions, EmbedError, select_embed_alpha_mode


def mode_name(m: CompositeAlphaMode) -> String:
    if m == CompositeAlphaMode.Auto:
        return "Auto"
    if m == CompositeAlphaMode.Opaque:
        return "Opaque"
    if m == CompositeAlphaMode.PreMultiplied:
        return "PreMultiplied"
    if m == CompositeAlphaMode.PostMultiplied:
        return "PostMultiplied"
    return "Inherit"


def modes() -> List[CompositeAlphaMode]:
    var out = List[CompositeAlphaMode]()
    out.append(CompositeAlphaMode.Auto)
    out.append(CompositeAlphaMode.Opaque)
    out.append(CompositeAlphaMode.PreMultiplied)
    out.append(CompositeAlphaMode.PostMultiplied)
    out.append(CompositeAlphaMode.Inherit)
    return out^


def bool_text(b: Bool) -> String:
    return "true" if b else "false"


def main():
    var new_opts = LayerHostOptions.new()
    var def_opts = LayerHostOptions.default()
    print("new = " + new_opts.debug_text())
    print("default = " + def_opts.debug_text())
    print("new == default = " + bool_text(new_opts == def_opts))
    print("is_transparent = " + bool_text(new_opts.is_transparent()))
    var t = LayerHostOptions.new().transparent(True)
    print("transparent(true) = " + t.debug_text())
    print("transparent(true).is_transparent = " + bool_text(t.is_transparent()))
    print("transparent(false) = " + LayerHostOptions.new().transparent(False).debug_text())
    var frames = List[UInt32]()
    frames.append(0)
    frames.append(1)
    frames.append(2)
    frames.append(3)
    frames.append(100)
    frames.append(4294967295)
    for f in frames:
        var req = LayerHostOptions.new().frame_latency(f).requested_frame_latency()
        var text = String("None")
        if req:
            text = "Some(" + String(req.value()) + ")"
        print("frame_latency(" + String(f) + ") = " + text)
    print(
        "transparent(true).frame_latency(1) = "
        + LayerHostOptions.new().transparent(True).frame_latency(1).debug_text()
    )
    var e1 = EmbedError.transparent_unsupported()
    var e2 = EmbedError.surface("device lost")
    print("display TransparentUnsupported = " + e1.display())
    print("display Surface = " + e2.display())
    print("debug TransparentUnsupported = " + e1.debug_text())
    print("debug Surface = " + e2.debug_text())
    print("to_string TransparentUnsupported = " + e1.__str__())
    print("to_string Surface = " + e2.__str__())
    var ms = modes()
    for transparent_flag in range(2):
        var transparent = transparent_flag == 1
        for mask in range(32):
            for rev in range(2):
                var supported = List[CompositeAlphaMode]()
                for k in range(5):
                    var idx = 4 - k if rev == 1 else k
                    if (mask >> idx) & 1 == 1:
                        supported.append(ms[idx])
                var names = String("")
                for j in range(len(supported)):
                    if j > 0:
                        names += ", "
                    names += mode_name(supported[j])
                var res: String
                try:
                    res = "Ok(" + mode_name(select_embed_alpha_mode(transparent, supported)) + ")"
                except err:
                    res = "Err(" + err.debug_text() + ")"
                print(
                    "select transparent=" + bool_text(transparent) + " supported=[" + names + "] = " + res
                )
