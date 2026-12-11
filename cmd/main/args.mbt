///|
priv struct Config {
  baseline : String
  candidate : String
  keys : Array[String]
  output : Output
  gate : @reconcile.Gate
}

///|
#derive(Eq)
priv enum Output {
  JsonReport
  Summary
  Columns
  Diff
}

///|
let usage : String =
  #|Usage: csv-reconcile BASELINE.csv CANDIDATE.csv --key COLUMN [OPTIONS]
  #|       csv-reconcile BASELINE.csv CANDIDATE.csv --policy FILE.json [--summary | --diff | --columns]
  #|
  #|  --key COLUMN        Primary key column. Repeat for a composite key.
  #|                      Use --key=NAME, --protect=NAME or --except-from-limit=NAME
  #|                      for column names beginning with --.
  #|  --policy FILE       Load keys and release rules from a UTF-8 JSON object.
  #|  --check             Reject added, removed or changed rows and changed column names.
  #|                      Reordering alone passes.
  #|  --max-added N       Allow at most N records to be added.
  #|  --max-removed N     Allow at most N records to be removed.
  #|  --max-changed N     Allow at most N matched records with counted changes.
  #|  --except-from-limit COLUMN  Exempt a column from --max-changed only. Repeatable.
  #|  --summary           Print counts and gate results as text instead of full JSON.
  #|  --diff              Print counts, gate results, keys and changed values as text.
  #|  --columns           Rank changed columns by matched-row count, without cell values.
  #|  --same-columns      Require the same column names in both snapshots.
  #|  --protect COLUMN    Reject value changes or removal of this non-key column.
  #|                      Repeat to protect multiple columns.
  #|  -h, --help          Show this help.
  #|
  #|Try from the repository root:
  #|  moon run cmd/main -- examples/inventory/baseline.csv examples/inventory/candidate.csv --key warehouse --key sku --summary
  #|
  #|Exit status: 0 passed, 1 rejected by release rules, 2 invalid input or options.

///|
fn parse_limit(option : String, value : String) -> Result[Int32, String] {
  if value.is_empty() || value.iter().any(char => char < '0' || char > '9') {
    return Err("\{option} expects a nonnegative decimal integer.")
  }
  Ok(@string.parse_int(value[:], radix=10)) catch {
    _ => Err("\{option} must be at most 2147483647.")
  }
}

///|
fn parse_inline_config(args : ArrayView[String]) -> Result[Config, String] {
  if args.length() < 2 {
    return Err(
      "Provide a baseline file, a candidate file, and at least one --key.",
    )
  }
  let keys = []
  let protected_columns = []
  let except_from_limit = []
  let limits : Map[String, Int32] = Map([])
  let mut output = JsonReport
  let mut require_same_columns = false
  let mut check = false
  let mut index = 2
  while index < args.length() {
    let token = args[index]
    index += 1
    let (option, inline_column) = match token.split_once("=") {
      Some((flag, value)) if flag == "--key" ||
        flag == "--protect" ||
        flag == "--except-from-limit" =>
        (flag.to_owned(), Some(value.to_owned()))
      _ => (token, None)
    }
    match option {
      "--same-columns" => require_same_columns = true
      "--check" => check = true
      "--policy" =>
        return Err(
          "--policy requires one file and accepts one output mode (--summary, --diff or --columns).",
        )
      "--summary" | "--diff" | "--columns" => {
        let mode = match option {
          "--summary" => Summary
          "--columns" => Columns
          _ => Diff
        }
        if output != JsonReport && output != mode {
          return Err("Choose one of --summary, --diff or --columns.")
        }
        output = mode
      }
      "--key"
      | "--protect"
      | "--except-from-limit"
      | "--max-added"
      | "--max-removed"
      | "--max-changed" => {
        let value = match inline_column {
          Some(column) => column
          None => {
            if index == args.length() || args[index].has_prefix("--") {
              return Err("\{option} requires a value.")
            }
            let next = args[index]
            index += 1
            next
          }
        }
        match option {
          "--key" => keys.push(value)
          "--protect" => protected_columns.push(value)
          "--except-from-limit" => except_from_limit.push(value)
          _ => {
            if limits.contains(option) {
              return Err("\{option} can only be specified once.")
            }
            match parse_limit(option, value) {
              Ok(limit) => limits[option] = limit
              Err(error) => return Err(error)
            }
          }
        }
      }
      _ => return Err("Unknown option \{Json::string(option).stringify()}.")
    }
  }
  if keys.is_empty() {
    return Err("Specify at least one --key column.")
  }
  if check {
    if !except_from_limit.is_empty() {
      return Err(
        "--check counts every shared non-key column. Remove --check to use --except-from-limit.",
      )
    }
    for flag in ["--max-added", "--max-removed", "--max-changed"] {
      if limits.get(flag) is Some(n) && n != 0 {
        return Err(
          "--check sets \{flag} to 0. Remove --check to allow changes.",
        )
      }
      limits[flag] = 0
    }
  }
  let max_added = limits.get("--max-added")
  let max_removed = limits.get("--max-removed")
  let max_changed = limits.get("--max-changed")
  Ok({
    baseline: args[0],
    candidate: args[1],
    keys,
    output,
    gate: @reconcile.Gate::new(
      max_added?,
      max_removed?,
      max_changed?,
      except_from_limit~,
      require_same_columns=require_same_columns || check,
      protected_columns~,
    ),
  })
}
