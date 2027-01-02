#!/usr/bin/env python3
"""The numbers the review rubric (docs/review-rubric.md) is scored on, read from the sources: run it before a review
and paste its output into the review. `scripts/metrics.py` (from anywhere)."""
import os
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
os.chdir(ROOT)


def swift_files(*dirs):
    return [p for d in dirs for p in Path(d).rglob("*.swift")]


def lines(p):
    return p.read_text(encoding="utf-8", errors="replace").split("\n")


def code_lines(p):
    """Lines that aren't comments (a line starting with // or ///); blank ones too are left out."""
    return [l for l in lines(p) if l.strip() and not l.strip().startswith("//")]


def swift_code(p):
    """Each line's Swift, strings' contents and comments taken out: what a statement count or a name count reads.
    Multi-line string literals (\"\"\") are skipped whole."""
    out, in_block = [], False
    for l in lines(p):
        if in_block:
            if '"""' in l:
                in_block = False
            continue
        if l.count('"""') == 1:
            in_block = True
            l = l.split('"""')[0]
        l = re.sub(r'#"(?:[^"]|"(?!#))*"#', '""', l)       # raw strings
        l = re.sub(r'"(?:[^"\\]|\\.)*"', '""', l)        # strings
        l = l.split("//")[0]
        if l.strip():
            out.append(l)
    return out


def one_letter_names(code):
    """Names of one letter that a reader carries past their line: a constant or variable, a function's parameter, a
    closure's parameter when the closure runs on past the line, a loop's when its body does. A one-line closure's
    (`{ s in s.id }`) or loop's (`for s in all { use(s) }`) isn't counted: its whole life is in view."""
    n = 0
    for l in code:
        n += len(re.findall(r"\b(?:let|var)\s+[a-z]\b(?!\w)", l))
        for f in re.finditer(r"\bfor\s+(?:case\s+let\s+)?\(?\s*([a-z])\s*(?:,\s*([a-z])\s*)?\)?\s+in\b", l):
            rest = l[f.end():]
            if "{" not in rest or rest.count("}") < rest.count("{"):
                n += sum(1 for name in f.groups() if name)
        for c in re.finditer(r"\{\s*\[?[a-z](?:,\s*[a-z])*\]?\s+in\b", l):
            rest = l[c.end():]
            if rest.count("}") <= rest.count("{"):
                n += 1
    return n + sum(len(name) == 1 and name.islower() for name in parameter_names("\n".join(code)))


def parameter_names(code):
    """The names a `func`, `init` or `subscript` declares for its parameters (`of r: Repo` → r), over as many lines as
    its list runs: an argument label at a call (`NSPoint(x: 0)`) names nothing. A function whose body ends on the line
    its parameters do (`func id(_ s: Session) -> String { s.id }`) isn't counted, as a one-line closure isn't."""
    names = []
    for m in re.finditer(r"\b(?:func\s+[^\s(<]+(?:<[^>]*>)?|init[?!]?|subscript)\s*\(", code):
        depth, part, at, count = 1, "", m.end(), len(names)
        while at < len(code) and depth:
            ch = code[at]
            if not (ch == ">" and code[at - 1] == "-"):   # a closure type's `->` closes nothing
                depth += {"(": 1, "[": 1, "<": 1, ")": -1, "]": -1, ">": -1}.get(ch, 0)
            if depth == 1 and ch == "," or depth == 0:
                names.append(part)
                part = ""
            elif depth >= 1:
                part += ch
            at += 1
        rest = code[at:code.find("\n", at) if "\n" in code[at:] else len(code)]
        if "{" in rest and rest.count("}") >= rest.count("{"):
            del names[count:]
    found = []
    for p in names:
        head = p.split(":")[0].split()
        if ":" in p and head:
            found.append(head[-1])
    return found


def count_loc(*dirs):
    return sum(len(code_lines(p)) for p in swift_files(*dirs))


def grep_count(pattern, files):
    r = re.compile(pattern)
    return sum(len(r.findall("\n".join(code_lines(p)))) for p in files)


def builtin_modules():
    return sorted(p.name for p in Path("Sources/Builtins").iterdir() if p.is_dir())


