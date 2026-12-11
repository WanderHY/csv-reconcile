///|
test "reconciliation accounts for both sides and separates column changes" {
  let before = "sku,region,qty,legacy\nA,西,001,a\nA,东,2,b\nB,东,3,c"
  let after = "region,new,qty,sku\n东,x,2,A\n西,y,1,A\n南,z,4,C"
  guard! reconcile(before, after, ["region", "sku"]) is Ok(report)
  assert_eq(report.added_columns, ["new"])
  assert_eq(report.removed_columns, ["legacy"])
  assert_eq(report.added_rows[0].key, ["南", "C"])
  assert_eq(report.added_rows[0].cells.map(cell => cell.column), [
    "new", "qty", "region", "sku",
  ])
  assert_eq(report.removed_rows[0].key, ["东", "B"])
  assert_eq(report.changed_rows.length(), 1)
  assert_eq(report.changed_rows[0].key, ["西", "A"])
  assert_eq(report.changed_rows[0].cells, [
    { column: "qty", before: "001", after: "1", },
  ])
  assert_eq(report.unchanged_rows, 1)
}

///|
test "column counts include only value changes on matched keys and rank ties by name" {
  let before = "id,c,b,a,old\n1,0,0,0,x\n2,0,0,0,x\n3,0,0,0,x"
  let after = "id,c,b,a,new\n2,1,1,0,x\n1,1,0,1,x\n4,1,1,1,x"
  guard! reconcile(before, after, ["id"]) is Ok(report)
  assert_eq(report.column_changes(), [("c", 2), ("a", 1), ("b", 1)])
  guard! reconcile(before, before, ["id"]) is Ok(same)
  assert_true(same.column_changes().is_empty())
}

///|
test "reordering either snapshot leaves the report unchanged" {
  let before = "id,note,a\n2, one,0\n1,\"x,y\",3"
  let after = "id,note,a\n3,new,1\n1,\"x,y\",4"
  let reordered_before = "note,a,id\n\"x,y\",3,1\n one,0,2"
  let reordered_after = "a,id,note\n4,1,\"x,y\"\n1,3,new"
  assert_eq(
    reconcile(before, after, ["id"]),
    reconcile(reordered_before, reordered_after, ["id"]),
  )
}

///|
test "header-only snapshots and changing a key have defined behavior" {
  guard! reconcile("id\n", "id\na\n", ["id"]) is Ok(addition)
  assert_eq(addition.added_rows[0].key, ["a"])
  assert_eq(addition.removed_rows.length(), 0)
  guard! reconcile("id\na\n", "id\nb\n", ["id"]) is Ok(change)
  assert_eq(change.removed_rows[0].key, ["a"])
  assert_eq(change.added_rows[0].key, ["b"])
  assert_eq(change.changed_rows.length(), 0)
}

///|
test "identical snapshots retain ordinary validation, ordering and independent columns" {
  let text = "zone,id,note\nW,007,\"a\nb\"\nE,007,x"
  let keys = ["id", "zone"]
  guard! reconcile(text, text, keys) is Ok(report)
  assert_eq(
    Ok(report),
    reconcile(text, "id,note,zone\n007,x,E\n007,\"a\nb\",W", keys),
  )
  assert_eq(report.unchanged_rows, 2)
  report.baseline_columns[0] = "replaced"
  keys[0] = "mutated"
  assert_eq(report.candidate_columns, ["id", "note", "zone"])
  assert_eq(report.key_columns, ["id", "zone"])
  for
    (bad, code) in [
      ("id\nA\nA", "duplicate-key"),
      ("id\n  ", "blank-key-value"),
      ("v", "missing-key-column"),
      ("id\n\"bad", "invalid-csv"),
    ] {
    guard! reconcile(bad, bad, ["id"]) is Err(issue)
    assert_eq((issue.source, issue.code), ("baseline", code))
  }
  guard! reconcile("id", "id", ["id"]) is Ok(empty)
  assert_eq(empty.unchanged_rows, 0)
}
