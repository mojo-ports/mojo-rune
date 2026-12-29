# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/src/support.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Golden driver: prints the same lines as the Rust driver in run.sh (`fx_support` over allowed limits 0..5).

from rune_fx.support import fx_support, fx_unsupported_message
from rune_gpu.gpu_limits import Limits


def main() raises:
    for allowed in range(6):
        var limits = Limits.defaults()
        limits.max_storage_buffers_per_shader_stage = UInt32(allowed)
        var r = fx_support(limits)
        if r:
            var e = r.value()
            print(
                "err allowed="
                + String(allowed)
                + " msg="
                + fx_unsupported_message(e)
            )
        else:
            print("ok allowed=" + String(allowed))
