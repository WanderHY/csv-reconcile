"""Check the released CLI and compare its reports with a stdlib CSV oracle."""

import csv
import json
import random
import subprocess
import sys
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
DEFAULT_CLI = ROOT / "_build/js/release/build/cmd/main/main.js"


def invoke(executable, baseline, candidate, keys, *options, status=0):
    key_flags = [arg for key in keys for arg in ("--key", key)]
    result = subprocess.run(
        ["node", str(executable), str(baseline), str(candidate), *key_flags, *options],
        cwd=ROOT,
        capture_output=True,
        encoding="utf-8",
        check=False,
        timeout=20,
    )
    assert result.returncode == status, (result.args, result.returncode, result.stderr)
    expected_stream, other_stream = (
        (result.stderr, result.stdout) if status == 2 else (result.stdout, result.stderr)
    )
    assert other_stream == "", other_stream
    if any(mode in options for mode in ("--summary", "--diff", "--columns")) and status != 2:
        return expected_stream.splitlines()
    document = json.loads(expected_stream)
    assert document["schema_version"] == 1, document
    return document


def order(text):
    return text.encode("utf-16-be")


def open_snapshot(path, keys):
    with path.open(encoding="utf-8-sig", newline=None) as stream:
        reader = csv.DictReader(stream, strict=True)
        columns = sorted(reader.fieldnames, key=order)
        rows = {tuple(row[key] for key in keys): row for row in reader}
    return columns, rows


def expected_report(baseline, candidate, keys):
    before_cols, before = open_snapshot(baseline, keys)
    after_cols, after = open_snapshot(candidate, keys)
    before_set = set(before_cols)
    after_set = set(after_cols)
    common = sorted(before_set & after_set - set(keys), key=order)

    def key_order(key):
        return tuple(map(order, key))

    def records(index, wanted, columns):
        return [
            {"key": list(key), "cells": [
                {"column": column, "value": index[key][column]} for column in columns
            ]}
            for key in sorted(wanted, key=key_order)
        ]

    changes = []
    overlap = before.keys() & after.keys()
    for key in sorted(overlap, key=key_order):
        cells = [
            {"column": column, "before": before[key][column], "after": after[key][column]}
            for column in common if before[key][column] != after[key][column]
        ]
        if cells:
            changes.append({"key": list(key), "cells": cells})
    return {
        "key_columns": keys,
        "baseline_columns": before_cols,
        "candidate_columns": after_cols,
        "added_columns": sorted(after_set - before_set, key=order),
        "removed_columns": sorted(before_set - after_set, key=order),
        "added_rows": records(after, after.keys() - before.keys(), after_cols),
        "removed_rows": records(before, before.keys() - after.keys(), before_cols),
        "changed_rows": changes,
        "unchanged_rows": len(overlap) - len(changes),
    }


def write_snapshot(path, rows, columns, randomizer, *, bom=False):
    columns = list(columns)
    rows = list(rows)
    randomizer.shuffle(columns)
    randomizer.shuffle(rows)
    with path.open("w", encoding="utf-8-sig" if bom else "utf-8", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=columns, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)


