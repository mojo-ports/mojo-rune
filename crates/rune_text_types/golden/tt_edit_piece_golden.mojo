from rune_text_types.tt_direction import Flow
from rune_text_types.tt_edit_piece import EditPiece, IsolateRange


def main():
    var piece = EditPiece.window(100, 110, Flow.Rtl, [(UInt32(2), UInt32(5))])
    for at in [99, 100, 102, 105, 110, 111]:
        print("shaped", at, piece.shaped(UInt(at)))
    for at in [0, 2, 5, 7, 12]:
        print("content", at, piece.content(UInt(at)))
    var whole = EditPiece.whole(Flow.Ltr)
    print("whole", whole.shaped(7), whole.content(9))
