# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Restricted element classification for SVG admission."""
from rune_core.svg_sanitize_types import SvgDiagnostic, SvgDiagnosticKind


enum SvgTagCategory(Copyable, ImplicitlyCopyable, Equatable):
    case Root
    case Group
    case Shape
    case Animation
    case Skip


enum SvgTagKind(Copyable, ImplicitlyCopyable, Equatable):
    case Svg
    case Group
    case Path
    case Circle
    case Ellipse
    case Rect
    case Line
    case Polyline
    case Polygon
    case Animate
    case AnimateTransform
    case Set
    case Title
    case Desc

    def tag(self) -> String:
        match self:
            case SvgTagKind.Svg: return "svg"
            case SvgTagKind.Group: return "g"
            case SvgTagKind.Path: return "path"
            case SvgTagKind.Circle: return "circle"
            case SvgTagKind.Ellipse: return "ellipse"
            case SvgTagKind.Rect: return "rect"
            case SvgTagKind.Line: return "line"
            case SvgTagKind.Polyline: return "polyline"
            case SvgTagKind.Polygon: return "polygon"
            case SvgTagKind.Animate: return "animate"
            case SvgTagKind.AnimateTransform: return "animateTransform"
            case SvgTagKind.Set: return "set"
            case SvgTagKind.Title: return "title"
            case SvgTagKind.Desc: return "desc"

    def category(self) -> SvgTagCategory:
        match self:
            case SvgTagKind.Svg: return SvgTagCategory.Root
            case SvgTagKind.Group: return SvgTagCategory.Group
            case SvgTagKind.Path | SvgTagKind.Circle | SvgTagKind.Ellipse | SvgTagKind.Rect | SvgTagKind.Line | SvgTagKind.Polyline | SvgTagKind.Polygon:
                return SvgTagCategory.Shape
            case SvgTagKind.Animate | SvgTagKind.AnimateTransform | SvgTagKind.Set:
                return SvgTagCategory.Animation
            case SvgTagKind.Title | SvgTagKind.Desc: return SvgTagCategory.Skip


def classify_svg_element(name: String) -> Optional[SvgTagKind]:
    match name:
        case "svg": return Optional[SvgTagKind](SvgTagKind.Svg)
        case "g": return Optional[SvgTagKind](SvgTagKind.Group)
        case "path": return Optional[SvgTagKind](SvgTagKind.Path)
        case "circle": return Optional[SvgTagKind](SvgTagKind.Circle)
        case "ellipse": return Optional[SvgTagKind](SvgTagKind.Ellipse)
        case "rect": return Optional[SvgTagKind](SvgTagKind.Rect)
        case "line": return Optional[SvgTagKind](SvgTagKind.Line)
        case "polyline": return Optional[SvgTagKind](SvgTagKind.Polyline)
        case "polygon": return Optional[SvgTagKind](SvgTagKind.Polygon)
        case "animate": return Optional[SvgTagKind](SvgTagKind.Animate)
        case "animateTransform": return Optional[SvgTagKind](SvgTagKind.AnimateTransform)
        case "set": return Optional[SvgTagKind](SvgTagKind.Set)
        case "title": return Optional[SvgTagKind](SvgTagKind.Title)
        case "desc": return Optional[SvgTagKind](SvgTagKind.Desc)
        case _: return None


def disallowed_svg_element(name: String) -> SvgDiagnostic:
    var message = String("disallowed element <")
    message += name
    message += ">"
    return SvgDiagnostic.on_element(SvgDiagnosticKind.DisallowedElement, name, message)