def check_generated(executable, directory):
    baseline = directory / "before 数据.csv"
    candidate = directory / "after 数据.csv"
    keys = ["region", "id"]
    values = ["", 'quoted "value"', "line 1\nline 2", "  padded  ", "数字 001", "comma,value"]
    regions = ["CN", "east,west", "east", "\U0001f680", "\ue000"]
    for seed in range(24):
        rng = random.Random(seed)
        count = 360 if seed == 23 else 24
        before = [
            {"region": regions[index % len(regions)], "id": f"{index:03}",
             "description": rng.choice(values), "old": "before", "new": "after"}
            for index in range(count)
        ]
        after = [
            dict(row, description=rng.choice(values))
            for row in before if rng.randrange(8) != 0
        ]
        after.append({"region": "extra", "id": "000", "description": '"', "old": "", "new": "extra"})
        before_columns = [*keys, "description", "old"]
        after_columns = [*keys, "description", "new" if seed % 2 == 0 else "old"]
        write_snapshot(baseline, before, before_columns, rng, bom=(seed % 3 == 0))
        write_snapshot(candidate, after, after_columns, rng)
        expected = expected_report(baseline, candidate, keys)
        actual = invoke(executable, baseline, candidate, keys)
        assert actual["report"] == expected, f"CSV oracle mismatch for seed {seed}"
        assert actual["gate"] == {"passed": True, "violations": []}
        write_snapshot(baseline, before, before_columns, rng)
        write_snapshot(candidate, after, after_columns, rng, bom=True)
        assert invoke(executable, baseline, candidate, keys) == actual, f"Layout changed seed {seed}"


def check_fixtures(executable):
    examples = ROOT / "examples"
    migration = examples / "migration"
    original = migration / "baseline.csv"
    keys = ["account", "currency"]
    rekeyed = invoke(executable, original, migration / "rekeyed.csv", keys, "--check", status=1)
    assert rekeyed["report"] == expected_report(original, migration / "rekeyed.csv", keys)
    assert [r["key"] for r in rekeyed["report"]["removed_rows"]] == [["0007", "CNY"]]
    assert [r["key"] for r in rekeyed["report"]["added_rows"]] == [["7", "CNY"]]
    schema = invoke(executable, original, migration / "schema.csv", keys, "--same-columns", "--protect", "balance", status=1)
    assert schema["report"]["unchanged_rows"] == 2
    assert schema["report"]["added_columns"] == ["amount"] and schema["report"]["removed_columns"] == ["balance"]
    assert [v["code"] for v in schema["gate"]["violations"]] == ["schema-changed", "protected-column-removed"]
    inventory = examples / "inventory"
    result = invoke(executable, inventory / "baseline.csv", inventory / "candidate.csv", ["warehouse", "sku"])
    assert result["report"]["added_rows"][0]["key"] == ["North", "C003"]
    assert result["report"]["removed_rows"][0]["key"] == ["North", "B009"]
    assert result["report"]["changed_rows"][0]["cells"] == [
        {"column": "quantity", "before": "10", "after": "11"}
    ]
    catalog = examples / "catalog"
    result = invoke(executable, catalog / "baseline.csv", catalog / "candidate.csv", ["market", "sku"], "--protect", "price", status=1)
    assert result["gate"] == {"passed": False, "violations": [
        {"code": "protected-column-changed", "column": "price", "observed": 1, "limit": 0}
    ]}
    ci = examples / "ci"
    keys = ["job", "region"]
    result = invoke(executable, ci / "baseline.csv", ci / "reordered.csv", keys, "--max-added", "0", "--max-removed", "0", "--same-columns", "--protect", "level")
    assert result["report"]["unchanged_rows"] == 2
    assert all(not result["report"][name] for name in ("added_rows", "removed_rows", "changed_rows"))
    result = invoke(executable, ci / "baseline.csv", ci / "duplicate.csv", keys, status=2)
    assert result["error"] == {"code": "duplicate-key", "source": "candidate", "line": 5,
                               "message": 'Key ["daily","eu"] already appeared at record line 2.'}

    exports = examples / "export"
    files = (executable, exports / "baseline.csv", exports / "candidate.csv", ["sku"])
    rules = ("--max-changed", "1", "--except-from-limit", "exported_at")
    totals = [
        "Rows: 0 added, 0 removed, 3 changed, 0 unchanged",
        "Columns: 0 added, 0 removed",
        "Changed rows counted toward limit: 1 of 1 allowed",
    ]
    assert invoke(*files, *rules, "--summary") == [*totals, "Gate: PASS"]
    assert invoke(*files, *rules, "--protect", "price", "--summary", status=1) == [
        *totals, "Gate: REJECT", '  protected-column-changed "price": observed 1, limit 0'
    ]
    assert invoke(*files, *rules)["report"] == expected_report(files[1], files[2], files[3])
    rejected = invoke(*files, "--max-changed", "1", status=1)
    assert rejected["gate"]["violations"] == [
        {"code": "too-many-changes", "observed": 3, "limit": 1}
    ]
    for options, code in [
        (("--except-from-limit", "price"), "missing-change-limit"),
        (("--max-changed", "0", "--except-from-limit", "sku"), "invalid-exempt-column"),
        (("--max-changed", "1", "--max-changed", "0"), "invalid-arguments"),
        (("--max-changed", "-1"), "invalid-arguments"),
    ]:
        assert invoke(*files, *options, "--summary", status=2)["error"]["code"] == code


