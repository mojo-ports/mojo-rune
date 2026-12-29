from rune_core.marks.mod import Mark, Span, pair_spans


def emit(label: String, marks: List[Mark]) -> List[Span]:
    var spans = pair_spans(marks)
    print(label, "count", len(spans))
    for span in spans:
        print("span", label, span.name, span.begin, span.end, span.duration())
    return spans^


def main():
    var startup = List[Mark]()
    startup.append(Mark("gpu.begin", 100))
    startup.append(Mark("startup.b.end", 190))
    startup.append(Mark("startup.b.begin", 140))
    startup.append(Mark("startup.a.begin", 110))
    startup.append(Mark("startup.a.end", 130))
    startup.append(Mark("startup.open.begin", 150))
    startup.append(Mark("startup.a.begin.end", 180))
    var first = emit("startup", startup)
    print(
        "edges",
        Int(first[0].contains(first[0].begin)),
        Int(first[0].contains(first[0].end)),
        Int(first[0].contains(first[0].end + 1)),
    )

    var nested = List[Mark]()
    nested.append(Mark("inner.begin", 220))
    nested.append(Mark("inner.end", 240))
    nested.append(Mark("outer.begin", 210))
    nested.append(Mark("outer.end", 260))
    _ = emit("nested", nested)

    var tied = List[Mark]()
    tied.append(Mark("z.begin", 300))
    tied.append(Mark("a.begin", 300))
    tied.append(Mark("z.end", 310))
    tied.append(Mark("a.end", 310))
    _ = emit("tied", tied)
