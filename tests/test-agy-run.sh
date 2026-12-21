#!/usr/bin/env bash
# Automated test suite for scripts/agy-run.sh using a mock agy binary.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT_DIR/scripts/agy-run.sh"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

MOCK_AGY="$TMP_DIR/mock-agy"
cat >"$MOCK_AGY" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ -n "${MOCK_EXIT_CODE:-}" ]]; then
  exit "$MOCK_EXIT_CODE"
fi
printf 'PWD=%s\n' "$PWD"
printf 'ARGC=%d\n' "$#"
i=0
for arg in "$@"; do
  i=$((i + 1))
  printf 'ARG%d=%s\n' "$i" "$arg"
done
if [[ "${MOCK_READ_STDIN:-0}" -eq 1 ]]; then
  printf 'STDIN=%s\n' "$(cat)"
fi
EOF
chmod +x "$MOCK_AGY"

# Create a small git repo for --diff / --staged / --diff-ref tests
GIT_REPO="$TMP_DIR/repo"
mkdir -p "$GIT_REPO"
git -C "$GIT_REPO" init -q
git -C "$GIT_REPO" config user.email "test@example.com"
git -C "$GIT_REPO" config user.name "Test User"
printf 'line1\n' >"$GIT_REPO/app.txt"
git -C "$GIT_REPO" add app.txt
git -C "$GIT_REPO" commit -q -m "initial"
printf 'line1\nstaged-line\n' >"$GIT_REPO/app.txt"
git -C "$GIT_REPO" add app.txt
printf 'line1\nstaged-line\nunstaged-line\n' >"$GIT_REPO/app.txt"

pass_count=0
fail_count=0

pass() {
  pass_count=$((pass_count + 1))
  printf 'PASS: %s\n' "$1"
}

fail() {
  fail_count=$((fail_count + 1))
  printf 'FAIL: %s\n' "$1" >&2
}

assert_contains() {
  local name="$1"
  local haystack="$2"
  local needle="$3"
  if [[ "$haystack" == *"$needle"* ]]; then
    pass "$name"
  else
    fail "$name (expected to contain: $needle)"
    printf '--- actual ---\n%s\n--------------\n' "$haystack" >&2
  fi
}

assert_not_contains() {
  local name="$1"
  local haystack="$2"
  local needle="$3"
  if [[ "$haystack" != *"$needle"* ]]; then
    pass "$name"
  else
    fail "$name (expected NOT to contain: $needle)"
    printf '--- actual ---\n%s\n--------------\n' "$haystack" >&2
  fi
}

assert_exit() {
  local name="$1"
  local expected="$2"
  shift 2
  local rc=0
  "$@" >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -eq "$expected" ]]; then
    pass "$name"
  else
    fail "$name (expected exit $expected, got $rc)"
  fi
}

# 1. Help & check
out="$("$SCRIPT" --help)"
assert_contains "help output" "$out" "Usage: agy-run.sh"

out="$(AGY_BIN="$MOCK_AGY" "$SCRIPT" --check)"
assert_contains "check finds mock agy" "$out" "agy available: $MOCK_AGY"

assert_exit "check missing binary exits 127" 127 env AGY_BIN="$TMP_DIR/nonexistent-agy" "$SCRIPT" --check

# 2. Task presets & defaults
out="$(AGY_BIN="$MOCK_AGY" "$SCRIPT" "Why use event sourcing?")"
assert_contains "default discuss mode auto" "$out" $'ARG3=--mode\nARG4=auto'
assert_contains "default discuss framing" "$out" "[Task: Discussion]"
assert_contains "default discuss prompt body" "$out" "Why use event sourcing?"

out="$(AGY_BIN="$MOCK_AGY" "$SCRIPT" -t plan "Plan a refactor")"
assert_contains "plan task uses mode plan" "$out" $'ARG3=--mode\nARG4=plan'
assert_contains "plan task framing" "$out" "[Task: Planning]"

out="$(AGY_BIN="$MOCK_AGY" "$SCRIPT" -t review "Check auth.go")"
assert_contains "review task uses mode auto" "$out" $'ARG3=--mode\nARG4=auto'
assert_contains "review task framing" "$out" "[Task: Code Review]"

out="$(AGY_BIN="$MOCK_AGY" "$SCRIPT" -t debug "Investigate flaky test")"
assert_contains "debug task uses mode auto" "$out" $'ARG3=--mode\nARG4=auto'
assert_contains "debug task framing" "$out" "[Task: Debugging]"

out="$(AGY_BIN="$MOCK_AGY" "$SCRIPT" -t code "Add retry helper")"
assert_contains "code task uses mode auto" "$out" $'ARG3=--mode\nARG4=auto'
assert_contains "code task framing" "$out" "[Task: Implementation]"

