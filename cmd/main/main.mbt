///|
extern "js" fn write_error(line : String) -> Unit =
  #| (line) => { process.stderr.write(line + "\n"); }

///|
extern "js" fn set_exit_status(code : Int32) -> Unit =
  #| (code) => { process.exitCode = code; }

///|
fn read_utf8_file(
  path : String,
  source : String,
  kind~ : String = "CSV",
) -> Result[String, @reconcile.Issue] {
  let bytes = @fs.read_file_to_bytes(path) catch {
    _ =>
      return Err({
        code: "unreadable-file",
        source,
        line: None,
        message: "Cannot read \{kind} file \{Json::string(path).stringify()}.",
      })
  }
  // The CSV parser consumes one BOM itself. JSON needs it removed here.
  Ok(@utf8.decode(bytes[:], ignore_bom=source == "policy")) catch {
    _ =>
      Err({
        code: "invalid-utf8",
        source,
        line: None,
        message: "\{kind} files must be valid UTF-8.",
      })
  }
}

///|
fn execute(
  config : Config,
) -> Result[(@reconcile.Report, @reconcile.Decision), @reconcile.Issue] {
  let before = match read_utf8_file(config.baseline, "baseline") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let after = match read_utf8_file(config.candidate, "candidate") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let report = match @reconcile.reconcile(before, after, config.keys) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  config.gate.evaluate(report).map(decision => (report, decision))
}

///|
fn fail(issue : @reconcile.Issue) -> Unit {
  let document = Json::object({
    "schema_version": Json::number(1.0),
    "error": @json.ToJson::to_json(issue),
  })
  write_error(document.stringify())
  set_exit_status(2)
}

///|
fn print_summary(
  report : @reconcile.Report,
  gate : @reconcile.Gate,
  decision : @reconcile.Decision,
) -> Unit {
  println(
    "Rows: \{report.added_rows.length()} added, \{report.removed_rows.length()} removed, \{report.changed_rows.length()} changed, \{report.unchanged_rows} unchanged",
  )
  println(
    "Columns: \{report.added_columns.length()} added, \{report.removed_columns.length()} removed",
  )
  if gate.max_changed is Some(limit) {
    println(
      "Changed rows counted toward limit: \{report.count_changed_except(gate.except_from_limit)} of \{limit} allowed",
    )
  }
  println(if decision.passed { "Gate: PASS" } else { "Gate: REJECT" })
  for violation in decision.violations {
    let column = match violation.column {
      Some(name) => " " + Json::string(name).stringify()
      None => ""
    }
    println(
      "  \{violation.code}\{column}: observed \{violation.observed}, limit \{violation.limit}",
    )
  }
}

///|
fn print_diff(report : @reconcile.Report) -> Unit {
  println("Key columns: " + @json.to_json(report.key_columns).stringify())
  for column in report.added_columns {
    println("+ column " + Json::string(column).stringify())
  }
  for column in report.removed_columns {
    println("- column " + Json::string(column).stringify())
  }
  for row in report.added_rows {
    println("+ row " + @json.to_json(row.key).stringify())
  }
  for row in report.removed_rows {
    println("- row " + @json.to_json(row.key).stringify())
  }
  for row in report.changed_rows {
    println("~ row " + @json.to_json(row.key).stringify())
    for cell in row.cells {
      let name = Json::string(cell.column).stringify()
      let before = Json::string(cell.before).stringify()
      let after = Json::string(cell.after).stringify()
      println("  \{name}: \{before} -> \{after}")
    }
  }
}

///|
fn main {
  let args = @env.args()
  let supplied = args[2:]
  if supplied is ["--help"] || supplied is ["-h"] {
    println(usage)
    return
  }
  let config = match parse_config(supplied) {
    Ok(config) => config
    Err(issue) => {
      fail(issue)
      return
    }
  }
  match execute(config) {
    Err(error) => fail(error)
    Ok((report, decision)) => {
      if config.output != JsonReport {
        print_summary(report, config.gate, decision)
        if config.output == Diff {
          print_diff(report)
        } else if config.output == Columns {
          println("Changed matched rows by column:")
          let columns = report.column_changes()
          if columns.is_empty() {
            println("  (none)")
          }
          for entry in columns {
            println("  \{Json::string(entry.0).stringify()}: \{entry.1}")
          }
        }
      } else {
        let document = Json::object({
          "schema_version": Json::number(1.0),
          "report": @json.ToJson::to_json(report),
          "gate": @json.ToJson::to_json(decision),
        })
        println(document.stringify(indent=2))
      }
      if !decision.passed {
        set_exit_status(1)
      }
    }
  }
}
