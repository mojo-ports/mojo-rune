# Ported from Rune (https://github.com/anomalyco/rune), upstream/src/crates/rune-core/src/svg_sanitize/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ports the 14 validate-level tests (tests.rs lines 9 to 664) that run on the single-threaded port:
#   admits_plain_monochrome_svg_and_is_idempotent, normalizes_non_square_and_non_zero_origin_viewbox,
#   accepts_width_height_fallback_and_percentage_root_dims, detects_color_and_smil_and_safe_styles,
#   accepts_single_leading_bom_and_rejects_control_chars,
#   rejects_dtd_entity_expansion_cdata_and_non_xml_processing_instructions,
#   rejects_disallowed_and_namespace_prefixed_elements, rejects_event_handlers_external_refs_and_css_bypasses,
#   rejects_malformed_xml_without_hanging, enforces_hard_limits_and_custom_limits,
#   inline_style_overrides_presentation_attrs_without_duplicates_and_last_decl_wins,
#   validates_path_coordinates_relative_accumulation_arc_flags_implicit_segments_and_points,
#   validates_metadata_attrs_nesting_wrapper_limits_output_cap_and_strict_scanner,
#   rejects_chained_and_nested_transform_amplification_reflected_quad_and_bad_meta_xml_space.
# Rust `format!` and `r#"..."#` literals are written as Mojo string concatenation and single-quoted strings.
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.svg_limits import SvgLimits
from rune_core.svg_sanitize_types import SvgDiagnosticKind
from rune_core.svg_sanitize.mod import admit_icon_svg, sanitize_svg


def _rep(c: String, n: Int) -> String:
    var s = String()
    for _ in range(n):
        s += c
    return s


def _expect_kind(doc: String, want: SvgDiagnosticKind, label: String) raises:
    var r = admit_icon_svg(doc)
    assert_true(not Bool(r[0]), label + " admitted: " + doc)
    assert_true(Bool(r[1]), label + " no diagnostic: " + doc)
    assert_true(r[1].value().kind == want, label + " wrong kind for " + doc + ": " + r[1].value().message)


def _expect_ok(doc: String, label: String) raises:
    var r = admit_icon_svg(doc)
    assert_true(Bool(r[0]), label + " rejected: " + doc + " -> " + (r[1].value().message if Bool(r[1]) else ""))


def _expect_limit(doc: String, lim: SvgLimits, want: SvgDiagnosticKind, needle: String, label: String) raises:
    var r = sanitize_svg(doc, lim)
    assert_true(not Bool(r[0]), label + " admitted: " + doc)
    assert_true(Bool(r[1]), label + " no diagnostic: " + doc)
    ref d = r[1].value()
    assert_true(d.kind == want, label + " wrong kind for " + doc + ": " + d.message)
    assert_true(needle in d.message, label + " message '" + d.message + "' lacks '" + needle + "'")


def test_admits_plain_monochrome_svg_and_is_idempotent() raises:
    var raw = '<?xml version="1.0" encoding="UTF-8"?>\n<!-- comment -->\n<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" data-slot="icon" aria-hidden="true">\n  <title>Check &amp; done</title>\n  <desc>Plain check icon</desc>\n  <path d="M5 13l4 4L19 7" stroke-linecap="round" stroke-linejoin="round"/>\n</svg>'
    var r = admit_icon_svg(raw)
    assert_true(Bool(r[0]), "valid monochrome icon rejected")
    ref out = r[0].value()
    assert_equal(out.view, Float32(24.0))
    assert_true(not out.animated)
    assert_true(not out.is_color)
    assert_true('<path d="M5 13l4 4L19 7"' in out.body, out.body)
    assert_true(not ("data-slot" in out.body))
    assert_true(not ("aria-hidden" in out.body))
    assert_true(not ("<title>" in out.body))

    var rewrapped = '<svg viewBox="0 0 ' + String(Int(out.view)) + ' ' + String(Int(out.view)) + '">' + out.body + "</svg>"
    var r2 = admit_icon_svg(rewrapped)
    assert_true(Bool(r2[0]), "canonical output does not re-admit")
    ref again = r2[0].value()
    assert_equal(again.view, out.view)
    assert_equal(again.body, out.body)