def check_text_diff(executable, directory):
    before, after = directory / "left.csv", directory / "right.csv"
    before.write_text('id,region,old,v\na,N,,one\nb,N,,before\n', encoding="utf-8")
    after.write_text('new,v,region,id\n,"two,\nlines",N,a\n,,N,c\n', encoding="utf-8")
    files = (executable, before, after, ["id", "region"])
    display = invoke(*files, "--diff", "--check", status=1)
    assert display[display.index('Key columns: ["id","region"]'):] == [
        'Key columns: ["id","region"]', '+ column "new"', '- column "old"',
        '+ row ["c","N"]', '- row ["b","N"]', '~ row ["a","N"]',
        '  "v": "one" -> "two,\\nlines"'
    ]
    assert invoke(*files, "--diff", "--summary", status=2)["error"]["code"] == "invalid-arguments"
    assert invoke(*files, "--columns", "--diff", status=2)["error"]["code"] == "invalid-arguments"
    assert invoke(*files, "--columns", "--check", status=1)[-2:] == [
        "Changed matched rows by column:", '  "v": 1']
    assert invoke(executable, before, before, ["id"], "--columns")[-1] == "  (none)"
    assert invoke(executable, before, before, ["id"], "--diff")[-1] == 'Key columns: ["id"]'


def check_flag_like_headers(executable, directory):
    before = directory / "headers-before.csv"
    after = directory / "headers-after.csv"
    header = "--check,--amount=net,--exported_at\n"
    before.write_text(header + "001,10,Monday\n", encoding="utf-8")
    after.write_text(header + "001,11,Tuesday\n", encoding="utf-8")
    for flag in ["--key", "--protect", "--except-from-limit"]:
        bad = invoke(executable, before, after, [], flag, "--check", status=2)
        assert bad["error"]["code"] == "invalid-arguments"
        assert f"{flag} requires a value" in bad["error"]["message"]
    options = ["--key=--check", "--protect=--amount=net", "--max-changed", "1",
               "--except-from-limit=--exported_at"]
    direct = invoke(executable, before, after, [], *options, status=1)
    policy = directory / "flag-like-headers.json"
    policy.write_text(json.dumps({"keys": ["--check"], "protect": ["--amount=net"], "max_changed": 1,
                                  "except_from_limit": ["--exported_at"]}), encoding="utf-8")
    assert direct == invoke(executable, before, after, [], "--policy", str(policy), status=1)
    assert direct["gate"]["violations"] == [
        {"code": "protected-column-changed", "column": "--amount=net", "observed": 1, "limit": 0}]


