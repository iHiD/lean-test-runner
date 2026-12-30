# Reads the output of `lean --json`, one message a line, and writes either the messages as Lean
# prints them without --json, or the errors as @error_raised events.
# $mode: "text" or "events"

def escape: gsub("\\\\"; "\\\\") | gsub("\t"; "\\t") | gsub("\n"; "\\n") | gsub("\r"; "\\r");

# Lean names some errors, such as lean.unknownIdentifier, and prints the name after "error".
def name: if (.kind // "") | endswith("._namedError") then .kind | rtrimstr("._namedError") else "" end;

def text:
  if .severity == "information" then .data
  else "\(.fileName):\(.pos.line):\(.pos.column): \(.severity)\(if name != "" then "(\(name))" else "" end): \(.data)"
  end
  | if endswith("\n") then . else . + "\n" end;

[split("\n")[] | select(length > 0) | (try fromjson catch .)] as $messages
| if $mode == "text" then
    $messages[] | if type == "string" then . + "\n" else text end
  else
    # Lean can report the same error twice.
    ($messages | map(select(type == "object" and .severity == "error"))
      | reduce .[] as $m ([]; if any(.[]; . == $m) then . else . + [$m] end)) as $errors
    # After a syntax error Lean still checks what it parsed, so the errors that follow from it
    # would only confuse. Lean marks a syntax error with keepFullRange.
    | ($errors | map(select(.keepFullRange == true))) as $syntax
    | (if ($syntax | length) > 0 then [$syntax[0] | .worlds_kind = "syntax"] else $errors | map(.worlds_kind = "compile") end)
    | .[]
    | [ "@error_raised", .worlds_kind, (.pos.line | tostring), name, (.data | escape),
        "file", (.fileName | ltrimstr("./")), "start_column", (.pos.column + 1 | tostring) ]
      + (if .endPos then ["end_line", (.endPos.line | tostring), "end_column", (.endPos.column + 1 | tostring)] else [] end)
      + ["raw", (text | rtrimstr("\n") | escape)]
    | join("\t") + "\n"
  end
