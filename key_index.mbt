///|
priv struct KeyedRow {
  key : Array[String]
  record : @wayfarer.CsvRow
}

///|
fn compare_keys(left : Array[String], right : Array[String]) -> Int32 {
  // Both tuples are built from the same ordered key columns.
  for index, value in left {
    let order = value[:].lexical_compare(right[index][:])
    if order != 0 {
      return order
    }
  }
  0
}

///|
fn Snapshot::index_rows(
  self : Snapshot,
  source : String,
) -> Result[Array[KeyedRow], Issue] {
  let rows : Array[KeyedRow] = Array(capacity=self.table.rows.length())
  let mut ascending = true
  let mut descending = true
  for record in self.table.rows {
    let key = Array(capacity=self.key_indices.length())
    for column in self.key_indices {
      let value = record.cells[column]
      if value.trim().is_empty() {
        let name = Json::string(self.table.headers[column]).stringify()
        return Err(
          issue(
            "blank-key-value",
            source,
            "Blank key value in column \{name}.",
            line=record.line,
          ),
        )
      }
      key.push(value)
    }
    if (ascending || descending) && rows.last() is Some(previous) {
      let order = compare_keys(previous.key, key)
      ascending = ascending && order < 0
      descending = descending && order > 0
    }
    rows.push({ key, record, })
  }
  // Strict monotonicity guarantees unique keys. Other orders still need
  // the duplicate check with both original physical line numbers.
  if ascending {
    return Ok(rows)
  }
  if descending {
    rows.rev_in_place()
    return Ok(rows)
  }
  rows.sort_by((left, right) => {
    let order = compare_keys(left.key, right.key)
    if order == 0 {
      left.record.line.compare(right.record.line)
    } else {
      order
    }
  })
  for index in 1..<rows.length() {
    let previous = rows[index - 1]
    let current = rows[index]
    if compare_keys(previous.key, current.key) == 0 {
      let key = Json::array(current.key.map(Json::string)).stringify()
      return Err(
        issue(
          "duplicate-key",
          source,
          "Key \{key} already appeared at record line \{previous.record.line}.",
          line=current.record.line,
        ),
      )
    }
  }
  Ok(rows)
}
