# shellcheck shell=sh disable=SC2016,SC3043,SC2086,SC2030,SC2031,SC2034,SC2154,SC1003,SC2141
# ShellCheck: field splitting under set -f is how this file parses (SC2086),
# operations run in subshell bodies by design (SC2030, SC2031), functions
# share state through globals (SC2034, SC2154), and IFS='\' splits on
# backslashes (SC1003, SC2141). `local` is in all four shells (SC3043).
# YAMX core library (#24) for YAM(M) and YAM(B), in POSIX shell builtins
# alone (ADR 0001), for dash, Bash, native zsh and BusyBox ash.
# Source it, then call yamx_validate, yamx_parse or yamx_generate:
#
#   . ./yamx.sh
#   yamx_parse [--profile M|B] [--sep C] [--rs C] [--resolver raw|typed|NAME] FILE|-
#
# It only defines functions. Each has a subshell body, so its locale, options,
# umask, traps and variables never leak into the caller. It uses `local`,
# which all four shells support. Input is never evaluated as code.
#
# Parse output is one record per node, in preorder:
#   depth SEP kind SEP key SEP value RS
# RS is LF unless --rs picks another C0 control byte (#22).
# Kinds are map, seq and scalar (or a resolver's kinds); under the raw
# resolver a scalar record's value is the scalar itself, quotes included. The
# value is the last field, so it may contain SEP.
#
# A resolver NAME is two shell functions (`typed` needs yamx-typed.sh):
#   NAME_from_scalar SCALAR      sets yamx_value, and may set yamx_kind
#                                (preset to scalar)
#   NAME_to_scalar KIND VALUE    sets yamx_value to the scalar to write
# Either rejects by setting yamx_code and yamx_message and returning 1; the
# core adds the line, and on parse the path. A hook that returns nonzero
# without a code is a resolver failure (E_IO, exit 2). Hooks may call
# yamx_is_scalar TEXT and yamx_is_string TEXT. Names starting with yamx_ are
# the library's.
#
# Preconditions (ADR 0001): input holds no NUL byte, which dash, Bash and ash
# read silently drops, and stays unchanged while it is read. Each operation
# reads its input twice: pass 1 checks everything, and pass 2 writes, so
# invalid input never publishes partial output. Standard input is therefore
# staged once into a private directory with cat, mkdir and rm, the only
# programs the core runs, and only for `-`.
#
# The only evals are sh-staged's three: set, get and define by name, each
# behind a name check. Data passes by name (\$var), never as code.

# @staged-begin (sh-staged.sh, inlined like dist/ would)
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
# - shc_rules gives the case text alone, and shc_splice puts it into a
#   larger function (see the argument scanner in probe.sh);
# - shc_tables lists every table, so a lint step can check the code made
#   from each (ShellCheck cannot see actions inside a heredoc).
#
# Trust boundary: the three evals below (set, get and define by name) are the
# only ones. Each takes a name that passed shc_name and text the program
# itself wrote, never input data.
# Names starting with shc_ are the library's.

# Whether $1 is a shell name.
shc_name() {
  case $1 in '' | [!A-Za-z_]* | *[!A-Za-z0-9_]*) return 1 ;; esac
}

# Set the variable named $1 to $2. shc_set and shc_get repeat shc_name's
# case: they run once per node in a parser, and in Bash a function call
# costs about five times the check (measured).
shc_set() {
  case $1 in '' | [!A-Za-z_]* | *[!A-Za-z0-9_]*) shc__error "not a name: $1"; return 2 ;; esac
  eval "$1=\$2"
}

# Set the variable named $1 to the value of the variable named $2.
shc_get() {
  case $1 in '' | [!A-Za-z_]* | *[!A-Za-z0-9_]*) shc__error "not a name: $1"; return 2 ;; esac
  case $2 in '' | [!A-Za-z_]* | *[!A-Za-z0-9_]*) shc__error "not a name: $2"; return 2 ;; esac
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
  shc_tables="${shc_tables-}${shc_tables:+ }$1"
  shc_out="  case $2 in$shc__arms
  esac"
}

# Compile the rule table on standard input into function $1, matching $2.
shc_matcher() {
  shc_rules "$1" "$2" || return
  shc_define "$1" "$shc_out"
}

# Define function $1 from the code on standard input, where a line that is
# @rules alone stands for the case statement of the last shc_rules, indented
# as far as @rules is: a table spliced into a larger function, such as a
# loop over arguments. The code is a quoted heredoc too, so it needs no
# escapes.
shc_splice() {
  [ -z "${ZSH_VERSION-}" ] || emulate -L sh
  shc__code=''
  while IFS= read -r shc__line || [ -n "$shc__line" ]; do
    shc__ind=${shc__line%%[! ]*}
    if [ "${shc__line#"$shc__ind"}" = @rules ]; then
      shc__s=$shc_out shc__line=
      while :; do
        shc__line=$shc__line$shc__ind${shc__s%%"$shc__nl"*}
        case $shc__s in *"$shc__nl"*) shc__s=${shc__s#*"$shc__nl"} shc__line=$shc__line$shc__nl ;; *) break ;; esac
      done
    fi
    shc__code=$shc__code${shc__code:+$shc__nl}$shc__line
  done
  shc_define "$1" "$shc__code"
}
shc__nl='
'

# Print the rule table behind function $1 and the code made from it.
shc_show() {
  shc_get shc__tab "shc_table_$1" || return
  shc_get shc__code "shc_code_$1" || return
  # shellcheck disable=SC2154 # set by shc_get
  printf '# rules\n%s# code\n%s() {\n%s\n}\n' "$shc__tab" "$1" "$shc__code"
}
# @staged-end

yamx_validate() ( yamx__main validate "$@" )
yamx_parse() ( yamx__main parse "$@" )
yamx_generate() ( yamx__main generate "$@" )

