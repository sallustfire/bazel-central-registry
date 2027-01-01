"""config_diff.py: compare a header that upstream's own build wrote with the module's Bazel render of
the same header, and fail on any difference that allowed_differences.json does not allow and explain.

usage: config_diff.py REF RENDER --header NAME --build configure|cmake --kind KIND --allow JSON
                      [--sources DIR ...] [--msvc-block]

REF is upstream's header (configure's or CMake's), RENDER the module's. NAME is the header's name in
the allow-list: config.h, netcdf_meta.h or netcdf_dispatch.h. KIND is the row's toolchain (gnu,
mingw-gcc, mingw, msvc), which allowances may be limited to.

Each line is a slot (a macro: "#define NAME VALUE", "/* #undef NAME */" or "#undef NAME") or text.

--build configure: both files come from the same template (config.h.in, netcdf_meta.h.in,
  netcdf_dispatch.h.in), so they are compared line for line. A slot must have the same state and
  value on both sides; a text line must be the same. configure's own first line ("config.h.
  Generated from config.h.in by configure.") is dropped where the allow-list names it, and
  trailing spaces count only where the allow-list does not let them go for that header.
--build cmake: CMake writes config.h from config.h.cmake.in, a different template, and the module
  renders config.h.in. So config.h is compared by what a source sees after including it: each file
  is read as the preprocessor reads it (#if, #ifdef, #ifndef, #elif, #else, #endif, over the
  header's own macros and the few compiler macros the templates test, PREDEFINED below; the
  _MSC_VER block is left out, see --msvc-block), and the macros defined at its end are compared by
  name. A name with no slot in one template is undefined there; a value that names another macro
  of the same file is replaced by that macro's value; a define with no value equals a define of 1
  (CMake's "#cmakedefine X" and autoheader's "#define X 1" spell the same answer, and the sources
  test such names with #ifdef). netcdf_meta.h and netcdf_dispatch.h come from the same template
  under both build systems and are compared line for line, as for configure.
--msvc-block (cmake, config.h): CMake's template opens with an "#ifdef _MSC_VER" block that the
  module copies in for Microsoft's compiler; the two blocks are compared line for line. Without
  it, CMake's block is set aside (it is dead code off MSVC) and the render must have none.

A difference is allowed by, in this order:
- (cmake, config.h) an entry of the allow-list's "fallbacks": a group of names that the sources read
  as one value, taking the first that is defined (libsrc/ncx.m4: SIZEOF_UCHAR, else
  SIZEOF_UNSIGNED_CHAR), where that value is the same on both sides;
- an entry of the allow-list's "slots" that names the header, the build, the kind and the macro,
  and whose "ref" and "render" match the two sides ("defined", "undefined", "any", or "=VALUE");
- the "unread" rule, where the allow-list enables it for the build: no file of the --sources
  folders (the release's C sources, headers and m4 files, and HDF5's installed headers, which read
  macros such as H5_USE_16_API) names the macro as a word, so no compile can see the difference.
  Templates (config.h.in, config.h.cmake.in, *.cmake.in), any config.h, and autoconf's and
  libtool's own macro files (aclocal.m4, acinclude.m4, m4/*.m4) are not sources; the m4 files that
  generate C (libsrc/*.m4 and the like) are. A reserved name, one that starts with an underscore
  (_FILE_OFFSET_BITS, __CHAR_UNSIGNED__), is read by the compiler's and the C library's headers,
  so the rule never allows it.
Each allowed difference is printed with its reason. Last line: "<header> (<build>, <kind>): OK, ..."
or "...: FAIL, ...". Exit 0 when every difference is allowed, 1 when one is not, 2 on a usage or
read error.
"""
import argparse
import difflib
import json
import os
import re
import sys

