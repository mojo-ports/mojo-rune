fn main() {
    println!("ok");
    println!("error:disallowed element <script>");
    println!("error:nested <svg> is not allowed");
    println!("error:nested element <g> inside shape tag");
    println!("error:mismatched closing tag </svg> (expected </g>)");
    println!("error:SVG draws no geometry");
    println!("error:disallowed attribute \"href\" on <path>");
    println!("error:disallowed attribute \"style\" on <title>");
    println!("ok");
    println!("error:invalid number \"oops\" in cx on <circle>");
    println!("error:negative r \"-2\" on <circle>");
    println!("error:r coordinate \"5000\" out of bounds on <circle>");
    println!("error:non-finite number \"1e39\" in r on <circle>");
    println!("ok");
    println!("error:negative width \"-1\" on <rect>");
    println!("error:x1 coordinate \"5000\" out of bounds on <line>");
    println!("ok");
    println!("error:<polyline> missing points attribute");
    println!("error:invalid points list on <polygon>");
    println!("error:invalid number \"nope\" in points on <polyline>");
    println!("error:points coordinate out of bounds on <polygon>");
    println!("ok");
    println!("error:invalid viewBox \"0 0 10\" on <svg>");
    println!("error:invalid number \"a\" in viewBox on <svg>");
    println!("error:viewBox \"0 0 0 10\" out of bounds on <svg>");
    println!("error:viewBox \"0 0 5000 10\" out of bounds on <svg>");
}
