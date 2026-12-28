#[allow(dead_code)]
#[derive(Clone, Copy, PartialEq, Eq)]
enum SvgDiagnosticKind {
    Empty,
    LimitExceeded,
    MalformedXml,
    DisallowedProlog,
    DisallowedElement,
    DisallowedAttribute,
    DisallowedReference,
    DisallowedEntity,
    DisallowedCssProperty,
    InvalidValue,
}

#[derive(Clone, PartialEq, Eq)]
struct SvgDiagnostic {
    kind: SvgDiagnosticKind,
    message: String,
    element: Option<String>,
    attribute: Option<String>,
}

impl SvgDiagnostic {
    fn new(kind: SvgDiagnosticKind, message: &str) -> Self {
        Self { kind, message: message.into(), element: None, attribute: None }
    }
    fn on_element(kind: SvgDiagnosticKind, element: &str, message: &str) -> Self {
        Self { kind, message: message.into(), element: Some(element.into()), attribute: None }
    }
    fn on_attribute(kind: SvgDiagnosticKind, element: &str, attribute: &str, message: &str) -> Self {
        Self {
            kind,
            message: message.into(),
            element: Some(element.into()),
            attribute: Some(attribute.into()),
        }
    }
    fn display(&self) -> &str { &self.message }
}

#[derive(Clone, PartialEq)]
struct SanitizedSvg {
    view: f32,
    body: String,
    animated: bool,
    is_color: bool,
}

fn bool_str(value: bool) -> &'static str { if value { "True" } else { "False" } }

fn main() {
    let empty = SvgDiagnostic::new(SvgDiagnosticKind::Empty, "empty SVG");
    println!("{} {} {}", empty.display(), bool_str(empty.element.is_none()), bool_str(empty.attribute.is_none()));
    let element = SvgDiagnostic::on_element(
        SvgDiagnosticKind::DisallowedElement,
        "script",
        "element <script> is not allowed",
    );
    println!("{} {}", element.display(), element.element.as_deref().unwrap());
    let attribute = SvgDiagnostic::on_attribute(
        SvgDiagnosticKind::DisallowedAttribute,
        "path",
        "onload",
        "attribute onload is not allowed",
    );
    println!("{} {} {}", attribute.display(), attribute.element.as_deref().unwrap(), attribute.attribute.as_deref().unwrap());
    let clean = SanitizedSvg { view: 24.0, body: "<path d=\"M0 0\"/>".into(), animated: true, is_color: false };
    let same = clean.clone();
    let different = SanitizedSvg { animated: false, ..clean.clone() };
    println!("{} {} {} {}", clean.body, bool_str(clean.animated), bool_str(clean.is_color), bool_str(clean == same && clean != different));
}
