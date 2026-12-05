#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Server,
    [Parameter(Mandatory)][string]$Model,
    [string]$BackendLib,
    [string]$Device = 'CUDA0',
    [ValidateRange(1,65535)][int]$Port = 18081,
    [string]$Root = (Join-Path $env:LOCALAPPDATA 'PAYSE-Qwen'),
    [string]$DesktopDirectory = [Environment]::GetFolderPath('DesktopDirectory'),
    [string]$Python = 'python'
)
$ErrorActionPreference = 'Stop'
$Root = [IO.Path]::GetFullPath($Root)
if ($Root -eq [IO.Path]::GetPathRoot($Root) -or $Root -eq [Environment]::GetFolderPath('UserProfile')) {
    throw 'Choose a dedicated private installation directory.'
}
for ($dir = [IO.DirectoryInfo]::new($Root); $null -ne $dir; $dir = $dir.Parent) {
    if ((Test-Path -LiteralPath (Join-Path $dir.FullName '.git')) -or
        ($dir.Exists -and ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
        throw 'The installation must be outside Git and directory links.'
    }
}
foreach ($file in @($Server, $Model) + @($BackendLib | Where-Object { $_ })) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw 'Check the engine, model and backend file paths.' }
}
if (-not (Test-Path -LiteralPath $DesktopDirectory -PathType Container)) { throw 'Desktop directory not found.' }
if (-not (Test-Path -LiteralPath $Root)) {
    $null = [IO.Directory]::CreateDirectory($Root)
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    & icacls.exe $Root '/inheritance:r' '/grant:r' ("*{0}:(OI)(CI)F" -f $sid) | Out-Null
    if ($LASTEXITCODE) { throw 'Could not protect the private installation directory.' }
}
$operator = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$allowed = @($operator, 'S-1-5-18', 'S-1-5-32-544')
$directory = [IO.DirectoryInfo]::new($Root)
if ($PSVersionTable.PSEdition -eq 'Desktop') {
    $acl = $directory.GetAccessControl()
} else {
    $acl = [IO.FileSystemAclExtensions]::GetAccessControl($directory)
}
foreach ($entry in $acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
    if ($entry.AccessControlType -eq 'Allow' -and $entry.IdentityReference.Value -notin $allowed) {
        throw 'Use a private directory accessible only to the operator, SYSTEM or Administrators.'
    }
}

$launcher = Join-Path $Root 'qwen.cmd'
$actions = [ordered]@{'PAYSE AI 시작' = 'start-window'; 'PAYSE AI 종료' = 'stop-window'; 'PAYSE AI 상태' = 'monitor'}
if (-not ('Payse.QwenShortcut' -as [type])) {
    Add-Type -Path (Join-Path $PSScriptRoot 'QwenShortcut.cs')
}
function Assert-ShortcutOwner([string]$Path, [string]$Action) {
    if ([IO.File]::Exists($Path)) {
        $actual = [Payse.QwenShortcut]::Read($Path)
        $target = [Environment]::ExpandEnvironmentVariables($actual[0])
        if ($target -ne $launcher -or $actual[1] -ne $Action) {
            throw "Another shortcut already uses $Path."
        }
    }
}
foreach ($name in $actions.Keys) {
    $path = Join-Path $DesktopDirectory ($name + '.lnk')
    Assert-ShortcutOwner $path $actions[$name]
}
if ((Test-Path -LiteralPath $launcher) -and
    -not (Select-String -LiteralPath $launcher -Pattern 'qwen_server.py|qwen_control.py' -Quiet)) {
    throw 'The existing qwen.cmd is not a PAYSE launcher.'
}

