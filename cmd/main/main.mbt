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
fn main {
  let args = @env.args()
  let supplied = args[2:]
  if supplied is ["--help"] {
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
        message,
      })
      return
    }
  }
  match execute(config) {
    Err(error) => fail(error)
    Ok((report, decision)) => {
      let document = Json::object({
        "schema_version": Json::number(1.0),
        "report": @json.ToJson::to_json(report),
        "gate": @json.ToJson::to_json(decision),
      })
      println(document.stringify(indent=2))
      if !decision.passed {
        set_exit_status(1)
      }
    }
  }
}