def check_errors(executable, directory):
    # A composite key can itself span physical lines, contain quotes and start
    # with zeros. It must stay readable as an unambiguous JSON tuple.
    left, right = directory / "multi-before.csv", directory / "multi-after.csv"
    key = ['A,\n"B"', "007"]
    for path, count in [(left, 1), (right, 2)]:
        with path.open("w", newline="", encoding="utf-8") as stream:
            writer = csv.writer(stream)
            writer.writerow(["zone", "id", "value"])
            for i in range(count):
                writer.writerow([*key, str(i)])
    error = invoke(executable, left, right, ["id", "zone"], "--diff", status=2)["error"]
    assert (error["code"], error["source"], error["line"]) == ("duplicate-key", "candidate", 4)
    encoded_key = json.dumps(list(reversed(key)), separators=(",", ":"))
    assert error["message"] == f"Key {encoded_key} already appeared at record line 2."
    baseline = directory / "baseline.csv"
    baseline.write_bytes(b"id,note\n001,value\n")
    candidate = directory / "candidate.csv"
    result = invoke(executable, baseline, candidate, ["id"], status=2)
    assert result["error"]["code"] == "unreadable-file"
    candidate.write_bytes(b"id,note\n001,\xff\n")
    result = invoke(executable, baseline, candidate, ["id"], status=2)
    assert result["error"]["code"] == "invalid-utf8"
    # The second BOM is part of the first column name, as in the library API.
    candidate.write_text("\ufeff\ufeffid,note\n001,value\n", encoding="utf-8")
    result = invoke(executable, baseline, candidate, ["id"], status=2)
    assert result["error"]["code"] == "missing-key-column"
    candidate.write_bytes(b'id,note\n001,"incomplete\n')
    result = invoke(executable, baseline, candidate, ["id"], status=2)
    assert result["error"]["code"] == "invalid-csv"
    for limit in ("-1", "0x20", "2147483648", ""):
        result = invoke(executable, baseline, baseline, ["id"], "--max-added", limit, status=2)
        assert result["error"]["code"] == "invalid-arguments"


def check_shortcuts(executable, directory):
    for flag in ("-h", "--help"):
        help_text = subprocess.run(
            ["node", str(executable), flag], capture_output=True, text=True, check=True
        )
        assert "--check" in help_text.stdout and "moon run cmd/main" in help_text.stdout
        assert help_text.stderr == ""

    before = directory / "accepted.csv"
    after = directory / "export.csv"
    before.write_text("id,qty\nA,5\nB,3\n", encoding="utf-8")
    strict = ("--max-added", "0", "--max-removed", "0", "--max-changed", "0", "--same-columns")
    cases = [
        ("qty,id\n3,B\n5,A\n", 0),
        ("id,qty\nA,5\nB,3\nC,1\n", 1),
        ("id,qty\nA,5\n", 1),
        ("id,qty\nA,6\nB,3\n", 1),
        ("id,qty,extra\nA,5,\nB,3,\n", 1),
    ]
    files = (executable, before, after, ["id"])
    for candidate, status in cases:
        after.write_text(candidate, encoding="utf-8")
        assert invoke(*files, "--check", status=status) == invoke(*files, *strict, status=status)
    for options in [
        ("--max-added", "1", "--check"),
        ("--check", "--max-removed", "2"),
        ("--check", "--max-changed", "3"),
        ("--check", "--except-from-limit", "qty"),
    ]:
        error = invoke(*files, *options, status=2)["error"]
        assert error["code"] == "invalid-arguments" and "--check" in error["message"]
    assert invoke(*files, "--check", *strict, status=1) == invoke(*files, "--check", status=1)

    after.write_text('"site,name",a,b,c,d,e,f,g,h,i\n', encoding="utf-8")
    issue = invoke(*files, "--check", status=2)["error"]
    assert (issue["code"], issue["source"], issue["line"]) == ("missing-key-column", "candidate", 1)
    assert '["site,name","a","b","c","d","e","f","g"] (+2 more)' in issue["message"]


