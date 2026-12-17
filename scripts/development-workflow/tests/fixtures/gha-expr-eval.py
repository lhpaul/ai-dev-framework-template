#!/usr/bin/env python3
"""Evaluate a GitHub Actions expression against a JSON context.

Usage: gha-expr-eval.py EXPR CONTEXT_JSON   -> prints the value as JSON

Covers the subset the shipped workflows use for event gating: literals,
property paths (missing -> null), ! && || == != with parentheses, and the
functions contains() and fromJSON(). Semantics follow the Actions docs:
&& and || return an operand rather than a boolean, null/false/0/'' are falsy,
and string comparison is case-insensitive. EXPR may be wrapped in ${{ }}.

Workflow tests use it so a gate is asserted by evaluating it across events,
not by grepping its text: a rewrite that keeps the words but changes the
logic still fails.
"""

import json
import re
import sys

TOKEN = re.compile(
    r"\s*(?:(?P<str>'(?:[^']|'')*')|(?P<num>-?\d+(?:\.\d+)?)"
    r"|(?P<op>&&|\|\||==|!=|<=|>=|[!()<>,\[\]])"
    r"|(?P<id>[A-Za-z_][A-Za-z0-9_-]*(?:\.[A-Za-z_*][A-Za-z0-9_-]*)*))"
)


def tokenize(text):
    pos, out = 0, []
    text = text.strip()
    while pos < len(text):
        m = TOKEN.match(text, pos)
        if not m or m.end() == pos:
            raise ValueError("unrecognized token at %r" % text[pos:pos + 30])
        pos = m.end()
        kind = m.lastgroup
        val = m.group(kind)
        if kind == "str":
            val = val[1:-1].replace("''", "'")
        elif kind == "num":
            val = float(val)
        out.append((kind, val))
    return out


def truthy(v):
    return not (v is None or v is False or v == 0 or v == "")


def eq(a, b):
    if isinstance(a, str) and isinstance(b, str):
        return a.casefold() == b.casefold()
    return a == b


class Parser:
    def __init__(self, tokens, ctx):
        self.t, self.i, self.ctx = tokens, 0, ctx

    def peek(self):
        return self.t[self.i] if self.i < len(self.t) else (None, None)

    def take(self, val=None):
        kind, v = self.peek()
        if kind is None or (val is not None and v != val):
            raise ValueError("expected %r, got %r" % (val, v))
        self.i += 1
        return kind, v

    def parse(self):
        v = self.or_()
        if self.i != len(self.t):
            raise ValueError("trailing token %r" % (self.peek(),))
        return v

    def or_(self):
        v = self.and_()
        while self.peek() == ("op", "||"):
            self.take()
            r = self.and_()
            v = v if truthy(v) else r
        return v

    def and_(self):
        v = self.cmp()
        while self.peek() == ("op", "&&"):
            self.take()
            r = self.cmp()
            v = r if truthy(v) else v
        return v

    def cmp(self):
        v = self.unary()
        if self.peek() in (("op", "=="), ("op", "!=")):
            _, op = self.take()
            r = self.unary()
            v = eq(v, r) if op == "==" else not eq(v, r)
        return v

    def unary(self):
        if self.peek() == ("op", "!"):
            self.take()
            return not truthy(self.unary())
        return self.primary()

    def primary(self):
        kind, v = self.take()
        if (kind, v) == ("op", "("):
            r = self.or_()
            self.take(")")
            return r
        if kind in ("str", "num"):
            return v
        if kind != "id":
            raise ValueError("unexpected %r" % v)
        if v in ("true", "false", "null"):
            return {"true": True, "false": False, "null": None}[v]
        if self.peek() == ("op", "("):
            self.take()
            args = []
            if self.peek() != ("op", ")"):
                args.append(self.or_())
                while self.peek() == ("op", ","):
                    self.take()
                    args.append(self.or_())
            self.take(")")
            return self.call(v, args)
        node = self.ctx
        for part in v.split("."):
            node = node.get(part) if isinstance(node, dict) else None
        return node

    @staticmethod
    def call(name, args):
        if name == "fromJSON":
            return json.loads(args[0])
        if name == "contains":
            hay, needle = args
            if isinstance(hay, list):
                return any(eq(x, needle) for x in hay)
            return str(needle).casefold() in str(hay or "").casefold()
        raise ValueError("unsupported function %s" % name)


def evaluate(expr, ctx):
    text = expr.strip()
    if text.startswith("${{") and text.endswith("}}"):
        text = text[3:-2]
    return Parser(tokenize(text), ctx).parse()


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: gha-expr-eval.py EXPR CONTEXT_JSON")
    print(json.dumps(evaluate(sys.argv[1], json.loads(sys.argv[2]))))