# Bytes and byte classes, made once when the file is sourced.
yamx__bytes() {
  yamx__ctrl=$(printf '\001-\037\177')
  # The C0 controls that can end records; records and typed strings may
  # also hold TAB, CR and LF (#22).
  yamx__c0=$(printf '\001-\010\013\014\016-\037')
  yamx__rctrl=$yamx__c0$(printf '\177')
  yamx__high=$(printf '\200-\377')
  yamx__lead=$(printf '\302-\364')
  yamx__lead2=$(printf '\302-\337')
  yamx__lead3=$(printf '\340-\357')
  yamx__lead4=$(printf '\360-\364')
  yamx__bad=$(printf '\300\301\365-\377')
  yamx__r809f=$(printf '\200-\237')
  yamx__ra0bf=$(printf '\240-\277')
  yamx__r808f=$(printf '\200-\217')
  yamx__r90bf=$(printf '\220-\277')
  yamx__xc2=$(printf '\302') yamx__xe0=$(printf '\340') yamx__xed=$(printf '\355')
  yamx__xf0=$(printf '\360') yamx__xf4=$(printf '\364')
  yamx__u2028=$(printf '\342\200\250') yamx__u2029=$(printf '\342\200\251')
  yamx__bom=$(printf '\357\273\277') yamx__ufffe=$(printf '\357\277\276') yamx__uffff=$(printf '\357\277\277')
  yamx__contifs=$(printf '\200\201\202\203\204\205\206\207\210\211\212\213\214\215\216\217')
  yamx__contifs=$yamx__contifs$(printf '\220\221\222\223\224\225\226\227\230\231\232\233\234\235\236\237')
  yamx__contifs=$yamx__contifs$(printf '\240\241\242\243\244\245\246\247\250\251\252\253\254\255\256\257')
  yamx__contifs=$yamx__contifs$(printf '\260\261\262\263\264\265\266\267\270\271\272\273\274\275\276\277')
  yamx__tab=$(printf '\t') yamx__cr=$(printf '\r') yamx__lf='
'
  # Every printable ASCII character but letters, digits and _.
  yamx__punct=' !"#$%&'"'"'()*+,-./:;<=>?@[\]^`{|}~'
  # Bracket classes live in variables, used unquoted as [$class]: Alpine's
  # dash (musl) reads a backslash-escaped character inside brackets as a
  # backslash too (measured), so no class escapes one, and none holds a
  # backslash, which is matched with a quoted '\' instead. A leading ] is a
  # member, and no [ starts a [: class.
  yamx__indicator=']?:,[{}#&*!|>'"'"'"%@` '
  yamx__keyfirst='A-Za-z_$/'
  yamx__keyrest='A-Za-z0-9_$./-'
  yamx__notsep='A-Za-z0-9_$./ -'
  yamx__printable=' -~'
}
yamx__bytes
# The size caps (profile parameters): a YAML line, and a record, which also
# holds its depth and kind. Within them, plain parameter expansions stay
# cheap even where their cost grows with the square of the length.
yamx__maxline=1024 yamx__maxrecord=2048

# The options of every entry point (the operations, yamx_json, the CLI), into
# the caller's variables profile, sep, rs and resolver, which it presets. $1
# operands follow them; the number of words they took, in yamx__nopt.
shc_rules yamx__options '$1' <<'RULES'
--profile     => profile=$2
--sep         => sep=$2
--rs          => rs=$2
--resolver    => resolver=$2
--            => yamx__nopt=$((yamx__nopt + 1)); break
*             => break
RULES
shc_splice yamx__options <<'CODE'
  local operands=$1
  shift
  yamx__nopt=0
  while [ "$#" -gt "$operands" ]; do
  @rules
    shift 2
    yamx__nopt=$((yamx__nopt + 2))
  done
CODE

yamx__main() (
  [ -z "${ZSH_VERSION-}" ] || { emulate -L sh; setopt localoptions no_multibyte; }
  LC_ALL=C
  export LC_ALL
  set +eu
  set -f
  yamx__op=$1
  shift
  usage() {
    printf 'usage: %s\n' "${yamx__usage:-yamx_$yamx__op [--profile M|B] [--sep C] [--rs C] [--resolver raw|typed|NAME] FILE|-}" >&2
    [ -z "$1" ] || printf '%s\n' "$1" >&2
    exit 2
  }
  profile=B sep='|' rs=$yamx__lf resolver=
  yamx__options 1 "$@"
  shift "$yamx__nopt"
  [ "$#" -eq 1 ] || usage ''
  case $profile in M|B) ;; *) usage "unknown profile: $profile" ;; esac
  yamx__sep "$sep" || usage 'unsupported separator'
  yamx__rs "$rs" || usage 'unsupported record terminator'
  if [ "$yamx__op" = generate ] && [ -z "$resolver" ]; then
    usage 'generate requires --resolver'
  fi
  case $resolver in
    '') ;;
    raw) resolver=yamx__raw ;;
    typed) resolver=yamx_typed ;;
    [!A-Za-z_]* | *[!A-Za-z0-9_]*) usage "unknown resolver: $resolver" ;;
  esac
  if [ -n "$resolver" ]; then
    if ! command -v "${resolver}_from_scalar" > /dev/null 2>&1 || ! command -v "${resolver}_to_scalar" > /dev/null 2>&1; then
      usage "unknown resolver: $resolver (define ${resolver}_from_scalar and ${resolver}_to_scalar)"
    fi
  fi
  yamx__profile=$profile yamx__sep=$sep yamx__rs=$rs yamx__resolver=$resolver
  yamx__open "$1"
  if [ "$yamx__op" = generate ]; then
    (yamx__gen check) || yamx__finish "$?"
    yamx__gen write
  else
    (yamx__scan check) || yamx__finish "$?"
    [ "$yamx__op" = validate ] || yamx__scan emit
    [ "$yamx__op" != visit ] || "$yamx__write"
  fi
  yamx__finish 0
)

