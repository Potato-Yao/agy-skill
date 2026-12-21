---
name: agy-cli
description: >-
  Delegate technical discussions, architecture planning, code review, debugging,
  and coding tasks to the Google Antigravity CLI (`agy`) via a packaged Bash
  wrapper (`scripts/agy-run.sh`). Use when the user asks to consult, review with,
  debug with, or delegate implementation work to `agy` / Antigravity, or when a
  second model/agent opinion is useful.
---

# Antigravity CLI (`agy-cli`) Delegation Skill

Use [scripts/agy-run.sh](./scripts/agy-run.sh) to invoke `agy` non-interactively
(headless print mode) from another agent harness. The wrapper packages `-p`,
`--mode`, `--effort`, `--model`, session resumption, git diffs, and workspace
flags while keeping `stdout` clean for parsing.

> Resolve the script path relative to this `SKILL.md` directory (referred to below
> as `AGY_RUN`, e.g., `<skill-dir>/scripts/agy-run.sh`).

## 1. Choose the Right Task Profile

| Intent | Command Pattern | Default `--mode` | Edits Files? |
| :--- | :--- | :--- | :--- |
| **Discussion / Q&A / 2nd opinion** | `"$AGY_RUN" -t discuss -C "$PWD" ...` | `auto` | No (prompt-guided read-only) |
| **Architecture / Design plan** | `"$AGY_RUN" -t plan -C "$PWD" ...` | `plan` | No |
| **Code / Diff review** | `"$AGY_RUN" -t review -C "$PWD" --diff ...` | `auto` | No (prompt-guided read-only) |
| **Debugging / Root-cause** | `"$AGY_RUN" -t debug -C "$PWD" ...` | `auto` | Only if asked to fix |
| **Coding / Refactoring** | `"$AGY_RUN" -t code -C "$PWD" ...` | `auto` | Yes |
| **Raw passthrough** | `"$AGY_RUN" --raw -C "$PWD" ...` | *(agy default)* | Depends on `--mode` |

`--mode auto` is the default for `discuss`, `review`, `debug`, and `code` so
`agy` can inspect files, run read-only commands, edit code, and execute tests
without stalling on interactive prompts. Override anytime with `-m plan`,
`-m accept-edits`, `-m auto`, `--sandbox`, or `--dangerously-skip-permissions`.

## 2. Common Recipes

### Preflight Check
```bash
"$AGY_RUN" --check
```

### Technical Discussion / Second Opinion
```bash
"$AGY_RUN" -t discuss -C /path/to/repo \
  --context-file src/auth/session.ts \
  --effort high \
  "Evaluate whether our token refresh flow has race conditions under concurrent requests."
```

### Planning
```bash
"$AGY_RUN" -t plan -C /path/to/repo --effort high <<'EOF'
Design a migration plan from SQLite to Postgres for the job queue.
Highlight schema changes, zero-downtime steps, and rollback risks.
EOF
```

### Code Review (Working Tree, Staged, or Branch Diff)
```bash
# Review uncommitted changes against HEAD
"$AGY_RUN" -t review -C /path/to/repo --diff --effort high \
  "Review these changes for correctness, edge cases, and security issues."

# Review staged changes or a branch comparison
"$AGY_RUN" -t review -C /path/to/repo --staged "Review staged changes before commit."
"$AGY_RUN" -t review -C /path/to/repo --diff-ref main...HEAD "Review this PR branch."
```

### Debugging
```bash
"$AGY_RUN" -t debug -C /path/to/repo --effort high <<'EOF'
`pytest tests/test_worker.py::test_retry_backoff` fails intermittently with TimeoutError.
Investigate the root cause, reproduce if possible, and report findings (do not edit files yet).
EOF
```

### Coding / Implementation
```bash
"$AGY_RUN" -t code -C /path/to/repo --effort high <<'EOF'
Implement exponential backoff with jitter in src/worker/retry.py.
Add unit tests in tests/test_retry.py and run pytest to verify.
EOF
```

### Multi-Turn Follow-Up
Use `--output-format json` on the initial turn when you want structured output
or the conversation ID, then resume with `-r <id>` (or `-c` for the most recent
conversation in that directory):

```bash
# Turn 1: discuss or plan
"$AGY_RUN" -t plan -C /path/to/repo -o json "Propose a refactor for src/parser.go"

# Turn 2: follow up in the same conversation (task framing is not repeated unless -t is passed)
"$AGY_RUN" -C /path/to/repo -r "<conversation-id>" "Simplify step 3 to avoid changing the public API."

# Turn 3: switch into coding mode in the same conversation
"$AGY_RUN" -t code -C /path/to/repo -r "<conversation-id>" "Implement the agreed plan and run go test ./..."
```

## 3. Best Practices for Calling Harnesses

1. **Let `agy` read the codebase directly.** Pass `-C <repo>` and `--context-file <path>` (repeatable) rather than pasting entire files into the prompt. Use `--add-dir <dir>` if `agy` needs access to sibling repositories or directories.
2. **Use heredocs (`<<'EOF'`) or `-f <file>` for complex prompts.** Avoid inline quoting issues with multi-line text, backticks, or code snippets.
3. **Avoid accidental slash-command expansion.** Pass `--disable-slash-commands` if the prompt contains leading `/` lines (e.g., file paths or pasted logs).
4. **Match `--effort` to task difficulty.** Use `medium` for routine Q&A/small edits, `high` for reviews/debugging/architecture, and `xhigh`/`max` for deep hard problems.
5. **Set timeouts for automated loops.** Use `--timeout 5m` (or `120s`) when running in unattended or time-bounded workflows.
6. **Inspect dry-run output when debugging flags.** Add `--dry-run` to print the exact shell-quoted `agy` invocation without executing it.
7. **Always verify edits after `-t code`.** Review `git diff` and run your own verification checks after delegating code changes to `agy`.

## 4. Stream Hygiene & Error Handling

- **`stdout`** contains only `agy`'s response (`text`, `json`, or `stream-json`).
- **`stderr`** contains wrapper errors, warnings, and `agy` diagnostics.
- **Exit codes**: `0` = success, `2` = invalid wrapper arguments, `127` = `agy` binary not found, other non-zero = `agy`'s exit code.
- If `agy` fails with an authentication error, inform the user to run `agy login` interactively first.
- If `--mode auto` hits permission restrictions on an account or environment that requires explicit approval, retry with `--dangerously-skip-permissions` (or `-m accept-edits`) as appropriate.

## 5. Reference

For the full flag reference, environment variables, JSON/streaming options, and
passthrough rules, read [references/cli-flags.md](./references/cli-flags.md).
