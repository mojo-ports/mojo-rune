# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-speech/src/model.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Public data types for text-to-speech synthesis.

Rust `Option<String>` becomes a `String` plus a `has_*` flag. `UtteranceId` wraps a non-zero `UInt64`.
`SpeechError` and `SpeechEvent` are structs with a kind enum (no payload unions), so the payload fields
are always present; unused fields hold empty values. Float clamps use the Rust bounds exactly.
"""

from std.math import isfinite


comptime MAX_UTTERANCE_BYTES: Int = 1_048_576


@fieldwise_init
struct UtteranceId(Copyable, ImplicitlyCopyable):
    var raw: UInt64

    def get(self) -> UInt64:
        return self.raw

    def __eq__(self, other: UtteranceId) -> Bool:
        return self.raw == other.raw

    def __ne__(self, other: UtteranceId) -> Bool:
        return self.raw != other.raw


enum SpeechVoiceQuality(Copyable, ImplicitlyCopyable):
    case Standard
    case Enhanced
    case Premium

    def __eq__(self, other: SpeechVoiceQuality) -> Bool:
        return self.tag() == other.tag()

    def tag(self) -> Int:
        match self:
            case SpeechVoiceQuality.Standard:
                return 0
            case SpeechVoiceQuality.Enhanced:
                return 1
            case SpeechVoiceQuality.Premium:
                return 2


struct SpeechVoice(Copyable, ImplicitlyCopyable):
    var id: String
    var name: String
    var language: String
    var quality: SpeechVoiceQuality
    var is_default: Bool
    var local_service: Bool

    def __init__(out self, id: String, name: String, language: String):
        self.id = id
        self.name = name
        self.language = language
        self.quality = SpeechVoiceQuality.Standard
        self.is_default = False
        self.local_service = True

    def with_quality(var self, quality: SpeechVoiceQuality) -> SpeechVoice:
        self.quality = quality
        return self^

    def with_default(var self, is_default: Bool) -> SpeechVoice:
        self.is_default = is_default
        return self^

    def with_local_service(var self, local_service: Bool) -> SpeechVoice:
        self.local_service = local_service
        return self^


struct SpeechOptions(Copyable, ImplicitlyCopyable):
    var voice: String
    var has_voice: Bool
    var language: String
    var has_language: Bool
    var rate: Float32
    var pitch: Float32
    var volume: Float32

    def __init__(out self):
        self.voice = ""
        self.has_voice = False
        self.language = ""
        self.has_language = False
        self.rate = 1.0
        self.pitch = 1.0
        self.volume = 1.0

    def with_voice(var self, id: String) -> SpeechOptions:
        self.has_voice = id.byte_length() > 0
        self.voice = id
        return self^

    def with_language(var self, tag: String) -> SpeechOptions:
        self.has_language = tag.byte_length() > 0
        self.language = tag
        return self^

    def with_rate(var self, rate: Float32) -> SpeechOptions:
        if isfinite(rate):
            self.rate = min(max(rate, Float32(0.1)), Float32(4.0))
        return self^

    def with_pitch(var self, pitch: Float32) -> SpeechOptions:
        if isfinite(pitch):
            self.pitch = min(max(pitch, Float32(0.5)), Float32(2.0))
        return self^

    def with_volume(var self, volume: Float32) -> SpeechOptions:
        if isfinite(volume):
            self.volume = min(max(volume, Float32(0.0)), Float32(1.0))
        return self^


enum SpeechState(Copyable, ImplicitlyCopyable):
    case Idle
    case Speaking
    case Paused

    def __eq__(self, other: SpeechState) -> Bool:
        return self.tag() == other.tag()

    def tag(self) -> Int:
        match self:
            case SpeechState.Idle:
                return 0
            case SpeechState.Speaking:
                return 1
            case SpeechState.Paused:
                return 2


enum SpeechErrorKind(Copyable, ImplicitlyCopyable):
    case Unsupported
    case Unavailable
    case InvalidInput
    case Backend

    def __eq__(self, other: SpeechErrorKind) -> Bool:
        return self.tag() == other.tag()

    def tag(self) -> Int:
        match self:
            case SpeechErrorKind.Unsupported:
                return 0
            case SpeechErrorKind.Unavailable:
                return 1
            case SpeechErrorKind.InvalidInput:
                return 2
            case SpeechErrorKind.Backend:
                return 3


struct SpeechError(Copyable, ImplicitlyCopyable):
    var kind: SpeechErrorKind
    var msg: String

    def __init__(out self, kind: SpeechErrorKind, msg: String):
        self.kind = kind
        self.msg = msg

    def __eq__(self, other: SpeechError) -> Bool:
        return self.kind == other.kind and self.msg == other.msg

    def display(self) -> String:
        if self.kind == SpeechErrorKind.Unsupported:
            return "text-to-speech is not supported on this platform"
        if self.kind == SpeechErrorKind.Unavailable:
            return String("speech service unavailable: ", self.msg)
        if self.kind == SpeechErrorKind.InvalidInput:
            return String("invalid speech input: ", self.msg)
        return String("speech backend error: ", self.msg)


enum SpeechEventKind(Copyable, ImplicitlyCopyable):
    case VoicesChanged
    case Started
    case Word
    case Sentence
    case Paused
    case Resumed
    case Finished
    case Cancelled
    case Failed

    def __eq__(self, other: SpeechEventKind) -> Bool:
        return self.tag() == other.tag()

    def tag(self) -> Int:
        match self:
            case SpeechEventKind.VoicesChanged:
                return 0
            case SpeechEventKind.Started:
                return 1
            case SpeechEventKind.Word:
                return 2
            case SpeechEventKind.Sentence:
                return 3
            case SpeechEventKind.Paused:
                return 4
            case SpeechEventKind.Resumed:
                return 5
            case SpeechEventKind.Finished:
                return 6
            case SpeechEventKind.Cancelled:
                return 7
            case SpeechEventKind.Failed:
                return 8


struct SpeechEvent(Copyable, ImplicitlyCopyable):
    """One event. `id` is the utterance; `start`/`end` are the UTF-8 byte range for Word and Sentence;
    `error` is set for Failed only."""

    var kind: SpeechEventKind
    var id: UtteranceId
    var start: Int
    var end: Int
    var error: SpeechError

    def __init__(out self, kind: SpeechEventKind, id: UtteranceId):
        self.kind = kind
        self.id = id
        self.start = 0
        self.end = 0
        self.error = SpeechError(SpeechErrorKind.Backend, "")

    def is_boundary(self) -> Bool:
        return self.kind == SpeechEventKind.Word or self.kind == SpeechEventKind.Sentence

    def __eq__(self, other: SpeechEvent) -> Bool:
        return (
            self.kind == other.kind
            and self.id == other.id
            and self.start == other.start
            and self.end == other.end
            and self.error == other.error
        )