DEFINE = re.compile(r"^\s*#\s*define\s+([A-Za-z_]\w*)(\([^)]*\))?(?:\s+(.*?))?\s*$")
UNDEF_COMMENT = re.compile(r"^\s*/\*\s*#\s*undef\s+([A-Za-z_]\w*)\s*\*/\s*$")
UNDEF = re.compile(r"^\s*#\s*undef\s+([A-Za-z_]\w*)\s*$")
TRAILING_COMMENT = re.compile(r"\s*/\*.*?\*/\s*$")
IDENT = re.compile(r"^[A-Za-z_]\w*$")
SOURCE_EXT = (".c", ".h", ".m4", ".y", ".l", ".cpp", ".cc", ".hh", ".hpp", ".inc")
NOT_SOURCES = ("config.h.in", "config.h.cmake.in", "config.h", "aclocal.m4", "acinclude.m4")


class Slot:
    __slots__ = ("name", "defined", "value", "line", "text")

    def __init__(self, name, defined, value, line, text):
        self.name, self.defined, self.value, self.line, self.text = name, defined, value, line, text

    def shown(self):
        return ("#define %s %s" % (self.name, self.value)).rstrip() if self.defined else "undefined"


def norm_value(v):
    v = TRAILING_COMMENT.sub("", v or "")
    return " ".join(v.split())


def parse_line(text, n):
    m = DEFINE.match(text)
    if m:
        name = m.group(1) + (m.group(2) or "")
        return Slot(name, True, norm_value(m.group(3)), n, text)
    m = UNDEF_COMMENT.match(text) or UNDEF.match(text)
    if m:
        return Slot(m.group(1), False, None, n, text)
    return None


def read_lines(path):
    with open(path, "rb") as f:
        text = f.read().decode("utf-8", "surrogateescape").replace("\r\n", "\n")
    lines = text.split("\n")
    return lines[:-1] if text.endswith("\n") else lines


def msvc_block(lines):
    """(start, end) of the first "#ifdef _MSC_VER" block, end inclusive, or None."""
    start = None
    depth = 0
    for i, l in enumerate(lines):
        s = l.strip()
        if start is None:
            if re.match(r"^#\s*ifdef\s+_MSC_VER\b", s):
                start, depth = i, 1
            continue
        if re.match(r"^#\s*if", s):
            depth += 1
        elif re.match(r"^#\s*endif", s):
            depth -= 1
            if depth == 0:
                return start, i
    return None


class Sources:
    """Which macro names any source file names as a word."""

    def __init__(self, dirs):
        self.dirs = [d for d in dirs if d]
        self.text = []
        self.files = 0
        for d in self.dirs:
            if not os.path.isdir(d):
                raise OSError("no folder %s" % d)
            for root, _, files in os.walk(d):
                for f in files:
                    if f in NOT_SOURCES or f.endswith(".cmake.in") or not f.endswith(SOURCE_EXT):
                        continue
                    # autoconf's and libtool's own macros (m4/*.m4) are not C generators.
                    if f.endswith(".m4") and os.path.basename(root) == "m4":
                        continue
                    p = os.path.join(root, f)
                    with open(p, "rb") as fh:
                        self.text.append((p, fh.read().decode("utf-8", "replace")))
                    self.files += 1
        self.cache = {}

    def reader(self, name):
        """The first source file that names NAME (a function-like name: its bare name), or None."""
        bare = name.split("(")[0]
        if bare not in self.cache:
            rx = re.compile(r"(?<![A-Za-z0-9_])%s(?![A-Za-z0-9_])" % re.escape(bare))
            self.cache[bare] = next((p for p, t in self.text if rx.search(t)), None)
        return self.cache[bare]


def match_side(want, slot):
    if want in (None, "any"):
        return True
    defined = slot is not None and slot.defined
    if want == "defined":
        return defined
    if want == "undefined":
        return not defined
    if want.startswith("="):
        return defined and slot.value == norm_value(want[1:])
    raise ValueError("allow-list: unknown side %r" % want)