def test_normalizes_non_square_and_non_zero_origin_viewbox() raises:
    var r = admit_icon_svg('<svg viewBox="-10 2 20 10"><rect x="-10" y="2" width="20" height="10"/></svg>')
    assert_true(Bool(r[0]), "valid non-square viewBox rejected")
    ref out = r[0].value()
    assert_equal(out.view, Float32(20.0))
    assert_true(out.body.startswith('<g transform="translate(10 3)">'), "got " + out.body)
    assert_true(out.body.endswith("</g>"))


def test_accepts_width_height_fallback_and_percentage_root_dims() raises:
    var wh = admit_icon_svg('<svg width="16px" height="16"><circle cx="8" cy="8" r="6"/></svg>')
    assert_true(Bool(wh[0]), "numeric width/height fallback rejected")
    assert_equal(wh[0].value().view, Float32(16.0))

    var pct = admit_icon_svg('<svg width="100%" height="100%" viewBox="0 0 20 20"><line x1="2" y1="2" x2="18" y2="18"/></svg>')
    assert_true(Bool(pct[0]), "percentage width/height with viewBox rejected")
    assert_equal(pct[0].value().view, Float32(20.0))

    _expect_kind(
        '<svg width="100%" height="100%"><circle cx="8" cy="8" r="4"/></svg>',
        SvgDiagnosticKind.InvalidValue,
        "percentage alone",
    )


def test_detects_color_and_smil_and_safe_styles() raises:
    var color = admit_icon_svg(
        '<svg viewBox="0 0 16 16" style="color: var(--icon-accent); overflow: visible">\n  <circle cx="8" cy="8" r="6" fill="rgb(255, 0, 128)"/>\n  <rect x="2" y="2" width="4" height="4" stroke="rgba(16, 32, 48, 0.5)"/>\n</svg>'
    )
    assert_true(Bool(color[0]), "valid color icon rejected")
    ref c = color[0].value()
    assert_true(c.is_color)
    assert_true(not c.animated)
    assert_true("#ff0080" in c.body, c.body)
    assert_true("#10203080" in c.body, c.body)

    var anim = admit_icon_svg(
        '<svg viewBox="0 0 24 24">\n  <g>\n    <circle cx="12" cy="12" r="8" fill="none" stroke="currentColor" stroke-dasharray="4 4">\n      <animate values="2 6;6 2" attributeName="stroke-dasharray" dur="1.2s" repeatCount="indefinite"/>\n      <set attributeName="opacity" to="0.5" begin="100ms" dur="indefinite"/>\n    </circle>\n    <animateTransform attributeName="transform" type="rotate" from="0 12 12" to="360 12 12" dur="1s" repeatCount="indefinite"/>\n  </g>\n</svg>'
    )
    assert_true(Bool(anim[0]), "valid SMIL icon rejected")
    ref a = anim[0].value()
    assert_true(a.animated)
    assert_true(not a.is_color)


def test_accepts_single_leading_bom_and_rejects_control_chars() raises:
    _expect_ok('\ufeff<svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="4"/></svg>', "leading BOM")

    _expect_kind("", SvgDiagnosticKind.Empty, "empty")
    _expect_kind('<svg viewBox="0 0 16 16">\x00<circle cx="8" cy="8" r="4"/></svg>', SvgDiagnosticKind.MalformedXml, "NUL")
    _expect_kind('<svg viewBox="0 0 16 16">\x07<circle cx="8" cy="8" r="4"/></svg>', SvgDiagnosticKind.MalformedXml, "control byte")