out="$(AGY_BIN="$MOCK_AGY" "$SCRIPT" --raw "Exact prompt only")"
assert_contains "raw prompt exact" "$out" $'ARG1=-p\nARG2=Exact prompt only'
assert_not_contains "raw has no --mode" "$out" "--mode"

# 3. Mode overrides & env defaults
out="$(AGY_BIN="$MOCK_AGY" "$SCRIPT" -t code -m accept-edits "Edit safely")"
assert_contains "explicit mode overrides preset" "$out" $'ARG3=--mode\nARG4=accept-edits'

out="$(AGY_BIN="$MOCK_AGY" AGY_DEFAULT_MODE=accept-edits AGY_DEFAULT_EFFORT=high "$SCRIPT" -t code "Env defaults")"
assert_contains "env AGY_DEFAULT_MODE applied" "$out" $'ARG3=--mode\nARG4=accept-edits'
assert_contains "env AGY_DEFAULT_EFFORT applied" "$out" $'ARG5=--effort\nARG6=high'

# 4. Prompt input methods & --opt=value syntax
printf '%s\n' "- Leading dash and 'quotes' \"double\"" >"$TMP_DIR/prompt.txt"
out="$(AGY_BIN="$MOCK_AGY" "$SCRIPT" --raw --prompt-file="$TMP_DIR/prompt.txt" --effort=xhigh)"
assert_contains "prompt-file reads special chars" "$out" "- Leading dash and 'quotes' \"double\""
assert_contains "opt=value effort" "$out" $'--effort\nARG4=xhigh'

out="$(printf 'Piped stdin prompt\nLine 2\n' | AGY_BIN="$MOCK_AGY" "$SCRIPT" --raw)"
assert_contains "piped stdin prompt" "$out" $'Piped stdin prompt\nLine 2'

out="$(printf 'Dash stdin prompt' | AGY_BIN="$MOCK_AGY" "$SCRIPT" --raw -f -)"
assert_contains "prompt-file dash reads stdin" "$out" "Dash stdin prompt"

# 5. Context files & git diffs
out="$(AGY_BIN="$MOCK_AGY" "$SCRIPT" -t review -C "$GIT_REPO" --context-file app.txt --context-file README.md --diff "Review changes")"
assert_contains "cwd applied" "$out" "PWD=$GIT_REPO"
assert_contains "context file 1" "$out" "- app.txt"
assert_contains "context file 2" "$out" "- README.md"
assert_contains "git diff HEAD includes unstaged" "$out" "+unstaged-line"
assert_contains "git diff HEAD includes staged" "$out" "+staged-line"

out="$(AGY_BIN="$MOCK_AGY" "$SCRIPT" -t review -C "$GIT_REPO" --staged "Review staged")"
assert_contains "staged diff includes staged" "$out" "+staged-line"
assert_not_contains "staged diff excludes unstaged" "$out" "+unstaged-line"

out="$(AGY_BIN="$MOCK_AGY" "$SCRIPT" -t review -C "$GIT_REPO" --diff-ref HEAD "Review ref")"
assert_contains "diff-ref includes changes" "$out" "+unstaged-line"

# 6. Multi-turn follow-up behavior
out="$(AGY_BIN="$MOCK_AGY" "$SCRIPT" -r conv-123 "Follow-up question")"
assert_contains "resume passes --conversation" "$out" $'--conversation\nARG6=conv-123'
assert_not_contains "followup omits default task framing" "$out" "[Task: Discussion]"

out="$(AGY_BIN="$MOCK_AGY" "$SCRIPT" -t code -r conv-123 "Implement it now")"
assert_contains "explicit task on followup adds framing" "$out" "[Task: Implementation]"
assert_contains "explicit task on followup keeps conversation" "$out" "conv-123"

out="$(AGY_BIN="$MOCK_AGY" "$SCRIPT" -c "Continue previous")"
assert_contains "continue passes --continue" "$out" "--continue"
assert_not_contains "continue omits default task framing" "$out" "[Task: Discussion]"

# 7. Full flag forwarding & passthrough
out="$(AGY_BIN="$MOCK_AGY" "$SCRIPT" --raw \
  --model gemini-4-neon \
  --effort max \
  --agent reviewer \
  -o json \
  --json-schema '{"type":"object"}' \
  --timeout 120s \
  --add-dir /tmp/a \
  --add-dir /tmp/b \
  --sandbox \
  --dangerously-skip-permissions \
  --disable-slash-commands \
  --no-server \
  --settings '{"foo":true}' \
  --project my-proj \
  --new-project \
  --remote-agent \
  --log-file /tmp/agy.log \
  -p "Full flags" \
  -- --custom-flag val)"