class Allow:
    def __init__(self, path, header, build, kind, sources):
        with open(path, encoding="utf-8") as f:
            self.data = json.load(f)
        self.header, self.build, self.kind, self.sources = header, build, kind, sources
        self.used = set()

    def applies(self, e):
        return (self.header in e.get("headers", [self.header]) and self.build in e.get("builds", [self.build])
                and self.kind in e.get("kinds", [self.kind]))

    def first_line(self):
        e = self.data.get("first_line", {})
        if self.build in e.get("builds", []) and self.header in e.get("lines", {}):
            return e["lines"][self.header], e.get("why", "")
        return None

    def trailing_spaces(self):
        e = self.data.get("trailing_spaces", {})
        if self.header in e.get("headers", []) and self.build in e.get("builds", []):
            return e.get("why", "")
        return None

    def block_line(self, ref_text, render_text):
        for i, e in enumerate(self.data.get("msvc_block_lines", [])):
            if self.kind in e.get("kinds", []) and e.get("cmake") == ref_text and e.get("render") == render_text:
                self.used.add(("msvc_block_lines", i))
                return e.get("why", "")
        return None

    def slot(self, name, ref, render, tables=None):
        shown = lambda x: x.shown() if x else "undefined"  # noqa: E731
        if tables:
            for i, e in enumerate(self.data.get("fallbacks", [])):
                group = e.get("names", [])
                if name not in group or self.build not in e.get("builds", []):
                    continue
                eff = [next((t[g].value for g in group if g in t), None) for t in tables]
                if eff[0] is not None and eff[0] == eff[1]:
                    self.used.add(("fallbacks", i))
                    return "allowed %s: upstream %s, module %s (as %s, %s on both sides: %s)" % (
                        name, shown(ref), shown(render), " or ".join(group), eff[0], e["why"])
        for i, e in enumerate(self.data.get("slots", [])):
            if not self.applies(e) or name not in e.get("names", []):
                continue
            if match_side(e.get("ref"), ref) and match_side(e.get("render"), render):
                self.used.add(("slots", i))
                return "allowed %s: upstream %s, module %s (%s)" % (name, shown(ref), shown(render), e["why"])
        u = self.data.get("unread", {})
        # A reserved name (one that starts with an underscore) is the compiler's and the C library's:
        # their headers read it (_FILE_OFFSET_BITS, __CHAR_UNSIGNED__), so it is never unread.
        if (self.sources is not None and self.build in u.get("builds", []) and self.header in u.get("headers", [])
                and not name.startswith("_")):
            who = self.sources.reader(name)
            if who is None:
                self.used.add(("unread", 0))
                return "allowed %s: upstream %s, module %s (unread: no file of %d sources names it)" % (
                    name, shown(ref), shown(render), self.sources.files)
        return None

    def unused(self):
        out = []
        if ("unread", 0) in self.used:
            out.append("why unread is allowed: %s" % self.data.get("unread", {}).get("why", ""))
        for i, e in enumerate(self.data.get("slots", [])):
            if self.applies(e) and ("slots", i) not in self.used:
                out.append("allowance unused: slots %s (%s)" % (", ".join(e.get("names", [])), e.get("why", "")[:120]))
        for i, e in enumerate(self.data.get("fallbacks", [])):
            if self.build in e.get("builds", []) and self.header == "config.h" and ("fallbacks", i) not in self.used:
                out.append("allowance unused: fallbacks %s" % " or ".join(e.get("names", [])))
        for i, e in enumerate(self.data.get("msvc_block_lines", [])):
            if self.build == "cmake" and self.kind in e.get("kinds", []) and ("msvc_block_lines", i) not in self.used:
                out.append("allowance unused: msvc_block_lines %r" % e.get("cmake"))
        return out


