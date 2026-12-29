// Golden reference: runs upstream guard/{lex,expr,parse}.rs over the snippets in cases.txt (one
// Rust snippet per line) and prints the type classification and item parse results per case.
// The Mojo port (guard_expr_golden.mojo) prints the same lines. Build: see run.sh, which places
// the three upstream files (symlinks) under guard/ next to this main.rs.
#![allow(dead_code, unused_imports)]

mod guard {
    #[derive(Debug)]
    pub struct GuardError(String);

    impl GuardError {
        pub(crate) fn new(message: impl Into<String>) -> Self {
            Self(message.into())
        }
    }

    impl std::fmt::Display for GuardError {
        fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
            f.write_str(&self.0)
        }
    }

    #[path = "lex.rs"]
    pub mod lex;
    #[path = "expr.rs"]
    pub mod expr;
    #[path = "parse.rs"]
    pub mod parse;
}

use guard::expr::{is_const_generic_scalar, is_forbidden_const_type, is_pure_const_expr, is_value_type, scrub_constructor_expr};
use guard::lex::{lex, render_tokens};
use guard::parse::{Attr, Item, inert, parse_items_block};

fn describe_attrs(attrs: &[Attr<'_>], depth: usize) {
    let ind = "  ".repeat(depth);
    println!("{ind}attrs {} inert={}", attrs.len(), inert(attrs));
}

fn describe(item: &Item<'_>, depth: usize) {
    let ind = "  ".repeat(depth);
    match item {
        Item::Mod { attrs, header, body, .. } => {
            println!("{ind}mod header=[{}] body={}", render_tokens(header), body.is_some());
            describe_attrs(attrs, depth + 1);
            if let Some((battrs, items)) = body {
                describe_attrs(battrs, depth + 1);
                for m in items {
                    describe(m, depth + 1);
                }
            }
        }
        Item::Use { attrs, tree, .. } => {
            println!("{ind}use tree=[{}]", render_tokens(tree));
            describe_attrs(attrs, depth + 1);
        }
        Item::Fn(f) => {
            println!(
                "{ind}fn ident={} const={} header=[{}] sig=[{}] body=[{}]",
                f.ident,
                f.is_const,
                render_tokens(f.header),
                render_tokens(f.sig_tokens),
                render_tokens(f.body)
            );
            describe_attrs(&f.attrs, depth + 1);
        }
        Item::Impl(i) => {
            println!(
                "{ind}impl has_trait={} header=[{}] members={}",
                i.has_trait,
                render_tokens(i.header),
                i.members.len()
            );
            describe_attrs(&i.attrs, depth + 1);
            describe_attrs(&i.inner_attrs, depth + 1);
            for m in &i.members {
                describe(m, depth + 1);
            }
        }
        Item::Const(c) => {
            let scrub = match scrub_constructor_expr(c.expr) {
                Some(v) => format!("[{}]", render_tokens(&v)),
                None => "none".to_string(),
            };
            println!(
                "{ind}const ident={} vis={} generics={} gen=[{}] ty=[{}] value_type={} forbidden={} scalar={} expr=[{}] pure={} scrub={}",
                c.ident,
                c.is_visible,
                c.has_generics,
                render_tokens(c.generics),
                render_tokens(c.ty),
                is_value_type(c.ty),
                is_forbidden_const_type(c.ty),
                is_const_generic_scalar(c.ty),
                render_tokens(c.expr),
                is_pure_const_expr(c.expr, false),
                scrub
            );
            describe_attrs(&c.attrs, depth + 1);
        }
        Item::Other(raw) => println!("{ind}other [{}]", render_tokens(raw)),
    }
}

fn main() {
    let path = std::env::args().nth(1).expect("cases file");
    let text = std::fs::read_to_string(&path).expect("read cases file");
    for (n, line) in text.lines().enumerate() {
        println!("case {n}");
        match lex(line) {
            Err(e) => println!("lex-err {e}"),
            Ok(toks) => match parse_items_block(&toks) {
                Err(e) => println!("parse-err {e}"),
                Ok((attrs, items)) => {
                    describe_attrs(&attrs, 0);
                    println!("items {}", items.len());
                    for it in &items {
                        describe(it, 1);
                    }
                }
            },
        }
    }
}
