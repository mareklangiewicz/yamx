# The YAMX typed resolver (#25) for the shell core: yamx_parse --resolver
# yamx-typed.awk. It reads only spellings that common YAML 1.1 and 1.2 readers
# all read the same way (#18) and writes records of kind str, int, bool or null.
# A str record holds the exact decoded string: the bytes the core accepts,
# plus LF, TAB and CR (#22).
# Names other than the two hooks start with typed__.

# Reject with a code; the core adds the line and the path.
function typed__reject(code, message) {
  yamx_code = code
  yamx_message = message
  return ""
}
# 1.1 readers turn these into booleans or null in any case form.
function typed__excluded(s,    lower) {
  lower = tolower(s)
  return lower == "null" || lower == "true" || lower == "false" || lower == "yes" || lower == "no" ||
    lower == "on" || lower == "off" || lower == "y" || lower == "n"
}
# A plain scalar reads as itself exactly when this holds; the words null, true
# and false are excluded, and integers never start with a letter, _ or /.
function typed__plainstring(s) {
  # A string regex: BusyBox awk reads \/ inside brackets as \ or /.
  return s ~ "^[A-Za-z_/]" && !typed__excluded(s)
}
# The range is checked on the digits, so no conversion can round first.
function typed__safe(s,    digits) {
  digits = substr(s, 1, 1) == "-" ? substr(s, 2) : s
  return length(digits) < 16 || (length(digits) == 16 && (digits "") <= "9007199254740991")
}
# A double-quoted scalar is a string. Whole-string substitutions keep the cost
# linear: escaped backslashes become \001 (the core accepts no control byte,
# so it cannot occur), every remaining backslash must start one of the other
# four escapes, and all five are then decoded. The other YAML escapes wait for
# a real need (#22).
function typed__string(s) {
  s = substr(s, 2, length(s) - 2)
  gsub(/\\\\/, "\001", s)
  if (s ~ /\\[^"ntr]/) return typed__reject("E_ESCAPE", "only \\\" \\\\ \\n \\t and \\r are escapes")
  gsub(/\\"/, "\"", s)
  gsub(/\\n/, "\n", s)
  gsub(/\\t/, "\t", s)
  gsub(/\\r/, "\r", s)
  # A lone backslash: gawk and mawk would keep both of "\\\\".
  gsub(/\001/, "\\", s)
  yamx_kind = "str"
  return s
}
# An int spelling within range: the kind and value, or a rejection.
function typed__int(s) {
  if (!typed__safe(s)) return typed__reject("E_RANGE", "integers are limited to +-(2^53-1)")
  yamx_kind = "int"
  return s
}
function from_scalar(s) {
  if (substr(s, 1, 1) == "\"") return typed__string(s)
  if (s == "null") {
    yamx_kind = "null"
    return ""
  }
  if (s == "true" || s == "false") {
    yamx_kind = "bool"
    return s
  }
  if (s == "-0") return typed__reject("E_RANGE", "-0 is not an integer in every reader")
  if (s ~ /^(0|-?[1-9][0-9]*)$/) return typed__int(s)
  if (!typed__plainstring(s))
    return typed__reject("E_SPELLING", "unsupported plain spelling; double-quote a string")
  yamx_kind = "str"
  return s
}
# Plain when it reads back as the same string, otherwise double-quoted with
# UTF-8 raw and only the five escapes. The core checks the result again.
function typed__write(s) {
  if (!yamx_is_string(s))
    return typed__reject("E_STRING", "strings hold LF, TAB, CR and the characters the core accepts")
  if (yamx_is_scalar(s) && typed__plainstring(s)) return s
  gsub(/[\\"]/, "\\\\&", s)
  # The backslash of \n, \t and \r goes in through \001 (no input byte), as
  # in typed__string: BusyBox drops the one in a "\\t" replacement.
  gsub(/\n/, "\001n", s)
  gsub(/\t/, "\001t", s)
  gsub(/\r/, "\001r", s)
  gsub(/\001/, "\\", s)
  return "\"" s "\""
}
function to_scalar(kind, value) {
  if (kind == "str") return typed__write(value)
  if (kind == "int") {
    if (value !~ /^(0|-?[1-9][0-9]*|-0)$/) return typed__reject("E_VALUE", "expected a decimal integer")
    return typed__int(value == "-0" ? "0" : value) # writers judge the value (#29)
  }
  if (kind == "bool") {
    if (value != "true" && value != "false") return typed__reject("E_VALUE", "expected true or false")
    return value
  }
  if (kind == "null") {
    if (value != "") return typed__reject("E_VALUE", "a null record has an empty value")
    return "null"
  }
  return typed__reject("E_VALUE", "typed records are str, int, bool or null")
}
