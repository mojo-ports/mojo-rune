# Rust-backed cases from system_fonts/switch.rs::from_env.

def system_fonts_env_cases() -> List[Tuple[Optional[String], Bool]]:
    return [
        (Optional[String](), False),
        (Optional[String](""), False),
        (Optional[String]("off"), True),
        (Optional[String]("OFF"), True),
        (Optional[String]("  Off \t"), True),
        (Optional[String]("0"), True),
        (Optional[String](" false "), True),
        (Optional[String]("No"), True),
        (Optional[String]("on"), False),
        (Optional[String]("1"), False),
        (Optional[String]("falsehood"), False),
        (Optional[String]("nope"), False),
        (Optional[String]("０"), False),
    ]
