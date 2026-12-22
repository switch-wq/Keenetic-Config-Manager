#requires -Version 5.1
param([Parameter(Mandatory)][string]$Path)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

# Load function definitions only. Do not start the application or contact a router.
$errors = $tokens = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Resolve-Path -LiteralPath $Path).Path, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw ($errors -join [Environment]::NewLine) }
foreach ($fn in $ast.EndBlock.Statements) {
    if ($fn -is [Management.Automation.Language.FunctionDefinitionAst]) {
        . ([scriptblock]::Create($fn.Extent.Text))
    }
}

function Assert-Case([bool]$Pass, [string]$Case) {
    if (-not $Pass) { throw "Failed: $Case" }
    $script:passed++
}
function Assert-Rejected([scriptblock]$Action, [string]$Case) {
    $rejected = $false
    try { & $Action | Out-Null } catch { $rejected = $true }
    Assert-Case $rejected $Case
}
$script:passed = 0

$nodes = @(@{address='10.23.45.67';mask='255.255.255.0'}, @{block='10.23.45.1/24'}, '::/0')
$networks = @(Get-WireGuardAddressTokens $nodes -Network)
Assert-Case ($networks.Count -eq 2 -and $networks -contains '::/0' -and $networks -contains '10.23.45.0/24') 'canonical AllowedIPs'
$nodes = @(@{auto=@{}}, @{auto=$false}, [pscustomobject]@{auto=@{no=$true}}, @{address='fd00::42'})
Assert-Case ((@(Get-WireGuardAddressTokens $nodes -IPv6Interface) -join ',') -eq 'fd00::42/128') 'skip IPv6 auto directives'
Assert-Rejected { Get-WireGuardAddressTokens @{auto=@{}} -Network } 'auto does not stand for AllowedIPs'
Assert-Rejected { Get-WireGuardAddressTokens @{block='10.0.0.0/16';mask=24} } 'conflicting masks'
Assert-Rejected { Get-WireGuardAddressTokens @{address='10.0.0.1';mask='255.255.0.255'} } 'non-contiguous mask'
Assert-Rejected { Get-WireGuardAddressTokens @{address='10.0.0.1/32';no=$true} } 'address removal directive'
Assert-Rejected { Get-WireGuardAddressTokens @{address=@('10.0.0.1/32')} } 'nested array is not an address'
Assert-Case ($null -eq (Get-WireGuardConfiguredListenPort @{wireguard=@{}})) 'automatic port'
Assert-Case ((Get-WireGuardConfiguredListenPort @{wireguard=@{'listen-port'=0}}) -eq 0) 'explicit zero'
Assert-Case ((Get-WireGuardConfiguredListenPort @{wireguard=@{'listen-port'=@{port='51820'}}}) -eq 51820) 'structured port'
Assert-Rejected { Get-WireGuardConfiguredListenPort @{wireguard=@{'listen-port'=$null}} } 'invalid null port'
Assert-Rejected { Get-WireGuardConfiguredListenPort @{wireguard=@{'listen-port'=65536}} } 'port out of bounds'
Assert-Rejected { Get-WireGuardConfiguredListenPort @{wireguard=@{'listen-port'=@{no=$true;port=123}}} } 'port removal directive'
Assert-Case (Test-WireGuardConfiguredUp @{up=@{}}) 'up flag'
Assert-Case (-not (Test-WireGuardConfiguredUp @{up=@{no=$true}})) 'negated up'
Assert-Rejected { Test-WireGuardConfiguredUp @{up=$true;down=$true} } 'conflicting state'
function Get-WireGuardShowInterface {
    param($InterfaceName)
    return @{id='Wireguard2';type='Wireguard';summary=@{layer=@{conf='disabled'}}}
}
Assert-Case (-not (Test-WireGuardConfiguredUp @{} 'Wireguard2')) 'configured state fallback'
Assert-Rejected { Test-WireGuardConfiguredUp @{} 'Wireguard3' } 'wrong interface in fallback'

$script:RouterBaseUrl = 'https://router.invalid/'
Assert-Case ($null -eq (Get-WireGuardImportTransport)) 'no HTTP listener for HTTPS'
$script:RouterBaseUrl = 'http://192.0.2.3/'
Assert-Rejected { Get-WireGuardImportTransport } 'no public plaintext transfer'
$script:RouterBaseUrl = 'https://router.invalid/'
Assert-Case (Test-KcmPrivateIpv4 '172.31.255.3') 'private IPv4'
Assert-Case (-not (Test-KcmPrivateIpv4 '172.32.0.1')) 'outside private network'

