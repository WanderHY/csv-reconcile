///|
test "release policy distinguishes allowed limits from breaking changes" {
  let before = "id,price,note\na,10,old\nb,12,old\nc,99,old"
  let after = "note,id,price\nnew,d,22\nnew,a,11\nnew,b,12"
  guard! reconcile(before, after, ["id"]) is Ok(report)
  let lenient = Gate::new(max_added=1, max_removed=1, require_same_columns=true)
  guard! lenient.evaluate(report) is Ok(pass)
  assert_true(pass.passed)
  let strict = Gate::new(max_added=0, max_removed=0, protected_columns=["price"])
  guard! strict.evaluate(report) is Ok(fail)
  assert_false(fail.passed)
  assert_eq(fail.violations.map(v => v.code), [
    "too-many-additions", "too-many-removals", "protected-column-changed",
  ])
  assert_eq(fail.violations[2].column, Some("price"))
  assert_eq(fail.violations[2].observed, 1)
}

///|
test "removed protected column fails and invalid rules are explicit" {
  guard! reconcile("id,price\na,10", "id\na", ["id"]) is Ok(report)
  let gate = Gate::new(require_same_columns=true, protected_columns=["price"])
  guard! gate.evaluate(report) is Ok(result)
  assert_eq(result.violations.map(v => v.code), [
    "schema-changed", "protected-column-removed",
  ])
  guard! Gate::new(protected_columns=["cost"]).evaluate(report) is Err(error)
  assert_eq(error.code, "invalid-protected-column")
  guard! Gate::new(max_added=-1).evaluate(report) is Err(limit)
  assert_eq(limit.code, "invalid-limit")
  guard! Gate::new(protected_columns=["price", "price"]).evaluate(report)
    is Err(duplicates)
  assert_eq(duplicates.code, "duplicate-protected-column")
}

///|
test "change limit counts matched keys once and exemptions preserve protected changes" {
  let before = "id,ts,qty,price\na,1,10,5\nb,1,20,6\nc,1,30,7"
  let after = "id,ts,qty,price\na,2,11,8\nb,2,20,6\nd,2,30,7"
  guard! reconcile(before, after, ["id"]) is Ok(report)
  assert_eq(report.count_changed_except([]), 2)
  assert_eq(report.count_changed_except(["ts"]), 1)
  guard! Gate::new(max_changed=1, except_from_limit=["ts"]).evaluate(report)
    is Ok(allowed)
  assert_true(allowed.passed)
  let strict = Gate::new(max_changed=0, except_from_limit=["ts", "price"], protected_columns=[
    "price",
  ])
  guard! strict.evaluate(report) is Ok(rejected)
  assert_eq(rejected.violations.map(v => (v.code, v.observed)), [
    ("too-many-changes", 1),
    ("protected-column-changed", 1),
  ])
  guard! Gate::new(max_changed=-1).evaluate(report) is Err(error)
  assert_eq(error.code, "invalid-limit")
}

///|
test "change limit rejects unbound exemptions, keys, missing and repeated columns" {
  guard! reconcile("id,t,old\na,1,2", "id,t,new\na,2,3", ["id"]) is Ok(report)
  guard! Gate::new(except_from_limit=["t"]).evaluate(report) is Err(missing)
  assert_eq(missing.code, "missing-change-limit")
  for column in ["id", "old", "new", "typo"] {
    guard! Gate::new(max_changed=1, except_from_limit=[column]).evaluate(report)
      is Err(error)
    assert_eq(error.code, "invalid-exempt-column")
  }
  guard! Gate::new(max_changed=1, except_from_limit=["t", "t"]).evaluate(report)
    is Err(repeated)
  assert_eq(repeated.code, "duplicate-exempt-column")
}
