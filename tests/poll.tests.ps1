# Offline UI/worker tests. Load only the functions under test, never the application.
param([Parameter(Mandatory)][string]$Path)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$errors = $null
$tokens = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Resolve-Path -LiteralPath $Path).ProviderPath, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw ($errors -join [Environment]::NewLine) }
$underTest = @(
    'Get-WireGuardInterfaceNames', 'Get-WireGuardRouteLines', 'Get-WireGuardCurrentRouteCount',
    'Set-KcmWireGuardList', 'Initialize-WireGuardInterfacesQuiet', 'Refresh-WireGuardInterfaces',
    'Invoke-KcmUiOperation', 'Invoke-KcmStatusWorker', 'Start-KcmStatusWorker'
)
foreach ($node in $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst]}, $false)) {
    if ($node.Name -in $underTest) { . ([scriptblock]::Create($node.Extent.Text)) }
}
function Assert-True([bool]$Condition, [string]$Message) { if (-not $Condition) { throw $Message } }
function Write-Log {}
function Update-WireGuardUiState {}
function Close-KeeneticSession {}
function Stop-KcmStatusWorker { $script:stops++ }
function Start-Process { $script:starts++ }
function Invoke-KeeneticTextGet($Path) {
    $script:reads++
    if ($script:failure) { throw $script:failure }
    return $script:config
}
function Get-WireGuardInterfaceConfig($InterfaceName) {
    $script:probes++
    if ($InterfaceName -eq 'Wireguard2') { return @{wireguard=@{}} }
    throw 'HTTP 404'
}
function Update-WireGuardRuntimeStatusLabel {
    $script:count = Get-WireGuardCurrentRouteCount -InterfaceName $wireGuardInterfaceCombo.SelectedItem
}

$temp = Join-Path ([IO.Path]::GetTempPath()) ('kcm-poll-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($temp)
try {
    $CredentialPath = Join-Path $temp 'credential'
    [IO.File]::WriteAllText($CredentialPath, 'dummy')
    $WireGuardInterfaceCachePath = Join-Path $temp 'cache.json'
    $WireGuardInterfaceCandidates = 0..19 | ForEach-Object { 'Wireguard{0}' -f $_ }
    $WireGuardRouteCountCacheSeconds = 60
    $script:WireGuardRouteCountCache = @{}
    $script:WireGuardRouteCountCacheAt = @{}
    $script:RouterBaseUrl = 'https://test.invalid/'
    $script:KcmUiOperationActive = $script:Busy = $script:RouteManagerActive = $StatusWorker = $false
    $script:StatusWorkerRetryAt = [datetime]::MinValue
    $wireGuardInterfaceCombo = [pscustomobject]@{ Items=[Collections.ArrayList]::new(); SelectedIndex = -1 }
    $wireGuardInterfaceCombo | Add-Member ScriptProperty SelectedItem {
        if ($this.SelectedIndex -ge 0 -and $this.SelectedIndex -lt $this.Items.Count) { $this.Items[$this.SelectedIndex] }
    }
    $wireGuardStatusLabel = [pscustomobject]@{ Text=''; ForeColor='' }
    $autoPollCheck = [pscustomobject]@{ IsChecked=$false }
    $script:reads = $script:probes = $script:starts = $script:stops = $script:count = 0
    $script:failure = ''
    $script:config = @'
interface Wireguard10
    description placeholder
interface Wireguard1
interface Wireguard10
interface Wireguard10Bad
interface Ethernet0
ip route 192.0.2.0 255.255.255.0 Wireguard10
ip route 203.0.113.0 255.255.255.0 Wireguard1
'@
    Initialize-WireGuardInterfacesQuiet
    Assert-True ($script:reads -eq 0 -and $wireGuardInterfaceCombo.Items.Count -eq 0) 'First launch must stay offline'
    Set-KcmWireGuardList -Names @('Wireguard10')
    Refresh-WireGuardInterfaces
    Assert-True (($wireGuardInterfaceCombo.Items -join ',') -eq 'Wireguard1,Wireguard10') 'Expected canonical ordered interface IDs'
    Assert-True ($wireGuardInterfaceCombo.SelectedItem -eq 'Wireguard10') 'Selection was lost'
    Assert-True ($script:reads -eq 1 -and $script:probes -eq 0 -and $script:count -eq 1) 'Expected one snapshot for discovery and route count'
    Assert-True ([IO.File]::ReadAllText($WireGuardInterfaceCachePath) -notmatch 'placeholder|192\.0\.2') 'Cache contains raw config'
    Set-KcmWireGuardList -Names @()
    $script:RouterBaseUrl = 'https://other.invalid/'
    Initialize-WireGuardInterfacesQuiet
    Assert-True ($wireGuardInterfaceCombo.Items.Count -eq 0) 'Cross-router cache reuse'
    $script:RouterBaseUrl = 'https://test.invalid/'
    Initialize-WireGuardInterfacesQuiet
    Start-KcmStatusWorker
    Assert-True ($wireGuardInterfaceCombo.Items.Count -eq 2 -and $script:reads -eq 1 -and $script:starts -eq 0) 'Cache startup contacted router'
    $script:config = 'interface Home'
    Assert-True (@(Get-WireGuardInterfaceNames).Count -eq 0 -and $script:probes -eq 0) 'Empty list should not trigger scan'
    $script:failure = 'HTTP 401'
    try { Get-WireGuardInterfaceNames; throw 'Missing login error' } catch { if ($_.Exception.Message -ne 'HTTP 401') { throw } }
    Assert-True ($script:probes -eq 0) 'Authentication error triggered interface scan'
    $script:failure = 'HTTP 404'
    Assert-True ((Get-WireGuardInterfaceNames) -eq 'Wireguard2') 'Legacy discovery failed'

    $autoPollCheck.IsChecked = $true
    Invoke-KcmUiOperation {
        Start-KcmStatusWorker
        Invoke-KcmUiOperation { throw 'Nested operation ran' }
    }
    Assert-True ($script:stops -eq 1 -and $script:starts -eq 0 -and -not $script:KcmUiOperationActive) 'Foreground/background exclusion failed'

    # Stop after three worker iterations without sleeping or touching a real router.
    function Get-Process { if (++$script:loops -le 3) { return @{Id=1} } }
    function Start-Sleep { $script:delay = $pollBackoffSeconds }
    function Get-WireGuardRuntimeStatus { $script:polls++; throw 'offline' }
    $StatusWorkerPollSeconds = 5
    $StatusWorkerRouteRefreshSeconds = 60
    $StatusWorkerRequestPath = Join-Path $temp 'request.json'
    $StatusWorkerResultPath = Join-Path $temp 'result.json'
    [IO.File]::WriteAllText($StatusWorkerRequestPath, '{"Interface":"Wireguard1","RequestedAt":"1","ForceRoutes":true}')
    $script:loops = $script:polls = $script:delay = 0
    Invoke-KcmStatusWorker -ParentProcessId 1
    Assert-True ($script:polls -eq 1 -and $script:delay -eq 10) 'Worker did not back off after failure'
    Write-Output 'Offline interface discovery, cache, worker exclusion and retry checks passed.'
}
finally { Remove-Item -LiteralPath $temp -Recurse -Force }
