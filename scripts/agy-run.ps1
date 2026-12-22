#requires -Version 5.1
# Native PowerShell entry point for Antigravity CLI headless delegation.
# Use $args rather than PowerShell parameter binding: -C and -c are distinct.

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$OutputEncoding = [Text.UTF8Encoding]::new($false)

function Fail([string]$Message, [int]$Code = 2) {
    [Console]::Error.WriteLine("agy-run.ps1: error: $Message")
    exit $Code
}

function Find-Agy {
    $app = $ExecutionContext.InvokeCommand.GetCommand($agyBin, 'Application')
    if (!$app) { Fail "agy binary not found (AGY_BIN=$agyBin)" 127 }
    $app.Path
}

function Get-DiffContext {
    if (!(Get-Command git -CommandType Application -ErrorAction SilentlyContinue)) {
        Fail 'git is required for --diff, --staged, and --diff-ref'
    }
    # Suppressed native stderr can be terminating in Windows PowerShell 5.1.
    $ErrorActionPreference = 'Continue'
    git -C $workDir rev-parse --is-inside-work-tree *> $null
    if ($LASTEXITCODE) { Fail "expected a git repository: $workDir" }
    $diffArgs = @()
    if ($options['diff-ref']) {
        $diffArgs = @($options['diff-ref'])
    } elseif ($options['staged']) {
        $diffArgs = @('--cached')
    } else {
        git -C $workDir rev-parse --verify HEAD *> $null
        if (!$LASTEXITCODE) { $diffArgs = @('HEAD') }
    }
    $ErrorActionPreference = 'Stop'
    $previousEncoding = [Console]::OutputEncoding
    try {
        [Console]::OutputEncoding = $OutputEncoding
        $lines = git -C $workDir diff --no-color @diffArgs
        if ($LASTEXITCODE) { Fail 'git diff failed' }
    } finally {
        [Console]::OutputEncoding = $previousEncoding
    }
    if (!$lines) {
        [Console]::Error.WriteLine('agy-run.ps1: note: requested git diff is empty')
        return
    }
    'Git diff context:', '```diff', ($lines -join "`n"), '```' -join "`n"
}

function Quote-PowerShell([string]$Value) {
    "'" + $Value.Replace("'", "''") + "'"
}

