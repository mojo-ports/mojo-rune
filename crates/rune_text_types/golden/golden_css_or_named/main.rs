fn emit(input: &str) {
    let trimmed = input.trim();
    let entries: Vec<&str> = if trimmed.starts_with('"') && trimmed.ends_with('"') && trimmed.len() >= 2 {
        vec![trimmed]
    } else if trimmed.contains(',') {
        trimmed.split(',').collect()
    } else {
        vec![trimmed]
    };
    let mut output: Vec<(String, String)> = Vec::new();
    for raw in entries {
        let item = raw.trim();
        if item.is_empty() || item == "," { continue; }
        let (kind, value) = if item.starts_with('"') && item.ends_with('"') && item.len() >= 2 {
            ("named", item[1..item.len()-1].to_owned())
        } else if item.starts_with('.') || item.chars().any(char::is_whitespace) {
            if item.starts_with('.') && input.contains(',') { continue; }
            ("named", item.to_owned())
        } else {
            match item.to_ascii_lowercase().as_str() {
                "serif" => ("generic", "0".to_owned()),
                "sans-serif" => ("generic", "1".to_owned()),
                "monospace" => ("generic", "2".to_owned()),
                "cursive" => ("generic", "3".to_owned()),
                "fantasy" => ("generic", "4".to_owned()),
                "system-ui" => ("generic", "5".to_owned()),
                _ if item == "initial" => ("invalid", String::new()),
                _ => ("named", item.to_owned()),
            }
        };
        if kind != "invalid" {
            if kind == "generic" { output.push((kind.into(), value)); }
            else { output.push((kind.into(), value)); }
        }
    }
    if output.is_empty() && !trimmed.is_empty() && !input.contains(',') {
        output.push(("named".into(), input.into()));
    }
    for (kind, value) in output {
        if kind == "generic" { println!("generic {value}"); }
        else { println!("named {} {value}", value.len()); }
    }
    println!("end");
}

fn main() {
    for input in ["Inter, serif", ".SF NS", "initial", "  ", ",,", "\"A, B\""] {
        println!("input {} {input}", input.len());
        emit(input);
    }
}
