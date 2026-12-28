from rune_core.tok import TextStyle
from rune_text_types.tt_direction import Flow, TextDir
from rune_text_types.tt_span_proof import SpanProof
from rune_text_types.tt_text_input import TextInput
from rune_text_types.tt_text_input_shape_key import fresh_shape_key, fresh_shape_key_with_proof


def main():
    var content = String("abc")
    var style = TextStyle(12.0, 400.0)
    var input = TextInput[Int].plain(content^, [], style^)
    print("auto", fresh_shape_key(input, 1.0))
    print("proof", fresh_shape_key_with_proof(input, SpanProof.EMPTY, 1.0))
    input.dir = TextDir.Fixed(Flow.Rtl)
    print("rtl", fresh_shape_key(input, 1.0))
    input.dir = TextDir.ByteOrder()
    print("byte", fresh_shape_key(input, 1.0))