def test_rejects_dtd_entity_expansion_cdata_and_non_xml_processing_instructions() raises:
    var prolog_cases: List[String] = [
        '<!DOCTYPE svg><svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="4"/></svg>',
        '<!DOCTYPE svg [<!ENTITY lol "lol"><!ENTITY lol2 "&lol;&lol;">]><svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="4"/></svg>',
        '<!ENTITY x "y"><svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="4"/></svg>',
        '<svg viewBox="0 0 16 16"><![CDATA[<script>alert(1)</script>]]><circle cx="8" cy="8" r="4"/></svg>',
        '<?xml-stylesheet type="text/xsl" href="https://evil.example/a.xsl"?><svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="4"/></svg>',
        '<?xml-model href="https://evil.example/schema.rng"?><svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="4"/></svg>',
        '<?php echo 1; ?><svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="4"/></svg>',
        '<?xml version="1.0"?><?xml version="1.0"?><svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="4"/></svg>',
        '<!-- comment --><?xml version="1.0"?><svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="4"/></svg>',
        '<svg viewBox="0 0 16 16"><?xml version="1.0"?><circle cx="8" cy="8" r="4"/></svg>',
        '<?xml version="1.0" href="https://evil.example"?><svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="4"/></svg>',
        '<?xml encoding="UTF-8"?><svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="4"/></svg>',
    ]
    for c in prolog_cases:
        _expect_kind(c, SvgDiagnosticKind.DisallowedProlog, "prolog")

    var entity_cases: List[String] = [
        '<svg viewBox="0 0 16 16"><path d="M0 0" aria-label="&lol9;"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0" aria-label="&#106;avascript:alert(1)"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0" aria-label="&#x6a;avascript:alert(1)"/></svg>',
        '<svg viewBox="0 0 16 16"><title>&lol9;</title><path d="M0 0"/></svg>',
    ]
    for c in entity_cases:
        _expect_kind(c, SvgDiagnosticKind.DisallowedEntity, "entity")


def test_rejects_disallowed_and_namespace_prefixed_elements() raises:
    var cases: List[String] = [
        '<svg viewBox="0 0 16 16"><script>alert(1)</script><path d="M0 0"/></svg>',
        '<svg viewBox="0 0 16 16"><SCRIPT>alert(1)</SCRIPT><path d="M0 0"/></svg>',
        '<svg viewBox="0 0 16 16"><g><svg:script>alert(1)</svg:script></g><path d="M0 0"/></svg>',
        '<svg:svg viewBox="0 0 16 16"><svg:path d="M0 0"/></svg:svg>',
        '<svg viewBox="0 0 16 16"><foreignObject width="16" height="16"/><path d="M0 0"/></svg>',
        '<svg viewBox="0 0 16 16"><iframe src="https://evil.example"/><path d="M0 0"/></svg>',
        '<svg viewBox="0 0 16 16"><xhtml:iframe/><path d="M0 0"/></svg>',
        '<svg viewBox="0 0 16 16"><object/><path d="M0 0"/></svg>',
        '<svg viewBox="0 0 16 16"><embed/><path d="M0 0"/></svg>',
        '<svg viewBox="0 0 16 16"><image href="https://evil.example/a.png"/><path d="M0 0"/></svg>',
        '<svg viewBox="0 0 16 16"><use xlink:href="https://evil.example/s.svg#x"/><path d="M0 0"/></svg>',
        '<svg viewBox="0 0 16 16"><use href="#x"/><path d="M0 0"/></svg>',
        '<svg viewBox="0 0 16 16"><style>path{fill:red}</style><path d="M0 0"/></svg>',
        '<svg viewBox="0 0 16 16"><filter id="f"/><path d="M0 0"/></svg>',
        '<svg viewBox="0 0 16 16"><mask id="m"/><path d="M0 0"/></svg>',
        '<svg viewBox="0 0 16 16"><clipPath id="c"/><path d="M0 0"/></svg>',
        '<svg viewBox="0 0 16 16"><svg viewBox="0 0 8 8"><path d="M0 0"/></svg></svg>',
        '<svg viewBox="0 0 16 16"><title><path d="M0 0"/></title><path d="M0 0"/></svg>',
    ]
    for c in cases:
        _expect_kind(c, SvgDiagnosticKind.DisallowedElement, "element")


