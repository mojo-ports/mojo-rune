# Rust-backed cases from windows_fast_path/direct.rs::queue_direct_family_upgrade.

def windows_upgrade_gate_cases() -> List[Tuple[UInt16, UInt16, Optional[String], List[String], Bool, Tuple[UInt16, Bool]]]:
    return [
        (UInt16(0), UInt16(1), Optional[String](), List[String](), True, (UInt16(0), False)),
        (UInt16(1), UInt16(1), Optional[String]("Inter"), List[String](), True, (UInt16(1), False)),
        (UInt16(0), UInt16(1), Optional[String]("Inter"), List[String](["inter"]), False, (UInt16(1), False)),
        (UInt16(0), UInt16(2), Optional[String]("Segoe UI"), List[String](), True, (UInt16(2), True)),
        (UInt16(4), UInt16(2), Optional[String]("Nirmala UI"), List[String](), False, (UInt16(4), False)),
        (UInt16(4), UInt16(2), Optional[String]("Cascadia Mono"), List[String](["cascadia mono"]), False, (UInt16(6), False)),
    ]