# The input file, or standard input staged once: every operation reads its
# input twice. umask protects the staged copy; mkdir is the atomic ownership
# check.
yamx__open() {
  yamx__file=$1 yamx__workspace=
  if [ "$1" != - ]; then
    if [ ! -f "$1" ] || [ ! -r "$1" ]; then yamx__io 'expected a readable regular file or -'; fi
    return
  fi
  umask 077
  local attempt=0
  while ! mkdir "${TMPDIR:-/tmp}/yamx.$$.$attempt" 2> /dev/null; do
    attempt=$((attempt + 1))
    [ "$attempt" -lt 10 ] || yamx__io 'cannot create temporary directory'
  done
  yamx__workspace=${TMPDIR:-/tmp}/yamx.$$.$attempt
  # Every exit below goes through yamx__finish, so cleanup never depends on
  # how a shell runs EXIT traps inside functions. Signals still clean up.
  trap 'yamx__finish 2' HUP INT TERM PIPE
  yamx__file=$yamx__workspace/input
  cat > "$yamx__file" || yamx__io 'cannot stage standard input'
}
yamx__finish() {
  [ -z "$yamx__workspace" ] || rm -rf "$yamx__workspace"
  exit "$1"
}
yamx__io() {
  printf 'E_IO: %s\n' "$1" >&2
  yamx__finish 2
}

# Whether $1 can separate records: it can never occur in a depth, kind or
# plain key. That is TAB, or one printable character other than a space,
# letter, digit or _ $ . / -; a quoted key holding it is E_RECORD (#22).
# Under LC_ALL=C, which yamx__main sets.
shc_matcher yamx__sep '$1' <<'RULES'
"$yamx__tab"         => return 0
[$yamx__notsep]      => return 1
[[:print:]]          => return 0
*                    => return 1
RULES

# Whether $1 can end records: LF, or one C0 control byte that no value can
# hold, so not NUL (no shell argument holds it), TAB or CR (#22).
shc_matcher yamx__rs '$1' <<'RULES'
"$yamx__lf" | [$yamx__c0]    => return 0
*                            => return 1
RULES

# Whether $1 is well-formed UTF-8 (Unicode table 3-7) among single bytes:
# overlong forms, surrogates and code points above U+10FFFF by substring,
# structure by splitting on continuation bytes, one field per lead byte.
yamx__utf8() {
  case $1 in *[$yamx__high]*) ;; *) return 0 ;; esac
  case $1 in
    *[$yamx__bad]* | *"$yamx__xe0"[$yamx__r809f]* | *"$yamx__xed"[$yamx__ra0bf]* | \
    *"$yamx__xf0"[$yamx__r808f]* | *"$yamx__xf4"[$yamx__r90bf]*) return 1 ;;
  esac
  # GAP (ADR 0001): zsh 5.9 does not split on high bytes in IFS (measured),
  # so zsh gets only the substring checks above.
  [ -z "${ZSH_VERSION-}" ] || return 0
  local ifs=$IFS need=0 first=1 f
  IFS=$yamx__contifs
  set -- ${1}x
  IFS=$ifs
  for f do
    if [ -z "$first" ]; then
      [ "$need" -gt 0 ] || return 1
      need=$((need - 1))
    fi
    first=
    [ -n "$f" ] || continue
    [ "$need" -eq 0 ] || return 1
    case $f in *[$yamx__lead]?*) return 1 ;; esac
    case $f in
      *[$yamx__lead2]) need=1 ;;
      *[$yamx__lead3]) need=2 ;;
      *[$yamx__lead4]) need=3 ;;
    esac
  done
  [ "$need" -eq 0 ]
}
# Whether the UTF-8 in $1 holds only characters the core accepts: no C1
# control, U+2028, U+2029, U+FEFF, U+FFFE or U+FFFF (#22).
yamx__utf8text() {
  case $1 in
    *"$yamx__xc2"[$yamx__r809f]* | *"$yamx__u2028"* | *"$yamx__u2029"* | *"$yamx__bom"* | \
    *"$yamx__ufffe"* | *"$yamx__uffff"*) return 1 ;;
  esac
  yamx__utf8 "$1"
}

# Whether $1 is a string a typed record may hold: the characters the core
# accepts plus LF, TAB and CR (#22). The typed writer and yamx_json reject
# any other string with E_STRING.
yamx_is_string() {
  [ -z "${ZSH_VERSION-}" ] || { emulate -L sh; setopt localoptions no_multibyte; }
  case $1 in *[$yamx__rctrl]*) return 1 ;; esac
  case $1 in *[$yamx__high]*) yamx__utf8text "$1" ;; esac
}

# The one scalar check: generate applies it to every written scalar, and
# resolvers use it to choose between plain and double-quoted.
yamx_is_scalar() {
  [ -z "${ZSH_VERSION-}" ] || { emulate -L sh; setopt localoptions no_multibyte; }
  "yamx__scalar_$yamx__profile" "$1"
}
# @minimal-begin
# A YAM(M) scalar: double-quoted ASCII, with no \ or " inside.
shc_matcher yamx__scalar_M '$1' <<'RULES'
*[$yamx__ctrl$yamx__high]* | *'\'* | '"'*'"'*'"'   => return 1
'"'*'"'                                           => return 0
*                                                 => return 1
RULES
# @minimal-end
# @balanced-begin
# A YAM(B) scalar: plain ASCII, or double-quoted, which may hold UTF-8 (#22).
shc_matcher yamx__scalar_B '$1' <<'RULES'
'' | *[$yamx__ctrl]*    => return 1
'"'*                    => yamx__qend "$1" && [ -z "$yamx__after" ] && yamx__utf8text "$1"
*[$yamx__high]*         => return 1
*                       => yamx__isplain "$1"
RULES
# @balanced-end

# Split a value starting with a double quote at its closing quote: sets
# yamx__scalar (quotes included) and yamx__after. A backslash consumes the
# next character, so a quote closes when an even backslash run precedes it.
yamx__qend() {
  local rest=${1#?} head
  yamx__scalar='"'
  while :; do
    case $rest in *'"'*) ;; *) return 1 ;; esac
    head=${rest%%'"'*} rest=${rest#*'"'}
    yamx__scalar=$yamx__scalar$head'"'
    yamx__bsrun "$head"
    [ $((yamx__n % 2)) -eq 1 ] || { yamx__after=$rest; return 0; }
  done
}

