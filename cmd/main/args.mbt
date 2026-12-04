///|
priv struct Config {
  baseline : String
  candidate : String
  keys : Array[String]
  gate : @reconcile.Gate
}

///|
let usage : String =
  #|Usage: csv-reconcile BASELINE.csv CANDIDATE.csv --key COLUMN [OPTIONS]
  #|
  #|  --key COLUMN        Primary key column. Repeat for a composite key.
  #|  --max-added N       Allow at most N records to be added.
  #|  --max-removed N     Allow at most N records to be removed.
  #|  --same-columns      Require the same column names in both snapshots.
  #|  --protect COLUMN    Reject value changes or removal of this non-key column.
  #|                      Repeat to protect multiple columns.
  #|  --help              Show this help.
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
fn parse_config(args : ArrayView[String]) -> Result[Config, String] {
  if args.length() < 2 {
    return Err(
      "Provide a baseline file, a candidate file, and at least one --key.",
    )
  }
  let keys = []
  let protected_columns = []
  let mut max_added = None
  let mut max_removed = None
  let mut require_same_columns = false
  let mut index = 2
  while index < args.length() {
    let option = args[index]
    index += 1
    match option {
      "--same-columns" => require_same_columns = true
      "--key" | "--protect" | "--max-added" | "--max-removed" => {
        if index == args.length() {
          return Err("\{option} requires a value.")
        }
        let value = args[index]
        index += 1
        match option {
          "--key" => keys.push(value)
          "--protect" => protected_columns.push(value)
          _ => {
            let current = if option == "--max-added" {
              max_added
            } else {
              max_removed
            }
            if current is Some(_) {
              return Err("\{option} can only be specified once.")
            }
            match parse_limit(option, value) {
              Ok(limit) =>
                if option == "--max-added" {
                  max_added = Some(limit)
                } else {
                  max_removed = Some(limit)
                }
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
  Ok({
    baseline: args[0],
    candidate: args[1],
    keys,
    gate: @reconcile.Gate::new(
      max_added?,
      max_removed?,
      require_same_columns~,
      protected_columns~,
    ),
  })
}