def test_rejects_event_handlers_external_refs_and_css_bypasses() raises:
    var attr_cases: List[String] = [
        '<svg viewBox="0 0 16 16" onload="alert(1)"><path d="M0 0"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0" ONCLICK="alert(1)"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0" svg:onload="alert(1)"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0" xlink:href="https://evil.example/x"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0" href="https://evil.example/x"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0" src="https://evil.example/x"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0" data="https://evil.example/x"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0" filter="none"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0" clip-path="none"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0" mask="none"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0" marker-end="none"/></svg>',
    ]
    for c in attr_cases:
        _expect_kind(c, SvgDiagnosticKind.DisallowedAttribute, "attr")

    var ref_cases: List[String] = [
        '<svg viewBox="0 0 16 16"><path d="M0 0" fill="url(#grad)"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0" aria-label="u r l (https://evil.example)"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0" aria-label="javascript:alert(1)"/></svg>',
        '<?xml version="1.0"?><svg viewBox="0 0 16 16"><path d="M0 0" aria-label="java\tscript:alert(1)"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0" aria-label="vbscript:msgbox(1)"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0" aria-label="data:image/svg+xml;base64,PHN2Zz4="/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0" aria-label="http://evil.example/x"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0" aria-label="file:///etc/passwd"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0" style="fill: expression(alert(1))"/></svg>',
        "<svg viewBox=\"0 0 16 16\"><path d=\"M0 0\" style=\"@import 'evil.css'\"/></svg>",
    ]
    for c in ref_cases:
        _expect_kind(c, SvgDiagnosticKind.DisallowedReference, "ref")

    _expect_kind(
        '<svg viewBox="0 0 16 16"><path d="M0 0" style="fill: \\75rl(#x)"/></svg>',
        SvgDiagnosticKind.DisallowedCssProperty,
        "CSS backslash escape",
    )
    _expect_kind(
        '<svg viewBox="0 0 16 16"><path d="M0 0" style="position: fixed"/></svg>',
        SvgDiagnosticKind.DisallowedCssProperty,
        "arbitrary CSS property",
    )


def test_rejects_malformed_xml_without_hanging() raises:
    var malformed: List[String] = [
        '<path a">b">',
        '<svg viewBox="0 0 16 16"><path a">b"/></svg>',
        '<svg viewBox="0 0 16 16"><path d=M0 0/></svg>',
        '<svg viewBox="0 0 16 16"><path "x"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0<0"/></svg>',
        '<svg viewBox="0 0 16 16"><path / d="M0 0"/></svg>',
        "<>",
        "</>",
        "<!-- unterminated",
        '<!-- bad -- comment --><svg viewBox="0 0 16 16"><path d="M0 0"/></svg>',
        '<?xml version="1.0"',
        '<svg viewBox="0 0 16 16"><g><path d="M0 0"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0"/></svg><path d="M0 0"/>',
        '<svg viewBox="0 0 16 16"><path d="M0 0" d="M1 1"/></svg>',
    ]
    for c in malformed:
        _expect_kind(c, SvgDiagnosticKind.MalformedXml, "malformed")

    _expect_kind('<svg viewBox="0 0 16 16"/>', SvgDiagnosticKind.InvalidValue, "zero shapes")


def test_enforces_hard_limits_and_custom_limits() raises:
    var lim = SvgLimits.default()
    lim.max_svg_bytes = 200
    lim.max_depth = 3
    lim.max_elements = 4
    lim.max_shapes = 2
    lim.max_layers = 1
    lim.max_animations = 1
    lim.max_attrs_per_tag = 3
    lim.max_path_bytes = 16
    lim.max_path_commands = 3
    lim.max_transform_ops = 2

    _expect_limit('<svg viewBox="0 0 16 16"><path d="M0 0' + _rep(" ", 200) + '"/></svg>', lim, SvgDiagnosticKind.LimitExceeded, "byte limit", "bytes")
    _expect_limit('<svg viewBox="0 0 16 16"><g><g><g><path d="M0 0"/></g></g></g></svg>', lim, SvgDiagnosticKind.LimitExceeded, "depth limit", "depth")
    _expect_limit('<svg viewBox="0 0 16 16"><g/><g/><g/><path d="M0 0"/></svg>', lim, SvgDiagnosticKind.LimitExceeded, "element limit", "elements")
    _expect_limit('<svg viewBox="0 0 16 16"><path d="M0 0"/><path d="M1 1"/><path d="M2 2"/></svg>', lim, SvgDiagnosticKind.LimitExceeded, "shape limit", "shapes")
    _expect_limit('<svg viewBox="0 0 16 16"><g opacity="0.5"><g opacity="0.5"><path d="M0 0"/></g></g></svg>', lim, SvgDiagnosticKind.LimitExceeded, "opacity layer limit", "layers")
    _expect_limit('<svg viewBox="0 0 16 16"><rect x="1" y="1" width="2" height="2"/></svg>', lim, SvgDiagnosticKind.LimitExceeded, "too many attributes", "attrs")
    _expect_limit('<svg viewBox="0 0 16 16"><path d="M0 0 L10 10 L20 20"/></svg>', lim, SvgDiagnosticKind.LimitExceeded, "path data exceeds", "path bytes")
    _expect_limit('<svg viewBox="0 0 16 16"><path d="M0 0L1 1L2 2Z"/></svg>', lim, SvgDiagnosticKind.LimitExceeded, "command limit", "commands")
    _expect_limit('<svg viewBox="0 0 16 16"><path d="M0 0" transform="translate(1) scale(2) rotate(3)"/></svg>', lim, SvgDiagnosticKind.LimitExceeded, "too many transform", "transform ops")

    _expect_kind(
        '<svg viewBox="0 0 16 16"><path d="M0 0' + _rep(" ", Int(SvgLimits.MAX_SVG_BYTES)) + '"/></svg>',
        SvgDiagnosticKind.LimitExceeded,
        "default byte cap",
    )


