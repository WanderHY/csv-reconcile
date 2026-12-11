///|
/// Translate a policy to the same options used by the interactive command.
fn policy_options(text : String) -> Result[Array[String], String] {
  let document = @json.parse(
    text[:],
    reject_duplicate_keys=true,
    preserve_number_repr=true,
  ) catch {
    error => return Err("Invalid JSON: \{error}.")
  }
  guard document is Object(fields) else {
    return Err("Expected a JSON object with a keys array.")
  }
  guard fields.get("keys") is Some(Array(keys)) && !keys.is_empty() else {
    return Err("keys must be a non-empty array of column names.")
  }
  let options = []
  for name, value in fields {
    match name {
      "keys" | "protect" | "except_from_limit" => {
        guard value is Array(columns) else {
          return Err("\{name} must be an array of column names.")
        }
        let flag = match name {
          "keys" => "--key"
          "protect" => "--protect"
          _ => "--except-from-limit"
        }
        for index, entry in columns {
          guard entry is String(column) else {
            return Err("\{name}[\{index}] must be a string.")
          }
          options.push(flag + "=" + column)
        }
      }
      "max_added" | "max_removed" | "max_changed" => {
        guard value is Number(_, repr=Some(raw)) else {
          return Err("\{name} must be a nonnegative integer.")
        }
        options.push("--" + name.replace_all(old="_", new="-"))
        options.push(raw)
      }
      "check" | "same_columns" =>
        match value {
          True =>
            options.push(
              if name == "check" {
                "--check"
              } else {
                "--same-columns"
              },
            )
          False => ()
          _ => return Err("\{name} must be true or false.")
        }
      _ => return Err("Unknown policy field \{Json::string(name).stringify()}.")
    }
  }
  Ok(options)
}

///|
fn parse_config(args : ArrayView[String]) -> Result[Config, @reconcile.Issue] {
  let policy = match args {
    [_, _, "--policy", path] => Some((path, None))
    [_, _, "--policy", path, mode] | [_, _, mode, "--policy", path] if mode ==
      "--summary" ||
      mode == "--diff" ||
      mode == "--columns" => Some((path, Some(mode)))
    _ => None
  }
  guard policy is Some((path, output_flag)) else {
    return parse_inline_config(args).map_err(message => {
      code: "invalid-arguments",
      source: "configuration",
      line: None,
      message: message + " Run with --help for usage and an example.",
    })
  }
  let contents = match read_utf8_file(path, "policy", kind="Policy") {
    Ok(contents) => contents
    Err(issue) => return Err(issue)
  }
  let config = policy_options(contents).bind(options => {
    let expanded = [args[0], args[1]]
    expanded.append(options)
    if output_flag is Some(flag) {
      expanded.push(flag)
    }
    parse_inline_config(expanded[:])
  })
  config.map_err(message => {
    code: "invalid-policy",
    source: "policy",
    line: None,
    message: "\{Json::string(path).stringify()}: \{message}",
  })
}
