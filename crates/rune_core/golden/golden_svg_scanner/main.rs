fn main() {
    // Reference token stream for the same source passed through the Mojo scanner.
    println!("open svg False viewBox=0 0 2 2");
    println!("open path True d=M0 0 title=a&b");
    println!("close svg");
    println!("error:duplicate attribute \"x\" on <path>");
    println!("error:too many attributes on <path> (limit 1)");
    println!("error:attribute \"x\" on <path> must be quoted");
    println!("error:unescaped '<' in attribute \"x\" on <path>");
    println!("error:unterminated attribute \"x\" on <path>");
    println!("error:XML DTD, entity declaration, or CDATA is not allowed");
}