def test_inline_style_overrides_presentation_attrs_without_duplicates_and_last_decl_wins() raises:
    # Shape: style before fill, fill before style, and duplicate declarations inside style.
    var style_first = admit_icon_svg('<svg viewBox="0 0 16 16"><path d="M0 0h9" style="fill:#f00" fill="#0f0"/></svg>')
    assert_true(Bool(style_first[0]), "style before presentation attr rejected")
    ref sf = style_first[0].value()
    assert_equal(sf.body.count("fill="), 1)
    assert_true('fill="#f00"' in sf.body, "style must beat fill: " + sf.body)
    var rewrapped = '<svg viewBox="0 0 16 16">' + sf.body + "</svg>"
    var again = admit_icon_svg(rewrapped)
    assert_true(Bool(again[0]), "re-sanitize rejected")
    assert_equal(again[0].value().body, sf.body)

    var attr_first = admit_icon_svg('<svg viewBox="0 0 16 16"><path d="M0 0h9" fill="#0f0" style="fill:#f00"/></svg>')
    assert_true(Bool(attr_first[0]), "presentation attr before style rejected")
    assert_equal(attr_first[0].value().body, sf.body)

    var last_wins = admit_icon_svg('<svg viewBox="0 0 16 16"><path d="M0 0h9" style="fill:#f00;fill:#0f0"/></svg>')
    assert_true(Bool(last_wins[0]), "duplicate style declaration rejected")
    ref lw = last_wins[0].value()
    assert_equal(lw.body.count("fill="), 1)
    assert_true('fill="#0f0"' in lw.body, "last decl must win: " + lw.body)

    # `display:inline` inside style cancels an earlier `display="none"` presentation attr.
    var disp = admit_icon_svg('<svg viewBox="0 0 16 16"><path d="M0 0h9" display="none" style="display:inline"/></svg>')
    assert_true(Bool(disp[0]), "style display:inline rejected")
    assert_true(not ("display=" in disp[0].value().body), disp[0].value().body)

    # Root <svg> and <g> obey the same precedence regardless of attr order.
    var root_a = admit_icon_svg('<svg viewBox="0 0 16 16" style="fill:#111" fill="#222"><path d="M0 0h4"/></svg>')
    var root_b = admit_icon_svg('<svg viewBox="0 0 16 16" fill="#222" style="fill:#111"><path d="M0 0h4"/></svg>')
    assert_true(Bool(root_a[0]) and Bool(root_b[0]), "root style/fill order rejected")
    assert_equal(root_a[0].value().body, root_b[0].value().body)
    assert_equal(root_a[0].value().body.count("fill="), 1)
    assert_true('fill="#111"' in root_a[0].value().body)
    var root_re = admit_icon_svg('<svg viewBox="0 0 16 16">' + root_a[0].value().body + "</svg>")
    assert_true(Bool(root_re[0]), "root re-sanitize rejected")
    assert_equal(root_re[0].value().body, root_a[0].value().body)

    var grp_a = admit_icon_svg('<svg viewBox="0 0 16 16"><g style="stroke:#abc;stroke:#def" stroke="#000"><path d="M0 0h4"/></g></svg>')
    var grp_b = admit_icon_svg('<svg viewBox="0 0 16 16"><g stroke="#000" style="stroke:#abc;stroke:#def"><path d="M0 0h4"/></g></svg>')
    assert_true(Bool(grp_a[0]) and Bool(grp_b[0]), "group style/stroke order rejected")
    assert_equal(grp_a[0].value().body, grp_b[0].value().body)
    assert_equal(grp_a[0].value().body.count("stroke="), 1)
    assert_true('stroke="#def"' in grp_a[0].value().body)


