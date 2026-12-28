from std.testing import TestSuite, assert_equal, assert_not_equal
from rune_core.tok import TextStyle
from rune_text_types.tt_direction import Flow, TextDir
from rune_text_types.tt_text_input import TextInput
from rune_text_types.tt_span_proof import CertifiedSpans, SpanProof
from rune_text_types.tt_text_input_shape_key import fresh_shape_key, fresh_shape_key_with_proof


def test_fresh_shape_key_matches_plain_shape_key() raises:
    var content = String("abc")
    var style = TextStyle(12.0, 400.0)
    var input = TextInput[Int].plain(content^, [], style^)
    var key = fresh_shape_key(input, 1.0)
    assert_equal(key, fresh_shape_key(input, 1.0))
    input.wrap_anywhere = True
    assert_not_equal(key, fresh_shape_key(input, 1.0))


def test_fresh_shape_key_applies_direction_and_byte_order() raises:
    var content = String("abc")
    var style = TextStyle(12.0, 400.0)
    var input = TextInput[Int].plain(content^, [], style^)
    var automatic = fresh_shape_key(input, 1.0)
    input.dir = TextDir.Fixed(Flow.Rtl)
    assert_not_equal(automatic, fresh_shape_key(input, 1.0))
    input.dir = TextDir.ByteOrder()
    assert_not_equal(automatic, fresh_shape_key(input, 1.0))


def test_fresh_shape_key_with_span_proof_preserves_key() raises:
    var content = String("abc")
    var style = TextStyle(12.0, 400.0)
    var input = TextInput[Int].plain(content^, [], style^)
    var certified = CertifiedSpans()
    var proof = certified.proof()
    assert_equal(fresh_shape_key(input, 1.0), fresh_shape_key_with_proof(input, proof, 1.0))
    assert_equal(fresh_shape_key(input, 1.0), fresh_shape_key_with_proof(input, SpanProof.EMPTY, 1.0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