# Escape \ and " and the LF, TAB and CR a string may hold as \\ \" \n \t
# and \r, in yamx__out: the escapes of typed strings and JSON (#22).
yamx__escape() {
  yamx__out=$1
  case $1 in *'\'* | *'"'* | *[$yamx__tab$yamx__cr]* | *"$yamx__lf"*) ;; *) return 0 ;; esac
  yamx__replace '\' '\\' "$yamx__out"
  yamx__replace '"' '\"' "$yamx__out"
  yamx__replace "$yamx__lf" '\n' "$yamx__out"
  yamx__replace "$yamx__tab" '\t' "$yamx__out"
  yamx__replace "$yamx__cr" '\r' "$yamx__out"
}
# Replace every $1 in $3 with $2, in yamx__out.
yamx__replace() {
  local rest=$3
  yamx__out=
  while :; do
    case $rest in
      *"$1"*) yamx__out=$yamx__out${rest%%"$1"*}$2 rest=${rest#*"$1"} ;;
      *) yamx__out=$yamx__out$rest; return ;;
    esac
  done
}

# The length of $1's trailing backslash run, in yamx__n.
yamx__bsrun() {
  local t=$1
  yamx__n=0
  while :; do
    case $t in *'\') t=${t%?} yamx__n=$((yamx__n + 1)) ;; *) return ;; esac
  done
}

yamx__ltrim() { yamx__out=${1#"${1%%[! ]*}"}; }
yamx__rtrim() { yamx__out=${1%"${1##*[! ]}"}; }

# Spelling rules (rule tables: see sh-staged.sh; shc_show NAME prints one).

# Words YAML 1.1 readers turn into booleans or null, in any case form. Keys
# avoid them, and the typed resolver refuses them as plain strings.
shc_matcher yamx__reserved '$1' <<'RULES'
[Nn][Uu][Ll][Ll] | [Tt][Rr][Uu][Ee] | [Ff][Aa][Ll][Ss][Ee]         => return 0
[Yy][Ee][Ss] | [Nn][Oo] | [Oo][Nn] | [Oo][Ff][Ff] | [Yy] | [Nn]    => return 0
*                                                                  => return 1
RULES

# A plain scalar: what YAML would not read as structure or a comment.
shc_matcher yamx__isplain '$1' <<'RULES'
'' | - | '- '*                    => return 1
[$yamx__indicator]*               => return 1
*': '* | *' #'* | *: | *' '       => return 1
*                                 => return 0
RULES

# A plain key: an identifier-like word that every reader keeps a string.
shc_matcher yamx__plainkey '$1' <<'RULES'
'' | [!$yamx__keyfirst]*          => return 1
?*[!$yamx__keyrest]*              => return 1
*                                 => ! yamx__reserved "$1"
RULES

# The key as generate writes it, in yamx__out: bare when plain, in B
# double-quoted otherwise; returns 1 when it has no spelling.
yamx__writtenkey() {
  if yamx__plainkey "$1"; then yamx__out=$1; return 0; fi
# @balanced-begin
  if [ "$yamx__profile" = B ]; then
    case $1 in '' | *[!$yamx__printable]* | *'"'* | *'\'*) ;; *) yamx__out="\"$1\""; return 0 ;; esac
  fi
# @balanced-end
  return 1
}

yamx__fail() {
  if [ -n "${4-}" ]; then
    printf '%s line %s: %s (at %s)\n' "$2" "$1" "$3" "$4" >&2
  else
    printf '%s line %s: %s\n' "$2" "$1" "$3" >&2
  fi
  exit 1
}

# Duplicate check for key $2 in the mapping at depth $1, at line $3. Keys go
# to buckets per mapping, each an LF-separated list (no key holds LF) checked
# with one case match, and unset when the mapping closes. A bucket is named
# by the key's length, first and last three characters, with punctuation
# turned to _, so numbered keys (key_1 to key_16000) spread out.
yamx__dupcheck() {
  local depth=$1 key=$2 at=$3 n b stored ifs=$IFS
  IFS=$yamx__punct
  set -- ${key}x
  IFS=_
  n=$*
  IFS=$ifs
  n=${n%x}
  b=yamx__D_${depth}_${#n}_${n%"${n#?}"}_${n#"${n%???}"}
  # shc_set refuses a name built from data that is not one; such a key
  # shares its depth's catch-all bucket instead.
  case $b in *[!A-Za-z0-9_]*) b=yamx__D_${depth}_ ;; esac
  shc_get stored "$b"
  if [ -z "$stored" ]; then
    shc_set "$b" "$key"
    shc_get stored "yamx__U_$depth"
    shc_set "yamx__U_$depth" "$stored $b"
    return
  fi
  case $yamx__lf$stored$yamx__lf in
    *"$yamx__lf$key$yamx__lf"*) yamx__fail "$at" E_DUPLICATE 'duplicate mapping key' ;;
  esac
  shc_set "$b" "$stored$yamx__lf$key"
}
# A node at depth $1 closes every collection from that depth down: unset
# their buckets.
yamx__close() {
  local d=$1 list ifs=$IFS
  while [ "$d" -le "$yamx__top" ]; do
    shc_get list "yamx__U_$d"
    if [ -n "$list" ]; then
      IFS=' '
      unset $list
      IFS=$ifs
      shc_set "yamx__U_$d" ''
    fi
    d=$((d + 1))
  done
  yamx__top=$1
}

# The path of a node at depth $1 whose own segment is $2, for diagnostics
# only: keys joined by dots, sequence indexes from 0 in brackets.
yamx__path() {
  local d=1 seg
  yamx__out=
  while [ "$d" -le "$1" ]; do
    if [ "$d" -eq "$1" ]; then seg=$2; else shc_get seg "yamx__S_$d"; fi
    case $d:$seg in 1:* | *:\[*) ;; *) yamx__out=$yamx__out. ;; esac
    yamx__out=$yamx__out$seg
    d=$((d + 1))
  done
}
# The path segment of a new child at depth $1 with key $2, in yamx__seg, and
# its index in a parent sequence, in yamx__idx.
yamx__segment() {
  local parent=$(($1 - 1)) ptype
  shc_get ptype "yamx__T_$parent"
  if [ "$ptype" = map ]; then
    yamx__seg=$2 yamx__idx=
  else
    shc_get yamx__idx "yamx__N_$parent"
    shc_set "yamx__N_$parent" $((yamx__idx + 1))
    yamx__seg="[$yamx__idx]"
  fi
}

