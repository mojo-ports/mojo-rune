# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/metal/builtin_table.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Precompiled native Metal pipeline table for the core built-in shaders (`builtin_table.rs`).

Generated data from upstream by `scripts/precompile-metal-shaders.sh`. The upstream `cfg` split is
kept as two accessors: `macos_*` (macOS, which drops the duplicate uber shaders) and `ios_*`.
`sources()` / `functions()` select the macOS table, the only target this port builds for.
Upstream's `BuiltinMetalFunction` type alias lives here as a struct.
"""


struct BuiltinMetalFunction(Copyable, Movable):
    """A precompiled pipeline: key, function, sized bindings, workgroup size, workgroup memory sizes."""

    var key: String
    var function: String
    var sized_bindings: List[Tuple[UInt32, UInt32]]
    var workgroup_size: Tuple[UInt32, UInt32, UInt32]
    var workgroup_memory: List[UInt32]

    def __init__(
        out self,
        key: String,
        function: String,
        var sized_bindings: List[Tuple[UInt32, UInt32]],
        workgroup_size: Tuple[UInt32, UInt32, UInt32],
        var workgroup_memory: List[UInt32],
    ):
        self.key = key
        self.function = function
        self.sized_bindings = sized_bindings^
        self.workgroup_size = workgroup_size
        self.workgroup_memory = workgroup_memory^


def macos_sources() -> List[String]:
    return [
        "0db2cd3fcd505962ac3541b87738ce99",
        "4343fbf90cafa0aa851a1d93985def8f",
        "5a5c19095cfb20f0b1281ffe424e89fe",
        "6f09134d5b165ae8bcdbd3f7de07ca7c",
        "918dde35e272d0ee9c784099c6c1c2c7",
        "a489e435363cf745a1a58b57501fb797",
        "e3bfeb2fd0c9fa777694f5686c6903e1",
        "f7a0aa1e99089f11f0fcd0a634ecbbf0",
    ]


def ios_sources() -> List[String]:
    return [
        "0db2cd3fcd505962ac3541b87738ce99",
        "4343fbf90cafa0aa851a1d93985def8f",
        "5a5c19095cfb20f0b1281ffe424e89fe",
        "6f09134d5b165ae8bcdbd3f7de07ca7c",
        "918dde35e272d0ee9c784099c6c1c2c7",
        "a489e435363cf745a1a58b57501fb797",
        "a4d2cbc0597675fb0dfc0c8d97d659b5",
        "d55d28a918db7a1555c89e6b671c5284",
        "e3bfeb2fd0c9fa777694f5686c6903e1",
        "f7a0aa1e99089f11f0fcd0a634ecbbf0",
    ]


def macos_functions() -> List[BuiltinMetalFunction]:
    return [
        BuiltinMetalFunction("k07c69c8f4f7207ee410a64b37acf8d13", "ma57638834d3d627d3794745d2e7a03c5::vs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k09f9572761723c174a1978e9747a6cd3", "mda5060a483b5fdc2a8af91cd0cec211b::fs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k12a7435b2461417dcb484c006fd3cbfd", "mde2cf61ddc34bff6da10e837be39bf48::fs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k2155de35c1a9ffc2a024c530c85f8c5e", "m561e70fd6e72f202cc050bd2357fa7d5::fs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k2730de3a6b65562ec29a1cedd92ecf65", "m3c5e38089713df19a33e96721330ce6e::vs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k4af844f67a124646f9164f25138a3cd0", "md8bce3273508b7e32bb1d4d6e96a8b65::vs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k66a2d22764c5281804d91b117968dbbb", "m5777e0902636bdab4d9bb02e87889272::fs_glyph_compact_unfaded", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k6cefcf6590e15a9d2331e93c51094dca", "mbcec345d77b1edcb1cc5d168f37fb2ed::fs_glyph_compact", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k81773f3570f2637b0fe8276dce0e6a70", "mbf5c350444dd75892b0bba40ac5005ca::fs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k87942732b560a3c1369b3784d2b9a55b", "m79e2a1fbd4c61b6ad389c2a414c13f09::vs_glyph_compact", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k8b00d003551c96faa553ec4e67a76d54", "m5852cf02c9089671b7b86b0edb21eae1::fs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k9a41c97e2870a080dec27139d67ee549", "mde2cf61ddc34bff6da10e837be39bf48::fs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("ka3242cd1dc876024c630b48a47321cab", "m4449582e11e059fee71ad87ef05a0a17::vs_glyph_compact_unfaded", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("kae18e69384811ee3d2a69da846f10154", "m5777e0902636bdab4d9bb02e87889272::fs_glyph_compact_unfaded", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("kb943fcfc04971020ced0555f7e0a3f75", "m63bc386b1211bca1b9737729a9e73384::vs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("kbce3c6a84e223995a1085ab1b2ffc846", "mbcec345d77b1edcb1cc5d168f37fb2ed::fs_glyph_compact", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("kbfb40b68240f2f41cde8c91772aff3d6", "ma57638834d3d627d3794745d2e7a03c5::vs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("kd3aa78cdf4eb8693a0dedb7c568aac20", "m55765ffc9cfdf2677012bffa6d5e6743::fs_glyph_compact_lcd_gray", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("kdf716358669d7be83cdf88d6473688ec", "m4dd468b00ad1f0eaed345030ad63b2f6::fs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("ke8bf78c1bac32fbe31306bd94031b309", "ma57638834d3d627d3794745d2e7a03c5::vs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("kfafb474f06029d874824cdf743856138", "m55765ffc9cfdf2677012bffa6d5e6743::fs_glyph_compact_lcd_gray", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
    ]


def ios_functions() -> List[BuiltinMetalFunction]:
    return [
        BuiltinMetalFunction("k07c69c8f4f7207ee410a64b37acf8d13", "ma57638834d3d627d3794745d2e7a03c5::vs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k09f9572761723c174a1978e9747a6cd3", "mda5060a483b5fdc2a8af91cd0cec211b::fs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k12a7435b2461417dcb484c006fd3cbfd", "mde2cf61ddc34bff6da10e837be39bf48::fs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k2155de35c1a9ffc2a024c530c85f8c5e", "m561e70fd6e72f202cc050bd2357fa7d5::fs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k2730de3a6b65562ec29a1cedd92ecf65", "m3c5e38089713df19a33e96721330ce6e::vs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k3ddb76f449ee5872bcb32bb297e26d23", "mfbea915f924651de58e0ff96996035db::vs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k462ddba70c53da86f26106261fd49416", "mb216b86e8c3946fc8d6a165cf3c0504f::fs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k484f985543c47a408d11c98cd895d7a3", "ma9645dce127953b51e805530416d35cc::fs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k4af844f67a124646f9164f25138a3cd0", "md8bce3273508b7e32bb1d4d6e96a8b65::vs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k66a2d22764c5281804d91b117968dbbb", "m5777e0902636bdab4d9bb02e87889272::fs_glyph_compact_unfaded", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k6cefcf6590e15a9d2331e93c51094dca", "mbcec345d77b1edcb1cc5d168f37fb2ed::fs_glyph_compact", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k6f44922df95ff83326131d321397a893", "me46ca1968a1183536fe5b3cad66ad65e::vs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k81773f3570f2637b0fe8276dce0e6a70", "mbf5c350444dd75892b0bba40ac5005ca::fs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k87942732b560a3c1369b3784d2b9a55b", "m79e2a1fbd4c61b6ad389c2a414c13f09::vs_glyph_compact", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k8b00d003551c96faa553ec4e67a76d54", "m5852cf02c9089671b7b86b0edb21eae1::fs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("k9a41c97e2870a080dec27139d67ee549", "mde2cf61ddc34bff6da10e837be39bf48::fs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("ka3242cd1dc876024c630b48a47321cab", "m4449582e11e059fee71ad87ef05a0a17::vs_glyph_compact_unfaded", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("kae18e69384811ee3d2a69da846f10154", "m5777e0902636bdab4d9bb02e87889272::fs_glyph_compact_unfaded", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("kb943fcfc04971020ced0555f7e0a3f75", "m63bc386b1211bca1b9737729a9e73384::vs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("kbce3c6a84e223995a1085ab1b2ffc846", "mbcec345d77b1edcb1cc5d168f37fb2ed::fs_glyph_compact", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("kbfb40b68240f2f41cde8c91772aff3d6", "ma57638834d3d627d3794745d2e7a03c5::vs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("kd3aa78cdf4eb8693a0dedb7c568aac20", "m55765ffc9cfdf2677012bffa6d5e6743::fs_glyph_compact_lcd_gray", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("kdf716358669d7be83cdf88d6473688ec", "m4dd468b00ad1f0eaed345030ad63b2f6::fs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("ke8bf78c1bac32fbe31306bd94031b309", "ma57638834d3d627d3794745d2e7a03c5::vs", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
        BuiltinMetalFunction("kfafb474f06029d874824cdf743856138", "m55765ffc9cfdf2677012bffa6d5e6743::fs_glyph_compact_lcd_gray", List[Tuple[UInt32, UInt32]](), Tuple[UInt32, UInt32, UInt32](1, 1, 1), List[UInt32]()),
    ]


def sources() -> List[String]:
    return macos_sources()


def functions() -> List[BuiltinMetalFunction]:
    return macos_functions()