function Quote-LegacyArgument([string]$Value) {
    # Windows PowerShell passes a single command line. Escape backslashes
    # before embedded quotes and before the closing quote (e.g. C:\my dir\).
    '"' + ($Value -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
}

$agyBin = if ($env:AGY_BIN) { $env:AGY_BIN } else { 'agy' }
$options = @{
    model = $env:AGY_DEFAULT_MODEL
    effort = $env:AGY_DEFAULT_EFFORT
    'print-timeout' = $env:AGY_DEFAULT_TIMEOUT
}
$aliases = [hashtable]::new([StringComparer]::Ordinal)
$aliases['-C'] = '--cwd'
$aliases['-c'] = '--continue'
$aliases['-p'] = '--prompt'
$aliases['-f'] = '--prompt-file'
$aliases['-t'] = '--task'
$aliases['-m'] = '--mode'
$aliases['-e'] = '--effort'
$aliases['-o'] = '--output-format'
$aliases['-r'] = '--conversation'
$aliases['--resume'] = '--conversation'
$aliases['--timeout'] = '--print-timeout'
$aliases['--skip-permissions'] = '--dangerously-skip-permissions'
$valueFlags = @(
    'task', 'prompt', 'prompt-file', 'context-file', 'diff-ref', 'mode', 'model', 'effort',
    'agent', 'output-format', 'input-format', 'json-schema', 'print-timeout', 'conversation',
    'cwd', 'add-dir', 'settings', 'project', 'log-file'
)
$switchFlags = @(
    'check', 'dry-run', 'diff', 'staged', 'continue', 'sandbox', 'dangerously-skip-permissions',
    'disable-slash-commands', 'no-server', 'server', 'new-project', 'remote-agent'
)
$positional = @()
$extra = @()
for ($i = 0; $i -lt $args.Count; $i++) {
    $arg = [string]$args[$i]
    if ($arg -eq '--') {
        $extra = @($args | Select-Object -Skip ($i + 1))
        break
    }
    if (!$arg.StartsWith('-')) { $positional += $arg; continue }
    if ($arg -cin '-h', '--help') {
        @'
Usage: agy-run.ps1 [OPTIONS] [PROMPT] ['--' EXTRA_AGY_ARGS...]

  -t, --task discuss|plan|review|debug|code|raw   Task profile (default: discuss)
  -p, --prompt TEXT | -f, --prompt-file PATH     Or pipe a prompt via stdin
  -C, --cwd DIR      --context-file PATH         Workspace and file hints
  --diff | --staged | --diff-ref REF             Attach a Git diff
  -m, --mode auto|accept-edits|plan              Execution mode
  -c, --continue | -r, --conversation ID         Resume a conversation
  --model NAME       -e, --effort LEVEL          Model and reasoning
  -o, --output-format text|json|stream-json      Response format
  --check            --dry-run                   Check executable or preview command

See references/cli-flags.md for all flags and AGY_BIN / AGY_DEFAULT_* variables.
'@
        exit 0
    }
    if ($arg -ceq '--raw') { $options.task = 'raw'; continue }
    $parts = $arg -split '=', 2
    $flag = $parts[0]
    if ($aliases.ContainsKey($flag)) { $flag = $aliases[$flag] }
    if (!$flag.StartsWith('--')) { Fail "unknown option: $arg" }
    $key = $flag.Substring(2)
    if ($key -cin $switchFlags -and $parts.Count -eq 1) {
        $options[$key] = $true
    } elseif ($key -cin $valueFlags) {
        if ($parts.Count -eq 2) {
            $value = $parts[1]
        } else {
            $i++
            if ($i -ge $args.Count) { Fail "option '$arg' requires a value" }
            $value = [string]$args[$i]
        }
        if ($key -in 'context-file', 'add-dir') {
            $options[$key] += @($value)
        } else {
            $options[$key] = $value
        }
    } else {
        Fail "unknown option: $arg (use --help or quote '--' to forward raw agy flags)"
    }
}

if ($options['check']) {
    "agy available: $(Find-Agy)"
    exit 0
}

$profiles = @{
    discuss = '[Task: Discussion] Provide clear technical analysis, trade-offs, and concrete recommendations. Do not modify workspace files unless explicitly requested.'
    plan = '[Task: Planning] Inspect the codebase and produce a concise, concrete, step-by-step plan. Do not modify workspace files.'
    review = '[Task: Code Review] Review for bugs, regressions, edge cases, security issues, and maintainability. Cite exact file paths and line numbers. Do not modify workspace files.'
    debug = '[Task: Debugging] Investigate the root cause systematically, verify hypotheses against code or test runs, and explain findings clearly.'
    code = '[Task: Implementation] Implement the requested changes cleanly, follow existing conventions, and run relevant verification checks.'
    raw = ''
}
$task = if ($options.ContainsKey('task')) { $options.task } else { 'discuss' }
if ($task -cnotin $profiles.Keys) { Fail "invalid --task '$task'" }
if (!$options['mode']) { $options['mode'] = $env:AGY_DEFAULT_MODE }
if (!$options['mode'] -and $task -ne 'raw') {
    $options['mode'] = if ($task -eq 'plan') { 'plan' } else { 'auto' }
}
$allowed = @{
    mode = 'auto', 'accept-edits', 'plan'
    effort = 'none', 'low', 'medium', 'high', 'xhigh', 'max'
    'output-format' = 'text', 'json', 'stream-json'
    'input-format' = 'text', 'stream-json'
}
foreach ($key in $allowed.Keys) {
    if ($options[$key] -and $options[$key] -cnotin $allowed[$key]) { Fail "invalid --$key '$($options[$key])'" }
}
if ($options['continue'] -and $options['conversation']) { Fail 'cannot combine --continue with --conversation' }
if ($options['server'] -and $options['no-server']) { Fail 'cannot combine --no-server with --server' }
$diffFlags = @('diff', 'staged', 'diff-ref' | Where-Object { $options[$_] })
if ($diffFlags.Count -gt 1) { Fail 'cannot combine --diff, --staged, and --diff-ref' }
$workDir = if ($options['cwd']) { $options['cwd'] } else { '.' }
if (!(Test-Path -LiteralPath $workDir -PathType Container)) { Fail "--cwd directory does not exist: $workDir" }

$stream = $options['input-format'] -eq 'stream-json'
if ($stream) {
    if ($options['output-format'] -and $options['output-format'] -ne 'stream-json') {
        Fail '--input-format stream-json requires --output-format stream-json'
    }
    $options['output-format'] = 'stream-json'
}
$hasPrompt = $options.ContainsKey('prompt')
$file = $options['prompt-file']
if (($hasPrompt -and $file) -or (($hasPrompt -or $file) -and $positional.Count)) {
    Fail 'choose only one of --prompt, --prompt-file, or a positional prompt'
}
$text = $options['prompt']
$pipelineInput = $MyInvocation.ExpectingInput
if ($file -and $file -ne '-') {
    if (!(Test-Path -LiteralPath $file -PathType Leaf)) { Fail "cannot read --prompt-file: $file" }
    $text = (Get-Content -LiteralPath $file -Raw -Encoding UTF8) -replace '[\r\n]+$'
    $hasPrompt = $true
} elseif ($positional.Count) {
    $text = $positional -join ' '
    $hasPrompt = $true
} elseif ($file -eq '-' -or (!$hasPrompt -and !$stream -and ($pipelineInput -or [Console]::IsInputRedirected))) {
    $text = if ($pipelineInput) { @($input) -join "`n" } else { [Console]::In.ReadToEnd() }
    $text = $text -replace '[\r\n]+$'
    $pipelineInput = $false
    $hasPrompt = $true
}
if (!$stream -and [string]::IsNullOrWhiteSpace($text)) { Fail 'no prompt provided (use -p, -f, positional text, or stdin)' }

$agyArgs = @()
if ($hasPrompt) {
    $blocks = @()
    $followup = $options['continue'] -or $options['conversation']
    if ($task -ne 'raw' -and (!$followup -or $options['task'])) { $blocks += $profiles[$task] }
    if ($options['context-file']) {
        $blocks += "Relevant files to inspect:`n- " + ($options['context-file'] -join "`n- ")
    }
    $blocks += $text
    if ($diffFlags.Count) {
        $diff = Get-DiffContext
        if ($diff) { $blocks += $diff }
    }
    $agyArgs += '-p', ($blocks -join "`n`n")
}
foreach ($key in @(
    'mode', 'model', 'effort', 'agent', 'output-format', 'input-format', 'json-schema', 'print-timeout',
    'continue', 'conversation', 'add-dir', 'sandbox', 'dangerously-skip-permissions', 'disable-slash-commands',
    'no-server', 'server', 'settings', 'project', 'new-project', 'remote-agent', 'log-file'
)) {
    if (!$options[$key]) { continue }
    foreach ($value in $options[$key]) {
        $agyArgs += "--$key"
        if ($key -in $valueFlags) { $agyArgs += $value }
    }
}
$agyArgs += $extra

if ($options['dry-run']) {
    $command = '& ' + ((@($agyBin) + $agyArgs | ForEach-Object { Quote-PowerShell $_ }) -join ' ')
    if ($options['cwd']) { $command = "Set-Location -LiteralPath $(Quote-PowerShell $workDir); $command" }
    $command
    exit 0
}

$exe = Find-Agy
if ($PSVersionTable.PSVersion -ge [version]'7.3') {
    $PSNativeCommandArgumentPassing = 'Standard'
} else {
    $agyArgs = @($agyArgs | ForEach-Object { Quote-LegacyArgument $_ })
}
$previousEncoding = [Console]::OutputEncoding
Push-Location -LiteralPath $workDir
try {
    [Console]::OutputEncoding = $OutputEncoding
    if ($stream -and $pipelineInput) {
        $input | & $exe @agyArgs
    } else {
        & $exe @agyArgs
    }
    exit $LASTEXITCODE
} finally {
    Pop-Location
    [Console]::OutputEncoding = $previousEncoding
}