# One document node, in preorder: duplicate check (pass 1), stack, record.
yamx__node() {
  local depth=$1 kind=$2 key=$3 value=$4 at=$5
  if [ "$depth" -gt 0 ]; then
    [ -n "$yamx__seg_ready" ] || yamx__segment "$depth" "$key"
    yamx__seg_ready=
    if [ "$yamx__mode" = check ] && [ -z "$yamx__idx" ]; then
      yamx__dupcheck $((depth - 1)) "$key" "$at"
    fi
    shc_set "yamx__S_$depth" "$yamx__seg"
  else
    yamx__root=1
  fi
  [ "$yamx__mode" != check ] || yamx__close "$depth"
  shc_set "yamx__T_$depth" "$kind"
  shc_set "yamx__N_$depth" 0
  # The internal visit operation (yamx-json.sh) checks each node with
  # $yamx__check in pass 1 and hands it to $yamx__write in pass 2.
  if [ "$yamx__op" = visit ]; then
    if [ "$yamx__mode" = check ]; then
      yamx__at=$at yamx__wdepth=$depth
      yamx__hook "$yamx__check" "$depth" "$kind" "$key" "$value"
    else
      "$yamx__write" "$depth" "$kind" "$key" "$value"
    fi
  elif [ "$yamx__mode" = emit ]; then
    printf '%s%s%s%s%s%s%s%s' "$depth" "$yamx__sep" "$kind" "$yamx__sep" "$key" "$yamx__sep" "$value" "$yamx__rs" \
      2> /dev/null || yamx__io 'cannot write output'
  fi
}

# Call resolver hook $1 with the remaining arguments; report a rejection on
# line $yamx__at, with the path of the node at depth $yamx__wdepth (0 for
# none) whose segment is $yamx__seg.
yamx__hook() {
  local hook=$1
  shift
  yamx_code='' yamx_message=''
  if "$hook" "$@"; then
    [ -z "$yamx_code" ] && return 0
  elif [ -z "$yamx_code" ]; then
    yamx__io "the resolver failed: $hook"
  fi
  yamx__where "$yamx_code" "${yamx_message:-rejected by the resolver}"
}
yamx__where() {
  yamx__out=
  [ "$yamx__wdepth" -eq 0 ] || yamx__path "$yamx__wdepth" "$yamx__seg"
  yamx__fail "$yamx__at" "$1" "$2" "$yamx__out"
}

yamx__leaf() {
  local depth=$1 key=$2 scalar=$3 at=$4
  yamx_kind=scalar yamx_value=$scalar
  if [ -n "$yamx__resolver" ]; then
    yamx__segment "$depth" "$key"
    yamx__seg_ready=1
    yamx__at=$at yamx__wdepth=$depth
    yamx__hook "${yamx__resolver}_from_scalar" "$scalar"
    # Records ending with LF cannot hold a value with LF, so parse refuses
    # one (#22).
    if [ "$yamx__mode" = check ] && [ "$yamx__op" = parse ] && [ "$yamx__rs" = "$yamx__lf" ]; then
      case $yamx_value in *"$yamx__lf"*) yamx__where E_RECORD 'a value holds LF; choose another --rs' ;; esac
    fi
  fi
  yamx__node "$depth" "$yamx_kind" "$key" "$yamx_value" "$at"
}

# Lines of $yamx__file, each passed to $1 with its number, after the checks
# every line gets: a byte of class $2 is E_CHARACTER, a last line without LF
# E_NEWLINE, and a line over the cap E_LENGTH.
yamx__lines() {
  local each=$1 bytes=$2 line n=0 eof=''
  while :; do
    if IFS= read -r line; then :; else
      [ -n "$line" ] || break
      eof=1
    fi
    n=$((n + 1))
    case $line in *[$bytes]*) yamx__fail "$n" E_CHARACTER 'unsupported byte' ;; esac
    [ -z "$eof" ] || yamx__fail "$n" E_NEWLINE 'expected a final LF'
    [ ${#line} -le $yamx__maxline ] || yamx__fail "$n" E_LENGTH "lines are limited to $yamx__maxline bytes"
    "$each" "$line" "$n"
  done < "$yamx__file"
}

# @balanced-begin
# An empty collection, {} or [], with at most a comment after it: returns 0
# with its kind in yamx__ek.
shc_matcher yamx__emptykind '$1' <<'RULES'
'{}'        => yamx__ek=map
'[]'        => yamx__ek=seq
*' #'*      => yamx__lex_comment "$1" && yamx__emptykind "$yamx__out"
*           => return 1
RULES

# The scalar text of an inline value on line $yamx__at, in yamx__lexed.
shc_matcher yamx__lex '$1' <<'RULES'
'"'*        => yamx__lex_quoted "$1"
"'"*        => yamx__fail "$yamx__at" E_SYNTAX 'single-quoted scalars are unsupported'
*' #'*      => yamx__lex_comment "$1" && yamx__lex_plain "$yamx__out"
*           => yamx__lex_plain "$1"
RULES
yamx__lex_plain() {
  yamx__lexed=$1
  yamx__isplain "$1" || yamx__fail "$yamx__at" E_SYNTAX 'unsupported plain scalar; double-quote it'
}
yamx__lex_quoted() {
  yamx__qend "$1" || yamx__fail "$yamx__at" E_SYNTAX 'missing closing double quote'
  if [ -n "$yamx__after" ]; then
    yamx__ltrim "$yamx__after"
    case $yamx__after:$yamx__out in ' '*:'#'*) ;; *) yamx__fail "$yamx__at" E_SYNTAX 'only a comment may follow a closing quote' ;; esac
  fi
  yamx__lexed=$yamx__scalar
}
# A hash starts a comment only after a space; the trimmed text before it, in
# yamx__out.
yamx__lex_comment() { yamx__rtrim "${1%%' #'*}"; }

