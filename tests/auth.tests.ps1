#requires -Version 5.1
# Run against the built script, alongside its matching helper. No WPF or saved settings.
param([Parameter(Mandatory)][string]$Path)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2
Add-Type -AssemblyName System.Net.Http
$Path = (Resolve-Path -LiteralPath $Path).Path
$helperPath = Join-Path (Split-Path $Path -Parent) 'kcm-ndw4.exe'
$mockPath = Join-Path $PSScriptRoot 'mock_auth.py'
$python = (Get-Command python,python3 -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
$errorsFound = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$errorsFound)
if ($errorsFound.Count) { throw $errorsFound[0] }
$needed = @(
    'Normalize-KeeneticBaseUrl','Get-PlainTextPassword','Get-LowerHexHash','Get-ResponseHeader',
    'Close-KeeneticSession','Get-NamedPropertyValue','Invoke-KcmNdw4Proof','Invoke-KcmNdw4Exchange',
    'Invoke-KcmNdw4SignIn','New-KeeneticSession','Confirm-KcmKeeneticAccess'
)
foreach ($name in $needed) {
    $node = $ast.Find({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name}, $false)
    if (-not $node) { throw "Missing function $name" }
    # Retain the source file's PSScriptRoot for resolution of kcm-ndw4.exe.
    Set-Item "Function:$name" $node.Body.GetScriptBlock()
}
$HttpTimeoutSeconds = 5
$script:RciSession = $null
$fixture = [pscredential]::new('pcmt-fixture',(ConvertTo-SecureString 'fixture-only' -AsPlainText -Force))

# Known answer shared with ndw4/main_test.go. This also verifies the embedded SHA-256 check.
$answer = Invoke-KcmNdw4Proof @{
    password='fixture-only'; salt='MDEyMzQ1Njc4OWFiY2RlZg=='; iterations=2; memoryKiB=8
    authMessage='login1=pcmt-fixture,nonce1=AAECAwQFBgcICQoLDA0ODw==;iter2=2,memcost2=8,nonce2=AAECAwQFBgcICQoLDA0ODw==EBESExQVFhcYGRobHB0eHw==,salt2=MDEyMzQ1Njc4OWFiY2RlZg==;login3=pcmt-fixture,nonce3=AAECAwQFBgcICQoLDA0ODw==EBESExQVFhcYGRobHB0eHw=='
}
if ($answer.proof -cne 'juYWHrlfIKrFaKOWLM98ePdQntzWrjdEbp/+HHwXxtoJAyBu3/rZpU+95v4A0B5A4Y1G+0joFUShiDv7ecigYw==' -or
    $answer.serverSignature -cne 'pUQ+rJvVPb6KcQfW0sFWO2doxLx3BYUmgCjjFJtoFRZP1Wj1hjvvZMc5D0pbaoUzXbHP3XQfMLKdZt2SJAYyJQ==' -or
    $answer.signatureProof -cne 'ZmbSUS9ozTMXhXVVUghc786EJ7S7amtbQ+jp50JppdWVF/6+PHZnUeRKHHY9GuQJ0FpQsLVHrUAslVIdhI7/5g==') {
    throw 'NDW4 known answer mismatch'
}
Write-Host 'PASS NDW4 helper'

function Test-SignIn([string]$Case, [string]$Method, [string]$Failure) {
    $info = [Diagnostics.ProcessStartInfo]::new($python, ('-I -u "{0}" {1} "{2}"' -f $mockPath,$Case,$helperPath))
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $server = [Diagnostics.Process]::Start($info)
    try {
        $stderr = $server.StandardError.ReadToEndAsync()
        $line = $server.StandardOutput.ReadLineAsync()
        if (-not $line.Wait(10000) -or $line.Result -notmatch '^[0-9]{1,5}$') { throw "Mock failed to start for $Case" }
        $uri = 'http://127.0.0.1:{0}/' -f $line.Result
        $message = ''
        try {
            $script:RciSession = New-KeeneticSession -Credential $fixture -BaseUrl $uri
            Confirm-KcmKeeneticAccess -Client $script:RciSession.Client
        }
        catch { $message = $_.Exception.Message }
        if (-not $server.WaitForExit(2000)) { throw "Incomplete $Case exchange. $message" }
        if ($server.ExitCode -ne 0) { throw "Invalid $Case exchange. $($stderr.Result)" }
        if ($message -match 'DO_NOT_LEAK|fixture-only') { throw "Sensitive data in $Case diagnostic" }
        if ($Failure) {
            if (-not $message -or $message -notmatch $Failure) { throw "Expected $Failure for $Case. Got '$message'" }
        }
        elseif ($message -or ($Method -and $script:RciSession.Method -ne $Method)) {
            throw "Expected success for $Case. Got '$message'"
        }
        Write-Host "PASS $Case"
    }
    finally {
        Close-KeeneticSession
        if (-not $server.HasExited) { $server.Kill() }
        $server.Dispose()
    }
}

Test-SignIn ndw4 -Method NDW4
Test-SignIn legacy -Method NDW2
Test-SignIn rci
Test-SignIn legacy-denied -Failure 'NDW2.*401'
Test-SignIn no-challenge -Failure 'X-NDM'
Test-SignIn redirect -Failure '302'
Test-SignIn bad-endpoint -Failure 'NDW4'
Test-SignIn ndw-redirect -Failure '307'
Test-SignIn bad-header -Failure 'NDW4'
Test-SignIn bad-nonce -Failure 'NDW4'
Test-SignIn bad-cost -Failure 'NDW4'
Test-SignIn wrong-signature -Failure 'NDW4'
Test-SignIn ndw-denied -Failure '403'
Test-SignIn session-denied -Failure '401'
Test-SignIn html -Failure 'RCI'
Test-SignIn rci-empty -Failure 'RCI'
Test-SignIn rci-denied -Failure '403'
Test-SignIn rci-redirect -Failure '307'
