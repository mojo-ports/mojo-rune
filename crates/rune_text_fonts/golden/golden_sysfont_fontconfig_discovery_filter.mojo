# Rust-backed cases from fontconfig.rs::collect_sorted_paths.

@fieldwise_init
struct FontconfigDiscoveryFilterCase(Movable):
    var paths: List[String]
    var expected: Optional[List[String]]


def fontconfig_discovery_filter_cases() -> List[FontconfigDiscoveryFilterCase]:
    return [
        FontconfigDiscoveryFilterCase(
            ["/fonts/Zeta.ttc", "/fonts/web.woff2", "/fonts/Alpha.TTF", "/fonts/Alpha.TTF"],
            Optional[List[String]](["/fonts/Alpha.TTF", "/fonts/Zeta.ttc"]),
        ),
        FontconfigDiscoveryFilterCase(
            ["/fonts/Alpha.ttf", "/fonts//./Alpha.ttf", "/fonts/Beta.otc"],
            Optional[List[String]](["/fonts/Alpha.ttf", "/fonts/Beta.otc"]),
        ),
        FontconfigDiscoveryFilterCase(
            ["/fonts/readme.txt", "/fonts/Icon.woff2", "/fonts/folder/"],
            Optional[List[String]](),
        ),
        FontconfigDiscoveryFilterCase([], Optional[List[String]]()),
    ]
