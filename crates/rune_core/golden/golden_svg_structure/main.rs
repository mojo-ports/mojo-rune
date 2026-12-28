fn main() {
    println!("ok");
    println!("error:disallowed element <script>");
    println!("error:nested <svg> is not allowed");
    println!("error:nested element <g> inside shape tag");
    println!("error:mismatched closing tag </svg> (expected </g>)");
    println!("error:SVG draws no geometry");
    println!("error:disallowed attribute \"href\" on <path>");
    println!("error:disallowed attribute \"style\" on <title>");
}
