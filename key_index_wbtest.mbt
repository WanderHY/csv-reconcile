///|
test "tuple keys cannot collide at arbitrary field boundaries" {
  let csv = "a,b\n\"x,y\",z\nx,\"y,z\"\nx,001\nx,1"
  guard! prepare_snapshot(csv, ["a", "b"], "baseline") is Ok(snapshot)
  guard! snapshot.index_rows("baseline") is Ok(rows)
  assert_eq(rows.map(row => row.key), [
    ["x", "001"],
    ["x", "1"],
    ["x", "y,z"],
    ["x,y", "z"],
  ])
}

///|
test "duplicate key reports two physical record lines" {
  let csv = "id,note\nn,\"two\nlines\"\nx,new\nn,again"
  guard! prepare_snapshot(csv, ["id"], "candidate") is Ok(snapshot)
  guard! snapshot.index_rows("candidate") is Err(duplicate)
  assert_eq(duplicate.code, "duplicate-key")
  assert_eq(duplicate.source, "candidate")
  assert_eq(duplicate.line, Some(5))
  assert_eq(duplicate.message, "Key [\"n\"] already appeared at record line 2.")
}

///|
test "blank key value identifies the failing column and row" {
  guard! prepare_snapshot("a,b\nkeep,  ", ["a", "b"], "baseline")
    is Ok(snapshot)
  guard! snapshot.index_rows("baseline") is Err(blank)
  assert_eq(blank.code, "blank-key-value")
  assert_eq(blank.line, Some(2))
  assert_eq(blank.message, "Blank key value in column \"b\".")
}
