# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/export.rs (ExportMeta)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Privacy-safe versioned capture exporter, `rune.perf.v1` (step 149.15, partial port).

PARTIAL PORT. Ported here: EXPORT_SCHEMA_VERSION and ExportMeta (allowlisted capture metadata
with its builders). Deferred, with reasons:
- CaptureExport, build_export and gauge_breakdown: they read WindowMonitor (monitor/mod.mojo holds
  only its value types so far) and the residency types rune::render::WindowResidency and
  residency::LayerSurfacePools, which are not in the Mojo tree.
- collect_spikes: upstream export/spikes.rs (step 149.17 owns insert_spike and the frame builders).
  The cycle note in step 149.14 puts collect_spikes in 149.15/149.16; it needs HeldExportFrame,
  FrameSample and export_frame_from_sample, none ported yet.
- write_capture_json: needs CaptureExport (above).

Deviations (Mojo 1.3): `&'static str` fields are String; Option is Optional; f32 is Float64.
"""
from std.collections import Optional

comptime EXPORT_SCHEMA_VERSION: String = "rune.perf.v1"


struct ExportMeta(Copyable, ImplicitlyCopyable):
    """Allowlisted capture metadata: trusted, caller-supplied identifiers and numeric dimensions.

    String fields are written verbatim into capture JSON; callers must pass compile-time constant
    identifiers and never runtime strings, paths, PIDs, session IDs, hostnames, URLs, prompts or hashes.
    """

    var app: String
    var app_version: String
    var channel: String
    var os: String
    var arch: String
    var route_kind: String
    var window_kind: String
    var theme: String
    var exported_at_ms: Optional[Int]
    var display_hz: Optional[Float64]
    var scale_factor: Float64
    var viewport_w: Int
    var viewport_h: Int
    var window_count: Int
    var tab_count: Int
    var running_plugin_count: Int
    var server_count: Int
    var app_commit: Optional[String]
    var rune_commit: Optional[String]
    var window_focused: Optional[Bool]
    var display_max_hz: Optional[Float64]
    var pacing_mode: Optional[String]
    var pacing_cap: Optional[Int]
    var renderer: Optional[String]

    def __init__(out self):
        self.app = "unknown"
        self.app_version = "0.0.0"
        self.channel = "unknown"
        self.os = "unknown"
        self.arch = "unknown"
        self.route_kind = "unknown"
        self.window_kind = "unknown"
        self.theme = "unknown"
        self.exported_at_ms = None
        self.display_hz = None
        self.scale_factor = 1.0
        self.viewport_w = 0
        self.viewport_h = 0
        self.window_count = 0
        self.tab_count = 0
        self.running_plugin_count = 0
        self.server_count = 0
        self.app_commit = None
        self.rune_commit = None
        self.window_focused = None
        self.display_max_hz = None
        self.pacing_mode = None
        self.pacing_cap = None
        self.renderer = None

    def with_app_commit(var self, commit: Optional[String]) -> ExportMeta:
        self.app_commit = commit
        return self^

    def with_rune_commit(var self, commit: Optional[String]) -> ExportMeta:
        self.rune_commit = commit
        return self^

    def with_window_focused(var self, focused: Optional[Bool]) -> ExportMeta:
        self.window_focused = focused
        return self^

    def with_display_max_hz(var self, max_hz: Optional[Float64]) -> ExportMeta:
        self.display_max_hz = max_hz
        return self^

    def with_pacing_mode(var self, mode: Optional[String]) -> ExportMeta:
        self.pacing_mode = mode
        return self^

    def with_pacing_cap(var self, cap: Optional[Int]) -> ExportMeta:
        self.pacing_cap = cap
        return self^

    def with_renderer(var self, renderer: String) -> ExportMeta:
        self.renderer = renderer
        return self^
