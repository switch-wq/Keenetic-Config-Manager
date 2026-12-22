#requires -Version 5.1
param([Parameter(Mandatory)][string]$Path)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2
$Path = (Resolve-Path -LiteralPath $Path).Path
$previous = $env:LOCALAPPDATA
$env:LOCALAPPDATA = Join-Path ([IO.Path]::GetTempPath()) ('kcm-ui-' + [guid]::NewGuid())
try {
    # Run the app's real initialization with an isolated, empty data directory.
    # Stop immediately before entering the modal event loop.
    $app = [IO.File]::ReadAllText($Path)
    $show = '[void]$wpfWindow.ShowDialog()'
    if (-not $app.TrimEnd().EndsWith($show)) { throw 'Cannot locate UI entry point' }
    $probe = $app.Substring(0, $app.LastIndexOf($show)) + @'
if ($autoPollCheck.IsChecked -or $dispatcherTimer.IsEnabled -or $script:RciSession -or $script:StatusWorkerProcess) {
    throw 'Unexpected polling on first launch'
}
if ($wireGuardApplyButton.IsEnabled) { throw 'Apply must be disabled on first launch' }
if ($null -eq $wpfWindow.Icon) { throw 'Missing app icon' }
$wpfWindow.Close()
'@
    $probePath = Join-Path $env:LOCALAPPDATA 'probe.ps1'
    New-Item -ItemType Directory -Path $env:LOCALAPPDATA -Force | Out-Null
    Copy-Item (Join-Path (Split-Path $Path) 'Keenetic-Config-Manager.ico') $env:LOCALAPPDATA
    [IO.File]::WriteAllText($probePath, $probe, [Text.UTF8Encoding]::new($true))
    & $probePath
    Write-Host 'Offline WPF startup passed'
}
finally {
    $tempDir = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $previous
    Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
}
