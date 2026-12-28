# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Public value types returned by restricted SVG admission."""


enum SvgDiagnosticKind(Copyable, ImplicitlyCopyable, Equatable):
    case Empty
    case LimitExceeded
    case MalformedXml
    case DisallowedProlog
    case DisallowedElement
    case DisallowedAttribute
    case DisallowedReference
    case DisallowedEntity
    case DisallowedCssProperty
    case InvalidValue


@fieldwise_init
struct SvgDiagnostic(Equatable):
    var kind: SvgDiagnosticKind
    var message: String
    var element: Optional[String]
    var attribute: Optional[String]

    @staticmethod
    def new(kind: SvgDiagnosticKind, message: String) -> SvgDiagnostic:
        return SvgDiagnostic(kind, message, None, None)

    @staticmethod
    def on_element(kind: SvgDiagnosticKind, element: String, message: String) -> SvgDiagnostic:
        return SvgDiagnostic(kind, message, Optional[String](element), None)

    @staticmethod
    def on_attribute(
        kind: SvgDiagnosticKind, element: String, attribute: String, message: String
    ) -> SvgDiagnostic:
        return SvgDiagnostic(kind, message, Optional[String](element), Optional[String](attribute))

    def display(self) -> String:
        return self.message.copy()


@fieldwise_init
struct SanitizedSvg(Equatable):
    """Canonical restricted icon fragment returned by SVG admission."""
    var view: Float32
    var body: String
    var animated: Bool
    var is_color: Bool

    def __eq__(self, other: Self) -> Bool:
        return (
            self.view == other.view
            and self.body == other.body
            and self.animated == other.animated
            and self.is_color == other.is_color
        )