def tested_builtins():
    """A built-in has tests when a test that imports it names a type only it declares (its `…Builtin` aside): an import
    alone tests nothing, and a nested name another module has too (`Line`, `Kind`) isn't its."""
    declared = re.compile(r"^\s*(?:@\w+\s+)*(?:(?:private|fileprivate|package|public|final)\s+)*"
                          r"(?:class|struct|enum|actor|protocol)\s+([A-Z]\w*)", re.M)
    owners = {}
    for p in swift_files("Sources"):
        for t in set(declared.findall(p.read_text(errors="replace"))):
            owners.setdefault(t, set()).add(p.parts[1] if p.parts[1] != "Builtins" else "Builtins/" + p.parts[2])

    def types(m):
        return {t for t, o in owners.items() if o == {"Builtins/" + m} and not t.endswith("Builtin")}

    def tests(m):
        importing = [p for p in swift_files("Tests") if re.search(rf"^\s*(@testable )?import Builtin{m}$", p.read_text(errors="replace"), re.M)]
        return "\n".join(l for p in importing for l in lines(p) if not re.match(r"\s*(@testable )?import ", l))
    return {m: any(re.search(rf"\b{t}\b", tests(m)) for t in types(m)) for m in builtin_modules()}


def keeps_sessions(code):
    """The types whose stored properties hold all of `Sessions`, as DaemonShapeTests' `keepsSessions` finds them."""
    found = set()
    for t in re.finditer(r"(?:struct|class|actor) (\w+)\b[^{\n]*\{", code):
        depth, end = 1, t.end()
        while depth and end < len(code):
            depth += {"{": 1, "}": -1}.get(code[end], 0)
            end += 1
        keeps = any(re.fullmatch(r"    (?:(?:private|weak|unowned) )*(?:let|var) [^=(]*\b\w+: Sessions\b(?![.?\w])[^=]*", line)
                    for line in code[t.end():end].split("\n"))
        if keeps and t.group(1) != "Sessions":
            found.add(t.group(1))
    return found