yamx__ascii() {
  case $1 in *[$yamx__high]*) yamx__fail "$2" E_CHARACTER 'UTF-8 only inside a double-quoted scalar' ;; esac
}

# A YAM(B) entry, after its indentation, on line $yamx__at: the key (empty
# in a sequence) and the trimmed value, in yamx__key and yamx__value.
shc_matcher yamx__entry '$1' <<'RULES'
- | '- '*   => yamx__item "$1"
'"'*        => yamx__quotedkey "$1" && yamx__mapvalue "$yamx__value"
*:*         => yamx__plainkeyed "$1" && yamx__mapvalue "$yamx__value"
*           => yamx__fail "$yamx__at" E_SYNTAX 'expected key: value'
RULES
yamx__item() {
  yamx__key=
  yamx__ltrim "${1#-}"
  yamx__value=$yamx__out
}
# A quoted key ends at the next quote, which the colon must follow.
yamx__quotedkey() {
  local r=${1#?} ifs=$IFS
  case $r in *'"'*) ;; *) yamx__fail "$yamx__at" E_KEY 'unsupported quoted key' ;; esac
  IFS='"'
  set -- ${r}x
  yamx__key=$1
  shift
  yamx__value=$*
  IFS=$ifs
  yamx__value=${yamx__value%x}
  [ -z "$yamx__nonascii" ] || yamx__ascii "$yamx__key" "$yamx__at"
  case $yamx__key in '' | *'\'*) yamx__fail "$yamx__at" E_KEY 'unsupported quoted key' ;; esac
  case $yamx__value in :*) ;; *) yamx__fail "$yamx__at" E_KEY 'unsupported quoted key' ;; esac
  yamx__value=${yamx__value#:}
  # Only a quoted key can hold the separator, which would split its record.
  if [ "$yamx__mode" = check ] && [ "$yamx__op" = parse ]; then
    case $yamx__key in *"$yamx__sep"*) yamx__fail "$yamx__at" E_RECORD 'a key holds the --sep byte; choose another --sep' ;; esac
  fi
}
yamx__plainkeyed() {
  local ifs=$IFS
  IFS=:
  set -- ${1}x
  yamx__key=$1
  shift
  yamx__value=:$*
  IFS=$ifs
  yamx__value=${yamx__value%x}
  yamx__value=${yamx__value#:}
  [ -z "$yamx__nonascii" ] || yamx__ascii "$yamx__key" "$yamx__at"
  case $yamx__value in '' | ' '*) ;; *) yamx__fail "$yamx__at" E_SYNTAX 'expected a space after the colon' ;; esac
  yamx__plainkey "$yamx__key" || yamx__fail "$yamx__at" E_KEY 'unsupported key'
}
yamx__mapvalue() {
  case $1 in '' | ' '*) ;; *) yamx__fail "$yamx__at" E_SYNTAX 'expected a space after the colon' ;; esac
  yamx__ltrim "$1"
  yamx__value=$yamx__out
}

# YAM(B): lines, with the kinds of open collections by depth. The state
# across lines is these locals, which yamx__bline sees.
yamx__scan_B() {
  local pending='' pdepth pkey pline open=0 rootempty=''
  yamx__lines yamx__bline "$yamx__ctrl"
  [ -z "$pending" ] || yamx__fail "$pline" E_SYNTAX 'missing child collection'
}
yamx__bline() {
  local lineno=$2 text ind body nonascii='' ilen depth kind key value layout
  yamx__rtrim "$1"
  text=$yamx__out
  ind=${text%%[! ]*}
  body=${text#"$ind"}
  case $body in *[$yamx__high]*) nonascii=1 ;; esac
  case $body in '' | '#'*)
    [ -z "$nonascii" ] || yamx__ascii "$body" "$lineno"
    return ;;
  esac
  ilen=${#ind}
  # 32 levels indent 62 spaces.
  [ "$ilen" -lt 64 ] || yamx__fail "$lineno" E_DEPTH 'maximum depth is 32'
  [ $((ilen % 2)) -eq 0 ] || yamx__fail "$lineno" E_SYNTAX 'expected two-space indentation'
  depth=$((ilen / 2 + 1))
  case $body in - | '- '*) kind=seq ;; *) kind=map ;; esac
  if [ -z "$yamx__root" ]; then
    [ "$ilen" -eq 0 ] || yamx__fail "$lineno" E_SYNTAX 'root must start at column 1'
    if yamx__emptykind "$body"; then
      yamx__node 0 "$yamx__ek" '' '' "$lineno"
      rootempty=1
      return
    fi
    yamx__node 0 "$kind" '' '' "$lineno"
    yamx__L_0=$kind
    open=0
  elif [ -n "$rootempty" ]; then
    yamx__fail "$lineno" E_SYNTAX 'content after an empty root'
  fi
  if [ -n "$pending" ]; then
    [ "$depth" -eq $((pdepth + 1)) ] || yamx__fail "$lineno" E_SYNTAX 'expected an indented child collection'
    yamx__node "$pdepth" "$kind" "$pkey" '' "$pline"
    shc_set "yamx__L_$pdepth" "$kind"
    open=$pdepth
    pending=
  elif [ "$depth" -gt $((open + 1)) ]; then
    yamx__fail "$lineno" E_SYNTAX 'unexpected indentation'
  fi
  open=$((depth - 1))
  shc_get layout "yamx__L_$open"
  [ "$layout" = "$kind" ] || yamx__fail "$lineno" E_SYNTAX 'mixed collection kinds'
  yamx__at=$lineno yamx__nonascii=$nonascii
  yamx__entry "$body"
  key=$yamx__key value=$yamx__value
  if [ -n "$nonascii" ]; then
    # Everything after a closing quote, or the whole value, stays ASCII,
    # and the quoted part holds only characters the core accepts.
    case $value in
      '"'*)
        if yamx__qend "$value"; then
          yamx__ascii "$yamx__after" "$lineno"
          yamx__utf8text "$yamx__scalar" || yamx__fail "$lineno" E_CHARACTER 'unsupported character'
        fi ;;
      *) yamx__ascii "$value" "$lineno" ;;
    esac
  fi
  case $value in '' | '#'*)
    pending=1 pdepth=$depth pkey=$key pline=$lineno
    return ;;
  esac
  if yamx__emptykind "$value"; then
    yamx__node "$depth" "$yamx__ek" "$key" '' "$lineno"
  else
    yamx__lex "$value"
    yamx__leaf "$depth" "$key" "$yamx__lexed" "$lineno"
  fi
}
# @balanced-end