$venv = Join-Path $Root '.control-venv'
$localPython = Join-Path $venv 'Scripts\python.exe'
if (-not (Test-Path -LiteralPath $localPython -PathType Leaf)) {
    & $Python -c 'import sys; sys.exit(sys.version_info < (3, 11))'
    if ($LASTEXITCODE) { throw 'Python 3.11+ is required.' }
    & $Python -m venv $venv
    if ($LASTEXITCODE) { throw 'Could not create the private Python environment.' }
}
$api = Join-Path $PSScriptRoot '..\..\api'
$pin = @(Get-Content -LiteralPath (Join-Path $api 'deploy\requirements.txt') | Where-Object { $_ -match '^psutil==[\d.]+$' })
if ($pin.Count -ne 1) { throw 'Cannot find the pinned process library.' }
& $localPython -c 'import importlib.util, sys; from importlib.metadata import version; name, expected = sys.argv[1:]; sys.exit(not importlib.util.find_spec(name) or version(name) != expected)' 'psutil' $pin[0].Substring(8) 2>$null
if ($LASTEXITCODE) {
    & $localPython -m pip --disable-pip-version-check install --only-binary=:all: $pin[0]
    if ($LASTEXITCODE) { throw 'Could not install the pinned process library.' }
}

function Publish-File([string]$Pending, [string]$Target) {
    if ([IO.File]::Exists($Target)) {
        [IO.File]::Replace($Pending, $Target, [Management.Automation.Language.NullString]::Value)
    } else {
        [IO.File]::Move($Pending, $Target)
    }
}
$source = Join-Path $PSScriptRoot 'qwen_control.py'
$keyFile = Join-Path $Root 'bearer.key'
$options = @('-B', '-X', 'utf8', $source, '--home', $Root, 'configure', '--server', $Server,
             '--model', $Model, '--key-file', $keyFile, '--port', $Port, '--device', $Device)
if ($BackendLib) { $options += @('--backend-lib', $BackendLib) }
& $localPython @options
if ($LASTEXITCODE) { throw 'Could not configure this installation.' }
foreach ($item in @($source, (Join-Path $PSScriptRoot 'qwen_server.py'), (Join-Path $api 'tools\server_runtime.py'))) {
    $target = Join-Path $Root ([IO.Path]::GetFileName($item))
    $pending = $target + '.' + [Guid]::NewGuid().ToString('N') + '.tmp'
    [IO.File]::Copy($item, $pending)
    Publish-File $pending $target
}

$batch = @'
@echo off
setlocal
chcp 65001 >nul
set "PY=%~dp0.control-venv\Scripts\python.exe"
set "CTL=%~dp0qwen_control.py"
if /i "%~1"=="start-window" goto startwindow
if /i "%~1"=="stop-window" goto stopwindow
if /i "%~1"=="monitor" goto monitor
if /i "%~1"=="start" goto cli
if /i "%~1"=="stop" goto cli
if /i "%~1"=="status" goto cli
echo Usage: qwen.cmd start ^| stop ^| status [--json] ^| monitor
exit /b 2
:cli
"%PY%" -B -X utf8 "%CTL%" %*
exit /b %errorlevel%
:startwindow
title PAYSE AI Start
"%PY%" -B -X utf8 "%CTL%" start
if errorlevel 1 goto failed
:monitor
title PAYSE AI Status
"%PY%" -B -X utf8 "%CTL%" status --watch
exit /b %errorlevel%
:stopwindow
title PAYSE AI Stop
"%PY%" -B -X utf8 "%CTL%" stop
if errorlevel 1 goto failed
timeout /t 3 /nobreak >nul
exit /b 0
:failed
pause
exit /b 1
'@
$pending = $launcher + '.' + [Guid]::NewGuid().ToString('N') + '.tmp'
[IO.File]::WriteAllText($pending, ($batch -replace '\r?\n', [Environment]::NewLine), [Text.Encoding]::ASCII)
Publish-File $pending $launcher
foreach ($name in $actions.Keys) {
    $path = Join-Path $DesktopDirectory ($name + '.lnk')
    $pending = Join-Path $DesktopDirectory ('.payse-' + [Guid]::NewGuid().ToString('N') + '.lnk')
    try {
        [Payse.QwenShortcut]::Write($pending, $launcher, $actions[$name], $name)
        Assert-ShortcutOwner $path $actions[$name]
        Publish-File $pending $path
    } finally {
        [IO.File]::Delete($pending)
    }
}
Write-Output "PAYSE AI 시작 · 종료 · 상태 바로가기를 설치했습니다."