def test_validates_path_coordinates_relative_accumulation_arc_flags_implicit_segments_and_points() raises:
    # Valid compact SVG path forms: adjacent arc flags, sign runs, adjacent decimals, implicit L.
    _expect_ok('<svg viewBox="0 0 16 16"><path d="M0 0 a 5 5 0 015 5"/></svg>', "compact arc flags")
    _expect_ok('<svg viewBox="0 0 16 16"><path d="M.5.5L1-2 3 4z"/></svg>', "compact decimals")

    # Extreme and non-finite path coordinates rejected.
    _expect_kind('<svg viewBox="0 0 16 16"><path d="M0 0 L9e9 0"/></svg>', SvgDiagnosticKind.LimitExceeded, "9e9")
    _expect_kind('<svg viewBox="0 0 16 16"><path d="M0 0 L1e9999999999 0"/></svg>', SvgDiagnosticKind.LimitExceeded, "1e9999999999")

    # Accumulated relative path positions exceeding +-max_coord rejected.
    _expect_kind('<svg viewBox="0 0 16 16"><path d="M0 0 l 3000 0 l 3000 0"/></svg>', SvgDiagnosticKind.LimitExceeded, "accumulated relative")

    # Control points exceeding +-max_coord rejected.
    _expect_kind('<svg viewBox="0 0 16 16"><path d="M2000 0 c 3000 0 0 0 1 0"/></svg>', SvgDiagnosticKind.LimitExceeded, "cubic control point")

    # Implicit repeated segments count toward max_path_commands.
    var tight = SvgLimits.default()
    tight.max_path_commands = 3
    _expect_limit('<svg viewBox="0 0 16 16"><path d="M0 0 1 1 2 2 3 3"/></svg>', tight, SvgDiagnosticKind.LimitExceeded, "command", "implicit segments")

    # Malformed path syntax rejected.
    var bad_paths: List[String] = [
        '<svg viewBox="0 0 16 16"><path d="L1 1"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0 a 5 5 0 2 0 5 5"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0 Z 1 1"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0 L1e 2"/></svg>',
    ]
    for bad in bad_paths:
        assert_true(not Bool(admit_icon_svg(bad)[0]), "expected rejection for " + bad)

    # Polyline/polygon points coordinate cap enforced.
    _expect_kind('<svg viewBox="0 0 16 16"><polyline points="1e38 0 1 1"/></svg>', SvgDiagnosticKind.LimitExceeded, "points 1e38")


def test_validates_metadata_attrs_nesting_wrapper_limits_output_cap_and_strict_scanner() raises:
    # B3: <title> and <desc> fail closed on forbidden or disallowed attributes.
    _expect_kind(
        '<svg viewBox="0 0 16 16"><title onclick="alert(1)" xlink:href="javascript:alert(1)">t</title><path d="M0 0"/></svg>',
        SvgDiagnosticKind.DisallowedAttribute,
        "title onclick",
    )
    _expect_kind(
        '<svg viewBox="0 0 16 16"><desc unknown="x">d</desc><path d="M0 0"/></svg>',
        SvgDiagnosticKind.DisallowedAttribute,
        "desc unknown attr",
    )
    _expect_ok('<svg viewBox="0 0 16 16"><title id="t" lang="en" data-k="v">ok</title><path d="M0 0"/></svg>', "title attrs")

    # #6: Tiny floats stay compact in scientific notation and max_output_bytes is enforced.
    var tiny = admit_icon_svg('<svg viewBox="0 0 16 16"><circle cx="1e-40" cy="0" r="1"/></svg>')
    assert_true(Bool(tiny[0]), "tiny float rejected")
    assert_true(tiny[0].value().body.byte_length() < 80, "1e-40 must not expand to 40+ zeros: " + tiny[0].value().body)

    var tiny_out = SvgLimits.default()
    tiny_out.max_output_bytes = 16
    _expect_limit('<svg viewBox="0 0 16 16"><rect x="1" y="1" width="10" height="10"/></svg>', tiny_out, SvgDiagnosticKind.LimitExceeded, "", "output cap")

    # #7: viewBox centering overflow rejected.
    _expect_kind('<svg viewBox="-4000 0 100 4000"><path d="M0 0"/></svg>', SvgDiagnosticKind.LimitExceeded, "centering overflow")

    # #7: Wrapper <g> counts toward max_depth and root opacity < 1 counts toward max_layers.
    var depth_lim = SvgLimits.default()
    depth_lim.max_depth = 2
    var d = sanitize_svg('<svg viewBox="0 0 16 16" fill="none"><g><path d="M0 0"/></g></svg>', depth_lim)
    assert_true(Bool(d[1]) and d[1].value().kind == SvgDiagnosticKind.LimitExceeded, "wrapper depth not counted")

    var layer_lim = SvgLimits.default()
    layer_lim.max_layers = 1
    var l = sanitize_svg('<svg viewBox="0 0 16 16" opacity="0.5"><g opacity="0.5"><path d="M0 0"/></g></svg>', layer_lim)
    assert_true(Bool(l[1]) and l[1].value().kind == SvgDiagnosticKind.LimitExceeded, "root opacity layer not counted")

    # #7: Invalid child elements inside shapes and animations rejected.
    _expect_kind(
        '<svg viewBox="0 0 16 16"><path d="M0 0"><rect x="0" y="0" width="2" height="2"/></path></svg>',
        SvgDiagnosticKind.DisallowedElement,
        "child in shape",
    )
    _expect_kind(
        '<svg viewBox="0 0 16 16"><path d="M0 0"><animate attributeName="opacity" to="0" dur="1s"><rect x="0" y="0" width="1" height="1"/></animate></path></svg>',
        SvgDiagnosticKind.DisallowedElement,
        "child in animate",
    )

    # #7: Comments cannot split tag names or sit inside tags/attrs; attrs need whitespace.
    var bad_tags: List[String] = [
        '<svg viewBox="0 0 16 16"><pa<!-- x -->th d="M0 0"/></svg>',
        '<svg viewBox="0 0 16 16"><path <!-- x --> d="M0 0"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0<!-- x -->0"/></svg>',
        '<svg viewBox="0 0 16 16"><path d="M0 0"fill="none"/></svg>',
    ]
    for bad in bad_tags:
        _expect_kind(bad, SvgDiagnosticKind.MalformedXml, "strict scanner")


