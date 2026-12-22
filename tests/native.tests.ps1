param([Parameter(Mandatory)][string]$Path)
Add-Type -AssemblyName System.Net.Http
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2.0
$errors = $tokens = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Resolve-Path -LiteralPath $Path).Path, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw ($errors -join [Environment]::NewLine) }
foreach ($fn in $ast.EndBlock.Statements) {
    if ($fn -is [Management.Automation.Language.FunctionDefinitionAst]) {
        . ([scriptblock]::Create($fn.Extent.Text))
    }
}
function Write-Log {param([string]$s) Write-Host $s}
function Invoke-KeeneticCliCommand {
    param($Command,$Description)
    if($Command -match '"(http://127\.0\.0\.1:[0-9]+/[a-z0-9]+\.conf)"'){
        $url=$Matches[1]
        $handler=[System.Net.Http.HttpClientHandler]::new()
        $handler.UseProxy=$false
        $client=[System.Net.Http.HttpClient]::new($handler)
        $client.Timeout=[timespan]::FromSeconds(5)
        try {
            $wrong=$client.GetAsync($url+'missing').GetAwaiter().GetResult()
            if([int]$wrong.StatusCode -ne 404){throw 'missing 404'}
            $received=$client.GetStringAsync($url).GetAwaiter().GetResult()
            if($received -cne 'mocked-config'){throw 'content mismatch'}
            Write-Output 'content verified'
        } finally {
            $client.Dispose()
            $handler.Dispose()
        }
    }else{throw 'invalid command'}
}
$state = @{}
Invoke-KeeneticWireGuardNativeImport -InterfaceName Wireguard2 -Config @{RawText='mocked-config';FileName='test.conf'} -Transport @{LocalIp='127.0.0.1';RouterIp='127.0.0.1'} -UpdateState $state
if(-not $state.ParametersMayHaveChanged){throw 'mutation flag wrong'}
Write-Host 'One-shot native import passed'
