Here is a comprehensive, self-contained Markdown specification written specifically so another developer or AI coding agent can immediately understand the architecture, implement prototypes in src/, and verify them against your existing ShellSpec quality gate.

RFC: Staged Code Generation (eval Compilation) & POSIX Stack Reduction in yamx.sh


1. Executive Summary & Motivation

YAMX is a parameterized family of YAML subsets designed so that small profiles (YAM(M), YAM(B), and future YAM(X) configurations) have correspondingly small, fast, and inspectable implementations—including in strict POSIX shell (dash, bash, native zsh, and BusyBox ash) using shell builtins alone.
Currently, standalone yamx.sh is ~31.8 KB (M) and ~37.3 KB (B) (roughly 2.5×–3× larger than yamx.mjs and yamx.lua), and profile parameters (indent_width=2, max_depth=32) are hardcoded.
By adopting staged code generation (popularized in POSIX shell by ko1nksm-shlab/sh-argparse) alongside positional-parameter stack manipulation (set -- / shift), yamx.sh can:
1. Shrink its source and dist/ footprint dramatically by replacing repetitive manual indentation, depth, and profile branches with a ~40-line rule compiler.
2. Eliminate runtime parameter branching by synthesizing a flat, single-pass case-based parser function once per profile via eval.
3. Unlock arbitrary YAM(X) parameterization (indent_width, max_depth, allowed scalar styles, comment toggling) with zero runtime overhead.
4. Guarantee cross-shell consistency across dash, ash, bash, and zsh with zero external commands and zero subshells ($(...)).

2. Core Security & Portability Invariants

Any prototype implementing these patterns must preserve YAMX's non-negotiable guarantees:
1. eval Boundary Rule (Strict Trust Separation):
	• eval MUST ONLY execute code strings constructed from trusted profile specifications (validated integers, booleans, and internal enum tags) or internal variable names.
	• Raw user YAML input MUST NEVER be interpolated into an eval string unquoted or unescaped.
2. Zero Subshells ($(...)):
	• All compilation, parsing, state transitions, and resolver callbacks must execute inside the current shell process via variable assignments and function calls.
3. Cross-Shell POSIX Builtins Only:
	• Code must run identically under dash, bash, native zsh (without requiring setopt SH_WORD_SPLIT), and BusyBox ash.
	• Avoid local if targeting strict POSIX sh (use _yamx_* prefixed globals instead), avoid printf -v, and avoid indexed arrays.
4. Strict Rejection:
	• Unsupported syntax, invalid indentation widths, and disallowed scalar styles must fail fast (return 1), never silently degrade or reinterpret input.

3. Five Ways to Leverage This Pattern in yamx.sh


Opportunity A: Profile-Compiled Indentation & Line Dispatcher (yamx_compile)


Problem

Checking indentation depth in POSIX sh typically involves counting leading spaces via parameter expansion loops or arithmetic division (len % indent_width), followed by runtime conditionals checking whether the active profile is M or B.

Solution

Generate a specialized yamx_parse_line function once at startup (or when switching profiles) that matches exact space-prefix strings in descending order inside a single case statement.

Prototype Implementation

sh
# Compiles a specialized, zero-subshell line parser for a YAM(X) profile.
# Usage: yamx_compile <profile: M|B> <indent_width> <max_depth>
yamx_compile() {
  _yc_prof=$1
  _yc_step=$2
  _yc_max=$3

  # Validate trusted parameters before touching eval
  case $_yc_prof in M|B) ;; *) return 1 ;; esac
  case $_yc_step in ''|*[!0-9]*|0) return 1 ;; esac
  case $_yc_max  in ''|*[!0-9]*|0) return 1 ;; esac

  # Build one indentation unit (e.g., "  ")
  _yc_unit=''; _yc_i=0
  while [ "$_yc_i" -lt "$_yc_step" ]; do
    _yc_unit="$_yc_unit "
    _yc_i=$((_yc_i + 1))
  done

  # Build maximum padding string
  _yc_pad=''; _yc_i=0
  while [ "$_yc_i" -lt "$_yc_max" ]; do
    _yc_pad="$_yc_pad$_yc_unit"
    _yc_i=$((_yc_i + 1))
  done

  # 1. Emit exact indentation arms from max_depth down to 1 (longest match first)
  _yc_arms=''
  _yc_d=$_yc_max
  while [ "$_yc_d" -gt 0 ]; do
    _yc_arms="$_yc_arms
      '$_yc_pad'*) _yamx_ind=$_yc_d; _yamx_rest=\${_yamx_line#'$_yc_pad'} ;;"
    _yc_pad=${_yc_pad%"$_yc_unit"}
    _yc_d=$((_yc_d - 1))
  done

  # Any remaining leading space has an invalid indentation width -> immediate reject
  # Also reject > max_depth if line still starts with _yc_unit after max_depth match
  _yc_arms="$_yc_arms
      ' '*) return 1 ;;
      *)    _yamx_ind=0; _yamx_rest=\$_yamx_line ;;"

  # 2. Emit profile-specific structural dispatch arms
  if [ "$_yc_prof" = "M" ]; then
    # YAM(M): flat mapping (depth 0 only), double-quoted values only, no comments
    _yc_body='
      *:[\ ]\"*\") _yamx_on_kv 0 "${_yamx_rest%%: *}" "${_yamx_rest#*: }" ;;
      *)           return 1 ;;'
  else
    # YAM(B): blank/comment lines, block sequences, block mappings
    _yc_body='
      ""|\#*)      return 0 ;;
      -\ *)        _yamx_on_seq "$_yamx_ind" "${_yamx_rest#- }" ;;
      *:|*:[\ ]*)  _yamx_on_kv  "$_yamx_ind" "${_yamx_rest%%:*}" "${_yamx_rest#*:}" ;;
      *)           return 1 ;;'
  fi

  # 3. Materialize specialized function in memory
  eval "yamx_parse_line() {
    _yamx_line=\$1
    case \$_yamx_line in $_yc_arms
    esac
    case \$_yamx_rest in $_yc_body
    esac
  }"
}
Use code with caution.

