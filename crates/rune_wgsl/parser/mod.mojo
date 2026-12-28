# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/parser/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Recursive-descent WGSL parser (zero external dependencies).

Upstream's RawTokenGuard pool is dropped: tokenize() returns a fresh List[Token] (text included),
so the Rust `cur_raw`/`cur` split collapses into `cur()`. The closures used for depth cleanup become
try/except blocks that call exit_depth() before re-raising. Expression parsing lives in
parser/expr.mojo as free functions over Parser."""

from std.memory import ArcPointer

from rune_wgsl.ast import (
    AccessMode,
    AddressSpace,
    AliasDecl,
    Attribute,
    AssignOp,
    AttrArg,
    ConstDecl,
    Expr,
    FnDecl,
    FnParam,
    GlobalVarDecl,
    Module,
    OverrideDecl,
    StructDecl,
    StructField,
    Stmt,
    SwitchCase,
    TemplateArg,
    TypeExpr,
)
from rune_wgsl.lexer import Span, Token, TokenKind, WgslError, tokenize
from rune_wgsl.parser.expr import check_expr_height, parse_additive_h, parse_expr

comptime MAX_PARSE_DEPTH: Int = 128


def parse_module(source: String) raises WgslError -> Module:
    """Parses WGSL `source` into an AST Module."""
    var tokens = tokenize(source)
    var p = Parser(tokens^)
    return p.parse_file()


struct Parser(Movable):
    var tokens: List[Token]
    var pos: Int
    var pending_gt: Int  # tracks split `>>` when closing nested template lists (array<vec2<f32>>)
    var depth: Int  # recursion depth for expressions, types and nested blocks
    var in_continuing: Bool  # True only directly inside a loop `continuing` block

    def __init__(out self, var tokens: List[Token]):
        self.tokens = tokens^
        self.pos = 0
        self.pending_gt = 0
        self.depth = 0
        self.in_continuing = False

    def enter_depth(mut self) raises WgslError:
        if self.depth >= MAX_PARSE_DEPTH:
            raise WgslError.at(
                self.cur().span,
                "maximum WGSL nesting depth (" + String(MAX_PARSE_DEPTH) + ") exceeded",
            )
        self.depth += 1

    def exit_depth(mut self):
        if self.depth > 0:
            self.depth -= 1

    def cur(self) -> Token:
        return self.tokens[self.pos].copy()

    def peek(self, offset: Int) -> Token:
        var i = self.pos + offset
        if i > len(self.tokens) - 1:
            i = len(self.tokens) - 1
        return self.tokens[i].copy()

    def bump(mut self) -> Token:
        var tok = self.tokens[self.pos].copy()
        if self.pos + 1 < len(self.tokens):
            self.pos += 1
        return tok^

    def at(self, kind: TokenKind) -> Bool:
        return self.pending_gt == 0 and self.tokens[self.pos].kind == kind

    def at_kw(self, kw: String) -> Bool:
        var tok = self.tokens[self.pos].copy()
        return self.pending_gt == 0 and tok.kind == TokenKind.Ident and tok.text == kw

    def eat(mut self, kind: TokenKind) -> Bool:
        if self.at(kind):
            _ = self.bump()
            return True
        return False

    def eat_kw(mut self, kw: String) -> Bool:
        if self.at_kw(kw):
            _ = self.bump()
            return True
        return False

    def expect(mut self, kind: TokenKind, what: String) raises WgslError -> Token:
        if self.at(kind):
            return self.bump()
        var tok = self.cur()
        raise WgslError.at(tok.span, "expected " + what + ", found '" + tok.text + "'")

    def expect_ident(mut self) raises WgslError -> Tuple[String, Span]:
        if self.at(TokenKind.Ident):
            var tok = self.bump()
            return (tok.text, tok.span)
        var tok = self.cur()
        raise WgslError.at(tok.span, "expected identifier, found '" + tok.text + "'")

    def expect_gt(mut self) raises WgslError:
        if self.pending_gt > 0:
            self.pending_gt -= 1
            return
        var tok = self.cur()
        if tok.kind == TokenKind.Gt:
            _ = self.bump()
        elif tok.kind == TokenKind.Shr:
            _ = self.bump()
            self.pending_gt += 1
        else:
            raise WgslError.at(tok.span, "expected '>', found '" + tok.text + "'")

    def at_gt(self) -> Bool:
        if self.pending_gt > 0:
            return True
        var k = self.tokens[self.pos].kind
        return k == TokenKind.Gt or k == TokenKind.Shr

    def parse_file(mut self) raises WgslError -> Module:
        var module = Module(
            List[String](),
            List[AliasDecl](),
            List[StructDecl](),
            List[ConstDecl](),
            List[OverrideDecl](),
            List[GlobalVarDecl](),
            List[FnDecl](),
        )
        while not self.at(TokenKind.Eof):
            if self.eat(TokenKind.Semi):
                continue
            if self.eat_kw("enable"):
                while True:
                    var ext = self.expect_ident()[0]
                    module.enables.append(ext)
                    if not self.eat(TokenKind.Comma):
                        break
                _ = self.expect(TokenKind.Semi, "';'")
                continue
            if self.eat_kw("const_assert"):
                _ = parse_expr(self)
                _ = self.expect(TokenKind.Semi, "';'")
                continue
            if self.eat_kw("requires"):
                _ = self.expect_ident()
                while self.eat(TokenKind.Comma):
                    if self.at(TokenKind.Semi):
                        break
                    _ = self.expect_ident()
                _ = self.expect(TokenKind.Semi, "';'")
                continue
            if self.eat_kw("diagnostic"):
                _ = self.expect(TokenKind.LParen, "'('")
                _ = self.expect_ident()
                _ = self.expect(TokenKind.Comma, "','")
                _ = self.expect_ident()
                if self.eat(TokenKind.Dot):
                    _ = self.expect_ident()
                _ = self.eat(TokenKind.Comma)
                _ = self.expect(TokenKind.RParen, "')'")
                _ = self.expect(TokenKind.Semi, "';'")
                continue
            var attrs = self.parse_attrs()
            if self.eat_kw("struct"):
                module.structs.append(self.parse_struct())
            elif self.eat_kw("alias"):
                var name_span = self.expect_ident()
                _ = self.expect(TokenKind.Eq, "'='")
                var ty = self.parse_type()
                _ = self.expect(TokenKind.Semi, "';'")
                module.aliases.append(AliasDecl(name_span[0], ty^, name_span[1]))
            elif self.eat_kw("const"):
                var name_span = self.expect_ident()
                var ty: Optional[TypeExpr] = None
                if self.eat(TokenKind.Colon):
                    ty = Optional(self.parse_type())
                _ = self.expect(TokenKind.Eq, "'='")
                var init = parse_expr(self)
                _ = self.expect(TokenKind.Semi, "';'")
                module.consts.append(ConstDecl(name_span[0], ty^, init^, name_span[1]))
            elif self.eat_kw("override"):
                var name_span = self.expect_ident()
                var ty: Optional[TypeExpr] = None
                if self.eat(TokenKind.Colon):
                    ty = Optional(self.parse_type())
                var init: Optional[Expr] = None
                if self.eat(TokenKind.Eq):
                    init = Optional(parse_expr(self))
                _ = self.expect(TokenKind.Semi, "';'")
                module.overrides.append(
                    OverrideDecl(attrs^, name_span[0], ty^, init^, name_span[1])
                )
            elif self.eat_kw("var"):
                module.globals.append(self.parse_global_var(attrs^))
            elif self.eat_kw("fn"):
                module.functions.append(self.parse_fn(attrs^))
            else:
                var tok = self.cur()
                raise WgslError.at(tok.span, "unexpected top-level token '" + tok.text + "'")
        return module^

    def parse_attrs(mut self) raises WgslError -> List[Attribute]:
        var attrs = List[Attribute]()
        while self.eat(TokenKind.At):
            var name_span = self.expect_ident()
            var name = name_span[0]
            var args = List[AttrArg]()
            if self.eat(TokenKind.LParen):
                while not self.at(TokenKind.RParen) and not self.at(TokenKind.Eof):
                    # Builtin/interpolate arguments can be plain idents or expressions.
                    if (name == "builtin" or name == "interpolate") and self.at(TokenKind.Ident):
                        var id = self.expect_ident()[0]
                        args.append(AttrArg.IdentArg(id))
                    else:
                        args.append(AttrArg.ExprArg(parse_expr(self)))
                    if not self.eat(TokenKind.Comma):
                        break
                _ = self.expect(TokenKind.RParen, "')'")
            attrs.append(Attribute(name, args^, name_span[1]))
        return attrs^

    def parse_struct(mut self) raises WgslError -> StructDecl:
        var name_span = self.expect_ident()
        _ = self.expect(TokenKind.LBrace, "'{'")
        var fields = List[StructField]()
        while not self.at(TokenKind.RBrace) and not self.at(TokenKind.Eof):
            var attrs = self.parse_attrs()
            var fname_span = self.expect_ident()
            _ = self.expect(TokenKind.Colon, "':'")
            var ty = self.parse_type()
            fields.append(StructField(attrs^, fname_span[0], ty^, fname_span[1]))
            if not self.eat(TokenKind.Comma):
                break
        _ = self.expect(TokenKind.RBrace, "'}'")
        _ = self.eat(TokenKind.Semi)
        return StructDecl(name_span[0], fields^, name_span[1])

    def parse_global_var(mut self, var attrs: List[Attribute]) raises WgslError -> GlobalVarDecl:
        var space = AddressSpace.Handle
        var access: Optional[AccessMode] = None
        if self.eat(TokenKind.Lt):
            var sp_span = self.expect_ident()
            var sp = sp_span[0]
            if sp == "uniform":
                space = AddressSpace.Uniform
            elif sp == "storage":
                space = AddressSpace.Storage
            elif sp == "private":
                space = AddressSpace.Private
            elif sp == "workgroup":
                space = AddressSpace.Workgroup
            elif sp == "immediate" or sp == "push_constant":
                space = AddressSpace.Immediate
            elif sp == "function":
                space = AddressSpace.Function
            else:
                raise WgslError.at(sp_span[1], "unknown address space '" + sp + "'")
            if self.eat(TokenKind.Comma):
                var ac_span = self.expect_ident()
                var ac = ac_span[0]
                if ac == "read":
                    access = Optional(AccessMode.Read)
                elif ac == "write":
                    access = Optional(AccessMode.Write)
                elif ac == "read_write":
                    access = Optional(AccessMode.ReadWrite)
                else:
                    raise WgslError.at(ac_span[1], "unknown access mode '" + ac + "'")
            self.expect_gt()
        var name_span = self.expect_ident()
        var ty: Optional[TypeExpr] = None
        if self.eat(TokenKind.Colon):
            ty = Optional(self.parse_type())
        var init: Optional[Expr] = None
        if self.eat(TokenKind.Eq):
            init = Optional(parse_expr(self))
        _ = self.expect(TokenKind.Semi, "';'")
        return GlobalVarDecl(attrs^, space, access^, name_span[0], ty^, init^, name_span[1])

    def parse_fn(mut self, var attrs: List[Attribute]) raises WgslError -> FnDecl:
        var name_span = self.expect_ident()
        _ = self.expect(TokenKind.LParen, "'('")
        var params = List[FnParam]()
        while not self.at(TokenKind.RParen) and not self.at(TokenKind.Eof):
            var pattrs = self.parse_attrs()
            var pname_span = self.expect_ident()
            _ = self.expect(TokenKind.Colon, "':'")
            var ty = self.parse_type()
            params.append(FnParam(pattrs^, pname_span[0], ty^, pname_span[1]))
            if not self.eat(TokenKind.Comma):
                break
        _ = self.expect(TokenKind.RParen, "')'")
        var return_attrs = List[Attribute]()
        var return_ty: Optional[TypeExpr] = None
        if self.eat(TokenKind.Arrow):
            return_attrs = self.parse_attrs()
            return_ty = Optional(self.parse_type())
        var body = self.parse_block()
        return FnDecl(
            attrs^, name_span[0], params^, return_attrs^, return_ty^, body^, name_span[1]
        )

    def parse_type(mut self) raises WgslError -> TypeExpr:
        var r = self.parse_type_h()
        return r[0].copy()

    def parse_type_h(mut self) raises WgslError -> Tuple[TypeExpr, Int]:
        self.enter_depth()
        var ty: TypeExpr
        var height: Int
        try:
            var name = self.expect_ident()[0]
            if self.eat(TokenKind.Lt):
                var args_res = self.parse_template_args_h(name)
                self.expect_gt()
                ty = TypeExpr.Template(name, args_res[0].copy())
                height = args_res[1] + 1
            else:
                ty = TypeExpr.Named(name)
                height = 1
        except e:
            self.exit_depth()
            raise e^
        self.exit_depth()
        check_expr_height(self, height)
        return (ty^, height)

    def parse_template_args_h(mut self, name: String) raises WgslError -> Tuple[List[TemplateArg], Int]:
        var args = List[TemplateArg]()
        var max_h = 0
        var idx = 0
        while not self.at_gt() and not self.at(TokenKind.Eof):
            var k = self.tokens[self.pos].kind
            var is_expr_arg = (name == "array" and idx == 1) or k == TokenKind.IntLit or k == TokenKind.FloatLit
            if is_expr_arg:
                # Parse an expression stopping before `>` / `>>` / `,`.
                var r = parse_additive_h(self)
                max_h = max(max_h, r[1])
                args.append(TemplateArg.ExprArg(r[0].copy()))
            else:
                var r = self.parse_type_h()
                max_h = max(max_h, r[1])
                args.append(TemplateArg.TypeArg(r[0].copy()))
            idx += 1
            if not self.eat(TokenKind.Comma):
                break
        return (args^, max_h)

    def parse_block(mut self) raises WgslError -> List[Stmt]:
        self.enter_depth()
        # Clear `in_continuing` for nested compound statements so `break if` is only accepted
        # directly in `continuing`.
        var prev_continuing = self.in_continuing
        self.in_continuing = False
        var stmts = List[Stmt]()
        try:
            _ = self.expect(TokenKind.LBrace, "'{'")
            while not self.at(TokenKind.RBrace) and not self.at(TokenKind.Eof):
                if self.eat(TokenKind.Semi):
                    continue
                stmts.append(self.parse_stmt())
            _ = self.expect(TokenKind.RBrace, "'}'")
        except e:
            self.in_continuing = prev_continuing
            self.exit_depth()
            raise e^
        self.in_continuing = prev_continuing
        self.exit_depth()
        return stmts^

    def parse_continuing_block(mut self) raises WgslError -> List[Stmt]:
        self.enter_depth()
        var prev_continuing = self.in_continuing
        self.in_continuing = True
        var stmts = List[Stmt]()
        try:
            _ = self.expect(TokenKind.LBrace, "'{'")
            while not self.at(TokenKind.RBrace) and not self.at(TokenKind.Eof):
                if self.eat(TokenKind.Semi):
                    continue
                var is_break_if = (
                    self.at_kw("break")
                    and self.peek(1).kind == TokenKind.Ident
                    and self.peek(1).text == "if"
                )
                stmts.append(self.parse_stmt())
                if is_break_if:
                    if not self.at(TokenKind.RBrace):
                        raise WgslError.at(
                            self.cur().span,
                            "`break if` is only valid as the final statement of a `continuing` block",
                        )
                    break
            _ = self.expect(TokenKind.RBrace, "'}'")
        except e:
            self.in_continuing = prev_continuing
            self.exit_depth()
            raise e^
        self.in_continuing = prev_continuing
        self.exit_depth()
        return stmts^

    def parse_stmt(mut self) raises WgslError -> Stmt:
        self.enter_depth()
        var res: Stmt
        try:
            res = self.parse_stmt_inner()
        except e:
            self.exit_depth()
            raise e^
        self.exit_depth()
        return res^

    def parse_stmt_inner(mut self) raises WgslError -> Stmt:
        if self.at(TokenKind.LBrace):
            return Stmt.Block(self.parse_block())
        if self.at_kw("return"):
            var span = self.bump().span
            var value: Optional[Expr] = None
            if not self.at(TokenKind.Semi):
                value = Optional(parse_expr(self))
            _ = self.expect(TokenKind.Semi, "';'")
            return Stmt.Return(value^, span)
        if self.at_kw("if"):
            return self.parse_if()
        if self.at_kw("for"):
            return self.parse_for()
        if self.at_kw("while"):
            var span = self.bump().span
            var cond = parse_expr(self)
            var body = self.parse_block()
            return Stmt.While(cond^, body^, span)
        if self.at_kw("loop"):
            return self.parse_loop()
        if self.at_kw("switch"):
            return self.parse_switch()
        if self.at_kw("break"):
            var span = self.bump().span
            if self.eat_kw("if"):
                if not self.in_continuing:
                    raise WgslError.at(
                        span,
                        "`break if` is only valid as the final statement of a `continuing` block",
                    )
                var cond = parse_expr(self)
                _ = self.expect(TokenKind.Semi, "';'")
                var then_body = List[Stmt]()
                then_body.append(Stmt.Break(span))
                return Stmt.If(cond^, then_body^, None, span)
            _ = self.expect(TokenKind.Semi, "';'")
            return Stmt.Break(span)
        if self.at_kw("continue"):
            var span = self.bump().span
            _ = self.expect(TokenKind.Semi, "';'")
            return Stmt.Continue(span)
        if self.at_kw("discard"):
            var span = self.bump().span
            _ = self.expect(TokenKind.Semi, "';'")
            return Stmt.Discard(span)
        if self.eat_kw("const_assert"):
            _ = parse_expr(self)
            _ = self.expect(TokenKind.Semi, "';'")
            return Stmt.Block(List[Stmt]())
        var stmt = self.parse_simple_stmt()
        _ = self.expect(TokenKind.Semi, "';'")
        return stmt^

    def parse_if(mut self) raises WgslError -> Stmt:
        self.enter_depth()
        var res: Stmt
        try:
            var span = self.bump().span
            var cond = parse_expr(self)
            var then_body = self.parse_block()
            var else_body: Optional[List[Stmt]] = None
            if self.eat_kw("else"):
                if self.at_kw("if"):
                    var nested = List[Stmt]()
                    nested.append(self.parse_if())
                    else_body = Optional(nested^)
                else:
                    else_body = Optional(self.parse_block())
            res = Stmt.If(cond^, then_body^, else_body^, span)
        except e:
            self.exit_depth()
            raise e^
        self.exit_depth()
        return res^

    def parse_for(mut self) raises WgslError -> Stmt:
        var span = self.bump().span
        var has_paren = self.eat(TokenKind.LParen)
        var init: Optional[ArcPointer[Stmt]] = None
        if not self.at(TokenKind.Semi):
            init = Optional(ArcPointer(self.parse_simple_stmt()))
        _ = self.expect(TokenKind.Semi, "';'")
        var cond: Optional[Expr] = None
        if not self.at(TokenKind.Semi):
            cond = Optional(parse_expr(self))
        _ = self.expect(TokenKind.Semi, "';'")
        var update: Optional[ArcPointer[Stmt]] = None
        if not ((has_paren and self.at(TokenKind.RParen)) or (not has_paren and self.at(TokenKind.LBrace))):
            update = Optional(ArcPointer(self.parse_simple_stmt()))
        if has_paren:
            _ = self.expect(TokenKind.RParen, "')'")
        var body = self.parse_block()
        return Stmt.For(init^, cond^, update^, body^, span)

    def parse_loop(mut self) raises WgslError -> Stmt:
        var span = self.bump().span
        var prev_continuing = self.in_continuing
        self.in_continuing = False
        var body = List[Stmt]()
        var continuing: Optional[List[Stmt]] = None
        try:
            _ = self.expect(TokenKind.LBrace, "'{'")
            while not self.at(TokenKind.RBrace) and not self.at(TokenKind.Eof):
                if self.eat_kw("continuing"):
                    continuing = Optional(self.parse_continuing_block())
                    break
                if self.eat(TokenKind.Semi):
                    continue
                body.append(self.parse_stmt())
            _ = self.expect(TokenKind.RBrace, "'}'")
        except e:
            self.in_continuing = prev_continuing
            raise e^
        self.in_continuing = prev_continuing
        return Stmt.Loop(body^, continuing^, span)

    def parse_switch(mut self) raises WgslError -> Stmt:
        var span = self.bump().span
        var selector = parse_expr(self)
        _ = self.expect(TokenKind.LBrace, "'{'")
        var cases = List[SwitchCase]()
        while not self.at(TokenKind.RBrace) and not self.at(TokenKind.Eof):
            var selectors = List[Expr]()
            var is_default = False
            if self.eat_kw("case"):
                while True:
                    if self.at_kw("default"):
                        var dspan = self.bump().span
                        if is_default:
                            raise WgslError.at(
                                dspan, "switch statement has duplicate `default` clause"
                            )
                        is_default = True
                    else:
                        selectors.append(parse_expr(self))
                    if not self.eat(TokenKind.Comma):
                        break
                    if self.at(TokenKind.Colon) or self.at(TokenKind.LBrace):
                        break
                _ = self.eat(TokenKind.Colon)
            elif self.eat_kw("default"):
                is_default = True
                _ = self.eat(TokenKind.Colon)
            else:
                var tok = self.cur()
                raise WgslError.at(
                    tok.span, "expected 'case' or 'default', found '" + tok.text + "'"
                )
            var body = self.parse_block()
            cases.append(SwitchCase(selectors^, is_default, body^))
        _ = self.expect(TokenKind.RBrace, "'}'")
        return Stmt.Switch(selector^, cases^, span)

    def parse_simple_stmt(mut self) raises WgslError -> Stmt:
        if self.eat_kw("let"):
            var name_span = self.expect_ident()
            var ty: Optional[TypeExpr] = None
            if self.eat(TokenKind.Colon):
                ty = Optional(self.parse_type())
            _ = self.expect(TokenKind.Eq, "'='")
            var init = parse_expr(self)
            return Stmt.Let(name_span[0], ty^, init^, name_span[1])
        if self.eat_kw("const"):
            var name_span = self.expect_ident()
            var ty: Optional[TypeExpr] = None
            if self.eat(TokenKind.Colon):
                ty = Optional(self.parse_type())
            _ = self.expect(TokenKind.Eq, "'='")
            var init = parse_expr(self)
            return Stmt.Const(name_span[0], ty^, init^, name_span[1])
        if self.eat_kw("var"):
            if self.eat(TokenKind.Lt):
                var sp_span = self.expect_ident()
                if sp_span[0] != "function":
                    raise WgslError.at(
                        sp_span[1],
                        "local `var` may only use the `function` address space, found `"
                        + sp_span[0]
                        + "`",
                    )
                if self.at(TokenKind.Comma):
                    raise WgslError.at(
                        self.cur().span,
                        "local `var<function>` does not allow an access-mode qualifier",
                    )
                self.expect_gt()
            var name_span = self.expect_ident()
            var ty: Optional[TypeExpr] = None
            if self.eat(TokenKind.Colon):
                ty = Optional(self.parse_type())
            var init: Optional[Expr] = None
            if self.eat(TokenKind.Eq):
                init = Optional(parse_expr(self))
            return Stmt.Var(name_span[0], ty^, init^, name_span[1])
        if self.at_kw("_") and self.peek(1).kind == TokenKind.Eq:
            var span = self.bump().span
            _ = self.bump()
            var rhs = parse_expr(self)
            return Stmt.PhonyAssign(rhs^, span)

        var span = self.cur().span
        var lhs = parse_expr(self)
        if self.eat(TokenKind.PlusPlus):
            return Stmt.IncrDecr(lhs^, True, span)
        if self.eat(TokenKind.MinusMinus):
            return Stmt.IncrDecr(lhs^, False, span)
        var k = self.tokens[self.pos].kind
        var has_op = True
        var op = AssignOp.Assign
        if k == TokenKind.Eq:
            op = AssignOp.Assign
        elif k == TokenKind.PlusEq:
            op = AssignOp.Add
        elif k == TokenKind.MinusEq:
            op = AssignOp.Sub
        elif k == TokenKind.StarEq:
            op = AssignOp.Mul
        elif k == TokenKind.SlashEq:
            op = AssignOp.Div
        elif k == TokenKind.PercentEq:
            op = AssignOp.Mod
        elif k == TokenKind.AmpEq:
            op = AssignOp.BitAnd
        elif k == TokenKind.PipeEq:
            op = AssignOp.BitOr
        elif k == TokenKind.CaretEq:
            op = AssignOp.BitXor
        elif k == TokenKind.ShlEq:
            op = AssignOp.Shl
        elif k == TokenKind.ShrEq:
            op = AssignOp.Shr
        else:
            has_op = False
        if has_op:
            _ = self.bump()
            var rhs = parse_expr(self)
            return Stmt.Assign(lhs^, op, rhs^, span)
        return Stmt.ExprStmt(lhs^)