def compare_lines(ref, render, allow, report, start_ref=1, start_render=1):
    """Line for line, for two files of one template. Returns (differences, compared slots)."""
    bad = 0
    slots = 0
    ws_why = allow.trailing_spaces()

    def key(l):
        s = parse_line(l, 0)
        return ("S", s.name) if s else ("T", l.rstrip() if ws_why is not None else l)

    rk, nk = [key(l) for l in ref], [key(l) for l in render]
    sm = difflib.SequenceMatcher(None, rk, nk, autojunk=False)
    for op, a0, a1, b0, b1 in sm.get_opcodes():
        if op == "equal":
            for i, j in zip(range(a0, a1), range(b0, b1)):
                rs, ns = parse_line(ref[i], start_ref + i), parse_line(render[j], start_render + j)
                if rs is None:
                    if ref[i] != render[j]:
                        report.append("allowed trailing spaces, line %d/%d (%s)" % (start_ref + i, start_render + j, ws_why))
                    continue
                slots += 1
                if rs.defined == ns.defined and rs.value == ns.value:
                    continue
                why = allow.slot(rs.name, rs, ns)
                if why:
                    report.append(why)
                else:
                    bad += 1
                    report.append("DIFFERS %s (line %d/%d): upstream %s, module %s" % (
                        rs.name, start_ref + i, start_render + j, rs.shown(), ns.shown()))
            continue
        # Lines on one side only, or replaced: a slot there is compared with no slot on the other.
        rs_list = [(i, parse_line(ref[i], start_ref + i)) for i in range(a0, a1)]
        ns_list = [(j, parse_line(render[j], start_render + j)) for j in range(b0, b1)]
        for i, s in rs_list:
            if s is not None:
                why = allow.slot(s.name, s, None)
                if why:
                    report.append(why)
                    continue
            bad += 1
            report.append("DIFFERS line %d of upstream's, not in the module's: %r" % (start_ref + i, ref[i]))
        for j, s in ns_list:
            if s is not None:
                why = allow.slot(s.name, None, s)
                if why:
                    report.append(why)
                    continue
            bad += 1
            report.append("DIFFERS line %d of the module's, not in upstream's: %r" % (start_render + j, render[j]))
    return bad, slots


# What the compiler itself defines, for the template conditions that name it: only these names
# appear in config.h.in's and config.h.cmake.in's conditions (with the headers' own macros).
PREDEFINED = {
    "msvc": {"_MSC_VER": "1900", "_WIN32": "1"},
    "mingw": {"__clang__": "1", "_WIN32": "1", "__GNUC__": "4"},
    "mingw-gcc": {"_WIN32": "1", "__GNUC__": "13"},
    "gnu": {"__GNUC__": "13"},
}
COND_TOKEN = re.compile(r"\s*(defined|[A-Za-z_]\w*|\d+|&&|\|\||>=|<=|==|!=|[()!<>])")


def cond_value(expr, macros, where):
    """A #if expression, over defined/!/&&/||/comparisons/parentheses and integer macros."""
    toks, pos = [], 0
    expr = TRAILING_COMMENT.sub("", expr).strip()
    while pos < len(expr):
        m = COND_TOKEN.match(expr, pos)
        if not m:
            raise ValueError("%s: can't read the condition %r" % (where, expr))
        toks.append(m.group(1))
        pos = m.end()
    out, i = [], 0
    while i < len(toks):
        t = toks[i]
        if t == "defined":
            if i + 1 < len(toks) and toks[i + 1] == "(":
                name, i = toks[i + 2], i + 4
            else:
                name, i = toks[i + 1], i + 2
            out.append("1" if name in macros else "0")
            continue
        if re.match(r"^[A-Za-z_]", t):
            v = macros.get(t, "0") or "1"
            if not re.match(r"^\d+[LlUu]*$", v):
                raise ValueError("%s: %s=%r in %r is not a number" % (where, t, v, expr))
            out.append(v.rstrip("LlUu"))
        else:
            out.append({"&&": " and ", "||": " or ", "!": " not "}.get(t, t))
        i += 1
    try:
        return bool(eval("".join(out), {"__builtins__": {}}, {}))
    except Exception as e:  # noqa: BLE001 - a template condition this reader doesn't know
        raise ValueError("%s: can't evaluate %r: %s" % (where, expr, e))


