# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-light/src/metal.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Native Metal shader library registration for rune-light.

Upstream hands the precompiled `light_native*.metallib` to rune-gpu's native Metal backend,
once, lazily. That backend is not ported (step 104), so there is no registry to receive the
library and the registration is a no-op. The file names are kept so a later port can pick the
right library per target.
"""

comptime LIBRARY_MACOS = "shaders/light_native.metallib"
comptime LIBRARY_IOS = "shaders/light_native_ios.metallib"
comptime LIBRARY_IOS_SIM = "shaders/light_native_ios_sim.metallib"


def register_builtin_library():
    """Idempotent no-op until rune-gpu has a native Metal backend to register with."""
    pass
