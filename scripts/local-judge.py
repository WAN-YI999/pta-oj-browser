# -*- coding: utf-8 -*-
"""本地跑 PTA 样例：python local-judge.py main.py --cases cases.json

cases.json 格式：
[
  {"in": "3\n", "out": "Wed\n"},
  {"in": "1\n",  "out": "Mon\n"}
]

比较规则与 PTA 接近：逐行去掉行尾空白，忽略末尾空行。
"""
import argparse
import json
import math
import subprocess
import sys


def norm(text):
    lines = [line.rstrip() for line in text.replace("\r\n", "\n").split("\n")]
    while lines and lines[-1] == "":
        lines.pop()
    return "\n".join(lines)


def run_one(cmd, data, timeout):
    try:
        p = subprocess.run(
            cmd, input=data, capture_output=True, text=True,
            timeout=timeout, encoding="utf-8", errors="replace",
        )
        return p.returncode, p.stdout or "", p.stderr or ""
    except subprocess.TimeoutExpired:
        return None, "", ""


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("solution")
    ap.add_argument("--cases", required=True)
    ap.add_argument("--python", default=sys.executable)
    ap.add_argument("--timeout", type=float, default=5.0)
    args = ap.parse_args()

    if args.timeout <= 0 or not math.isfinite(args.timeout):
        ap.error("--timeout must be finite and positive")
    try:
        with open(args.cases, "r", encoding="utf-8-sig") as f:
            cases = json.load(f)
    except (OSError, ValueError) as error:
        ap.error(str(error))
    if not isinstance(cases, list) or not cases:
        ap.error("cases.json must contain at least one case")
    for index, case in enumerate(cases, 1):
        if not isinstance(case, dict) or not all(isinstance(case.get(key), str) for key in ("in", "out")):
            ap.error(f"case {index} must have string fields 'in' and 'out'")

    cmd = [args.python, args.solution]
    passed = 0
    for i, case in enumerate(cases, 1):
        code, out, err = run_one(cmd, case.get("in", ""), args.timeout)
        expected = norm(case.get("out", ""))
        actual = norm(out)
        ok = code == 0 and actual == expected
        passed += 1 if ok else 0
        print("case %d: %s" % (i, "PASS" if ok else "FAIL"))
        if not ok:
            if code is None:
                print("  timeout after %ss" % args.timeout)
            elif code != 0:
                print("  exit code:", code)
            if err.strip():
                print("  stderr:", err.strip().splitlines()[-1][:200])
            print("  expect:", repr(expected[:300]))
            print("  actual:", repr(actual[:300]))

    total = len(cases)
    print("\n%d/%d passed" % (passed, total))
    return 0 if passed == total else 1


if __name__ == "__main__":
    sys.exit(main())
