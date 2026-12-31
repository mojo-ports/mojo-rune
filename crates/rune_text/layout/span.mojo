# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/span.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Text span exports and shared OpenType feature constants.

The cache stores parsed CSS feature lists and lets per-element features override the style list.
Its budget lease is wired by the TextSystem integration in step 50.1, after cache leases land.
"""
from std.collections import List, Optional
from std.sys import size_of
from rune_text_types.engine_types import ByteTag
from rune_text_types.tt_boxes import (
    INLINE_BOX,
    InlineAlign,
    InlineBox,
    InlineBoxRun,
    LineWidgetHeight,
    LineWidgetRun,
    SPAN_BOX,
    SpanBox,
    SpanBoxRun,
)
from rune_image.pixels.mod import Pixels
from rune_text_types.tt_pill import BareIcon as BareIconTemplate
from rune_text_types.tt_pill import PillChip as PillChipTemplate
from rune_text_types.tt_span_proof import (
    CertifiedSpans,
    SpanProof,
    is_slice_sorted_disjoint,
    resolve_layout_spans,
)
from rune_text_types.tt_span_proof_stats import (
    SpanProofStats,
    record_spans_converted,
    reset_span_proof_stats,
    span_proof_stats,
)
from rune_text_types.tt_css import parse_css_feature_list, parse_css_features
from rune_text_types.tt_span import (
    ColorSpan,
    DecorationLine,
    DecorationStyle,
    Ink,
    LineHeightMode,
    Link,
    LinkPaint,
    PillMetrics,
    Replace,
    Span,
    SpanFamily,
    SpanStyle,
    TextDecoration,
    TextHighlight,
    flatten_color_spans,
    flatten_spans,
    is_hidden_size,
    push_feature,
    replaced_pill_index,
)
from rune_text_types.tt_span import (
    HIDDEN_SIZE,
    PILL_BARE,
    PILL_BOX,
    flatten_span_styles,
    layout_spans,
    merge_features,
    pill_index,
)
from rune_text_types.engine_types import Feature


comptime LIGATURES_ON: Tuple[Feature, Feature] = (
    Feature.new(ByteTag(108, 105, 103, 97), UInt16(1)),
    Feature.new(ByteTag(99, 108, 105, 103), UInt16(1)),
)
comptime LIGATURES_OFF: Tuple[Feature, Feature, Feature, Feature] = (
    Feature.new(ByteTag(108, 105, 103, 97), UInt16(0)),
    Feature.new(ByteTag(99, 108, 105, 103), UInt16(0)),
    Feature.new(ByteTag(99, 97, 108, 116), UInt16(0)),
    Feature.new(ByteTag(100, 108, 105, 103), UInt16(0)),
)
comptime TRAK_TAG: ByteTag = ByteTag(116, 114, 97, 107)
comptime BareIcon = BareIconTemplate[Pixels]
comptime PillChip = PillChipTemplate[Pixels]


struct ParsedStyleFeatures(Movable):
    var features: List[Feature]
    var ligated: List[Feature]
    var has_ligated: Bool
    var explicit_trak: Optional[Bool]

    def __init__(out self):
        self.features = List[Feature]()
        self.ligated = List[Feature]()
        self.has_ligated = False
        self.explicit_trak = None

    def clone(self) -> ParsedStyleFeatures:
        var copy = ParsedStyleFeatures()
        copy.features = self.features.copy()
        copy.ligated = self.ligated.copy()
        copy.has_ligated = self.has_ligated
        copy.explicit_trak = self.explicit_trak
        return copy^

    def heap_bytes(self) -> Int:
        var rc_hdr = 2 * size_of[UInt]()
        var ligated_len = len(self.ligated) if self.has_ligated else 0
        var slices = (len(self.features) + ligated_len) * size_of[Feature]()
        var rc_headers = rc_hdr * (1 + (1 if self.has_ligated else 0))
        return slices + rc_headers + size_of[Tuple[String, ParsedStyleFeatures]]()


struct ResolvedFeatures(Movable):
    var values: List[Feature]
    var ligated_values: List[Feature]
    var has_ligated: Bool
    var fallback_ligatures: Bool
    var explicit: Optional[Bool]
    var was_stripped: Bool

    def __init__(out self):
        self.values = List[Feature]()
        self.ligated_values = List[Feature]()
        self.has_ligated = False
        self.fallback_ligatures = True
        self.explicit = None
        self.was_stripped = False

    @staticmethod
    def from_parsed(var parsed: ParsedStyleFeatures) -> ResolvedFeatures:
        var out = ResolvedFeatures()
        out.values = parsed.features.copy()
        out.ligated_values = parsed.ligated.copy()
        out.has_ligated = parsed.has_ligated
        out.fallback_ligatures = not parsed.has_ligated
        out.explicit = parsed.explicit_trak
        out.was_stripped = Bool(parsed.explicit_trak)
        return out^

    def features(self) -> List[Feature]:
        return self.values.copy()

    def ligated(self) -> Optional[List[Feature]]:
        if self.has_ligated:
            return Optional[List[Feature]](self.ligated_values.copy())
        if self.fallback_ligatures:
            return Optional[List[Feature]](_ligatures_on())
        return None

    def tracked(self) -> Bool:
        if self.explicit:
            return self.explicit.value()
        return True

    def explicit_trak(self) -> Optional[Bool]:
        return self.explicit

    def stripped(self) -> Bool:
        return self.was_stripped


struct FeatureCache(Movable):
    var entries: List[Tuple[String, ParsedStyleFeatures]]
    var bytes: Int

    def __init__(out self):
        self.entries = List[Tuple[String, ParsedStyleFeatures]]()
        self.bytes = 0

    def heap_bytes(self) -> Int:
        var slack = max(self.entries.capacity() - len(self.entries), 0)
        slack *= size_of[Tuple[String, ParsedStyleFeatures]]()
        return self.bytes + slack

    def clear(mut self):
        self.entries = List[Tuple[String, ParsedStyleFeatures]]()
        self.bytes = 0

    def len(self) -> Int:
        return len(self.entries)

    def retained_bytes(self) -> Int:
        return self.bytes

    def gauge_bytes(self) -> Int:
        return self.heap_bytes()

    def _get_or_parse(mut self, css: String) -> ParsedStyleFeatures:
        for i in range(len(self.entries)):
            if self.entries[i][0] == css:
                return self.entries[i][1].clone()
        var features = List[Feature]()
        for maybe_feature in parse_css_feature_list(css):
            if not maybe_feature:
                break
            features.append(maybe_feature.value())
        var explicit_trak = Optional[Bool]()
        for i in range(len(features) - 1, -1, -1):
            if features[i].tag == TRAK_TAG:
                explicit_trak = Optional[Bool](features[i].value != 0)
                break
        if explicit_trak:
            var kept = List[Feature]()
            for i in range(len(features)):
                if features[i].tag != TRAK_TAG:
                    kept.append(features[i])
            features = kept^
        var parsed = ParsedStyleFeatures()
        parsed.features = features^
        parsed.explicit_trak = explicit_trak
        if len(parsed.features) > 0:
            parsed.ligated = _ligatures_on()
            for i in range(len(parsed.features)):
                parsed.ligated.append(parsed.features[i])
            parsed.has_ligated = True
        var cost = parsed.heap_bytes()
        if len(parsed.features) <= 16 and cost <= 4096:
            while len(self.entries) >= 32 or self.bytes + cost > 4096:
                if len(self.entries) == 0:
                    break
                var evicted = self.entries.pop(0)
                self.bytes = max(self.bytes - evicted[1].heap_bytes(), 0)
            self.bytes += cost
            self.entries.append((css, parsed.clone()))
        return parsed^

    def resolve(
        mut self,
        style_features: String,
        element_features: List[Tuple[ByteTag, UInt16]],
    ) -> ResolvedFeatures:
        if len(element_features) == 0:
            if style_features.byte_length() == 0:
                return ResolvedFeatures()
            return ResolvedFeatures.from_parsed(self._get_or_parse(style_features))
        var features = List[Feature]()
        var explicit_trak = Optional[Bool]()
        if style_features.byte_length() > 0:
            var parsed = self._get_or_parse(style_features)
            features = parsed.features.copy()
            explicit_trak = parsed.explicit_trak
        for i in range(len(element_features)):
            var tag = element_features[i][0]
            var value = element_features[i][1]
            if tag == TRAK_TAG:
                explicit_trak = Optional[Bool](value != 0)
            else:
                var found = False
                for j in range(len(features)):
                    if features[j].tag == tag:
                        features[j].value = value
                        found = True
                        break
                if not found:
                    features.append(Feature.new(tag, value))
        var out = ResolvedFeatures()
        out.values = features^
        out.explicit = explicit_trak
        out.was_stripped = True
        out.fallback_ligatures = False
        if len(out.values) == 0:
            out.ligated_values = _ligatures_on()
            out.has_ligated = True
        return out^


def _ligatures_on() -> List[Feature]:
    var out = List[Feature]()
    out.append(LIGATURES_ON[0])
    out.append(LIGATURES_ON[1])
    return out^
