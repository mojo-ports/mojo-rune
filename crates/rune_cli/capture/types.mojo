# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/capture/types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Typed `.runecap` v1 data structures for `rune-cli` offline inspection and diffing.

Deviations from Rust:
- Fields of Rust `[T; N]` are `List[T]` (`blake3` is 32 bytes, `rect_q` has 4 entries) or the
  scalar fields; `Vec<T>` is `List[T]`; `Option<T>` is `Optional[T]`; `Vec<(u64, f64)>` is
  `List[Tuple[UInt64, Float64]]`; `f32` is `Float32`, `f64` is `Float64`.
- The `to_json` methods return `rune_json.value.Value` objects with key-sorted layout through
  `rune_cli.json.sorted_object` (the `json!` macro is replaced by explicit builders). `CliFirstJump`
  and `CliPerfObservation` have no `to_json` upstream and none here. `f32` values are widened to
  `Float64` for `Value.float`.
  `RunecapHeader::is_privacy_strict` / `is_truncated` and `CliPrivacy::is_strict` are ported.
- `RunecapHeader` / `DecodedRunecap` parsing (`parse_header`, `decode_bytes`) stays in capture/parse.mojo
  (part 144.18); `DecodedRunecap` is not ported here.
"""

from rune_cli.capture.flags import HEADER_FLAG_PRIVACY_STRICT, HEADER_FLAG_TRUNCATED
from rune_cli.json import sorted_object
from rune_json.value import Value


def _opt_str(value: Optional[String]) -> Value:
    """`Option<String>` as a JSON string or null."""
    if value:
        return Value.string(value.value())
    return Value.null()


def _opt_u32(value: Optional[UInt32]) -> Value:
    """`Option<u32>` as a JSON number or null."""
    if value:
        return Value.from_u64(UInt64(value.value()))
    return Value.null()


def _str_array(items: List[String]) -> Value:
    var out = List[Value]()
    for s in items:
        out.append(Value.string(s))
    return Value.array(out^)


@fieldwise_init
struct RunecapHeader(Copyable, Movable):
    """Rust `RunecapHeader`: validated binary header of a `.runecap` v1 file."""

    var version: UInt16
    var flags: UInt16
    var payload_len: UInt32
    var frame_count: UInt32
    var element_count: UInt32
    var semantic_node_count: UInt32
    var semantic_delta_count: UInt32
    var blake3: List[UInt8]

    def is_privacy_strict(self) -> Bool:
        return (self.flags & HEADER_FLAG_PRIVACY_STRICT) != 0

    def is_truncated(self) -> Bool:
        return (self.flags & HEADER_FLAG_TRUNCATED) != 0


struct SemanticDiff(Copyable, Movable):
    """Rust `SemanticDiff`: first semantic difference between two allowlisted snapshots."""

    var expected_revision: UInt64
    var actual_revision: UInt64
    var kind: String
    var capture_id: UInt64
    var static_name: Optional[String]
    var changed_fields: List[String]
    var detail: String

    def __init__(
        out self,
        expected_revision: UInt64,
        actual_revision: UInt64,
        var kind: String,
        capture_id: UInt64,
        var static_name: Optional[String],
        var changed_fields: List[String],
        var detail: String,
    ):
        self.expected_revision = expected_revision
        self.actual_revision = actual_revision
        self.kind = kind^
        self.capture_id = capture_id
        self.static_name = static_name^
        self.changed_fields = changed_fields^
        self.detail = detail^

    def to_json(self) -> Value:
        """Rust `SemanticDiff::to_json`."""
        var keys = List[String]()
        var items = List[Value]()
        keys.append("expectedRevision")
        items.append(Value.from_u64(self.expected_revision))
        keys.append("actualRevision")
        items.append(Value.from_u64(self.actual_revision))
        keys.append("kind")
        items.append(Value.string(self.kind))
        keys.append("captureId")
        items.append(Value.from_u64(self.capture_id))
        keys.append("staticName")
        items.append(_opt_str(self.static_name))
        keys.append("changedFields")
        items.append(_str_array(self.changed_fields))
        keys.append("detail")
        items.append(Value.string(self.detail))
        return sorted_object(keys^, items^)


@fieldwise_init
struct CliIdentity(Copyable, Movable):
    """Rust `CliIdentity`: build and presentation identity recorded in a capture."""

    var rune_version: String
    var target_os: String
    var target_arch: String
    var viewport_pt: List[Float32]
    var device_scale: Float32
    var dark_system: Bool
    var reduced_motion: Bool
    var commit_revision: UInt64
    var presented_frame: UInt64
    var window_label: Optional[String]
    var build_id: Optional[String]

    def to_json(self) -> Value:
        """Rust `CliIdentity::to_json`."""
        var vp = List[Value]()
        for v in self.viewport_pt:
            vp.append(Value.float(Float64(v)))
        var keys = List[String]()
        var items = List[Value]()
        keys.append("runeVersion")
        items.append(Value.string(self.rune_version))
        keys.append("targetOs")
        items.append(Value.string(self.target_os))
        keys.append("targetArch")
        items.append(Value.string(self.target_arch))
        keys.append("viewportPt")
        items.append(Value.array(vp^))
        keys.append("deviceScale")
        items.append(Value.float(Float64(self.device_scale)))
        keys.append("darkSystem")
        items.append(Value.boolean(self.dark_system))
        keys.append("reducedMotion")
        items.append(Value.boolean(self.reduced_motion))
        keys.append("commitRevision")
        items.append(Value.from_u64(self.commit_revision))
        keys.append("presentedFrame")
        items.append(Value.from_u64(self.presented_frame))
        keys.append("windowLabel")
        items.append(_opt_str(self.window_label))
        keys.append("buildId")
        items.append(_opt_str(self.build_id))
        return sorted_object(keys^, items^)


@fieldwise_init
struct CliOmitted(Copyable, Movable):
    """Rust `CliOmitted`: counts of events removed by the privacy allowlist."""

    var ime_text_events: UInt64
    var key_events: UInt64
    var secure_events: UInt64
    var unmarked_keys: UInt64
    var secure_nodes: UInt64
    var external_payloads: UInt64


@fieldwise_init
struct CliPrivacy(Copyable, Movable):
    """Rust `CliPrivacy`: privacy mode and the exclusions it applied."""

    var mode: String
    var raw_text_excluded: Bool
    var dynamic_keys_excluded: Bool
    var secure_input_excluded: Bool
    var ime_text_events_excluded: Bool
    var external_effects_excluded: Bool
    var omitted: CliOmitted

    def to_json(self) -> Value:
        """Rust `CliPrivacy::to_json`."""
        var om = List[String]()
        om.append("imeTextEvents"); om.append("keyEvents"); om.append("secureEvents")
        om.append("unmarkedKeys"); om.append("secureNodes"); om.append("externalPayloads")
        var ov = List[Value]()
        ov.append(Value.from_u64(self.omitted.ime_text_events))
        ov.append(Value.from_u64(self.omitted.key_events))
        ov.append(Value.from_u64(self.omitted.secure_events))
        ov.append(Value.from_u64(self.omitted.unmarked_keys))
        ov.append(Value.from_u64(self.omitted.secure_nodes))
        ov.append(Value.from_u64(self.omitted.external_payloads))
        var omitted = sorted_object(om^, ov^)
        var keys = List[String]()
        var items = List[Value]()
        keys.append("mode")
        items.append(Value.string(self.mode))
        keys.append("rawTextExcluded")
        items.append(Value.boolean(self.raw_text_excluded))
        keys.append("dynamicKeysExcluded")
        items.append(Value.boolean(self.dynamic_keys_excluded))
        keys.append("secureInputExcluded")
        items.append(Value.boolean(self.secure_input_excluded))
        keys.append("imeTextEventsExcluded")
        items.append(Value.boolean(self.ime_text_events_excluded))
        keys.append("externalEffectsExcluded")
        items.append(Value.boolean(self.external_effects_excluded))
        keys.append("omitted")
        items.append(omitted^)
        return sorted_object(keys^, items^)

    def is_strict(self) -> Bool:
        return (
            self.mode == "strict_allowlist"
            and self.raw_text_excluded
            and self.dynamic_keys_excluded
            and self.secure_input_excluded
            and self.ime_text_events_excluded
            and self.external_effects_excluded
        )


@fieldwise_init
struct CliCoverage(Copyable, Movable):
    """Rust `CliCoverage`: observed versus retained counts for every bounded collection."""

    var observed_frames: UInt64
    var retained_frames: UInt32
    var dropped_oldest_frames: UInt64
    var observed_window_secs: Float64
    var retained_window_secs: Float64
    var observed_elements: UInt64
    var retained_elements: UInt32
    var observed_semantic_nodes: UInt64
    var retained_semantic_nodes: UInt32
    var dropped_semantic_nodes: UInt64
    var observed_semantic_deltas: UInt64
    var retained_semantic_deltas: UInt32
    var dropped_semantic_deltas: UInt64
    var observed_intervals: UInt64
    var retained_intervals: UInt32
    var dropped_intervals: UInt64
    var observed_perf_observations: UInt64
    var retained_perf_observations: UInt32
    var dropped_perf_observations: UInt64
    var observed_events: UInt64
    var retained_events: UInt32
    var dropped_events: UInt64

    def to_json(self) -> Value:
        """Rust `CliCoverage::to_json`."""
        var keys = List[String]()
        var items = List[Value]()
        keys.append("observedFrames")
        items.append(Value.from_u64(self.observed_frames))
        keys.append("retainedFrames")
        items.append(Value.from_u64(UInt64(self.retained_frames)))
        keys.append("droppedOldestFrames")
        items.append(Value.from_u64(self.dropped_oldest_frames))
        keys.append("observedWindowSecs")
        items.append(Value.float(self.observed_window_secs))
        keys.append("retainedWindowSecs")
        items.append(Value.float(self.retained_window_secs))
        keys.append("observedElements")
        items.append(Value.from_u64(self.observed_elements))
        keys.append("retainedElements")
        items.append(Value.from_u64(UInt64(self.retained_elements)))
        keys.append("observedSemanticNodes")
        items.append(Value.from_u64(self.observed_semantic_nodes))
        keys.append("retainedSemanticNodes")
        items.append(Value.from_u64(UInt64(self.retained_semantic_nodes)))
        keys.append("droppedSemanticNodes")
        items.append(Value.from_u64(self.dropped_semantic_nodes))
        keys.append("observedSemanticDeltas")
        items.append(Value.from_u64(self.observed_semantic_deltas))
        keys.append("retainedSemanticDeltas")
        items.append(Value.from_u64(UInt64(self.retained_semantic_deltas)))
        keys.append("droppedSemanticDeltas")
        items.append(Value.from_u64(self.dropped_semantic_deltas))
        keys.append("observedIntervals")
        items.append(Value.from_u64(self.observed_intervals))
        keys.append("retainedIntervals")
        items.append(Value.from_u64(UInt64(self.retained_intervals)))
        keys.append("droppedIntervals")
        items.append(Value.from_u64(self.dropped_intervals))
        keys.append("observedPerfObservations")
        items.append(Value.from_u64(self.observed_perf_observations))
        keys.append("retainedPerfObservations")
        items.append(Value.from_u64(UInt64(self.retained_perf_observations)))
        keys.append("droppedPerfObservations")
        items.append(Value.from_u64(self.dropped_perf_observations))
        keys.append("observedEvents")
        items.append(Value.from_u64(self.observed_events))
        keys.append("retainedEvents")
        items.append(Value.from_u64(UInt64(self.retained_events)))
        keys.append("droppedEvents")
        items.append(Value.from_u64(self.dropped_events))
        return sorted_object(keys^, items^)


@fieldwise_init
struct CliTruncation(Copyable, Movable):
    """Rust `CliTruncation`: byte-budget truncation record."""

    var truncated: Bool
    var byte_budget: Int
    var encoded_bytes: Int
    var reasons: List[String]

    def to_json(self) -> Value:
        """Rust `CliTruncation::to_json`."""
        var keys = List[String]()
        var items = List[Value]()
        keys.append("truncated")
        items.append(Value.boolean(self.truncated))
        keys.append("byteBudget")
        items.append(Value.from_u64(UInt64(self.byte_budget)))
        keys.append("encodedBytes")
        items.append(Value.from_u64(UInt64(self.encoded_bytes)))
        keys.append("reasons")
        items.append(_str_array(self.reasons))
        return sorted_object(keys^, items^)


@fieldwise_init
struct CliSemanticFlags(Copyable, Movable):
    """Rust `CliSemanticFlags`: packed semantic bits plus optional expansion and level."""

    var bits: UInt32
    var expanded: Optional[Bool]
    var level: Optional[UInt32]

    def to_json(self) -> Value:
        """Rust `CliSemanticFlags::to_json`: `b` always, `exp` and `lvl` when set."""
        var keys = List[String]()
        var items = List[Value]()
        keys.append("b")
        items.append(Value.from_u64(UInt64(self.bits)))
        if self.expanded:
            keys.append("exp")
            items.append(Value.boolean(self.expanded.value()))
        if self.level:
            keys.append("lvl")
            items.append(Value.from_u64(UInt64(self.level.value())))
        return sorted_object(keys^, items^)

    def same_as(self, other: CliSemanticFlags) -> Bool:
        """Rust `PartialEq` for `CliSemanticFlags`."""
        if self.bits != other.bits:
            return False
        if self.expanded != other.expanded:
            return False
        return self.level == other.level


@fieldwise_init
struct CliSemanticNode(Copyable, Movable):
    """Rust `CliSemanticNode`: one allowlisted semantic node."""

    var id: UInt32
    var parent: Optional[UInt32]
    var role: String
    var static_name: Optional[String]
    var rect_q: List[Int32]
    var opacity_q: Int32
    var flags: CliSemanticFlags

    def to_json(self) -> Value:
        """Rust `CliSemanticNode::to_json`: `p` and `name` only when present."""
        var keys = List[String]()
        var items = List[Value]()
        keys.append("id")
        items.append(Value.from_u64(UInt64(self.id)))
        keys.append("role")
        items.append(Value.string(self.role))
        var rect = List[Value]()
        for r in self.rect_q:
            rect.append(Value.int(Int64(r)))
        keys.append("r")
        items.append(Value.array(rect^))
        keys.append("o")
        items.append(Value.int(Int64(self.opacity_q)))
        keys.append("f")
        items.append(self.flags.to_json())
        if self.parent:
            keys.append("p")
            items.append(Value.from_u64(UInt64(self.parent.value())))
        if self.static_name:
            keys.append("name")
            items.append(Value.string(self.static_name.value()))
        return sorted_object(keys^, items^)

    def same_rect(self, other: CliSemanticNode) -> Bool:
        """Rust `rect_q` equality (four quantized coordinates)."""
        for k in range(len(self.rect_q)):
            if self.rect_q[k] != other.rect_q[k]:
                return False
        return len(self.rect_q) == len(other.rect_q)


@fieldwise_init
struct CliSemanticSnapshot(Copyable, Movable):
    """Rust `CliSemanticSnapshot`: revision and the nodes at that revision."""

    var revision: UInt64
    var nodes: List[CliSemanticNode]

    def to_json(self) -> Value:
        """Rust `CliSemanticSnapshot::to_json`."""
        var nodes = List[Value]()
        for n in self.nodes:
            nodes.append(n.to_json())
        var keys = List[String]()
        var items = List[Value]()
        keys.append("revision")
        items.append(Value.from_u64(self.revision))
        keys.append("nodes")
        items.append(Value.array(nodes^))
        return sorted_object(keys^, items^)


@fieldwise_init
struct CliFirstJump(Copyable, Movable):
    """Rust `CliFirstJump`: earliest geometry jump in the retained frames."""

    var local_frame: Int
    var rel_ms: Float64
    var element_ids: List[UInt32]


@fieldwise_init
struct CliPerfObservation(Copyable, Movable):
    """Rust `CliPerfObservation`: one retained perf observation."""

    var frame_index: UInt32
    var kind: String
    var value_ms: Optional[Float32]
    var detail_code: String


@fieldwise_init
struct CliUnsupportedFeature(Copyable, Movable):
    """Rust `CliUnsupportedFeature`: a feature the capture could not represent."""

    var feature: String
    var count: UInt32
    var sample_id: Optional[UInt32]

    def to_json(self) -> Value:
        """Rust `CliUnsupportedFeature::to_json`."""
        var keys = List[String]()
        var items = List[Value]()
        keys.append("feature")
        items.append(Value.string(self.feature))
        keys.append("count")
        items.append(Value.from_u64(UInt64(self.count)))
        keys.append("sampleId")
        items.append(_opt_u32(self.sample_id))
        return sorted_object(keys^, items^)


@fieldwise_init
struct RunecapPayload(Copyable, Movable):
    """Rust `RunecapPayload`: bounded, typed `.runecap` v1 payload."""

    var capture_kind: String
    var exact_replay_supported: Bool
    var identity: CliIdentity
    var privacy: CliPrivacy
    var coverage: CliCoverage
    var truncation: CliTruncation
    var element_count: Int
    var frame_rel_ms: List[Float64]
    var first_jump: Optional[CliFirstJump]
    var semantic: CliSemanticSnapshot
    var semantic_delta_count: Int
    var frame_intervals: List[Tuple[UInt64, Float64]]
    var perf_observations: List[CliPerfObservation]
    var unsupported_features: List[CliUnsupportedFeature]
