#!/usr/bin/env python3
"""Runs every tests/test_*.lua in Lua 5.1 (lupa). Usage: python3 tests/run.py [name-filter]"""
import glob
import os
import sys

import lupa.lua51 as lupa

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TESTS = os.path.join(ROOT, "tests")


def new_runtime():
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    g = lua.globals()
    g.ROOT = ROOT

    def read(rel):
        with open(os.path.join(ROOT, rel), encoding="utf-8") as f:
            return f.read()

    g.py_read = read

    def addon_files():
        out = []
        for d in ("", "Data/"):
            for f in sorted(os.listdir(os.path.join(ROOT, d or "."))):
                if f.endswith(".lua"):
                    out.append(d + f)
        return lua.table_from(out)

    g.py_addon_files = addon_files
    lua.execute(read("tests/helper.lua"))
    return lua


def main():
    flt = sys.argv[1] if len(sys.argv) > 1 else ""
    files = sorted(glob.glob(os.path.join(TESTS, "test_*.lua")))
    total = failed = 0
    for path in files:
        if flt and flt not in os.path.basename(path):
            continue
        lua = new_runtime()
        rel = os.path.relpath(path, ROOT)
        try:
            res = lua.eval('run_test_file("%s")' % rel.replace("\\", "/"))
            p, f, out = res
        except Exception as e:  # load error
            p, f, out = 0, 1, "  LOAD ERROR %s: %s\n" % (rel, e)
        sys.stdout.write(out)
        total += p + f
        failed += f
    print("%d/%d passed" % (total - failed, total))
    sys.exit(1 if failed or total == 0 else 0)


if __name__ == "__main__":
    main()
