# Rust-backed cases from system_fonts/android/xml.rs::unescape_xml.

def android_xml_entity_cases() -> List[Tuple[String, String]]:
    return [
        ("plain text", "plain text"),
        ("&amp;&lt;&gt;&quot;&apos;", "&<>\"'"),
        ("R&amp;D &lt;Sans&gt;", "R&D <Sans>"),
        ("&#65;&#x42;&#X43;", "ABC"),
        ("&#x1F600;", "😀"),
        ("&#0;", "\0"),
        ("&#xD800;", "&#xD800;"),
        ("&#1114112;", "&#1114112;"),
        ("&#x; &#;", "&#x; &#;"),
        ("&unknown; &amp", "&unknown; &amp"),
        ("&&amp;", "&&"),
        ("before &bad value; after", "before &bad value; after"),
        ("é &amp; 東京", "é & 東京"),
    ]