def evaluate(lines, numbers, kind, where):
    """The macros a source sees after including the header, as the preprocessor reads it: each
    #define and #undef in a branch that is taken, in order, over the compiler's own PREDEFINED
    names. Returns (name -> Slot of the define in force, names with a slot anywhere)."""
    pre = dict(PREDEFINED.get(kind, {}))
    macros = dict(pre)
    where_def = {}
    slots = set()
    stack = []  # (active, taken)
    active = True
    for n, l in zip(numbers, lines):
        s = l.strip()
        m = re.match(r"^#\s*(ifdef|ifndef|if|elif|else|endif)\b\s*(.*)$", s)
        if m:
            d, rest = m.group(1), m.group(2)
            here = "%s line %d" % (where, n)
            if d in ("ifdef", "ifndef", "if"):
                if d == "if":
                    c = cond_value(rest, macros, here) if active else False
                else:
                    name = TRAILING_COMMENT.sub("", rest).split()[0]
                    c = (name in macros) == (d == "ifdef")
                stack.append((active, active and c))
                active = active and c
            elif d == "elif":
                if not stack:
                    raise ValueError("%s: #elif without #if" % here)
                outer, taken = stack[-1]
                c = outer and not taken and cond_value(rest, macros, here)
                stack[-1] = (outer, taken or c)
                active = c
            elif d == "else":
                if not stack:
                    raise ValueError("%s: #else without #if" % here)
                outer, taken = stack[-1]
                active = outer and not taken
                stack[-1] = (outer, True)
            else:
                if not stack:
                    raise ValueError("%s: #endif without #if" % here)
                active = stack.pop()[0]
            continue
        sl = parse_line(l, n)
        if sl is None:
            continue
        slots.add(sl.name)
        if not active:
            continue
        if sl.defined:
            macros[sl.name] = sl.value
            where_def[sl.name] = sl
        elif not UNDEF_COMMENT.match(l):
            macros.pop(sl.name, None)
            where_def.pop(sl.name, None)
    if stack:
        raise ValueError("%s: %d #if without #endif" % (where, len(stack)))
    return where_def, slots


def resolve(t):
    """Values that name another defined macro of the same file take that macro's value; a define
    with no value counts as 1."""
    for s in t.values():
        v, seen = s.value, set()
        while IDENT.match(v or "") and v in t and v not in seen:
            seen.add(v)
            v = t[v].value
        s.value = v if v != "" else "1"


