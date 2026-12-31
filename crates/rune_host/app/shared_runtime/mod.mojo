# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/app/shared_runtime.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Host-owned shared-state defaults, shared window builders, `HostRuntime`, and headless multi-window
and lifecycle attachments for `App` and `Runtime`.

Upstream `shared_runtime.rs` only declares submodules and re-exports them. Mojo 1.3 has no
re-export statement for modules that are not ported yet, so this file re-exports nothing. The
targets are deferred until their owning parts land:

- `SharedWindowDefaults` (src/app/shared_runtime/defaults.rs): step 116.3 (`shared_types_116_3`).
- `HostRuntime` (src/app/shared_runtime/host_runtime.rs): step 116.3 (`shared_types_116_3`).
- `HeadlessSharedState` (src/app/shared_runtime/headless.rs) and its `headless/` directory.
- `HeadlessLifecycle` (src/app/shared_runtime/headless_lifecycle.rs).
- `shared_runtime_for_spec` (src/app/shared_runtime/window_parts.rs).
"""
