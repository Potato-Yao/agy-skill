#!/usr/bin/env bash
# agy-run.sh — Wrapper around Antigravity CLI (`agy`) headless print mode
# for delegation from other agent harnesses (discussion, planning, review,
# debugging, and coding).

set -euo pipefail

AGY_BIN="${AGY_BIN:-agy}"

die() {
  printf 'agy-run.sh: error: %s\n' "$*" >&2
  exit 2
}

usage() {
  cat <<'EOF'
Usage: agy-run.sh [OPTIONS] [PROMPT] [-- EXTRA_AGY_ARGS...]

Package `agy` print mode (`-p`), `--mode`, and related flags for agent-to-agent
delegation (discussion, planning, code review, debugging, and coding).

Prompt Input (choose one; stdin is read automatically when piped):
  -p, --prompt TEXT              Prompt text to send to agy
  -f, --prompt-file PATH         Read prompt from file ('-' for stdin)
  --context-file PATH            Hint a relevant workspace file path (repeatable)
  --diff                         Attach `git diff HEAD` (or `git diff`) to prompt
  --diff-ref REF                 Attach `git diff REF` to prompt
  --staged                       Attach `git diff --cached` to prompt

Task Presets:
  -t, --task TYPE                Task profile: discuss (default), plan, review,
                                 debug, code, raw
  --raw                          Alias for `--task raw` (no prompt framing, no
                                 preset --mode)

Execution & Safety:
  -m, --mode MODE                Execution mode: auto, accept-edits, plan
                                 (default: plan for --task plan, auto for others)
  --sandbox                      Enable terminal sandbox restrictions
  --dangerously-skip-permissions Auto-approve all tool permission requests
  --skip-permissions             Alias for --dangerously-skip-permissions

Model & Reasoning:
  --model NAME                   Model for this CLI session
  -e, --effort LEVEL             Reasoning effort: none, low, medium, high,
                                 xhigh, max
  --agent NAME                   Agent for this CLI session

Session Continuity:
  -c, --continue                 Continue the most recent conversation in cwd
  -r, --conversation ID          Resume a previous conversation by ID
  --resume ID                    Alias for --conversation

Workspace & Runtime:
  -C, --cwd DIR                  Run agy inside DIR
  --add-dir DIR                  Add an extra directory to workspace (repeatable)
  --disable-slash-commands       Disable slash command & skill expansion
  --no-server                    Use embedded language server
  --server                       Attach to running shared CLI server
  --settings JSON_OR_PATH        Ephemeral session settings (JSON or file path)
  --project ID_OR_NAME           Project ID or name
  --new-project                  Create a new project for this session
  --remote-agent                 Use remote agents
  --log-file PATH                Override CLI log file path

Output & Limits:
  -o, --output-format FMT        Print output format: text, json, stream-json
  --input-format FMT             Print input format: text, stream-json
  --json-schema SCHEMA_OR_PATH   Enforce structured JSON output
  --timeout DURATION             Print mode timeout (e.g. 120s, 5m)
  --print-timeout DURATION       Alias for --timeout

Utilities:
  --dry-run                      Print the shell-quoted agy command and exit
  --check                        Verify agy binary is installed and executable
  -h, --help                     Show this help message
  --                             Pass all following arguments verbatim to agy

Environment Variables:
  AGY_BIN                        Override agy executable (default: agy)
  AGY_DEFAULT_MODEL              Default --model when not passed
  AGY_DEFAULT_EFFORT             Default --effort when not passed
  AGY_DEFAULT_MODE               Default --mode when -m is not passed
  AGY_DEFAULT_TIMEOUT            Default --print-timeout when not passed
EOF
}

require_value() {
  local opt="$1"
  local remaining="$2"
  if [[ "$remaining" -lt 2 ]]; then
    die "option '$opt' requires a value"
  fi
}

