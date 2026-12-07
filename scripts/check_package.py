"""Exercise the packaged module from a separate MoonBit project."""

import argparse
import json
import subprocess
import tempfile
import zipfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
MODULE = "WanderHY/csv-reconcile"
VERSION = "0.4.0"
ARCHIVE = ROOT / "_build/publish" / f"{MODULE.replace('/', '-')}-{VERSION}.zip"

CONSUMER_TEST = """///|
test "published API returns an actionable rejection" {
  let before = "site,id,qty\\nCN,001,01\\n"
  let after = "id,qty,site\\n001,1,CN\\n"
  guard! @reconcile.reconcile(before, after, ["site", "id"]) is Ok(report)
  assert_eq(report.changed_rows[0].key, ["CN", "001"])
  assert_eq(report.changed_rows[0].cells[0].before, "01")
  assert_eq(report.changed_rows[0].cells[0].after, "1")
  let gate = @reconcile.Gate::new(protected_columns=["qty"])
  guard! gate.evaluate(report) is Ok(decision)
  assert_false(decision.passed)
  assert_eq(decision.violations[0].code, "protected-column-changed")
  let exempt = @reconcile.Gate::new(max_changed=0, except_from_limit=["qty"])
  guard! exempt.evaluate(report) is Ok(allowed)
  assert_true(allowed.passed)
  assert_eq(report.count_changed_except(["qty"]), 0)
  guard! @reconcile.reconcile(before, after, ["sku"]) is Err(missing)
  assert_eq(missing.code, "missing-key-column")
  assert_true(missing.message.contains("Available columns:"))
}
"""


def moon(cwd, *arguments):
    subprocess.run(["moon", *arguments], cwd=cwd, check=True)


def write(path, content):
    path.write_text(content, encoding="utf-8", newline="\n")


def verify_packaged_policy(package):
    example = package / "examples" / "export"
    result = subprocess.run(
        ["moon", "run", "cmd/main", "--", str(example / "baseline.csv"),
         str(example / "candidate.csv"), "--policy", str(example / "policy.json")],
        cwd=package, capture_output=True, encoding="utf-8", timeout=90,
    )
    assert result.returncode == 1, (result.returncode, result.stdout, result.stderr)
    assert json.loads(result.stdout)["gate"] == {"passed": False, "violations": [
        {"code": "protected-column-changed", "column": "price", "observed": 1, "limit": 0}
    ]}
    migration = package / "examples/migration"
    rekeyed = subprocess.run(
        ["moon", "run", "cmd/main", "--", str(migration / "baseline.csv"), str(migration / "rekeyed.csv"),
         "--key", "account", "--key", "currency", "--check", "--diff"],
        cwd=package, capture_output=True, encoding="utf-8", timeout=90)
    assert rekeyed.returncode == 1, (rekeyed.stdout, rekeyed.stderr)
    assert '- row ["0007","CNY"]' in rekeyed.stdout and '+ row ["7","CNY"]' in rekeyed.stdout


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--registry", action="store_true", help="install the public Mooncakes version")
    args = parser.parse_args()
    if not args.registry:
        moon(ROOT, "package")

    with tempfile.TemporaryDirectory(prefix="csv-reconcile-smoke-") as temp:
        workspace = Path(temp)
        consumer = workspace / "consumer"
        consumer.mkdir()
        manifest = 'name = "smoke/csv-reconcile-consumer"\nversion = "0.0.1"\npreferred_target = "js"\n'
        if args.registry:
            write(consumer / "moon.mod", manifest)
            moon(consumer, "add", f"{MODULE}@{VERSION}")
            package = consumer / ".mooncakes" / MODULE
        else:
            package = workspace / "package"
            with zipfile.ZipFile(ARCHIVE) as archive:
                assert not any(name.startswith("申报材料/") for name in archive.namelist()), "Local application materials in package"
                archive.extractall(package)
            assert (package / "moon.mod").is_file(), "Package has no module manifest"
            assert (package / "LICENSE").is_file(), "Package has no license"
            write(workspace / "moon.work", 'members = ["package", "consumer"]\n')
            write(consumer / "moon.mod", manifest + f'import {{ "{MODULE}@{VERSION}" }}\n')

        write(consumer / "moon.pkg", f'import {{ "{MODULE}" @reconcile }} for "test"\n')
        write(consumer / "consumer_test.mbt", CONSUMER_TEST)
        moon(consumer, "test", "--target", "js", "--deny-warn", "-p", "smoke/csv-reconcile-consumer")
        verify_packaged_policy(package)
    print("External consumer and packaged policy example passed using " + ("Mooncakes." if args.registry else "the local package archive."))


if __name__ == "__main__":
    main()