# @minimal-begin
# YAM(M): a flat mapping of key: "..." lines, with no \ or " inside. The
# rules look at the text after the first colon, then the key before it.
yamx__scan_M() { yamx__lines yamx__mline "$yamx__ctrl$yamx__high"; }
shc_matcher yamx__mline '${1#*:}' <<'RULES'
' "'*'"'*'"' | ' "'*'\'*'"'   => yamx__fail "$2" E_SYNTAX 'expected key: "value" without \ or " inside'
' "'*'"'                       => yamx__mentry "${1%%:*}" "${1#*: }" "$2"
*                              => yamx__fail "$2" E_SYNTAX 'expected key: "value" without \ or " inside'
RULES
yamx__mentry() {
  yamx__plainkey "$1" || yamx__fail "$3" E_KEY 'unsupported key'
  [ -n "$yamx__root" ] || yamx__node 0 map '' '' 1
  yamx__leaf 1 "$1" "$2" "$3"
}
# @minimal-end

# Pass 1 (mode check, run in a subshell) checks the document; pass 2 (emit)
# runs only for an accepted one and prints its records.
yamx__scan() {
  yamx__mode=$1 yamx__top=0 yamx__seg_ready='' yamx__root=''
  "yamx__scan_$yamx__profile"
  [ -n "$yamx__root" ] || yamx__fail 1 E_EMPTY 'expected a collection'
}

# The built-in raw resolver: scalars are their own values, and only scalar
# records can be written.
yamx__raw_from_scalar() { yamx_value=$1; }
yamx__raw_to_scalar() {
  if [ "$1" != scalar ]; then
    yamx_code=E_VALUE yamx_message='the raw resolver writes only scalar records'
    return 1
  fi
  yamx_value=$2
}

