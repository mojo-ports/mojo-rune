# Rust-backed cases from system_fonts/android/xml.rs::attr_val.

def android_xml_attr_cases() -> List[Tuple[List[Tuple[String, String]], String, Optional[String]]]:
    return [
        (List[Tuple[String, String]](), "weight", Optional[String]()),
        (List[Tuple[String, String]]([("weight", "400"), ("style", "normal")]), "weight", Optional[String]("400")),
        (List[Tuple[String, String]]([("Weight", "500")]), "weight", Optional[String]()),
        (List[Tuple[String, String]]([("weight", "400"), ("weight", "700")]), "weight", Optional[String]("400")),
        (List[Tuple[String, String]]([("style", "")]), "style", Optional[String]("")),
    ]
