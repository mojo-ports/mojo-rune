#[derive(Clone)]
struct Mark {
    name: &'static str,
    at: i64,
}

#[derive(Clone)]
struct Span {
    name: String,
    begin: i64,
    end: i64,
}

impl Span {
    fn duration(&self) -> i64 {
        self.end.saturating_sub(self.begin).max(0)
    }

    fn contains(&self, at: i64) -> bool {
        self.begin <= at && at <= self.end
    }
}

fn pair_spans(marks: &[Mark]) -> Vec<Span> {
    let mut out = Vec::new();
    for mark in marks {
        let Some(name) = mark.name.strip_suffix(".begin") else { continue };
        if let Some(end) = marks.iter().find(|candidate| {
            candidate.name.strip_suffix(".end") == Some(name)
        }) {
            out.push(Span { name: name.to_owned(), begin: mark.at, end: end.at });
        }
    }
    out.sort_by(|a, b| (a.begin, a.end, &a.name).cmp(&(b.begin, b.end, &b.name)));
    out
}

fn emit(label: &str, marks: &[Mark]) -> Vec<Span> {
    let spans = pair_spans(marks);
    println!("{label} count {}", spans.len());
    for span in &spans {
        println!(
            "span {label} {} {} {} {}",
            span.name,
            span.begin,
            span.end,
            span.duration()
        );
    }
    spans
}

fn main() {
    let startup = [
        Mark { name: "gpu.begin", at: 100 },
        Mark { name: "startup.b.end", at: 190 },
        Mark { name: "startup.b.begin", at: 140 },
        Mark { name: "startup.a.begin", at: 110 },
        Mark { name: "startup.a.end", at: 130 },
        Mark { name: "startup.open.begin", at: 150 },
        Mark { name: "startup.a.begin.end", at: 180 },
    ];
    let first = emit("startup", &startup);
    println!(
        "edges {} {} {}",
        first[0].contains(first[0].begin) as u8,
        first[0].contains(first[0].end) as u8,
        first[0].contains(first[0].end + 1) as u8
    );

    let nested = [
        Mark { name: "inner.begin", at: 220 },
        Mark { name: "inner.end", at: 240 },
        Mark { name: "outer.begin", at: 210 },
        Mark { name: "outer.end", at: 260 },
    ];
    let _ = emit("nested", &nested);

    let tied = [
        Mark { name: "z.begin", at: 300 },
        Mark { name: "a.begin", at: 300 },
        Mark { name: "z.end", at: 310 },
        Mark { name: "a.end", at: 310 },
    ];
    let _ = emit("tied", &tied);
}
