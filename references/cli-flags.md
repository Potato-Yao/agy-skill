# `agy-run` & `agy` CLI Reference

[scripts/agy-run.sh](../scripts/agy-run.sh) (Bash) and
[scripts/agy-run.ps1](../scripts/agy-run.ps1) (Windows PowerShell 5.1 or PowerShell 7)
share the options and environment variables below.

## Windows / PowerShell

```powershell
$AGY_RUN = 'C:\path to skill\scripts\agy-run.ps1'
$env:AGY_BIN = 'C:\Tools\agy.exe'  # Optional if agy.exe is on PATH
& $AGY_RUN --check
& $AGY_RUN -C 'C:\work\my repo' -t review --staged -o json 'Review staged changes.'
& $AGY_RUN --raw -f '.\prompt.txt' '--' --custom-flag value
'{"type":"user","message":"Summarize the repo layout"}' | & $AGY_RUN --raw --input-format stream-json
```

- Use `&` to invoke the script, not dot-sourcing. Check `$LASTEXITCODE` for the result.
- Quote `'--'` when calling from PowerShell; otherwise the shell consumes the separator. `-C` selects the workspace; lowercase `-c` continues a conversation.
- Use UTF-8 prompt files or single-quoted here-strings for multiline text. Prompt files are read relative to the caller before changing directories.
- Git for Windows is needed for diff options. Windows limits a native command line to about 32K characters, including the prompt and diff even with `-f`. For large reviews, omit `--diff` and ask `agy` to inspect changes in `-C` directly.

## Complete Wrapper Options

### Prompt Input
| Flag | Description | Notes |
| :--- | :--- | :--- |
| `-p, --prompt TEXT` | Prompt string | Mutually exclusive with `-f` and positional prompt |
| `-f, --prompt-file PATH` | Read prompt from file (`-` for stdin) | Best for very large prompts |
| *positional args* | Prompt text | Joined with spaces if `-p`/`-f` not set |
| *stdin pipe* | Read automatically when stdin is not a TTY | Skipped when `--input-format stream-json` |
| `--context-file PATH` | Repeatable file path hint | Prepends a `Relevant files to inspect:` list; `agy` reads the files itself |
| `--diff` | Attach working-tree diff (`git diff HEAD`, or `git diff` on unborn HEAD) | Mutually exclusive with `--staged` and `--diff-ref` |
| `--staged` | Attach staged diff (`git diff --cached`) | Mutually exclusive with `--diff` and `--diff-ref` |
| `--diff-ref REF` | Attach `git diff REF` (e.g., `main...HEAD`, `HEAD~1`) | Mutually exclusive with `--diff` and `--staged` |

### Task Presets
| Flag | Default `--mode` | Prompt Framing |
| :--- | :--- | :--- |
| `-t discuss` *(default)* | `auto` | Advisory/analysis; instructs not to modify files unless asked |
| `-t plan` | `plan` | Step-by-step planning; instructs not to modify files |
| `-t review` | `auto` | Bug/regression/security review with file:line citations; read-only |
| `-t debug` | `auto` | Systematic root-cause investigation & verification |
| `-t code` | `auto` | Implementation following conventions + running verification checks |
| `-t raw` / `--raw` | *(none)* | No framing added; no default `--mode` unless `AGY_DEFAULT_MODE` or `-m` is set |

> On follow-up turns (`-c` / `-r`), task framing is omitted automatically unless
> `-t` / `--task` is explicitly passed on that command.

### Execution, Safety & Permissions
| Wrapper Flag | Underlying `agy` Flag | Notes |
| :--- | :--- | :--- |
| `-m, --mode MODE` | `--mode MODE` | `auto`, `accept-edits`, or `plan` |
| `--sandbox` | `--sandbox` | Enables OS terminal sandbox restrictions |
| `--dangerously-skip-permissions`, `--skip-permissions` | `--dangerously-skip-permissions` | Auto-approves all tool permission requests |

Mode resolution precedence:
1. Explicit `-m` / `--mode` flag
2. `AGY_DEFAULT_MODE` environment variable
3. Task preset default (`plan` for `plan`, `auto` for `discuss`/`review`/`debug`/`code`, unset for `raw`)

### Model, Effort & Agent
| Wrapper Flag | Underlying `agy` Flag | Allowed Values |
| :--- | :--- | :--- |
| `--model NAME` | `--model NAME` | Any model from `agy models` |
| `-e, --effort LEVEL` | `--effort LEVEL` | `none`, `low`, `medium`, `high`, `xhigh`, `max` |
| `--agent NAME` | `--agent NAME` | Any agent from `agy agents` |

