use super::scan::*;

fn hexs(b: &[u8]) -> String {
    b.iter().map(|x| format!("{:02x}", x)).collect()
}

fn unhex(s: &str) -> Vec<u8> {
    (0..s.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap())
        .collect()
}

fn run_case(kind: &str, bytes: &[u8]) -> String {
    let mut c = match JsonCursor::new(bytes) {
        Ok(c) => c,
        Err(e) => return format!("Err({e})"),
    };
    if kind == "new" {
        return "Ok(())".to_string();
    }
    let r: Result<String, String> = match kind {
        "str" => c.parse_string().map(|s| format!("hex:{}", hexs(s.as_bytes()))),
        "u64" => c.parse_u64().map(|v| v.to_string()),
        "u32" => c.parse_u32().map(|v| v.to_string()),
        "i64" => c.parse_i64().map(|v| v.to_string()),
        "i32" => c.parse_i32().map(|v| v.to_string()),
        "f64" => c.parse_f64().map(|v| format!("bits:{}", v.to_bits())),
        "f32" => c.parse_f32().map(|v| format!("bits:{}", v.to_bits())),
        "bool" => c.parse_bool().map(|v| v.to_string()),
        "null" => c.parse_null().map(|v| v.to_string()),
        "skip" | "fin" => match c.skip_value() {
            Ok(()) => c.finish().map(|_| "()".to_string()),
            Err(e) => Err(e),
        },
        "obj" => {
            let mut keys: Vec<String> = Vec::new();
            c.parse_object("obj", |c, k| {
                keys.push(hexs(k.as_bytes()));
                c.skip_value()
            })
            .map(|_| format!("keys:{}", keys.join(",")))
        }
        k if k.starts_with("arr") => {
            let max: usize = k[3..].parse().unwrap();
            c.parse_array_bounded("arr", max, |c, _| c.skip_value())
                .map(|n| n.to_string())
        }
        other => panic!("unknown kind {other}"),
    };
    match r {
        Ok(s) => format!("Ok({s})"),
        Err(e) => format!("Err({e})"),
    }
}

pub fn run(path: &str) {
    let text = std::fs::read_to_string(path).unwrap();
    for line in text.lines() {
        let mut parts = line.split('\t');
        let kind = parts.next().unwrap();
        let hex = parts.next().unwrap_or("");
        let res = run_case(kind, &unhex(hex));
        println!("{kind} {hex}: {res}");
    }
    let mut slot: Option<u32> = None;
    let a = set_once(&mut slot, 1u32, "x");
    let b = set_once(&mut slot, 2u32, "x");
    let show = |r: Result<(), String>| match r {
        Ok(()) => "Ok(())".to_string(),
        Err(e) => format!("Err({e})"),
    };
    println!("dup: {} {}", show(a), show(b));
    let missing: Result<u32, String> = req(None, "y");
    println!("req: {}", match missing {
        Ok(v) => format!("Ok({v})"),
        Err(e) => format!("Err({e})"),
    });
}
