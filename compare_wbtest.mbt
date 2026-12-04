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
