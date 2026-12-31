from rune_port_rt.dyn_fn import DynFn1
from rune_transfer.drag_out.mod import DragItem
from rune_transfer.drag_out.promise.mod import BytesResult, IoResult, PromisedFile


def _no_op(dest: String) -> IoResult:
    return IoResult.success()


def _produce_bytes() -> BytesResult:
    var data = List[UInt8]()
    data.extend("bytes".as_bytes())
    return BytesResult.success(data^)


def _bool(value: Bool) -> String:
    return "true" if value else "false"


def main():
    var item = (
        DragItem.new()
        .promise("../../report.txt", _no_op)
        .promise_bytes("../payload.bin", _produce_bytes)
    )
    var promises = item.promises()
    print(
        "promises="
        + String(len(promises))
        + ", "
        + promises[0].name()
        + ", "
        + promises[1].name()
        + ", "
        + _bool(item.is_empty())
    )

    var configured = PromisedFile(
        "report.pdf", DynFn1[String, IoResult](_no_op)
    ).mime("application/pdf").size_hint(8)
    var hinted = DragItem.new().promised_file(configured^)
    var files = hinted.promises()
    print(
        "hints="
        + files[0].name()
        + ", "
        + files[0].mime_type().value()
        + ", "
        + String(files[0].size().value())
        + ", "
        + _bool(hinted.is_empty())
    )
    print("empty=" + _bool(DragItem.new().is_empty()))