def check_policies(executable, directory):
    export = ROOT / "examples/export"
    files = (executable, export / "baseline.csv", export / "candidate.csv", [])
    inline = ("--key", "sku", "--max-changed", "1", "--except-from-limit", "exported_at", "--protect", "price")
    saved = ("--policy", str(export / "policy.json"))
    for output in [(), ("--summary",), ("--diff",), ("--columns",)]:
        assert invoke(*files, *saved, *output, status=1) == invoke(*files, *inline, *output, status=1)
    assert invoke(*files, "--summary", *saved, status=1) == invoke(*files, *saved, "--summary", status=1)

    policy = directory / "导出 规则.json"
    def save(content):
        policy.write_text(json.dumps(content, ensure_ascii=False), encoding="utf-8-sig")

    inventory = ROOT / "examples/inventory"
    stock = (executable, inventory / "baseline.csv", inventory / "candidate.csv", [])
    keys = ["warehouse", "sku"]
    save({"keys": keys, "max_added": 1, "max_removed": 1, "same_columns": True, "check": False})
    assert invoke(*stock, "--policy", str(policy)) == invoke(
        *stock, "--key", "warehouse", "--key", "sku", "--max-added", "1", "--max-removed", "1", "--same-columns"
    )
    save({"keys": keys, "check": True})
    assert invoke(*stock, "--policy", str(policy), status=1) == invoke(
        *stock, "--key", "warehouse", "--key", "sku", "--check", status=1
    )
    save({"keys": ["sku"]})
    for mixed in [("--key", "sku", *saved), (*saved, "--check"), (*saved, *saved)]:
        assert invoke(*files, *mixed, status=2)["error"]["code"] == "invalid-arguments"
    for invalid in [
        {}, [], {"keys": []}, {"keys": ["sku", 42]}, {"keys": ["sku"], "protec": ["price"]},
        {"keys": ["sku"], "protect": "price"}, {"keys": ["sku"], "same_columns": "false"},
        {"keys": ["sku"], "max_added": "3"}, {"keys": ["sku"], "max_changed": 1.5},
        {"keys": ["sku"], "max_removed": -1}, {"keys": ["sku"], "max_added": 2147483648},
        {"keys": ["sku"], "check": True, "max_added": 2},
    ]:
        save(invalid)
        error = invoke(*files, "--policy", str(policy), status=2)["error"]
        assert (error["source"], error["code"]) == ("policy", "invalid-policy"), error
    for raw in [b'{"keys":', b'{"keys":["sku"],"protect":["price"],"protect":[]}']:
        policy.write_bytes(raw)
        assert invoke(*files, "--policy", str(policy), status=2)["error"]["code"] == "invalid-policy"
    policy.write_bytes(b"\xff")
    for path, code in [(policy, "invalid-utf8"), (directory / "missing.json", "unreadable-file")]:
        error = invoke(*files, "--policy", str(path), status=2)["error"]
        assert (error["source"], error["code"]) == ("policy", code)


def main():
    executable = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else DEFAULT_CLI
    check_fixtures(executable)
    with tempfile.TemporaryDirectory(prefix="csv-reconcile-cli-") as temp:
        directory = Path(temp)
        check_errors(executable, directory)
        check_flag_like_headers(executable, directory)
        check_text_diff(executable, directory)
        check_shortcuts(executable, directory)
        check_policies(executable, directory)
        check_generated(executable, directory)
        before, after = directory / "ascending.csv", directory / "descending.csv"
        keys = [f"{i // 100:03},{i % 100:02}" for i in range(12000)]
        before.write_text("region,id,value\n" + "".join(f"{key},0\n" for key in keys), encoding="utf-8")
        after.write_text("region,id,value\n" + "".join(
            f"{key},{int(key == '060,00')}\n" for key in reversed(keys)), encoding="utf-8")
        report = invoke(executable, before, after, ["region", "id"])["report"]
        assert report["unchanged_rows"] == len(keys) - 1
        assert report["changed_rows"] == [{"key": ["060", "00"], "cells": [
            {"column": "value", "before": "0", "after": "1"}]}]
    print("Verified six scenarios, saved policies, release limits, strict checks, diagnostics, and 24 CSV oracle cases with reordered repeats.")


if __name__ == "__main__":
    main()