def test_rejects_chained_and_nested_transform_amplification_reflected_quad_and_bad_meta_xml_space() raises:
    # Chained scale ops in one transform attribute exceed combined scale bound (256x).
    _expect_kind(
        '<svg viewBox="0 0 16 16"><path d="M0 0 C4 0 4 4 8 4" stroke="#f00" stroke-dasharray="1 1" transform="scale(64) scale(64) scale(64) scale(64)"/></svg>',
        SvgDiagnosticKind.LimitExceeded,
        "chained scale",
    )

    # Intermediate spike cannot hide behind a trailing downscale.
    _expect_kind(
        '<svg viewBox="0 0 16 16"><path d="M0 0h4" transform="scale(64) scale(64) scale(0.001)"/></svg>',
        SvgDiagnosticKind.LimitExceeded,
        "intermediate spike",
    )

    # Nested group transforms accumulate scale.
    _expect_kind(
        '<svg viewBox="0 0 16 16"><g transform="scale(32)"><g transform="scale(32)"><path d="M0 0h4"/></g></g></svg>',
        SvgDiagnosticKind.LimitExceeded,
        "nested scale",
    )

    # Sibling groups do not leak CTM to each other; valid scale stays accepted.
    _expect_ok(
        '<svg viewBox="0 0 16 16"><g transform="scale(32)"><path d="M0 0h1"/></g><g transform="scale(32)"><path d="M0 0h1"/></g></svg>',
        "sibling scales",
    )

    # Smooth quadratic T/t reflected control point amplification is bounded by +-max_coord.
    _expect_ok('<svg viewBox="0 0 16 16"><path d="M0 8 Q4 2 8 8 T16 8"/></svg>', "smooth quad")
    _expect_kind(
        '<svg viewBox="0 0 16 16"><path d="M0 0 Q1000 0 1500 0 T0 0 T1500 0 T0 0"/></svg>',
        SvgDiagnosticKind.LimitExceeded,
        "reflected T",
    )

    # <title>/<desc> xml:space validates value strictly.
    _expect_ok('<svg viewBox="0 0 16 16"><title xml:space="preserve">ok</title><path d="M0 0"/></svg>', "xml:space preserve")
    _expect_kind(
        '<svg viewBox="0 0 16 16"><title xml:space="bogus">no</title><path d="M0 0"/></svg>',
        SvgDiagnosticKind.InvalidValue,
        "bogus xml:space",
    )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
