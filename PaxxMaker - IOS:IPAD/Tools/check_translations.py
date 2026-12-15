#!/usr/bin/env python3
"""PaxxMaker — check that every text has all 10 languages.

Usage (from anywhere):  python3 Tools/check_translations.py
Exit code 0 = complete, 1 = something is missing (listed as file:line).

Checks
  * every lz(…), orcaLz(…) and lzShared(…) call in the Swift sources has
    en, de, fr, es, pt, it, zh, tr, ru, pl
  * every row of PUSH_TITLES / FAULT_TITLES in CloudflareWorker/worker.ts
Calls whose arguments are not plain string literals (e.g. a ternary) are
listed as "check by hand" — they cannot be parsed reliably.
"""
import os, re, sys

LANGS = ("en", "de", "fr", "es", "pt", "it", "zh", "tr", "ru", "pl")
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def parse_string(s, i):
    """s[i] == '"': end index after a one-line Swift string literal, or None."""
    if s.startswith('"""', i) or s[i] != '"':
        return None
    j = i + 1
    while j < len(s):
        c = s[j]
        if c == "\\":
            if s[j + 1] == "(":                         # interpolation
                k, depth = j + 2, 1
                while depth:
                    if s[k] == '"':
                        r = parse_string(s, k)
                        if r is None:
                            return None
                        k = r
                        continue
                    depth += {"(": 1, ")": -1}.get(s[k], 0)
                    k += 1
                j = k
                continue
            j += 2
            continue
        if c == "\n":
            return None
        if c == '"':
            return j + 1
        j += 1
    return None


ARG = re.compile(r'\s*([a-z]{2})\s*:\s*')
SEP = re.compile(r'\s*([,)])')


def check_swift(path, src, missing, manual):
    for m in re.finditer(r'\b(?:lz|orcaLz|lzShared)\(\s*en:', src):
        if re.match(r'\s*String', src[m.end():]):     # the function definitions
            continue
        i = src.index("(", m.start()) + 1
        seen, ok = set(), True
        while True:
            a = ARG.match(src, i)
            if not a or a.group(1) not in LANGS:
                ok = False; break
            i = a.end()
            end = parse_string(src, i) if i < len(src) else None
            if end is None:
                ok = False; break
            seen.add(a.group(1)); i = end
            s = SEP.match(src, i)
            if not s:
                ok = False; break
            i = s.end()
            if s.group(1) == ")":
                break
        line = src.count("\n", 0, m.start()) + 1
        rel = os.path.relpath(path, ROOT)
        if not ok:
            manual.append(f"{rel}:{line}")
        elif set(LANGS) - seen:
            missing.append(f"{rel}:{line}  fehlt: {', '.join(l for l in LANGS if l not in seen)}")


def check_worker(path, missing):
    src = open(path, encoding="utf-8").read()
    for table in ("PUSH_TITLES", "FAULT_TITLES"):
        s = src.find(f"const {table}")
        if s < 0:
            continue
        e = src.find("\n};", s)
        for m in re.finditer(r'\n\s*("?[\w:*]+"?)\s*:\s*\{(.*?)\}', src[s:e], re.S):
            keys = set(re.findall(r'\b([a-z]{2})\s*:', m.group(2)))
            gone = [l for l in LANGS if l not in keys]
            if gone:
                line = src.count("\n", 0, s + m.start()) + 2
                missing.append(f"CloudflareWorker/worker.ts:{line}  {table}.{m.group(1)} fehlt: {', '.join(gone)}")


def main():
    missing, manual, calls = [], [], 0
    for dp, dn, fn in os.walk(ROOT):
        dn[:] = [d for d in dn if d not in ("build", ".build", "Tools") and not d.endswith(".xcodeproj")]
        for f in fn:
            if f.endswith(".swift"):
                p = os.path.join(dp, f)
                src = open(p, encoding="utf-8").read()
                calls += len(re.findall(r'\b(?:lz|orcaLz|lzShared)\(\s*en:', src))
                check_swift(p, src, missing, manual)
    w = os.path.join(ROOT, "CloudflareWorker", "worker.ts")
    if os.path.exists(w):
        check_worker(w, missing)
    print(f"{calls} Textstellen geprüft, {len(LANGS)} Sprachen.")
    if manual:
        print(f"\nVon Hand prüfen ({len(manual)}, Ausdruck statt fester Text):")
        print("\n".join("  " + x for x in manual))
    if missing:
        print(f"\nFEHLT ({len(missing)}):")
        print("\n".join("  " + x for x in missing))
        sys.exit(1)
    print("\nAlles vollständig ✓")


if __name__ == "__main__":
    main()