Generated Output (for yamx_compile M 2 2)

sh
yamx_parse_line() {
  _yamx_line=$1
  case $_yamx_line in
    '    '*) _yamx_ind=2; _yamx_rest=${_yamx_line#'    '} ;;
    '  '*)   _yamx_ind=1; _yamx_rest=${_yamx_line#'  '} ;;
    ' '*)    return 1 ;;
    *)       _yamx_ind=0; _yamx_rest=$_yamx_line ;;
  esac
  case $_yamx_rest in
    *:[\ ]\"*\") _yamx_on_kv 0 "${_yamx_rest%%: *}" "${_yamx_rest#*: }" ;;
    *)           return 1 ;;
  esac
}
Use code with caution.

Opportunity B: Compiling yamx-typed.sh Scalar Resolvers into a Single case


Problem

The typed resolver must accept only spellings that common YAML 1.1 and 1.2 readers interpret identically (safe integers, true/false, null, double-quoted strings, and safe plain strings) while strictly rejecting ambiguous YAML 1.1 scalars (yes, no, on, off, True, 1.0, ~, octal 0777, hex 0x10, +1, etc.). Hand-coding all exclusion branches bloats yamx-typed.sh.

Solution

Generate yamx_resolve_typed from declarative lists of boolean/null literals and character-class globs so all scalar classification happens in one case dispatch with zero subshells.

Prototype Implementation

sh
yamx_compile_typed_resolver() {
  _tr_bool_true='true'
  _tr_bool_false='false'
  _tr_null='null'

  eval "yamx_resolve_typed() {
    _s=\$1
    case \$_s in
      '')
        return 1 ;; # Empty unquoted scalar disallowed in typed mode
      $_tr_null)
        _yamx_type=null; _yamx_val=null ;;
      $_tr_bool_true|$_tr_bool_false)
        _yamx_type=bool; _yamx_val=\$_s ;;
      0|-[1-9]|[1-9]|-[1-9]*|[1-9]*)
        case \$_s in
          *[!0-9-]*) return 1 ;; # Reject floats (1.0), hex (0x1), etc.
          ?-*-*)     return 1 ;; # Reject multiple minus signs
          *)         _yamx_type=int; _yamx_val=\$_s ;;
        esac ;;
      0[0-9]*|+[0-9]*|~|yes|Yes|YES|no|No|NO|on|On|ON|off|Off|OFF|True|TRUE|False|FALSE|Null|NULL)
        return 1 ;; # Strictly reject ambiguous YAML 1.1 / leading-zero spellings
      \"*\")
        _yamx_type=str
        _yamx_unescape_dq \"\$_s\" || return 1 ;;
      *)
        _yamx_type=str; _yamx_val=\$_s ;;
    esac
  }"
}
Use code with caution.

Opportunity C: Double-Quoted Scalar Validation & Unescaping via Glob Rewriting


Problem

