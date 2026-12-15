#!/usr/bin/env bats

setup() {
  load test_helper
  cd "${VS_SRC}"
}

@test "根目錄提供 just e2e" {
  just --show e2e
}

@test "example 只含小型合成 JSON 資料" {
  python3 -I - <<'PY'
import json
from pathlib import Path

root = Path("example")
assert not root.is_symlink()
files = list(root.iterdir())
assert {p.name for p in files} == {"segmentation.json", "params.json", "commands.json", "expected.json"}
assert all(p.is_file() and not p.is_symlink() for p in files)
assert sum(p.stat().st_size for p in files) <= 16 * 1024
for path in files:
    json.loads(path.read_text())

instances = json.loads((root / "segmentation.json").read_text())["instances"]
assert len(instances) >= 3
assert len({i["instance_id"] for i in instances}) == len(instances)
for item in instances:
    mask = item["mask"]
    assert mask["encoding"] == "mono8"
    assert 0 < mask["height"] <= 4 and 0 < mask["width"] == mask["step"] <= 4
    assert len(mask["data"]) == mask["width"] * mask["height"]
    assert set(mask["data"]) <= {0, 255}
PY
}

@test "expected.json 符合門檻、遮罩、ONCE 與略過輸入的結果" {
  python3 -I - <<'PY'
import json
from itertools import groupby
from pathlib import Path

def read(name):
    return json.loads(Path("example", name + ".json").read_text())

data = read("segmentation")
commands = read("commands")
expected = read("expected")
threshold = read("params")["processing.confidence_threshold"]
assert threshold == 0.5
items = data["instances"]
scores = [i["confidence"] for i in items]
assert min(scores) < threshold < max(scores) and threshold in scores
kept = [i for i in items if i["confidence"] >= threshold]
assert any(not any(i["mask"]["data"]) for i in kept)
assert any(any(i["mask"]["data"]) for i in kept)

def result(item):
    mask = item["mask"]
    w, h = mask["width"], mask["height"]
    pixels = [(x, y) for x in range(w) for y in range(h) if mask["data"][y*w+x]]
    if pixels:
        xs, ys = zip(*pixels)
        bbox = [min(xs), min(ys), max(xs)-min(xs)+1, max(ys)-min(ys)+1, False]
    else:
        bbox = [0, 0, 0, 0, False]
    columns = [mask["data"][x::w] for x in range(w)]
    values = [v for column in columns for v in column]
    counts = [len(list(run)) for _, run in groupby(values)]
    if values[0]:
        counts.insert(0, 0)
    assert len(counts) <= 3 and max(counts) <= 9
    return dict(instance_id=item["instance_id"], confidence=item["confidence"],
                rle="".join(map(str, counts)), bbox=bbox)

assert set(expected) == set(commands) == {"once", "skipped"}
assert commands["once"]["request_id"] == data["header"]["request_id"]
assert commands["once"]["request_id"] != commands["skipped"]["request_id"]
assert not commands["once"].get("skipped_inputs")
assert commands["skipped"]["skipped_inputs"] == ["segmentation"]
started = dict(state="STARTED", detail="")
done = dict(state="DONE", detail="")
failed = dict(state="FAILED", detail="input 'segmentation' unavailable: skipped by scheduler or missing")
for case, command in commands.items():
    assert command["mode"] == 1 and command["step"] == "confidence_gate"
    assert expected[case]["request_id"] == command["request_id"]
assert expected["once"]["gated"] == [{"instances": list(map(result, kept))}]
assert expected["once"]["step_status"] == [started, done]
assert expected["skipped"]["gated"] == []
assert expected["skipped"]["step_status"] == [started, failed]
PY
}

@test "just e2e 比對相符時通過，竄改預期 RLE 時印出 E2E FAIL 並回傳非零" {
  bats_require_minimum_version 1.5.0
  export E2E_ACTUAL="${BATS_TEST_TMPDIR}/actual.json"
  export E2E_EXPECTED="${BATS_TEST_TMPDIR}/expected.json"
  cp example/expected.json "${E2E_ACTUAL}"
  cp example/expected.json "${E2E_EXPECTED}"
  run --separate-stderr just e2e
  local good_status="${status}" good_output="${output}"

  python3 -I - "${E2E_EXPECTED}" <<'PY'
import json
from pathlib import Path
import sys

path = Path(sys.argv[1])
expected = json.loads(path.read_text())
first = expected["once"]["gated"][0]["instances"][0]
assert first["rle"] != "6"
first["rle"] = "6"
path.write_text(json.dumps(expected))
PY
  run --separate-stderr just e2e
  echo "${stderr}"
  [ "${status}" -ne 0 ]
  [ "${output##*$'\n'}" = "E2E FAIL" ]
  [ "${good_status}" -eq 0 ]
  [ "${good_output##*$'\n'}" = "E2E PASS" ]
}

@test "just e2e 比對中收到 SIGTERM 時回傳非零且最後一行為 E2E FAIL" {
  bats_require_minimum_version 1.5.0
  export E2E_ACTUAL="${VS_SRC}/example/expected.json"
  export E2E_EXPECTED="${E2E_ACTUAL}"
  mkdir -p "${BATS_TEST_TMPDIR}/script/e2e"
  cat >"${BATS_TEST_TMPDIR}/script/e2e/compare.sh" <<'SH'
kill -TERM "$PPID" && touch term-sent
SH
  run --separate-stderr just --justfile "${VS_SRC}/justfile" --working-directory "${BATS_TEST_TMPDIR}" e2e
  echo "結束碼 ${status}"
  [ -f "${BATS_TEST_TMPDIR}/term-sent" ]
  [ "${status}" -ne 0 ]
  [ "${output##*$'\n'}" = "E2E FAIL" ]
}
