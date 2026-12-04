///|
extern "js" fn write_error(line : String) -> Unit =
  #| (line) => { process.stderr.write(line + "\n"); }

///|
extern "js" fn set_exit_status(code : Int32) -> Unit =
  #| (code) => { process.exitCode = code; }

///|
fn read_snapshot(
  path : String,
  source : String,
) -> Result[String, @reconcile.Issue] {
  let bytes = @fs.read_file_to_bytes(path) catch {
    _ =>
      return Err({
        code: "unreadable-file",
        source,
        line: None,
        message: "Cannot read CSV file \{Json::string(path).stringify()}.",
      })
  }
  Ok(@utf8.decode(bytes[:], ignore_bom=true)) catch {
    _ =>
      Err({
        code: "invalid-utf8",
        source,
        line: None,
        message: "CSV files must be valid UTF-8.",
      })
  }
}

///|
fn execute(
  config : Config,
) -> Result[(@reconcile.Report, @reconcile.Decision), @reconcile.Issue] {
  let before = match read_snapshot(config.baseline, "baseline") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let after = match read_snapshot(config.candidate, "candidate") {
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
fn main {
  let args = @env.args()
  let supplied = args[2:]
  if supplied is ["--help"] || supplied is ["-h"] {
    println(usage)
    return
  }
  let config = match parse_config(supplied) {
    Ok(config) => config
    Err(message) => {
      fail({
        code: "invalid-arguments",
        source: "configuration",
        line: None,
        message: message + " Run with --help for usage and an example.",
      })
      return
    }
  }
  match execute(config) {
    Err(error) => fail(error)
    Ok((report, decision)) => {
      if config.summary {
        print_summary(report, config.gate, decision)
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