$private = [Convert]::ToBase64String([byte[]](1..32))
$public = 'B6N8vBQgk8i3VdwbEOhstCY3StFqqFPtC9/AsrhtHHw='
$peer = [Convert]::ToBase64String([byte[]](32..1))
Assert-Case ((Get-WireGuardPublicKey $private) -ceq $public) 'public key for fixture'
$sample = @"
[Interface]
PrivateKey = $private
Address = 10.0.0.1/24, fd00::1/128
DNS = 192.0.2.3
[Peer]
PublicKey = $peer
AllowedIPs = 0.0.0.0/0, ::/0
Endpoint = router.invalid:1234
"@
$config = Read-WireGuardConfigText $sample
Assert-Rejected { Read-WireGuardConfigText ($sample + [Environment]::NewLine + '[Peer]') } 'duplicate peer'
Assert-Rejected { Read-WireGuardConfigText ($sample.Replace('0.0.0.0/0','0.0.0.0/33')) } 'bad AllowedIPs'
$script:live = @{
    up=$true; ip=@{address=@{address='10.0.0.1'; mask='255.255.255.0'}; mtu=1420}
    ipv6=@{address=@(@{auto=@{}},@{address='fd00::1';'prefix-length'=128})}
    wireguard=@{
        'listen-port'=@{port=51820}; 'public-key'=$public
        peer=@(@{'public-key'=$peer; 'allow-ips'=@(@{block='0.0.0.0/0'},'::/0');endpoint=@{address='router.invalid:1234'}})
    }
}
function Get-WireGuardInterfaceConfig { param($InterfaceName) return $script:live }
$target = Complete-WireGuardSnapshot $config $script:live
Assert-Case ($target.Interface.MTU -eq '1420' -and $target.Interface.ListenPort -eq '51820') 'inherit MTU and port'
Assert-Case (-not $target.Interface.ContainsKey('DNS')) 'leave DNS alone'
$check = Test-WireGuardConfigMatchesRouter 'Wireguard2' $target
Assert-Case $check.Match "parameter read-back ($($check.Reason))"
$script:live.wireguard.'listen-port'.port++
Assert-Case (-not (Test-WireGuardConfigMatchesRouter 'Wireguard2' $target).Match) 'changed port'
$script:live.wireguard.'listen-port'.port--
$script:live.wireguard.'public-key' = $peer
Assert-Case (-not (Test-WireGuardConfigMatchesRouter 'Wireguard2' $target).Match) 'changed local key'
$script:live.wireguard.'public-key' = $public

# Exercise the structured RCI path without sending any requests.
& {
    $awg = @"
Jc = 3
Jmin = 10
Jmax = 52
S1 = 35
S2 = 40
S3 = 24
S4 = 32
H1 = 100-110
H2 = 200-210
H3 = 300-310
H4 = 400-410
"@
    $awg3 = @"
$awg
HeaderProtectionKey = $private
ContentPaddingAddition = 1-9
RekeyAfterTime = 120
RekeyTimeout = 3-4
RejectAfterTime = 240
KeepaliveTimeout = 15
MaxHandshakeAttempts = 2
RandomTrailers = on
DisableCookies = off
"@
    function Write-Log {}
    function Invoke-KeeneticRciChecked {
        param($Method,$Path,$Body,$Description)
        if ($Method -ne 'POST' -or $Path -ne 'rci/') { throw 'Unexpected RCI method' }
        $script:asc = $Body.interface.Wireguard2.wireguard.asc
    }
    function Get-WireGuardAscLive { return $script:asc }
    $warn = New-Object Collections.ArrayList
    $a3=Read-WireGuardConfigText ($sample.Replace('[Peer]', $awg3 + [Environment]::NewLine + '[Peer]'))
    Set-WireGuardAscFromConfig Wireguard2 $a3 $warn
    Assert-Case ($script:asc.Count -eq 31 -and $script:asc['content-padding-addition-end'] -eq 9 -and
        $script:asc['header-protection-key'] -ceq $private -and $script:asc['random-trailers'] -eq 1) 'AWG 3.x structured write'
    Assert-Case (Test-WireGuardConfigMatchesRouter 'Wireguard2' $a3).Match 'AWG 3.x read-back'
    $script:asc['header-protection-key']=$peer
    $mismatch=Test-WireGuardConfigMatchesRouter 'Wireguard2' $a3
    Assert-Case (-not $mismatch.Match -and -not $mismatch.Reason.Contains($private) -and
        -not $mismatch.Reason.Contains($peer)) 'AWG mismatch excludes keys'
    $a2=Read-WireGuardConfigText ($sample.Replace('[Peer]', $awg + [Environment]::NewLine + '[Peer]'))
    Set-WireGuardAscFromConfig Wireguard2 $a2 $warn
    Assert-Case ($script:asc.Count -eq 16 -and (Test-WireGuardConfigMatchesRouter 'Wireguard2' $a2).Match) 'AWG 2.0 downgrade'
    $script:asc['rekey-timeout-start']=3
    Assert-Case (-not (Test-WireGuardConfigMatchesRouter 'Wireguard2' $a2).Match) 'stale AWG 3.x settings'
}