# Records: read from $yamx__file, ended by $yamx__rs, and passed to $1 as
# record text and number. Under another terminator LF is value text, so a
# record may span lines: its pieces are joined once.
yamx__records() {
  local each=$1 line n=0 eol ifs=$IFS piece
  if [ "$yamx__rs" = "$yamx__lf" ]; then
    while IFS= read -r line; do
      n=$((n + 1))
      "$each" "$line" "$n"
    done < "$yamx__file"
    [ -z "$line" ] || yamx__fail $((n + 1)) E_NEWLINE 'expected a final record terminator'
    [ "$n" -gt 0 ] || yamx__fail 1 E_EMPTY 'expected a collection'
    return
  fi
  local rbuf=''
  while :; do
    if IFS= read -r line; then eol=1; else
      [ -n "$line" ] || break
      eol=
    fi
    case $line in
      *"$yamx__rs"*)
        IFS=$yamx__rs
        set -- ${line}x
        IFS=$ifs
        n=$((n + 1))
        "$each" "$rbuf$1" "$n"
        shift
        while [ $# -gt 1 ]; do
          n=$((n + 1))
          "$each" "$1" "$n"
          shift
        done
        rbuf=${1%x} ;;
      *) rbuf=$rbuf$line ;;
    esac
    [ -z "$eol" ] || rbuf=$rbuf$yamx__lf
    [ ${#rbuf} -le $yamx__maxrecord ] || yamx__fail $((n + 1)) E_LENGTH "records are limited to $yamx__maxrecord bytes"
  done < "$yamx__file"
  [ -z "$rbuf" ] || yamx__fail $((n + 1)) E_NEWLINE 'expected a final record terminator'
  [ "$n" -gt 0 ] || yamx__fail 1 E_EMPTY 'expected a collection'
}

# One record: byte checks and fields (pass 1), then $yamx__visit.
yamx__record() {
  local rec=$1 r depth kind key
  yamx__line=$2
  if [ "$yamx__mode" = check ]; then
    [ ${#rec} -le $yamx__maxrecord ] || yamx__fail "$2" E_LENGTH "records are limited to $yamx__maxrecord bytes"
    case $rec in *[$yamx__rctrl]*) yamx__fail "$2" E_CHARACTER 'unsupported byte' ;; esac
    case $rec in *[$yamx__high]*)
      [ "$yamx__profile" = B ] || yamx__fail "$2" E_CHARACTER 'unsupported byte'
      yamx__utf8 "$rec" || yamx__fail "$2" E_CHARACTER 'malformed UTF-8' ;;
    esac
    case $rec in *"$yamx__sep"*"$yamx__sep"*"$yamx__sep"*) ;; *)
      yamx__fail "$2" E_SYNTAX 'expected depth SEP kind SEP key SEP value' ;;
    esac
  fi
  local sep=$yamx__sep
  depth=${rec%%"$sep"*} r=${rec#*"$sep"}
  kind=${r%%"$sep"*} r=${r#*"$sep"}
  key=${r%%"$sep"*}
  "$yamx__visit" "$depth" "$kind" "$key" "${r#*"$sep"}"
}

# Generate: pass 1 (check) checks every record, pass 2 (write) writes YAML.
yamx__gen() {
  local d=1 p=''
  yamx__mode=$1 yamx__top=0 yamx__count=0 yamx__last=0 yamx__saved=
  yamx__S_0=
  while [ "$d" -le 32 ]; do
    shc_set "yamx__P_$d" "$p"
    p="$p  "
    d=$((d + 1))
  done
  yamx__visit=yamx__grecord
  yamx__records yamx__record
  if [ "$yamx__mode" = write ]; then
    "${yamx__write:-yamx__flush}"
  elif [ "$yamx__profile" = M ] && [ "$yamx__count" -eq 1 ]; then
    yamx__fail 1 E_EMPTY 'expected at least one entry'
  fi
}

# A record's depth: decimal, from 0 to 32.
shc_matcher yamx__gdepth '$1' <<'RULES'
'' | 0?* | *[!0-9]*     => yamx__fail "$yamx__line" E_SYNTAX 'expected a decimal depth'
? | [12]? | 3[012]      => return 0
*                       => yamx__fail "$yamx__line" E_DEPTH 'maximum depth is 32'
RULES

# Which record kinds go where: the subject is PLACE:PROFILE:KIND, where PLACE
# is root or the parent's kind. The resolver judges every other kind.
shc_matcher yamx__gkind '$1:$yamx__profile:$2' <<'RULES'
root:?:map | root:B:seq       => return 0
root:M:seq                    => yamx__fail "$yamx__line" E_SYNTAX 'the YAM(M) root is a map'
root:*                        => yamx__fail "$yamx__line" E_SYNTAX 'expected one root collection'
map:M:map | map:M:seq         => yamx__fail "$yamx__line" E_SYNTAX 'YAM(M) values are scalars'
*                             => return 0
RULES

yamx__grecord() {
  # An add-on's writer (yamx-json.sh) takes the checked records instead.
  if [ "$yamx__mode" = write ] && [ -n "${yamx__write-}" ]; then
    "$yamx__write" "$@"
    return
  fi
  local depth=$1 kind=$2 key=$3 value=$4 at=$yamx__line container='' ptype written='' scalar='' r
  if [ "$yamx__mode" = check ]; then
    yamx__gdepth "$depth"
    [ -n "$kind" ] || yamx__fail "$at" E_SYNTAX 'expected a record kind'
  fi
  case $kind in map | seq) container=1 ;; esac
  if [ "$yamx__count" -eq 0 ]; then
    if [ "$yamx__mode" = check ]; then
      [ "$depth" -eq 0 ] && [ -z "$key" ] || yamx__fail "$at" E_SYNTAX 'expected one root collection'
      yamx__gkind root "$kind"
    fi
  else
    shc_get ptype "yamx__T_$((depth > 0 ? depth - 1 : 0))"
    if [ "$yamx__mode" = check ]; then
      [ "$depth" -gt 0 ] && [ "$depth" -le $((yamx__last + 1)) ] || yamx__fail "$at" E_SYNTAX 'missing parent collection'
      case $ptype in map | seq) ;; *) yamx__fail "$at" E_SYNTAX 'missing parent collection' ;; esac
    fi
    if [ "$ptype" = map ]; then
      yamx__writtenkey "$key" || yamx__fail "$at" E_KEY 'unsupported key'
      written=$yamx__out
    elif [ -n "$key" ]; then
      yamx__fail "$at" E_KEY 'sequence items have no key'
    fi
    if [ "$yamx__mode" = check ]; then
      yamx__gkind "$ptype" "$kind"
      [ "$ptype" != map ] || yamx__dupcheck $((depth - 1)) "$key" "$at"
    fi
  fi
  if [ -n "$container" ]; then
    [ -z "$value" ] || yamx__fail "$at" E_SYNTAX 'expected an empty value'
  else
    yamx__at=$at yamx__wdepth=0
    yamx__hook "${yamx__resolver}_to_scalar" "$kind" "$value"
    scalar=$yamx_value
    if [ "$yamx__mode" = check ]; then
      yamx_is_scalar "$scalar" || yamx__fail "$at" E_SCALAR 'the resolver wrote an invalid scalar'
    fi
  fi
  if [ "$yamx__mode" = check ]; then
    # The written line: indentation, key: or -, then a scalar, or {} or []
    # when the collection turns out empty (counted always, to decide now).
    if [ -n "$container" ]; then r=3; else r=$((1 + ${#scalar})); fi
    [ "$depth" -eq 0 ] || [ $((2 * depth - 2 + ${#written} + 1 + r)) -le $yamx__maxline ] ||
      yamx__fail "$at" E_LENGTH "lines are limited to $yamx__maxline bytes"
    yamx__close "$depth"
  fi
  shc_set "yamx__T_$depth" "$kind"
  yamx__count=$((yamx__count + 1)) yamx__last=$depth
  if [ "$yamx__mode" = write ]; then
    yamx__flush "$depth"
    yamx__saved=1 yamx__sdepth=$depth yamx__skind=$kind yamx__skey=$written yamx__sscalar=$scalar yamx__scontainer=$container
  fi
}

# Write the saved node once the next depth is known (none at the end): it
# decides whether a collection is empty.
yamx__flush() {
  local empty='' prefix
  [ -n "$yamx__saved" ] || return 0
  [ -z "$yamx__scontainer" ] || [ "${1:--1}" -gt "$yamx__sdepth" ] || empty=1
  [ "$yamx__sdepth" -gt 0 ] || [ -n "$empty" ] || return 0
  prefix=
  if [ "$yamx__sdepth" -gt 0 ]; then
    shc_get prefix "yamx__P_$yamx__sdepth"
    if [ -n "$yamx__skey" ]; then prefix=$prefix$yamx__skey:; else prefix=$prefix-; fi
  fi
  if [ -n "$yamx__scontainer" ]; then
    if [ -n "$empty" ]; then
      [ "$yamx__sdepth" -eq 0 ] || prefix="$prefix "
      if [ "$yamx__skind" = map ]; then prefix="${prefix}{}"; else prefix="${prefix}[]"; fi
    fi
  else
    prefix="$prefix $yamx__sscalar"
  fi
  printf '%s\n' "$prefix" 2> /dev/null || yamx__io 'cannot write output'
}
