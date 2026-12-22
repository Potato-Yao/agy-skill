#requires -Version 5.1
# Run with powershell.exe or pwsh -NoProfile -File tests/test-agy-run.ps1.
# Git and Go 1.18+ are needed for the fixtures, not to run the wrapper.
$ErrorActionPreference = 'Stop'
$script = Join-Path $PSScriptRoot '../scripts/agy-run.ps1'
$temp = Join-Path ([IO.Path]::GetTempPath()) ("agy tests " + [guid]::NewGuid())
$repo = Join-Path $temp 'test repo'
$mock = Join-Path $temp 'mock agy.exe'
$originalDir = $PWD.Path
$saved = @{}
foreach ($name in 'AGY_BIN', 'AGY_DEFAULT_MODEL', 'AGY_DEFAULT_MODE', 'AGY_DEFAULT_EFFORT', 'AGY_DEFAULT_TIMEOUT', 'MOCK_READ_STDIN', 'MOCK_EXIT_CODE') {
    $saved[$name] = [Environment]::GetEnvironmentVariable($name)
    [Environment]::SetEnvironmentVariable($name, $null)
}

function Assert($Condition, $Label) {
    if (!$Condition) { throw "FAIL: $Label" }
    "PASS: $Label"
}

function Run-Mock {
    $result = & $script @args
    if ($LASTEXITCODE) { throw "wrapper exited $LASTEXITCODE for $args" }
    $result | ConvertFrom-Json
}

function Assert-Exit {
    $code = $args[0]
    $argv = $args[1..($args.Count - 1)]
    $output = & $script @argv
    Assert ($LASTEXITCODE -eq $code -and !$output) "exit $code and clean stdout: $argv"
}

try {
    New-Item -ItemType Directory -Path $repo -Force | Out-Null
    go build -o $mock (Join-Path $PSScriptRoot 'mock-agy.go')
    if ($LASTEXITCODE) { throw 'failed to build mock agy' }
    $env:AGY_BIN = $mock
    Assert ((& $script --check) -eq "agy available: $mock") 'executable path with spaces'
    Assert ((& $script --help) -match 'Usage: agy-run.ps1') 'help'

    foreach ($pair in 'discuss:Discussion', 'plan:Planning', 'review:Code Review', 'debug:Debugging', 'code:Implementation') {
        $task, $title = $pair.Split(':')
        $mode = if ($task -eq 'plan') { 'plan' } else { 'auto' }
        $a = (Run-Mock "--task=$task" 'test').args
        Assert ($a[1].StartsWith("[Task: $title]") -and $a[2] -eq '--mode' -and $a[3] -eq $mode) "$task framing and mode"
    }
    $a = (Run-Mock 'default task').args
    Assert ($a[1].StartsWith('[Task: Discussion]') -and $a[3] -eq 'auto') 'default discussion profile'
    $result = Run-Mock -c -C $repo 'follow up'
    Assert ($result.cwd -eq $repo -and ($result.args -join '|') -eq '-p|follow up|--mode|auto|--continue') 'distinct -c and -C, no framing on follow-up'
    Assert ($PWD.Path -eq $originalDir) 'caller location restored'
    $a = (Run-Mock --resume id -t code 'do it').args
    Assert ($a[1].StartsWith('[Task: Implementation]') -and $a[-2] -eq '--conversation' -and $a[-1] -eq 'id') 'explicit task on resume'
    $env:AGY_DEFAULT_MODE = 'accept-edits'
    $env:AGY_DEFAULT_EFFORT = 'high'
    $env:AGY_DEFAULT_TIMEOUT = '5m'
    $env:AGY_DEFAULT_MODEL = 'testing'
    $a = (Run-Mock -t plan --effort=max 'plan').args
    Assert (($a -join '|') -like '*|--mode|accept-edits|--model|testing|--effort|max|--print-timeout|5m') 'environment and CLI precedence'
    $env:AGY_DEFAULT_MODE = $env:AGY_DEFAULT_EFFORT = $env:AGY_DEFAULT_TIMEOUT = $env:AGY_DEFAULT_MODEL = $null

    $prompt = '- Literal "quotes", $(), & | '' and C:\trailing slash\'
    $file = Join-Path $temp 'prompt.txt'
    Set-Content -LiteralPath $file -Value $prompt -Encoding UTF8
    $json = '{"name":"two words"}'
    $a = (Run-Mock --raw "--prompt-file=$file" --settings $json --add-dir 'C:\a b\' --add-dir 'D:\' '--' --custom 'a=b').args
    Assert (($a -join '|') -ceq "-p|$prompt|--add-dir|C:\a b\|--add-dir|D:\|--settings|$json|--custom|a=b") 'native quoting, raw prompt, repeated flags and passthrough'
    $unicode = "UTF-8: $([char]0x4e16)$([char]0x754c)"
    $result = $unicode | & $script --raw | ConvertFrom-Json
    Assert ($result.args[1] -ceq $unicode) 'automatic pipeline input and Unicode output'
    $result = 'first', 'second' | & $script --raw -f - | ConvertFrom-Json
    Assert ($result.args[1] -eq "first`nsecond") 'piped prompt preserves newlines'
    $env:MOCK_READ_STDIN = '1'
    $result = $json, $json | & $script --raw --input-format stream-json | ConvertFrom-Json
    Assert (($result.args -join '|') -eq '--output-format|stream-json|--input-format|stream-json' -and ($result.stdin -replace "`r", '') -eq "$json`n$json`n") 'NDJSON forwarded without -p'
    $env:MOCK_READ_STDIN = $null

    git -C $repo init -q
    git -C $repo config core.autocrlf false
    $path = Join-Path $repo 'file.txt'
    [IO.File]::WriteAllText($path, "base`n")
    git -C $repo add file.txt
    git -C $repo -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false commit -qm initial
    [IO.File]::AppendAllText($path, "staged`n")
    git -C $repo add file.txt
    [IO.File]::AppendAllText($path, "unstaged`n")
    $text = (Run-Mock -C $repo --diff --context-file a --context-file b 'review').args[1]
    Assert ($text.Contains("- a`n- b") -and $text.Contains("+staged`n+unstaged")) 'file hints and git diff HEAD'
    $text = (Run-Mock -C $repo --staged 'review').args[1]
    Assert ($text.Contains('+staged') -and !$text.Contains('+unstaged')) 'staged only'
    Assert ((Run-Mock -C $repo --diff-ref HEAD 'review').args[1].Contains('+unstaged')) 'diff by ref'

    Assert-Exit 2 -p ' '
    Assert-Exit 2 -t invalid hi
    Assert-Exit 2 --effort invalid hi
    Assert-Exit 2 -C (Join-Path $temp 'missing') hi
    Assert-Exit 2 -C $temp --diff hi
    Assert-Exit 2 -c -r id hi
    Assert-Exit 2 -p hello world
    Assert-Exit 2 --staged --diff hi
    Assert-Exit 2 --server --no-server hi
    Assert-Exit 2 --input-format stream-json -o text
    Assert-Exit 2 --unknown
    Assert-Exit 2 --model
    $env:MOCK_EXIT_CODE = '42'
    Assert-Exit 42 hi
    $env:AGY_BIN = Join-Path $temp 'missing.exe'
    Assert-Exit 127 --check
    Assert-Exit 127 hi
    $preview = & $script --dry-run -C $repo --raw "it's a test"
    Assert ($preview.Contains('Set-Location') -and $preview.Contains("'it''s a test'")) 'PowerShell dry run without agy'
} finally {
    foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key, $saved[$key]) }
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}