$script:routes = @"
# $('x' * 240)
ip route 10.0.0.0 255.255.255.0 Wireguard2
ip route disable
ip route 10.1.0.0 255.255.255.0 Wireguard3
"@
$swapped = $script:routes.Replace('Wireguard2','Wireguard4').Replace('Wireguard3','Wireguard2').Replace('Wireguard4','Wireguard3')
$original = @(Get-WireGuardAllRouteLines $script:routes)
Assert-Case (($original -join '|') -cne (@(Get-WireGuardAllRouteLines $swapped) -join '|')) 'disabled route identity'

$script:folder = Join-Path ([IO.Path]::GetTempPath()) ('kcm-test-'+[guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($script:folder) | Out-Null
try {
    $probe = Join-Path $script:folder 'startup-config.txt'
    [IO.File]::WriteAllText($probe,'legacy')
    Assert-Case ((Read-KcmProtectedText -Path $probe) -ceq 'legacy') 'legacy backup'
    if ($env:OS -eq 'Windows_NT') {
        Write-KcmProtectedText -Path $probe -Text $script:routes
        Assert-Case (-not [IO.File]::ReadAllText($probe).Contains('Wireguard2')) 'encrypted backup'
        Assert-Case ((Read-KcmProtectedText -Path $probe) -ceq $script:routes) 'DPAPI round trip'
    }
    function Write-KcmProtectedText { param($Path,$Text) }
    function Get-WireGuardBaselineConfig { return $script:baseline }
    function Save-WireGuardSafetyBackup {
        return [pscustomobject]@{Folder=$script:folder;AllRoutesBefore=$original}
    }
    function Save-WireGuardBaselineConfig {}
    function Mark-WireGuardSafetyBackupSuccess {}
    function Write-Log {}
    function Invoke-KeeneticRci { throw 'Unexpected RCI call' }
    function Invoke-KeeneticRciChecked {
        param($Method,$Path,$Body,$Description)
        if ($Body.ContainsKey('up')) { $script:live.up=$true }
        elseif ($Body.ContainsKey('down')) { $script:live.up=$false }
        else { throw "Unexpected RCI write: $Description" }
    }
    function Invoke-KeeneticCliCommand {
        param($Command,$Description)
        if ($Command -eq 'system configuration save') { $script:saved++ }
    }
    function Stage-WireGuardPeerWithoutAllowedIps {}
    function Invoke-KeeneticTextGet { return $script:running }
    $script:running=$script:routes
    $script:baseline=$null
    $script:saved=0
    foreach ($on in @($true,$false)) {
        $script:live.up=$on
        $result=Apply-WireGuardConfigSafely 'Wireguard2' $config
        Assert-Case ($script:live.up -eq $on -and $result.RouteCount -eq 1) "preserve initial state $on"
    }
    Assert-Case ($script:saved -eq 2) 'one save per successful update'
    $script:live.up=$true
    $script:running=$swapped
    Assert-Rejected { Apply-WireGuardConfigSafely 'Wireguard2' $config } 'routes changed'
    Assert-Case ($script:saved -eq 2 -and -not $script:live.up) 'no save and no re-enable with changed routes'
    $script:running=$script:routes
    $script:live.up=$true
    $script:baseline=$config
    $bad=Read-WireGuardConfigText ($sample.Replace('10.0.0.1/24','10.0.0.2/24'))
    Assert-Rejected { Apply-WireGuardConfigSafely 'Wireguard2' $bad } 'mismatched read-back'
    Assert-Case ($script:saved -eq 3 -and $script:live.up) 'verified rollback restores original state'
}
finally { [IO.Directory]::Delete($script:folder,$true) }
Write-Output "WireGuard tests passed ($script:passed)"
