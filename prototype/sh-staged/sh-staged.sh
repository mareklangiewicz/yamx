# PROTOTYPE, throwaway: sh-staged v2, readable rule tables compiled into
# shell functions. POSIX sh for dash, Bash, native zsh and BusyBox ash.
# shellcheck shell=sh disable=SC2016,SC1003
# SC2016: a rule subject such as '$1' is code, expanded when the case runs.
# SC1003: the lint matches a lone backslash, '\'.
#
# A rule table is a quoted heredoc, one rule per line:
#
#   shc_matcher yamx__reserved '$1' <<'RULES'
#   # YAML 1.1 reads these as booleans or null
#   [Nn][Uu][Ll][Ll] | [Yy] | [Nn]   => return 0
#   *                                => return 1
#   RULES
#
# PATTERN is a case pattern exactly as written in code: no extra quoting
# layer. ACTION is shell code, run with the function's own arguments.
# Rules are tried in order and the first match wins, as in case. Blank lines
# and lines starting with # are skipped.
#
# What compiling adds over writing the case by hand:
# - one shape for every rule table, so the grammar can be read as data;
# - a lint that rejects a backslash outside quotes in a PATTERN, which
#   musl's dash reads as a literal inside brackets (yamx #31): write
#   literals quoted, and keep byte classes in variables ([$class]);
# - shc_show NAME prints a table and the code made from it;
# - shc_rules gives the case text alone, to splice into a larger function
#   (see the argument scanner in README.md).
#
# Trust boundary: the three evals below (set, get and define by name) are the
# only ones. Each takes a name that passed shc_name and text the program
# itself wrote, never input data.
# Names starting with shc_ are the library's.

# Whether $1 is a shell name.
shc_name() {
  case $1 in '' | [!A-Za-z_]* | *[!A-Za-z0-9_]*) return 1 ;; esac
}

# Set the variable named $1 to $2.
shc_set() {
  shc_name "$1" || { shc__error "not a name: $1"; return 2; }
  eval "$1=\$2"
}

# Set the variable named $1 to the value of the variable named $2.
shc_get() {
  if ! shc_name "$1" || ! shc_name "$2"; then shc__error "not a name: $1 $2"; return 2; fi
  eval "$1=\${$2-}"
}

# Define function $1 with body $2.
shc_define() {
  shc_name "$1" || { shc__error "not a name: $1"; return 2; }
  eval "$1() {
$2
}" || { shc__error "cannot define $1"; return 2; }
  shc_set "shc_code_$1" "$2"
}

shc__error() { printf 'sh-staged: %s\n' "$1" >&2; }

# Set $1 to $2 single-quoted, for splicing a literal into code.
shc_quote() {
  shc__s=$2 shc__q=
  while :; do
    case $shc__s in
      *"'"*)
        shc__q=$shc__q${shc__s%%"'"*}"'\\''"
        shc__s=${shc__s#*"'"} ;;
      *) break ;;
    esac
  done
  shc_set "$1" "'$shc__q$shc__s'"
}

# Whether pattern $1 is free of backslashes outside quotes. Runs once per
# rule at compile time, so a loop over characters costs nothing that matters.
shc__lint() {
  shc__p=$1 shc__in=
  while [ -n "$shc__p" ]; do
    shc__c=${shc__p%"${shc__p#?}"}
    shc__p=${shc__p#?}
    case $shc__in$shc__c in
      "'") shc__in="'" ;;
      "''") shc__in= ;;
      '"') shc__in='"' ;;
      '""') shc__in= ;;
      '\') return 1 ;;
    esac
  done
}

# Read a rule table from standard input and set shc_out to the case
# statement over subject $2 (code, such as '$1'). Keeps the table, for
# shc_show, in shc_table_$1.
shc_rules() {
  [ -z "${ZSH_VERSION-}" ] || emulate -L sh
  shc_name "$1" || { shc__error "not a name: $1"; return 2; }
  shc__arms='' shc__table='' shc__n=0
  while IFS= read -r shc__line || [ -n "$shc__line" ]; do
    shc__n=$((shc__n + 1))
    shc__t=${shc__line#"${shc__line%%[! ]*}"}
    case $shc__t in '' | '#'*) shc__table=$shc__table$shc__line'
'; continue ;; esac
    case $shc__t in
      *' => '*) ;;
      *) shc__error "$1 rule $shc__n: expected PATTERN => ACTION: $shc__t"; return 2 ;;
    esac
    shc__pat=${shc__t%% => *}
    shc__act=${shc__t#* => }
    shc__pat=${shc__pat%"${shc__pat##*[! ]}"}
    shc__act=${shc__act#"${shc__act%%[! ]*}"}
    shc__lint "$shc__pat" ||
      { shc__error "$1 rule $shc__n: quote the literal; no backslash outside quotes: $shc__pat"; return 2; }
    shc__table=$shc__table$shc__line'
'
    shc__arms="$shc__arms
    $shc__pat) $shc__act ;;"
  done
  shc_set "shc_table_$1" "$shc__table"
  shc_out="  case $2 in$shc__arms
  esac"
}

# Compile the rule table on standard input into function $1, matching $2.
shc_matcher() {
  shc_rules "$1" "$2" || return
  shc_define "$1" "$shc_out"
}

# Print the rule table behind function $1 and the code made from it.
shc_show() {
  shc_get shc__tab "shc_table_$1" || return
  shc_get shc__code "shc_code_$1" || return
  # shellcheck disable=SC2154 # set by shc_get
  printf '# rules\n%s# code\n%s() {\n%s\n}\n' "$shc__tab" "$1" "$shc__code"
}
