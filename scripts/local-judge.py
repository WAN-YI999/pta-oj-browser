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
import subprocess
import sys


def norm(text):
    lines = [line.rstrip() for line in text.replace("\r\n", "\n").split("\n")]
    while lines and lines[-1] == "":
        lines.pop()
    while lines and lines[0] == "":
        lines.pop(0)
    return "\n".join(lines)


def run_one(cmd, data, timeout):
    try:
        p = subprocess.run(
            cmd, input=data, capture_output=True, text=True,
            timeout=timeout, encoding="utf-8", errors="replace",
        )
        return p.returncode, p.stdout or "", p.stderr or ""
    except subprocess.TimeoutExpired:
        return -1, "", "TIMEOUT"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("solution")
    ap.add_argument("--cases", required=True)
    ap.add_argument("--python", default=sys.executable)
    ap.add_argument("--timeout", type=float, default=5.0)
    args = ap.parse_args()

    with open(args.cases, "r", encoding="utf-8") as f:
        cases = json.load(f)

    cmd = [args.python, args.solution]
    passed = 0
    for i, case in enumerate(cases, 1):
        code, out, err = run_one(cmd, case.get("in", ""), args.timeout)
        ok = norm(out) == norm(case.get("out", ""))
        passed += 1 if ok else 0
        print("case %d: %s" % (i, "PASS" if ok else "FAIL"))
        if not ok:
            if code == -1:
                print("  timeout after %ss" % args.timeout)
            if err.strip():
                print("  stderr:", err.strip().splitlines()[-1][:200])
            print("  expect:", repr(norm(case.get("out", ""))[:300]))
            print("  actual:", repr(norm(out)[:300]))

    total = len(cases)
    print("\n%d/%d passed" % (passed, total))
    return 0 if passed == total else 1


if __name__ == "__main__":
    sys.exit(main())