### Session Continuity
| Wrapper Flag | Underlying `agy` Flag | Notes |
| :--- | :--- | :--- |
| `-c, --continue` | `--continue` | Resumes the latest conversation for the working directory |
| `-r, --conversation ID`, `--resume ID` | `--conversation ID` | Resumes a specific conversation by ID |

Mutually exclusive: cannot combine `-c` and `-r`.

### Workspace & Runtime Control
| Wrapper Flag | Underlying `agy` Flag | Notes |
| :--- | :--- | :--- |
| `-C, --cwd DIR` | *(wrapper `cd DIR`)* | Also sets the git directory for `--diff*` |
| `--add-dir DIR` | `--add-dir DIR` | Repeatable; adds external directories to workspace |
| `--disable-slash-commands` | `--disable-slash-commands` | Prevents `/` prompt lines from expanding as slash commands |
| `--no-server` | `--no-server` | Uses an embedded language server instead of shared server |
| `--server` | `--server` | Attaches to an already-running shared CLI server |
| `--settings JSON_OR_PATH` | `--settings JSON_OR_PATH` | Ephemeral session settings override (not saved) |
| `--project ID_OR_NAME` | `--project ID_OR_NAME` | Target project ID or name |
| `--new-project` | `--new-project` | Create a new project for the session |
| `--remote-agent` | `--remote-agent` | Run session using remote agents |
| `--log-file PATH` | `--log-file PATH` | Override CLI log file path |

### Output Formatting & Limits
| Wrapper Flag | Underlying `agy` Flag | Notes |
| :--- | :--- | :--- |
| `-o, --output-format FMT` | `--output-format FMT` | `text` (default), `json`, `stream-json` |
| `--input-format FMT` | `--input-format FMT` | `text` (default) or `stream-json` (auto-sets `-o stream-json` if unset) |
| `--json-schema SCHEMA_OR_PATH` | `--json-schema SCHEMA_OR_PATH` | Inline JSON schema string or path to schema file |
| `--timeout DUR`, `--print-timeout DUR` | `--print-timeout DUR` | Go duration string (e.g., `60s`, `5m`, `0s`) |

### Utilities & Passthrough
| Flag | Behavior |
| :--- | :--- |
| `--dry-run` | Prints a shell-quoted preview (`cd` in Bash or `Set-Location` in PowerShell for `-C`) to `stdout` and exits `0` |
| `--check` | Checks whether `AGY_BIN` resolves to an executable; exits `0` or `127` |
| `-- ARGS...` | Forwards all trailing arguments verbatim to `agy` |

All value-taking long options also accept `--option=value` syntax (e.g., `--mode=auto`, `--effort=high`).

## Environment Variables

| Variable | Default | Purpose |
| :--- | :--- | :--- |
| `AGY_BIN` | `agy` | Path or command name of the `agy` executable |
| `AGY_DEFAULT_MODEL` | *(unset)* | Fallback `--model` when not passed on CLI |
| `AGY_DEFAULT_EFFORT` | *(unset)* | Fallback `--effort` when not passed on CLI |
| `AGY_DEFAULT_MODE` | *(unset)* | Fallback `--mode` when `-m` is not passed |
| `AGY_DEFAULT_TIMEOUT` | *(unset)* | Fallback `--print-timeout` when `--timeout` is not passed |

## Structured Output & Streaming Examples

### Enforced JSON Schema
```bash
scripts/agy-run.sh -t review --diff -o json \
  --json-schema '{"type":"object","properties":{"summary":{"type":"string"},"issues":{"type":"array","items":{"type":"object","properties":{"file":{"type":"string"},"line":{"type":"integer"},"severity":{"type":"string"},"message":{"type":"string"}},"required":["file","severity","message"]}}},"required":["summary","issues"]}' \
  "Review the diff and report issues as structured JSON."
```

### NDJSON Streaming (Multi-Turn Pipe)
```bash
printf '%s\n' '{"type":"user","message":"Summarize the repo layout"}' \
  | scripts/agy-run.sh --raw --input-format stream-json --output-format stream-json
```

## Troubleshooting

- **`agy binary not found` (exit 127)**: Ensure `agy` is installed and on `PATH`, or export `AGY_BIN=/path/to/agy`.
- **Auth errors in headless mode**: Run `agy login` interactively in a terminal before delegating non-interactive runs.
- **Permission prompt failures**: Default `--mode auto` handles workspace edits and safe commands automatically. If an environment restricts `auto`, pass `-m accept-edits` or `--dangerously-skip-permissions`.
- **Slow startup across repeated calls**: `agy` attaches to a shared local server by default (`agy server status`). Use `--no-server` only when isolation is required.