def main():
    sources = swift_files("Sources")
    kelpkit, builtins = count_loc("Sources/KelpKit", "Sources/KelpWindow"), count_loc("Sources/Builtins")
    # As ArchitectureTests counts it: what a type of the window's alone (`@_spi(Window)`) holds, no built-in can reach.
    shell = ["\n".join(code_lines(p)) for p in swift_files("Sources/KelpKit")]
    spi = r"(?:@\w+ )*@_spi\(Window\) (?:public|open) (?:final |indirect )?(?:class|struct|enum|protocol) (\w+)"
    hidden = "|".join(set(re.findall(rf"(?m)^ *{spi}", "\n".join(shell))))
    opens = rf"(?:(?:@\w+ )*@_spi\(Window\) (?:public|open) [^\n]*|extension (?:{hidden})\b[^\n]*)"
    bodies = re.compile(r"(?m)^( *)" + opens + r"\{\n(?:(?!\1\}).*\n)*?\1\}")
    package = sum(len(re.findall(r"\bpackage\s+(?:(?:internal|private|fileprivate)\(set\)|(?:static|final|override|lazy|nonisolated|convenience|required|mutating|nonmutating|weak|unowned|dynamic|indirect|func|var|let|class|struct|enum|protocol|typealias|subscript|actor|init)\b)|\bpackage\(set\)", bodies.sub("", code))) for code in shell)
    app_ext = [p for p in swift_files("Sources/KelpKit", "Sources/KelpWindow", "Sources/Builtins")
               if p.name != "AppModel.swift" and re.search(r"^(@\w+ +)*(\w+ +)?extension AppModel\b", p.read_text(errors="replace"), re.M)]
    sessions_ext = grep_count(r"(?m)^extension Sessions\b", swift_files("Sources/Daemon"))
    # As ArchitectureTests counts them: a handler is a `handle(_:)` (or `handle(_:conn:)`) taking the service, counted
    # for each of the daemon's own (`daemon.sessions`) its service is handed in Services.swift, and for Sessions when
    # its service keeps all of `Sessions` (`keepsSessions`). The one `SessionInput` has for its methods counts once for
    # each of them.
    daemon = "\n".join(p.read_text(errors="replace") for p in swift_files("Sources/Daemon"))
    keeping = keeps_sessions(re.sub(r"//[^\n]*", "", daemon))
    handlers = re.findall(r"func handle\(_ \w+: (\w+)(?:, conn: Int)?\)", daemon)
    handlers += ["Sessions"] * (len(re.findall(r"(?m)^extension \w+: SessionInput\b", daemon)) - 1)
    handing, by_root = Path("Sources/Daemon/Server/Services.swift").read_text(), {}
    for m in re.finditer(r"extension (\w+): DaemonService \{", handing):
        depth, end = 1, m.end()
        while depth:
            depth += {"{": 1, "}": -1}.get(handing[end], 0)
            end += 1
        body = handing[m.end():end]
        name = re.search(r"\bof\(_ (\w+): Daemon\)", body).group(1)   # each names the daemon as it likes
        roots = set(re.findall(rf"\b{name}\.(\w+)(?![\w.(])", body))
        if m.group(1) in keeping:
            roots.add("sessions")
        for root in roots:
            by_root[root] = by_root.get(root, 0) + handlers.count(m.group(1))
    workspaces_handlers, sessions_handlers = by_root.get("workspaces", 0), by_root.get("sessions", 0)
    # A key typed as text: read from the settings, or named as what another setting `requires:`.
    settings_literals = grep_count(
        r"""settings(?:\[|\.(?:string|bool|int|double|value)\()\s*"[a-z]+\.[\w.]+|requires: *"[a-z]+\.[\w.]+""", sources)
    # As ArchitectureTests' `linesStayShort` counts them: comments too, a line that is one long string (UI text, a
    # script) aside, as a string can't be wrapped without changing what it says.
    long_string = re.compile(r'"[^"]{100,}"|#".{100,}"#|\'[^\']{100,}\'')
    long120 = sum(1 for p in sources for l in lines(p) if len(l) > 120 and not long_string.search(l))
    long160 = sum(1 for p in sources for l in code_lines(p) if len(l) > 160)
    one_letter = sum(one_letter_names(swift_code(p)) for p in sources)
    joined = sum(1 for p in sources for l in swift_code(p) if re.search(r";\s*\S", l))
    big_files = sorted((len(lines(p)), str(p)) for p in sources if len(lines(p)) > 400)
    flaky = [l for l in Path("Tests/flaky.txt").read_text().splitlines() if l.strip() and not l.startswith("#")]
    sleeps = grep_count(r"Task\.sleep|usleep\(|Thread\.sleep|sleep\(for:", swift_files("Tests"))
    # A wait written out by hand (`for _ in 0..<50 where`, `while … Date() < end`) runs out silently, and the test
    # fails later at a check that reads like another bug: `waitFor` / `waitBlocking` (TestSupport) are the waits.
    waits = [p for p in swift_files("Tests") if p.parts[1] != "TestSupport"]
    loops = grep_count(r"for _ in 0\.\.<[\d_]+ where|while [^{\n]*Date\(\) <", waits)
    tests = grep_count(r"@Test\b", swift_files("Tests"))
    vm_tests = grep_count(r"@Test\b", swift_files("Tests/KelpVMTests"))
    vm_loc = count_loc("Sources/KelpVM")
    tryq = grep_count(r"\btry\?", sources)

    m = {
        "architecture": {
            "kelpkit_loc": kelpkit, "builtins_loc": builtins, "shell_share": round(kelpkit / (kelpkit + builtins), 2),
            "kelpkit_package": package, "appmodel_extension_files": len(app_ext),
            "sessions_extensions": sessions_ext, "sessions_handlers": sessions_handlers, "workspaces_handlers": workspaces_handlers,
            "settings_key_literals": settings_literals,
        },
        "maintainability": {
            "lines_over_120": long120, "lines_over_160": long160, "one_letter_names": one_letter,
            "joined_statement_lines": joined, "files_over_400": len(big_files),
        },
        "tests": {
            "tests": tests, "flaky_listed": len(flaky), "sleeps_in_tests": sleeps, "inline_wait_loops": loops,
            "builtins_without_tests": [k for k, v in tested_builtins().items() if not v],
            "kelpvm_tests_per_kloc": round(vm_tests / max(vm_loc, 1) * 1000, 1),
        },
        "reliability": {"try_question": tryq},
    }
    for section, values in m.items():
        print(f"## {section}")
        for k, v in values.items():
            print(f"  {k:28} {v}")


if __name__ == "__main__":
    main()