assert_contains "forwards --model" "$out" "gemini-4-neon"
assert_contains "forwards --effort" "$out" "max"
assert_contains "forwards --agent" "$out" "reviewer"
assert_contains "forwards --output-format" "$out" "json"
assert_contains "forwards --json-schema" "$out" '{"type":"object"}'
assert_contains "forwards --print-timeout" "$out" "120s"
assert_contains "forwards first --add-dir" "$out" "/tmp/a"
assert_contains "forwards second --add-dir" "$out" "/tmp/b"
assert_contains "forwards --sandbox" "$out" "--sandbox"
assert_contains "forwards --dangerously-skip-permissions" "$out" "--dangerously-skip-permissions"
assert_contains "forwards --disable-slash-commands" "$out" "--disable-slash-commands"
assert_contains "forwards --no-server" "$out" "--no-server"
assert_contains "forwards --settings" "$out" '{"foo":true}'
assert_contains "forwards --project" "$out" "my-proj"
assert_contains "forwards --new-project" "$out" "--new-project"
assert_contains "forwards --remote-agent" "$out" "--remote-agent"
assert_contains "forwards --log-file" "$out" "/tmp/agy.log"
assert_contains "forwards -- passthrough flag" "$out" "--custom-flag"
assert_contains "forwards -- passthrough value" "$out" "val"

# 8. stream-json input mode preserves stdin & auto-sets output-format
out="$(printf '{"type":"user","message":"hi"}\n' | AGY_BIN="$MOCK_AGY" MOCK_READ_STDIN=1 "$SCRIPT" --raw --input-format stream-json)"
assert_contains "stream-json auto-sets output-format" "$out" $'--output-format\nARG2=stream-json'
assert_contains "stream-json forwards input-format" "$out" $'--input-format\nARG4=stream-json'
assert_contains "stream-json preserves stdin for agy" "$out" 'STDIN={"type":"user","message":"hi"}'
assert_not_contains "stream-json without prompt omits -p" "$out" "ARG1=-p"

# 9. Dry run
out="$(AGY_BIN="$TMP_DIR/nonexistent-agy" "$SCRIPT" -C "$GIT_REPO" -t code --dry-run "Build feature")"
assert_contains "dry-run includes cd" "$out" "cd $GIT_REPO &&"
assert_contains "dry-run includes mode auto" "$out" "--mode auto"

# 10. Error handling & exit code propagation
assert_exit "missing prompt exits 2" 2 env AGY_BIN="$MOCK_AGY" "$SCRIPT" </dev/null
assert_exit "invalid task exits 2" 2 env AGY_BIN="$MOCK_AGY" "$SCRIPT" -t invalid "hi"
assert_exit "invalid mode exits 2" 2 env AGY_BIN="$MOCK_AGY" "$SCRIPT" -m invalid "hi"
assert_exit "invalid effort exits 2" 2 env AGY_BIN="$MOCK_AGY" "$SCRIPT" -e turbo "hi"
assert_exit "invalid output format exits 2" 2 env AGY_BIN="$MOCK_AGY" "$SCRIPT" -o xml "hi"
assert_exit "conflicting -c and -r exits 2" 2 env AGY_BIN="$MOCK_AGY" "$SCRIPT" -c -r abc "hi"
assert_exit "conflicting --no-server and --server exits 2" 2 env AGY_BIN="$MOCK_AGY" "$SCRIPT" --no-server --server "hi"
assert_exit "conflicting --diff and --staged exits 2" 2 env AGY_BIN="$MOCK_AGY" "$SCRIPT" --diff --staged "hi"
assert_exit "conflicting -p and positional exits 2" 2 env AGY_BIN="$MOCK_AGY" "$SCRIPT" -p "a" "b"
assert_exit "nonexistent cwd exits 2" 2 env AGY_BIN="$MOCK_AGY" "$SCRIPT" -C "$TMP_DIR/nope" "hi"
assert_exit "stream-json with text output exits 2" 2 env AGY_BIN="$MOCK_AGY" "$SCRIPT" --input-format stream-json -o text
assert_exit "unknown option exits 2" 2 env AGY_BIN="$MOCK_AGY" "$SCRIPT" --unknown-flag "hi"
assert_exit "missing binary exits 127" 127 env AGY_BIN="$TMP_DIR/nonexistent-agy" "$SCRIPT" "hi"
assert_exit "propagates agy exit code" 42 env AGY_BIN="$MOCK_AGY" MOCK_EXIT_CODE=42 "$SCRIPT" "hi"

printf '\nSummary: %d passed, %d failed\n' "$pass_count" "$fail_count"
[[ "$fail_count" -eq 0 ]]