def compare_cmake_config(ref, render, allow, report, msvc):
    bad = 0
    rb, nb = msvc_block(ref), msvc_block(render)
    if msvc:
        if rb is None:
            report.append("DIFFERS: CMake's config.h has no _MSC_VER block")
            return 1, 0
        if nb is None:
            report.append("DIFFERS: the module's config.h has no _MSC_VER block (expected for Microsoft's compiler)")
            return 1, 0
        rblk, nblk = ref[rb[0]:rb[1] + 1], render[nb[0]:nb[1] + 1]
        sm = difflib.SequenceMatcher(None, [l.rstrip() for l in rblk], [l.rstrip() for l in nblk], autojunk=False)
        same = 0
        for op, a0, a1, b0, b1 in sm.get_opcodes():
            if op == "equal":
                same += a1 - a0
                continue
            pairs = list(zip(range(a0, a1), range(b0, b1))) if op == "replace" and a1 - a0 == b1 - b0 else []
            if pairs:
                for i, j in pairs:
                    why = allow.block_line(rblk[i].rstrip(), nblk[j].rstrip())
                    if why:
                        report.append("allowed _MSC_VER block line %d/%d: CMake %r, module %r (%s)" % (
                            rb[0] + 1 + i, nb[0] + 1 + j, rblk[i], nblk[j], why))
                    else:
                        bad += 1
                        report.append("DIFFERS _MSC_VER block line %d/%d: CMake %r, module %r" % (
                            rb[0] + 1 + i, nb[0] + 1 + j, rblk[i], nblk[j]))
            else:
                for i in range(a0, a1):
                    bad += 1
                    report.append("DIFFERS _MSC_VER block line %d of CMake's, not in the module's: %r" % (rb[0] + 1 + i, rblk[i]))
                for j in range(b0, b1):
                    bad += 1
                    report.append("DIFFERS _MSC_VER block line %d of the module's, not in CMake's: %r" % (nb[0] + 1 + j, nblk[j]))
        report.append("_MSC_VER block: %d of CMake's %d lines and the module's %d lines the same" % (same, len(rblk), len(nblk)))
    else:
        if nb is not None:
            bad += 1
            report.append("DIFFERS: the module's config.h has a _MSC_VER block, and this row is not Microsoft's compiler")
        report.append("_MSC_VER block: CMake's set aside (not Microsoft's compiler)")
    rnums = [i + 1 for i in range(len(ref)) if rb is None or not rb[0] <= i <= rb[1]]
    nnums = [i + 1 for i in range(len(render)) if nb is None or not nb[0] <= i <= nb[1]]
    rt, rslots = evaluate([ref[i - 1] for i in rnums], rnums, allow.kind, "CMake's config.h")
    nt, nslots = evaluate([render[i - 1] for i in nnums], nnums, allow.kind, "the module's config.h")
    resolve(rt)
    resolve(nt)
    compared = 0
    for name in sorted(set(rt) | set(nt)):
        r, n = rt.get(name), nt.get(name)
        compared += 1
        if r and n and r.value == n.value:
            continue
        why = allow.slot(name, r, n, (rt, nt))
        if why:
            report.append(why)
            continue
        bad += 1

        def side(x, slots):
            if x:
                return "%s (line %d)" % (x.shown(), x.line)
            return "undefined" if name in slots else "undefined (no slot in its template)"
        report.append("DIFFERS %s: CMake %s, module %s" % (name, side(r, rslots), side(n, nslots)))
    return bad, compared


def main(argv):
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("ref")
    p.add_argument("render")
    p.add_argument("--header", required=True, choices=["config.h", "netcdf_meta.h", "netcdf_dispatch.h"])
    p.add_argument("--build", required=True, choices=["configure", "cmake"])
    p.add_argument("--kind", required=True)
    p.add_argument("--allow", required=True)
    p.add_argument("--sources", nargs="*", default=None)
    p.add_argument("--msvc-block", action="store_true")
    a = p.parse_args(argv)
    try:
        ref, render = read_lines(a.ref), read_lines(a.render)
        sources = Sources(a.sources) if a.sources else None
        allow = Allow(a.allow, a.header, a.build, a.kind, sources)
    except (OSError, ValueError) as e:
        print("config_diff: ERROR, %s" % e)
        return 2
    if not ref or not render:
        print("config_diff: ERROR, an empty file (%s: %d lines, %s: %d lines)" % (a.ref, len(ref), a.render, len(render)))
        return 2
    report = []
    try:
        if a.build == "cmake" and a.header == "config.h":
            bad, compared = compare_cmake_config(ref, render, allow, report, a.msvc_block)
            how = "slots compared by name"
        else:
            start = 1
            fl = allow.first_line()
            if fl and ref and ref[0] == fl[0]:
                report.append("allowed line 1 of upstream's: %r (%s)" % (ref[0], fl[1]))
                ref, start = ref[1:], 2
            bad, compared = compare_lines(ref, render, allow, report, start_ref=start)
            how = "slots compared line for line"
    except ValueError as e:
        print("config_diff: ERROR, %s" % e)
        return 2
    report += allow.unused()
    for l in report:
        print(l)
    nallowed = sum(1 for l in report if l.startswith("allowed"))
    head = "%s (%s, %s): " % (a.header, a.build, a.kind)
    if bad:
        print(head + "FAIL, %d differences not allowed, %d allowed, %d %s" % (bad, nallowed, compared, how))
        return 1
    print(head + "OK, %d allowed, %d %s" % (nallowed, compared, how))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
