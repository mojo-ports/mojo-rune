# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/codec/write.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Deterministic pretty-printed JSON serialization for PreviewManifest (upstream codec/write.rs).

Deviations: upstream `impl PreviewManifest` methods are free functions
(`manifest_to_json_pretty`, `manifest_to_json_value`). The `PrettyJson` sink appends to a
`String`; its `Vec<u8>` and error slot are replaced by a String and a non-finite-float check
(upstream writes `null` for non-finite floats, so no error path remains).

Upstream `to_json_pretty` calls `self.validate()` first and returns `Result`; here
`manifest_to_json_pretty` raises when `validate_manifest` (validate.mojo, step 143.8) fails.
"""

from rune_json.encode import write_escaped_str, write_finite_f64
from rune_json.cursor import node_to_value
from rune_json.parser import ParseOptions, parse_with
from rune_json.value import Value
from rune_preview.manifest import (
    ActionStep,
    BundleDiffSummary,
    PreviewManifest,
    ScenarioMetadata,
    ViewportAssets,
)
from rune_preview.validate import validate_manifest


def manifest_to_json_pretty(m: PreviewManifest) raises -> String:
    """Deterministic pretty-printed JSON with a trailing newline. Raises if validation fails."""
    validate_manifest(m)
    return _render(m)


def manifest_to_json_value(m: PreviewManifest) -> Value:
    """Serializes the manifest to a deterministic Value (Null if the round trip fails)."""
    var text = _render(m)
    var bytes = List[UInt8](capacity=text.byte_length())
    for b in text.as_bytes():
        bytes.append(b)
    try:
        var tape = parse_with(bytes, ParseOptions())
        return node_to_value(tape, 0)
    except:
        return Value.null()


def _render(m: PreviewManifest) -> String:
    var j = PrettyJson()
    _write_manifest(j, m)
    j.buf += "\n"
    return j.buf.copy()


struct PrettyJson(Movable):
    var buf: String
    var depth: Int
    var need_comma: Bool
    var saved: List[Bool]

    def __init__(out self):
        self.buf = String()
        self.depth = 0
        self.need_comma = False
        self.saved = List[Bool]()

    def newline_indent(mut self):
        self.buf += "\n"
        for _ in range(2 * self.depth):
            self.buf += " "

    def begin_obj(mut self):
        self.buf += "{"
        self.depth += 1
        self.saved.append(self.need_comma)
        self.need_comma = False

    def end_obj(mut self):
        self.depth -= 1
        var had = self.need_comma
        self.need_comma = self.saved.pop()
        if had:
            self.newline_indent()
        self.buf += "}"

    def begin_arr(mut self, n: Int):
        if n == 0:
            self.buf += "[]"
            return
        self.buf += "["
        self.depth += 1

    def elem(mut self, i: Int, n: Int):
        if i > 0:
            self.buf += ","
        self.newline_indent()

    def end_arr(mut self, n: Int):
        if n == 0:
            return
        self.depth -= 1
        self.newline_indent()
        self.buf += "]"

    def field(mut self, key: String):
        if self.need_comma:
            self.buf += ","
        self.need_comma = True
        self.newline_indent()
        self.buf += '"' + key + '": '

    def str_f(mut self, k: String, v: String):
        self.field(k)
        write_escaped_str(self.buf, v)

    def opt_str_f(mut self, k: String, v: Optional[String]):
        self.field(k)
        if v:
            write_escaped_str(self.buf, v.value())
        else:
            self.buf += "null"

    def int_f(mut self, k: String, v: Int):
        self.field(k)
        self.buf += String(v)

    def u64_f(mut self, k: String, v: UInt64):
        self.field(k)
        self.buf += String(v)

    def i64_f(mut self, k: String, v: Int64):
        self.field(k)
        self.buf += String(v)

    def bool_f(mut self, k: String, v: Bool):
        self.field(k)
        self.buf += "true" if v else "false"

    def f64_f(mut self, k: String, v: Float64):
        self.field(k)
        self._f64(v)

    def opt_f64_f(mut self, k: String, v: Optional[Float64]):
        self.field(k)
        if v:
            self._f64(v.value())
        else:
            self.buf += "null"

    def opt_int_f(mut self, k: String, v: Optional[Int]):
        self.field(k)
        if v:
            self.buf += String(v.value())
        else:
            self.buf += "null"

    def _f64(mut self, v: Float64):
        if not (v == v) or v - v != 0.0:
            self.buf += "null"
        else:
            write_finite_f64(self.buf, v)


def _write_manifest(mut j: PrettyJson, m: PreviewManifest):
    j.begin_obj()

    j.field("actions")
    j.begin_arr(len(m.actions))
    for i in range(len(m.actions)):
        j.elem(i, len(m.actions))
        j.begin_obj()
        j.opt_str_f("detail", m.actions[i].detail)
        j.int_f("index", m.actions[i].index)
        j.str_f("kind", m.actions[i].kind)
        j.f64_f("t_secs", m.actions[i].t_secs)
        j.opt_str_f("target", m.actions[i].target)
        j.end_obj()
    j.end_arr(len(m.actions))

    j.field("assets")
    j.begin_arr(len(m.assets))
    for i in range(len(m.assets)):
        j.elem(i, len(m.assets))
        j.begin_obj()
        j.str_f("blake3", m.assets[i].blake3)
        j.u64_f("bytes", m.assets[i].bytes)
        j.str_f("media_type", m.assets[i].media_type)
        j.str_f("path", m.assets[i].path)
        j.str_f("role", m.assets[i].role.as_str())
        j.end_obj()
    j.end_arr(len(m.assets))

    j.field("capabilities")
    j.begin_obj()
    j.bool_f("baseline_comparison", m.capabilities.baseline_comparison)
    j.bool_f("interactive_available", m.capabilities.interactive_available)
    j.str_f("jspi_min_browsers", m.capabilities.jspi_min_browsers)
    j.bool_f("multi_window", m.capabilities.multi_window)
    j.bool_f("requires_credentials", m.capabilities.requires_credentials)
    j.bool_f("requires_jspi", m.capabilities.requires_jspi)
    j.bool_f("requires_network", m.capabilities.requires_network)
    j.bool_f("requires_webgpu", m.capabilities.requires_webgpu)
    j.bool_f("static_no_js", m.capabilities.static_no_js)
    j.bool_f("supports_webgl2", m.capabilities.supports_webgl2)
    j.end_obj()

    j.str_f("chrome_css", m.chrome_css)

    j.field("diff")
    _write_diff(j, m.diff)

    j.str_f("format", m.format)

    j.field("handoff")
    j.begin_arr(len(m.handoff))
    for i in range(len(m.handoff)):
        j.elem(i, len(m.handoff))
        j.begin_obj()
        j.opt_f64_f("browser_cls", m.handoff[i].browser_cls)
        j.opt_f64_f("first_present_ms", m.handoff[i].first_present_ms)
        j.str_f("font_pack_id", m.handoff[i].font_pack_id)
        j.str_f("note", m.handoff[i].note)
        j.u64_f("viewport_width_px", UInt64(m.handoff[i].viewport_width_px))
        j.opt_f64_f("visual_displacement_px", m.handoff[i].visual_displacement_px)
        j.end_obj()
    j.end_arr(len(m.handoff))

    j.field("interactive")
    if m.interactive:
        var s = m.interactive.value().copy()
        j.begin_obj()
        j.str_f("entry_js", s.entry_js)
        j.str_f("loader_js", s.loader_js)
        j.str_f("mount_id", s.mount_id)
        j.bool_f("oversized_warning", s.oversized_warning)
        j.bool_f("requires_jspi", s.requires_jspi)
        j.bool_f("requires_webgpu", s.requires_webgpu)
        j.bool_f("supports_webgl2", s.supports_webgl2)
        j.u64_f("total_bytes", s.total_bytes)
        j.str_f("wasm_asset", s.wasm_asset)
        j.end_obj()
    else:
        j.buf += "null"

    j.field("notes")
    j.begin_arr(len(m.notes))
    for i in range(len(m.notes)):
        j.elem(i, len(m.notes))
        write_escaped_str(j.buf, m.notes[i])
    j.end_arr(len(m.notes))

    j.field("scenario")
    _write_scenario(j, m.scenario)

    j.u64_f("schema_version", UInt64(m.schema_version))

    j.field("security")
    j.begin_obj()
    j.str_f("frame_csp", m.security.frame_csp)
    j.str_f("iframe_sandbox", m.security.iframe_sandbox)
    j.str_f("meta_csp", m.security.meta_csp)
    j.str_f("origin_isolation_note", m.security.origin_isolation_note)
    j.field("recommended_headers")
    j.begin_arr(len(m.security.recommended_headers))
    for i in range(len(m.security.recommended_headers)):
        j.elem(i, len(m.security.recommended_headers))
        j.begin_obj()
        j.str_f("name", m.security.recommended_headers[i][0])
        j.str_f("value", m.security.recommended_headers[i][1])
        j.end_obj()
    j.end_arr(len(m.security.recommended_headers))
    j.str_f("referrer_policy", m.security.referrer_policy)
    j.end_obj()

    j.field("viewport_widths")
    j.begin_arr(len(m.viewport_widths))
    for i in range(len(m.viewport_widths)):
        j.elem(i, len(m.viewport_widths))
        j.buf += String(m.viewport_widths[i])
    j.end_arr(len(m.viewport_widths))

    j.field("viewports")
    j.begin_arr(len(m.viewports))
    for i in range(len(m.viewports)):
        j.elem(i, len(m.viewports))
        _write_viewport(j, m.viewports[i])
    j.end_arr(len(m.viewports))

    j.end_obj()


def _write_scenario(mut j: PrettyJson, s: ScenarioMetadata):
    j.begin_obj()
    j.str_f("fixture_id", s.fixture_id)
    j.str_f("font_pack_id", s.font_pack_id)
    j.field("git")
    j.begin_obj()
    j.opt_str_f("baseline_ref", s.git.baseline_ref)
    j.opt_str_f("baseline_rev", s.git.baseline_rev)
    j.opt_str_f("head_ref", s.git.head_ref)
    j.opt_str_f("head_rev", s.git.head_rev)
    j.end_obj()
    j.u64_f("height_px", UInt64(s.height_px))
    j.f64_f("scale", Float64(s.scale))
    j.u64_f("seed", s.seed)
    j.str_f("story", s.story)
    j.str_f("theme", s.theme.as_str())
    j.str_f("title", s.title)
    if s.variant:
        j.str_f("variant", s.variant.value())
    else:
        j.field("variant")
        j.buf += "null"
    j.str_f("virtual_clock", s.virtual_clock)
    j.end_obj()


def _write_viewport(mut j: PrettyJson, v: ViewportAssets):
    j.begin_obj()
    j.opt_str_f("baseline_css", v.baseline_css)
    j.opt_str_f("baseline_html", v.baseline_html)
    j.opt_int_f("baseline_nodes", v.baseline_nodes)
    j.opt_str_f("baseline_still", v.baseline_still)
    j.str_f("head_css", v.head_css)
    j.str_f("head_html", v.head_html)
    j.int_f("head_nodes", v.head_nodes)
    j.opt_str_f("head_still", v.head_still)
    j.u64_f("height_px", UInt64(v.height_px))
    j.int_f("omitted_input_nodes", v.omitted_input_nodes)
    j.int_f("omitted_secure_nodes", v.omitted_secure_nodes)
    j.u64_f("width_px", UInt64(v.width_px))
    j.end_obj()


def _write_diff(mut j: PrettyJson, d: BundleDiffSummary):
    j.begin_obj()
    j.int_f("changed_viewports", d.changed_viewports)
    j.bool_f("has_baseline", d.has_baseline)
    j.int_f("identical_viewports", d.identical_viewports)
    j.u64_f("interactive_transfer_bytes", d.interactive_transfer_bytes)
    j.u64_f("reused_asset_bytes", d.reused_asset_bytes)
    j.int_f("reused_asset_count", d.reused_asset_count)
    j.u64_f("static_transfer_bytes", d.static_transfer_bytes)
    j.field("viewports")
    j.begin_arr(len(d.viewports))
    for i in range(len(d.viewports)):
        j.elem(i, len(d.viewports))
        var v = d.viewports[i].copy()
        j.begin_obj()
        j.int_f("added_lines", v.added_lines)
        j.u64_f("baseline_css_bytes", v.baseline_css_bytes)
        j.u64_f("baseline_html_bytes", v.baseline_html_bytes)
        j.int_f("baseline_nodes", v.baseline_nodes)
        j.i64_f("css_byte_delta", v.css_byte_delta)
        j.bool_f("css_identical", v.css_identical)
        j.u64_f("head_css_bytes", v.head_css_bytes)
        j.u64_f("head_html_bytes", v.head_html_bytes)
        j.int_f("head_nodes", v.head_nodes)
        j.i64_f("html_byte_delta", v.html_byte_delta)
        j.bool_f("html_identical", v.html_identical)
        j.i64_f("node_delta", v.node_delta)
        j.int_f("removed_lines", v.removed_lines)
        j.field("sample_changes")
        j.begin_arr(len(v.sample_changes))
        for k in range(len(v.sample_changes)):
            j.elem(k, len(v.sample_changes))
            write_escaped_str(j.buf, v.sample_changes[k])
        j.end_arr(len(v.sample_changes))
        j.int_f("text_added", v.text_added)
        j.int_f("text_removed", v.text_removed)
        j.u64_f("width_px", UInt64(v.width_px))
        j.end_obj()
    j.end_arr(len(d.viewports))
    j.end_obj()
