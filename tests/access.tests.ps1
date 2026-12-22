param([Parameter(Mandatory)][string]$Path)
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2
$path = (Resolve-Path -LiteralPath $Path).Path
$errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$null,[ref]$errors)
if ($errors.Count) { throw ($errors -join [Environment]::NewLine) }
$functions = @($ast.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.FunctionDefinitionAst] })
$groups = $functions | Group-Object Name | Where-Object Count -gt 1
if ($groups) { throw $groups.Name }
foreach($fn in $functions) { . ([scriptblock]::Create($fn.Extent.Text)) }
$cmds = @($ast.FindAll({param($n) $n -is [Management.Automation.Language.CommandAst]},$true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ -and $_ -notin $functions.Name } | Sort-Object -Unique)
foreach ($name in $cmds) { if (-not (Get-Command -Name $name -ErrorAction Ignore)) {throw $name} }
$dir=Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $dir | Out-Null
$CredentialPath=Join-Path $dir 'cred.xml'
$RouterUrlPath=Join-Path $dir 'url.txt'
try {
    $i=0
    foreach($url in 'https://old.example/','https://new.example/','https://new.example/') {
        $i++
        $cred=[pscredential]::new("test$i",(ConvertTo-SecureString 'test-only' -AsPlainText -Force))
        Save-KcmRouterAccess -Credential $cred -BaseUrl $url
        if((Get-Content -LiteralPath $RouterUrlPath -Raw).Trim() -cne $url -or (Import-Clixml $CredentialPath).UserName -cne "test$i") {throw 'Invalid saved pair'}
        if(@(Get-ChildItem -Path $dir).Count -ne 2){throw 'Temporary file not removed'}
    }
    $script:RouterBaseUrl = 'https://different.example/'
    try { New-KeeneticSession; throw 'mismatch should abort' } catch { if ($_.Exception.Message -notmatch 'Адрес роутера изменился') { throw } }
    foreach ($url in 'https://user:test@invalid.example/','https://example.test/login','http://example.test/?q=user') {
        try {Normalize-KeeneticBaseUrl $url; throw 'should abort'} catch { if ($_.Exception.Message -eq 'should abort') { throw } }
    }
    $raw = 'PrivateKey=secret, "header-protection-key":"secret", preshared-key secret, http://192.168.1.1/0123456789abcdef0123456789abcdef.conf'
    if((Protect-KcmLogMessage $raw) -match 'secret|0123456789abcdef'){throw 'Unexpected secret in log'}
    Write-Host "PASS $($functions.Count) unique app functions, commands resolved, access storage, URL validation, log redaction"
}finally{Remove-Item -LiteralPath $dir -Recurse -Force}
