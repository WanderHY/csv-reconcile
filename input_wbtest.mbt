///|
test "quoted commas, escaped quotes, BOM, and record start lines" {
  let text = "\u{feff}id,note\r\n001,\"a,\"\"b\"\"\r\nc\"\r\n002,final"
  guard! prepare_snapshot(text, ["id"], "baseline") is Ok(snapshot)
  assert_eq(snapshot.columns.get("note"), Some(1))
  assert_eq(snapshot.key_indices, [0])
  assert_eq(snapshot.table.rows[0].cells, ["001", "a,\"b\"\nc"])
  assert_eq(snapshot.table.rows[1].line, 4)
}

///|
test "malformed CSV and missing key columns carry input locations" {
  guard! prepare_snapshot("id,id\n1,2", ["id"], "candidate") is Err(duplicate)
  assert_eq(duplicate.code, "duplicate-header")
  assert_eq(duplicate.line, Some(1))
  guard! prepare_snapshot("id,name\n1", ["id"], "candidate") is Err(width)
  assert_eq(width.code, "row-width")
  assert_eq(width.line, Some(2))
  guard! prepare_snapshot("name\nhello", ["id"], "baseline") is Err(missing)
  assert_eq(missing.code, "missing-key-column")
  assert_eq(missing.source, "baseline")
}

///|
test "key column configuration rejects empty and repeated names" {
  guard! validate_keys([]) is Err(missing)
  assert_eq(missing.code, "missing-key")
  guard! validate_keys([" "]) is Err(blank)
  assert_eq(blank.code, "empty-key-column")
  guard! validate_keys(["id", "id"]) is Err(repeated)
  assert_eq(repeated.code, "duplicate-key-column")
}
