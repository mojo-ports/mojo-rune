fn classify(name: &str) -> Option<(&'static str, &'static str)> {
    Some(match name {
        "svg" => ("svg", "root"), "g" => ("g", "group"),
        "path" => ("path", "shape"), "circle" => ("circle", "shape"),
        "ellipse" => ("ellipse", "shape"), "rect" => ("rect", "shape"),
        "line" => ("line", "shape"), "polyline" => ("polyline", "shape"),
        "polygon" => ("polygon", "shape"), "animate" => ("animate", "animation"),
        "animateTransform" => ("animateTransform", "animation"), "set" => ("set", "animation"),
        "title" => ("title", "skip"), "desc" => ("desc", "skip"),
        _ => return None,
    })
}
fn main() {
    for name in ["svg", "g", "path", "circle", "ellipse", "rect", "line", "polyline", "polygon", "animate", "animateTransform", "set", "title", "desc", "script", "SCRIPT"] {
        match classify(name) {
            Some((tag, category)) => println!("{name} {tag} {category}"),
            None => println!("{name} disallowed"),
        }
    }
}