resolve_agy_bin() {
  if [[ "$AGY_BIN" == */* ]]; then
    if [[ -x "$AGY_BIN" && ! -d "$AGY_BIN" ]]; then
      printf '%s\n' "$AGY_BIN"
      return 0
    fi
    return 1
  fi
  command -v "$AGY_BIN" 2>/dev/null || return 1
}

quote_cmd() {
  local first=1
  local arg
  for arg in "$@"; do
    if [[ "$first" -eq 1 ]]; then
      first=0
    else
      printf ' '
    fi
    printf '%q' "$arg"
  done
  printf '\n'
}

# Defaults
task="discuss"
task_explicit=0
prompt=""
prompt_set=0
prompt_file=""
mode=""
model="${AGY_DEFAULT_MODEL:-}"
effort="${AGY_DEFAULT_EFFORT:-}"
agent=""
output_format=""
input_format=""
json_schema=""
print_timeout="${AGY_DEFAULT_TIMEOUT:-}"
continue_conv=0
conversation_id=""
cwd=""
sandbox=0
skip_permissions=0
disable_slash=0
no_server=0
use_server=0
settings=""
project=""
new_project=0
remote_agent=0
log_file=""
dry_run=0
check_only=0
include_diff=0
diff_ref=""
include_staged=0

declare -a context_files=()
declare -a add_dirs=()
declare -a positional=()
declare -a extra_args=()

# Parse arguments
while [[ $# -gt 0 ]]; do
  # Support --option=value for known value-taking long flags
  case "$1" in
    --task=*|--prompt=*|--prompt-file=*|--context-file=*|--diff-ref=*|\
    --mode=*|--model=*|--effort=*|--agent=*|--output-format=*|--input-format=*|\
    --json-schema=*|--timeout=*|--print-timeout=*|--conversation=*|--resume=*|\
    --cwd=*|--add-dir=*|--settings=*|--project=*|--log-file=*)
      _opt="${1%%=*}"
      _val="${1#*=}"
      shift
      set -- "$_opt" "$_val" "$@"
      ;;
  esac

  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --check)
      check_only=1
      shift
      ;;
    --dry-run)
      dry_run=1
      shift
      ;;
    -t|--task)
      require_value "$1" "$#"
      task="$2"
      task_explicit=1
      shift 2
      ;;
    --raw)
      task="raw"
      task_explicit=1
      shift
      ;;
    -p|--prompt)
      require_value "$1" "$#"
      prompt="$2"
      prompt_set=1
      shift 2
      ;;
    -f|--prompt-file)
      require_value "$1" "$#"
      prompt_file="$2"
      shift 2
      ;;
    --context-file)
      require_value "$1" "$#"
      context_files+=("$2")
      shift 2
      ;;
    --diff)
      include_diff=1
      shift
      ;;
    --diff-ref)
      require_value "$1" "$#"
      diff_ref="$2"
      shift 2
      ;;
    --staged)
      include_staged=1
      shift
      ;;
    -m|--mode)
      require_value "$1" "$#"
      mode="$2"
      shift 2
      ;;
    --model)
      require_value "$1" "$#"
      model="$2"
      shift 2
      ;;
    -e|--effort)
      require_value "$1" "$#"
      effort="$2"
      shift 2
      ;;
    --agent)
      require_value "$1" "$#"
      agent="$2"
      shift 2
      ;;
    -o|--output-format)
      require_value "$1" "$#"
      output_format="$2"
      shift 2
      ;;
    --input-format)
      require_value "$1" "$#"
      input_format="$2"
      shift 2
      ;;
    --json-schema)
      require_value "$1" "$#"
      json_schema="$2"
      shift 2
      ;;
    --timeout|--print-timeout)
      require_value "$1" "$#"
      print_timeout="$2"
      shift 2
      ;;
    -c|--continue)
      continue_conv=1
      shift
      ;;
    -r|--conversation|--resume)
      require_value "$1" "$#"
      conversation_id="$2"
      shift 2
      ;;
    -C|--cwd)
      require_value "$1" "$#"
      cwd="$2"
      shift 2
      ;;
    --add-dir)
      require_value "$1" "$#"
      add_dirs+=("$2")
      shift 2
      ;;
    --sandbox)
      sandbox=1
      shift
      ;;
    --dangerously-skip-permissions|--skip-permissions)
      skip_permissions=1
      shift
      ;;
    --disable-slash-commands)
      disable_slash=1
      shift
      ;;
    --no-server)
      no_server=1
      shift
      ;;
    --server)
      use_server=1
      shift
      ;;
    --settings)
      require_value "$1" "$#"
      settings="$2"
      shift 2
      ;;
    --project)
      require_value "$1" "$#"
      project="$2"
      shift 2
      ;;
    --new-project)
      new_project=1
      shift
      ;;
    --remote-agent)
      remote_agent=1
      shift
      ;;
    --log-file)
      require_value "$1" "$#"
      log_file="$2"
      shift 2
      ;;
    --)
      shift
      while [[ $# -gt 0 ]]; do
        extra_args+=("$1")
        shift
      done
      ;;
    -*)
      die "unknown option: $1 (use --help for usage, or -- to forward raw agy flags)"
      ;;
    *)
      positional+=("$1")
      shift
      ;;
  esac
done

# Preflight check mode
if [[ "$check_only" -eq 1 ]]; then
  if resolved="$(resolve_agy_bin)"; then
    printf 'agy available: %s\n' "$resolved"
    exit 0
  else
    printf 'agy-run.sh: error: agy binary not found (AGY_BIN=%s)\n' "$AGY_BIN" >&2
    exit 127
  fi
fi

# Validate task
case "$task" in
  discuss|plan|review|debug|code|raw) ;;
  *) die "invalid --task '$task' (expected: discuss, plan, review, debug, code, raw)" ;;
esac

# Validate mutually exclusive flags
if [[ "$continue_conv" -eq 1 && -n "$conversation_id" ]]; then
  die "cannot combine --continue (-c) with --conversation (-r)"
fi
if [[ "$no_server" -eq 1 && "$use_server" -eq 1 ]]; then
  die "cannot combine --no-server with --server"
fi
diff_modes=0
[[ "$include_diff" -eq 1 ]] && diff_modes=$((diff_modes + 1))
[[ "$include_staged" -eq 1 ]] && diff_modes=$((diff_modes + 1))
[[ -n "$diff_ref" ]] && diff_modes=$((diff_modes + 1))
if [[ "$diff_modes" -gt 1 ]]; then
  die "cannot combine --diff, --staged, and --diff-ref"
fi

# Resolve default mode: explicit -m > AGY_DEFAULT_MODE > task preset
if [[ -z "$mode" ]]; then
  if [[ -n "${AGY_DEFAULT_MODE:-}" ]]; then
    mode="$AGY_DEFAULT_MODE"
  else
    case "$task" in
      plan) mode="plan" ;;
      discuss|review|debug|code) mode="auto" ;;
      raw) mode="" ;;
    esac
  fi
fi

# Validate enum options
if [[ -n "$mode" ]]; then
  case "$mode" in
    auto|accept-edits|plan) ;;
    *) die "invalid --mode '$mode' (expected: auto, accept-edits, plan)" ;;
  esac
fi

if [[ -n "$effort" ]]; then
  case "$effort" in
    none|low|medium|high|xhigh|max) ;;
    *) die "invalid --effort '$effort' (expected: none, low, medium, high, xhigh, max)" ;;
  esac
fi

if [[ -n "$output_format" ]]; then
  case "$output_format" in
    text|json|stream-json) ;;
    *) die "invalid --output-format '$output_format' (expected: text, json, stream-json)" ;;
  esac
fi

if [[ -n "$input_format" ]]; then
  case "$input_format" in
    text|stream-json) ;;
    *) die "invalid --input-format '$input_format' (expected: text, stream-json)" ;;
  esac
fi

if [[ "$input_format" == "stream-json" ]]; then
  if [[ -z "$output_format" ]]; then
    output_format="stream-json"
  elif [[ "$output_format" != "stream-json" ]]; then
    die "--input-format stream-json requires --output-format stream-json"
  fi
fi

# Validate cwd
if [[ -n "$cwd" && ! -d "$cwd" ]]; then
  die "--cwd directory does not exist: $cwd"
fi

# Resolve prompt input (unless stream-json input mode with no explicit prompt)
if [[ "$prompt_set" -eq 1 && -n "$prompt_file" ]]; then
  die "cannot combine --prompt (-p) with --prompt-file (-f)"
fi
if [[ "$prompt_set" -eq 1 && ${#positional[@]} -gt 0 ]]; then
  die "cannot combine --prompt (-p) with positional prompt arguments"
fi
if [[ -n "$prompt_file" && ${#positional[@]} -gt 0 ]]; then
  die "cannot combine --prompt-file (-f) with positional prompt arguments"
fi

if [[ -n "$prompt_file" ]]; then
  if [[ "$prompt_file" == "-" ]]; then
    prompt="$(cat)"
  else
    [[ -r "$prompt_file" ]] || die "cannot read --prompt-file: $prompt_file"
    prompt="$(cat "$prompt_file")"
  fi
  prompt_set=1
elif [[ ${#positional[@]} -gt 0 ]]; then
  prompt="${positional[*]}"
  prompt_set=1
elif [[ "$prompt_set" -eq 0 && "$input_format" != "stream-json" && ! -t 0 ]]; then
  prompt="$(cat)"
  prompt_set=1
fi

if [[ "$input_format" != "stream-json" ]]; then
  if [[ "$prompt_set" -eq 0 || -z "${prompt//[[:space:]]/}" ]]; then
    die "no prompt provided (pass -p TEXT, -f FILE, a positional prompt, or pipe via stdin)"
  fi
fi

# Build prompt with optional task framing, context files, and git diff
if [[ "$prompt_set" -eq 1 ]]; then
  prefix=""
  is_followup=0
  if [[ "$continue_conv" -eq 1 || -n "$conversation_id" ]]; then
    is_followup=1
  fi

  # Apply task framing on fresh turns or when --task was explicitly specified
  if [[ "$task" != "raw" && ( "$is_followup" -eq 0 || "$task_explicit" -eq 1 ) ]]; then
    case "$task" in
      discuss)
        prefix="[Task: Discussion] Provide clear technical analysis, trade-offs, and concrete recommendations. Do not modify workspace files unless explicitly requested."
        ;;
      plan)
        prefix="[Task: Planning] Inspect the codebase and produce a concise, concrete, step-by-step plan. Do not modify workspace files."
        ;;
      review)
        prefix="[Task: Code Review] Review for bugs, regressions, edge cases, security issues, and maintainability. Cite exact file paths and line numbers. Do not modify workspace files."
        ;;
      debug)
        prefix="[Task: Debugging] Investigate the root cause systematically, verify hypotheses against code or test runs, and explain findings clearly."
        ;;
      code)
        prefix="[Task: Implementation] Implement the requested changes cleanly, follow existing conventions, and run relevant verification checks."
        ;;
    esac
  fi

  context_block=""
  if [[ ${#context_files[@]} -gt 0 ]]; then
    context_block="Relevant files to inspect:"
    for f in "${context_files[@]}"; do
      context_block="${context_block}"$'\n'"- ${f}"
    done
  fi

  diff_block=""
  if [[ "$include_diff" -eq 1 || "$include_staged" -eq 1 || -n "$diff_ref" ]]; then
    git_dir="${cwd:-.}"
    if ! git -C "$git_dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      die "--diff/--diff-ref/--staged requires a git repository (checked: $git_dir)"
    fi

    diff_content=""
    if [[ -n "$diff_ref" ]]; then
      diff_content="$(git -C "$git_dir" diff "$diff_ref")"
    elif [[ "$include_staged" -eq 1 ]]; then
      diff_content="$(git -C "$git_dir" diff --cached)"
    elif [[ "$include_diff" -eq 1 ]]; then
      if git -C "$git_dir" rev-parse --verify HEAD >/dev/null 2>&1; then
        diff_content="$(git -C "$git_dir" diff HEAD)"
      else
        diff_content="$(git -C "$git_dir" diff)"
      fi
    fi

    if [[ -n "$diff_content" ]]; then
      diff_block=$'Git diff context:\n```diff\n'"${diff_content}"$'\n```'
    else
      printf 'agy-run.sh: note: requested git diff is empty\n' >&2
    fi
  fi

  final_prompt=""
  if [[ -n "$prefix" ]]; then
    final_prompt="$prefix"
  fi
  if [[ -n "$context_block" ]]; then
    if [[ -n "$final_prompt" ]]; then
      final_prompt="${final_prompt}"$'\n\n'"${context_block}"
    else
      final_prompt="$context_block"
    fi
  fi
  if [[ -n "$final_prompt" ]]; then
    final_prompt="${final_prompt}"$'\n\n'"${prompt}"
  else
    final_prompt="$prompt"
  fi
  if [[ -n "$diff_block" ]]; then
    final_prompt="${final_prompt}"$'\n\n'"${diff_block}"
  fi
fi

# Assemble agy command
declare -a cmd=("$AGY_BIN")

if [[ "$prompt_set" -eq 1 ]]; then
  cmd+=(-p "$final_prompt")
fi
if [[ -n "$mode" ]]; then
  cmd+=(--mode "$mode")
fi
if [[ -n "$model" ]]; then
  cmd+=(--model "$model")
fi
if [[ -n "$effort" ]]; then
  cmd+=(--effort "$effort")
fi
if [[ -n "$agent" ]]; then
  cmd+=(--agent "$agent")
fi
if [[ -n "$output_format" ]]; then
  cmd+=(--output-format "$output_format")
fi
if [[ -n "$input_format" ]]; then
  cmd+=(--input-format "$input_format")
fi
if [[ -n "$json_schema" ]]; then
  cmd+=(--json-schema "$json_schema")
fi
if [[ -n "$print_timeout" ]]; then
  cmd+=(--print-timeout "$print_timeout")
fi
if [[ "$continue_conv" -eq 1 ]]; then
  cmd+=(--continue)
fi
if [[ -n "$conversation_id" ]]; then
  cmd+=(--conversation "$conversation_id")
fi
if [[ ${#add_dirs[@]} -gt 0 ]]; then
  for d in "${add_dirs[@]}"; do
    cmd+=(--add-dir "$d")
  done
fi
if [[ "$sandbox" -eq 1 ]]; then
  cmd+=(--sandbox)
fi
if [[ "$skip_permissions" -eq 1 ]]; then
  cmd+=(--dangerously-skip-permissions)
fi
if [[ "$disable_slash" -eq 1 ]]; then
  cmd+=(--disable-slash-commands)
fi
if [[ "$no_server" -eq 1 ]]; then
  cmd+=(--no-server)
fi
if [[ "$use_server" -eq 1 ]]; then
  cmd+=(--server)
fi
if [[ -n "$settings" ]]; then
  cmd+=(--settings "$settings")
fi
if [[ -n "$project" ]]; then
  cmd+=(--project "$project")
fi
if [[ "$new_project" -eq 1 ]]; then
  cmd+=(--new-project)
fi
if [[ "$remote_agent" -eq 1 ]]; then
  cmd+=(--remote-agent)
fi
if [[ -n "$log_file" ]]; then
  cmd+=(--log-file "$log_file")
fi
if [[ ${#extra_args[@]} -gt 0 ]]; then
  cmd+=("${extra_args[@]}")
fi

# Dry run output
if [[ "$dry_run" -eq 1 ]]; then
  if [[ -n "$cwd" ]]; then
    printf 'cd %q && ' "$cwd"
  fi
  quote_cmd "${cmd[@]}"
  exit 0
fi

# Verify agy binary exists
if ! resolve_agy_bin >/dev/null; then
  printf 'agy-run.sh: error: agy binary not found (AGY_BIN=%s)\n' "$AGY_BIN" >&2
  exit 127
fi

# Execute in requested cwd (or current directory)
if [[ -n "$cwd" ]]; then
  cd "$cwd"
fi

exec "${cmd[@]}"
