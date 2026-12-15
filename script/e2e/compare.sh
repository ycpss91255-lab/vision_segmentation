#!/bin/sh
set -eu
python3 -I - "$@" <<'PY'
import json
import math
import sys
from pathlib import Path


def show(path, actual, expected, tolerance="完全相等"):
    print(path, json.dumps(actual), json.dumps(expected), tolerance, sep="／")


def compare(path, actual, expected):
    if type(actual) is not type(expected):
        show(path, actual, expected)
        return False
    if isinstance(expected, dict):
        ok = actual.keys() == expected.keys()
        if not ok:
            show(path, sorted(actual), sorted(expected))
        for key in expected:
            if key in actual:
                ok &= compare(f"{path}.{key}" if path else key, actual[key], expected[key])
        return ok
    if isinstance(expected, list):
        show(path + ".length", len(actual), len(expected))
        ok = len(actual) == len(expected)
        for i, (a, e) in enumerate(zip(actual, expected)):
            ok &= compare(f"{path}[{i}]", a, e)
        return ok
    if isinstance(expected, float):
        tolerance = 1e-6
        show(path, actual, expected, tolerance)
        return math.isclose(actual, expected, rel_tol=0, abs_tol=tolerance)
    show(path, actual, expected)
    return actual == expected


expected, actual = (json.loads(Path(p).read_text()) for p in sys.argv[1:])
print("項目／實際值／預期值／容差")
sys.exit(not compare("", actual, expected))
PY
