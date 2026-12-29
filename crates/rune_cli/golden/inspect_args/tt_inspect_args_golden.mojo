# Golden driver: prints the same lines as golden/inspect_args/main.rs (upstream inspect/args.rs, Rust
# Debug formatting) for the same values. Run via golden/inspect_args/run.sh.
from rune_cli.inspect.args import (
    INSPECT_HELP,
    InspectActionArgs,
    InspectActionTarget,
    InspectA11yAuditArgs,
    InspectCallArgs,
    InspectCaptureSaveArgs,
    InspectClockArgs,
    InspectCommand,
    InspectHelloArgs,
    InspectInputArgs,
    InspectJsonSource,
    InspectMcpArgs,
    InspectSnapArgs,
    InspectTreeArgs,
    InspectTreeDiffArgs,
    InspectWaitArgs,
    InspectWindowsArgs,
)


def main():
    var sock = String("/tmp/rune.sock")
    var mcp = InspectCommand.Mcp(InspectMcpArgs(sock))
    print(mcp.debug())
    var hello = InspectCommand.Hello(InspectHelloArgs(sock, True))
    print(hello.debug())
    var windows = InspectCommand.Windows(InspectWindowsArgs(sock, False))
    print(windows.debug())
    var tree = InspectCommand.Tree(
        InspectTreeArgs(sock, Optional[String]("main"), False)
    )
    print(tree.debug())
    var tree_diff = InspectCommand.TreeDiff(
        InspectTreeDiffArgs(
            sock,
            None,
            Optional[UInt64](7),
            [String("a"), String("b")],
            True,
        )
    )
    print(tree_diff.debug())
    var a11y = InspectCommand.A11yAudit(
        InspectA11yAuditArgs(
            sock,
            None,
            True,
            Optional[Float32](24.0),
            List[String](),
            [String("k")],
            False,
        )
    )
    print(a11y.debug())
    var action_node = InspectCommand.Action(
        InspectActionArgs(
            sock,
            Optional[String]("w"),
            UInt64(3),
            InspectActionTarget.NodeId(UInt32(42)),
            String("click"),
            None,
            Optional[Bool](False),
            Optional[Float64](2.5),
            False,
        )
    )
    print(action_node.debug())
    var action_key = InspectCommand.Action(
        InspectActionArgs(
            sock,
            None,
            UInt64(0),
            InspectActionTarget.Key(String("ok")),
            String("focus"),
            Optional[String]("cid"),
            None,
            None,
            True,
        )
    )
    print(action_key.debug())
    var input_inline = InspectCommand.Input(
        InspectInputArgs(
            sock,
            None,
            InspectJsonSource.Inline(String("[]")),
            None,
            Optional[Float64](1.0),
            False,
        )
    )
    print(input_inline.debug())
    var input_file = InspectCommand.Input(
        InspectInputArgs(
            sock,
            None,
            InspectJsonSource.File(String("/tmp/ev.json")),
            Optional[Bool](True),
            None,
            False,
        )
    )
    print(input_file.debug())
    var snap = InspectCommand.Snap(
        InspectSnapArgs(
            sock,
            String("/tmp/out.png"),
            None,
            Optional[SIMD[DType.float32, 4]](
                SIMD[DType.float32, 4](1.0, 2.0, 3.0, 4.0)
            ),
            False,
        )
    )
    print(snap.debug())
    var capture = InspectCommand.CaptureSave(
        InspectCaptureSaveArgs(
            sock,
            String("/tmp/out.runecap"),
            None,
            Optional[Int](4096),
            Optional[String]("b1"),
            List[String](),
            True,
        )
    )
    print(capture.debug())
    var wait = InspectCommand.Wait(
        InspectWaitArgs(
            sock,
            None,
            Optional[String]("k"),
            None,
            True,
            Optional[UInt64](9),
            Optional[Float64](0.5),
            False,
        )
    )
    print(wait.debug())
    var clock = InspectCommand.Clock(
        InspectClockArgs(
            sock,
            None,
            Optional[String]("virtual"),
            Optional[Float64](0.25),
            Optional[Bool](False),
            None,
            False,
        )
    )
    print(clock.debug())
    var call_stdin = InspectCommand.Call(
        InspectCallArgs(
            sock,
            String("hello"),
            Optional[InspectJsonSource](InspectJsonSource.Stdin()),
            False,
        )
    )
    print(call_stdin.debug())
    var call_none = InspectCommand.Call(
        InspectCallArgs(sock, String("ping"), None, True)
    )
    print(call_none.debug())
    print(INSPECT_HELP, end="")