Validating and unescaping double-quoted strings (\", \\, \n, \t, \r, \uXXXX) in pure POSIX shell without sed/awk or printf '%b' dialect differences (e.g., dash octal rules vs zsh escape rules) requires careful character-by-character scanning.

Solution

Use a two-stage POSIX parameter-expansion loop (a pure string-rewriting system) to validate escape sequences against an explicit allowlist, followed by a single safe eval assignment only when escape sequences are present.

Prototype Pattern

1. Fast path (no backslashes):sh
case $_dq in
  *\\*) ;; # Contains escapes -> run rewrite loop
  *)    _yamx_val=${_dq#\"}; _yamx_val=${_yamx_val%\"}; return 0 ;;
esac
Use code with caution.
2. Escape rewrite loop (zero subshells):
Split _dq progressively on \ using ${_rem%%\\*} and ${_rem#*\\}, inspect the leading character(s) of the remainder (", \, n, t, r, u[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]), reject any invalid escape immediately (return 1), and accumulate the decoded string in _yamx_val.

Opportunity D: Positional Parameters (set -- / shift) as a POSIX Nesting Stack


Problem

In POSIX shells without arrays, tracking container states (map vs seq, indentation levels, or active keys) across max_depth=32 often relies on dynamic variable indirection:
sh
eval "_stack_${depth}=\$kind"
eval "_cur=\$_stack_${depth}"
Use code with caution.
Running eval on every depth push/pop adds overhead and complicates state resets.

Solution

Inside the main document parsing loop (yamx_parse_stream), positional parameters ($1, $2, ...) are the shell's native stack. sh-argparse demonstrates how fast and portable set -- and shift are across all POSIX shells.

Prototype Pattern

sh
# Inside yamx_parse_stream:
# Clear positional stack at document start
set --

# Push a frame (e.g., "depth:kind:key") onto the stack (O(1), zero eval, zero subshells)
set -- "${_ind}:${_kind}:${_key}" "$@"

# Inspect top of stack
_top=$1
_top_ind=${_top%%:*}

# Pop frames when indentation decreases
while [ $# -gt 0 ]; do
  _top_ind=${1%%:*}
  if [ "$_top_ind" -gt "$_ind" ]; then
    shift
  else
    break
  fi
done
Use code with caution.
Note: Because positional parameters are scoped per function call, yamx_parse_stream automatically gets a clean, isolated stack on every invocation without polluting global variables.

Opportunity E: Safe Out-Variable Binding (nameref Emulation for Library Callers)


Problem

Because yamx.sh is a sourceable library where resolvers and callbacks are shell functions, callers need to receive parsed values without spawning val=$(yamx_...) subshells (which fork a process and strip trailing newlines).

Solution

Standardize on a single, audited helper _yamx_set_var that validates the target variable name is a legal POSIX identifier before using eval:
sh
# Safely assigns $2 to the variable named by $1 without subshells or code injection
_yamx_set_var() {
  case $1 in
    ''|[!a-zA-Z_]*|*[!a-zA-Z0-9_]*) return 1 ;;
  esac
  eval "$1=\$2"
}
Use code with caution.
Because \$2 is escaped, the shell assigns the exact bytes of $2 to $1 without parsing or executing $2.

4. Suggested Architecture & File Layout for Prototyping

To evaluate these ideas without breaking existing dist/ artifacts or CI gates:
1. Create an experimental module or feature branch:
	• Prototype the compiler in src/yamx-compile.sh (or an experimental flag inside src/yamx.sh) so it can be tested side-by-side against the current implementation.
2. Preserve the existing public API & CLI contract:
	• Keep yamx_parse, yamx_generate, resolver function signatures, exit codes, and depth|kind|key|value record output format identical so the entire ShellSpec suite runs unmodified.
3. Measure build & dist/ impact:
	• Check how scripts/ bundles dist/*/yamx*.sh and compare byte sizes before and after unification of M and B.

5. Verification & Quality Gate Checklist for the Implementing Agent

Before considering any prototype complete, verify against the repository's existing quality discipline (docs/quality.md and scripts/check.sh):
• Cross-Shell Matrix: Run the full ShellSpec suite across all four target shells:
	• dash
	• bash
	• zsh (native mode, no emulate sh workarounds hiding bugs)
	• BusyBox ash
• Byte/Encoding Parity: Verify that dash (byte-oriented) and bash/zsh (locale-aware UTF-8) produce identical records and rejection errors for multi-byte UTF-8 keys/values and invalid control characters.
• Strict Rejection Parity: Confirm all negative test cases (odd indentation, tabs, disallowed YAML 1.1 scalars, unclosed quotes, trailing garbage, depth > max_depth) fail with the exact expected exit codes.
• ShellCheck Cleanliness: Ensure generated code and compiler functions pass bounded shellcheck rules (annotate unavoidable eval lines with # shellcheck disable=SC2086 / SC2154 only where justified and audited).
• Footprint & Scaling Benchmarks:
	• Compare standalone file sizes in dist/minimal/yamx.sh and dist/balanced/yamx.sh.
	• Run bounded scaling workloads (deeply nested structures up to depth 32, multi-thousand-line documents) to verify reduced execution time from eliminating runtime profile checks and subshells.

