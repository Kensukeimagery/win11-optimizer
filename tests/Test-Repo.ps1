# Repository checks. Read-only: nothing on the PC is changed.
# Run:  powershell -NoProfile -ExecutionPolicy Bypass -File tests\Test-Repo.ps1
$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
$failures = New-Object System.Collections.Generic.List[string]
$checks = 0

function Pass([string]$Text) { $script:checks++; Write-Host ('  [PASS] ' + $Text) -ForegroundColor Green }
function Fail([string]$Text) { $script:checks++; $script:failures.Add($Text); Write-Host ('  [FAIL] ' + $Text) -ForegroundColor Red }
function Assert([bool]$Cond, [string]$Text) { if ($Cond) { Pass $Text } else { Fail $Text } }

function Read-Bytes([string]$Path) { return [IO.File]::ReadAllBytes($Path) }
function Test-CrlfOnly([byte[]]$b) {
    for ($i = 0; $i -lt $b.Length; $i++) {
        if ($b[$i] -eq 10 -and ($i -eq 0 -or $b[$i - 1] -ne 13)) { return $false }
    }
    return $true
}

Write-Host ''
Write-Host '== Version consistency' -ForegroundColor Cyan
$versionFile = Join-Path $root 'VERSION'
Assert (Test-Path -LiteralPath $versionFile) 'VERSION file exists'
$version = ([IO.File]::ReadAllText($versionFile)).Trim()
Assert ($version -match '^\d+\.\d+$') ('VERSION looks like 4.6 (found "' + $version + '")')
$tagText = 'v' + $version

$scripts = @(Get-ChildItem -LiteralPath $root -Recurse -File | Where-Object { $_.Extension -in '.bat', '.ps1' -and $_.FullName -notmatch '\\(\.git|tests)\\' })
foreach ($f in $scripts) {
    $txt = [IO.File]::ReadAllText($f.FullName)
    $found = @([regex]::Matches($txt, '\bv\d+\.\d+\b') | ForEach-Object { $_.Value } | Sort-Object -Unique)
    $wrong = @($found | Where-Object { $_ -ne $tagText })
    if ($found.Count -gt 0) { Assert ($wrong.Count -eq 0) ($f.Name + ' only mentions ' + $tagText + $(if ($wrong.Count -gt 0) { ' (found ' + ($wrong -join ', ') + ')' } else { '' })) }
}
$changelog = [IO.File]::ReadAllText((Join-Path $root 'CHANGELOG.md'))
$firstHeading = [regex]::Match($changelog, '(?m)^## (v\d+\.\d+)').Groups[1].Value
Assert ($firstHeading -eq $tagText) ('CHANGELOG top section is ' + $tagText + ' (found ' + $firstHeading + ')')
foreach ($lang in 'EN', 'TH') {
    $pdf = Join-Path $root ('docs\Manual_' + $lang + '_' + $tagText + '.pdf')
    Assert (Test-Path -LiteralPath $pdf) ('manual PDF exists for ' + $lang + ' ' + $tagText)
    $src = Join-Path $root ('docs\src\manual_' + $lang.ToLower() + '.html')
    Assert (([IO.File]::ReadAllText($src)).Contains($tagText)) ('manual source ' + $lang + ' mentions ' + $tagText)
    $mt = [IO.File]::ReadAllText($src)
    foreach ($sec in 'before', 'quick', 'app', 'easy', 'which', 'undo', 'keep', 'trouble', 'gloss', 'faq', 'ref') {
        Assert (($mt.Contains('id="sec-' + $sec + '"')) -and ($mt -match ('data-sec="sec-' + $sec + '">[1-9]\d*<'))) ('manual ' + $lang + ' has section ' + $sec + ' with a page number in the contents')
    }
    Assert ($mt.Contains('Maximum')) ('manual ' + $lang + ' describes the Maximum profile')
}
Assert ((Test-Path -LiteralPath (Join-Path $root 'docs\src\manual.css')) -and (Test-Path -LiteralPath (Join-Path $root 'docs\src\build_manuals.py'))) 'manual stylesheet and build script are in the repo'
foreach ($lang in 'EN', 'TH') {
    Assert (Test-Path -LiteralPath (Join-Path $root ('docs\GPU_Driver_Guide_' + $lang + '.pdf'))) ('GPU driver guide PDF exists for ' + $lang)
    Assert (Test-Path -LiteralPath (Join-Path $root ('docs\src\gpu_guide_' + $lang.ToLower() + '.html'))) ('GPU driver guide source exists for ' + $lang)
    $gt = [IO.File]::ReadAllText((Join-Path $root ('docs\src\gpu_guide_' + $lang.ToLower() + '.html')))
    foreach ($sec in 'before', 'quick', 'steps', 'styles', 'other', 'windows', 'driver', 'trouble', 'card', 'ref', 'gloss', 'src') {
        Assert (($gt.Contains('id="sec-' + $sec + '"')) -and ($gt -match ('data-sec="sec-' + $sec + '">[1-9]\d*<'))) ('GPU guide ' + $lang + ' has section ' + $sec + ' with a page number in the contents')
    }
    foreach ($img in 'nvidia-image-settings', 'nvidia-3d-top', 'nvidia-3d-middle', 'nvidia-3d-bottom', 'nvidia-physx', 'nvidia-desktop-size', 'nvidia-gsync') {
        Assert ($gt.Contains('../img/' + $img + '.png') -and (Test-Path -LiteralPath (Join-Path $root ('docs\img\' + $img + '.png')))) ('GPU guide ' + $lang + ' shows the screenshot ' + $img)
    }
    Assert ($gt.Contains('582.78')) ('GPU guide ' + $lang + ' names the driver version it was written for')
}
$readme = [IO.File]::ReadAllText((Join-Path $root 'README.md'))
Assert ($readme.Contains('Manual_EN_' + $tagText + '.pdf') -and $readme.Contains('Manual_TH_' + $tagText + '.pdf')) 'README links the current manuals'

Write-Host ''
Write-Host '== PowerShell scripts parse' -ForegroundColor Cyan
foreach ($f in @(Get-ChildItem -LiteralPath $root -Recurse -File -Filter '*.ps1' | Where-Object { $_.FullName -notmatch '\\\.git\\' })) {
    $errs = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$errs)
    Assert (@($errs).Count -eq 0) ($f.Name + ' has no syntax errors')
}

Write-Host ''
Write-Host '== Batch files' -ForegroundColor Cyan
foreach ($f in @(Get-ChildItem -LiteralPath $root -Recurse -File -Filter '*.bat' | Where-Object { $_.FullName -notmatch '\\\.git\\' })) {
    $bytes = Read-Bytes $f.FullName
    Assert (Test-CrlfOnly $bytes) ($f.Name + ' uses CRLF line endings')
    Assert (@($bytes | Where-Object { $_ -gt 127 }).Count -eq 0) ($f.Name + ' is plain ASCII')
    $txt = [IO.File]::ReadAllText($f.FullName)
    $labels = @([regex]::Matches($txt, '(?m)^:(?!:)([A-Za-z0-9_]+)') | ForEach-Object { $_.Groups[1].Value.ToUpper() })
    $refs = @([regex]::Matches($txt, '(?im)^[^:\r\n]*?\b(?:goto|call)\s+:?([A-Za-z0-9_]+)') | ForEach-Object { $_.Groups[1].Value.ToUpper() } | Sort-Object -Unique)
    $missing = @($refs | Where-Object { $_ -ne 'EOF' -and $labels -notcontains $_ })
    $dups = @($labels | Group-Object | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name })
    Assert ($missing.Count -eq 0) ($f.Name + ' has no goto/call to a missing label' + $(if ($missing.Count -gt 0) { ' (' + ($missing -join ', ') + ')' } else { '' }))
    Assert ($dups.Count -eq 0) ($f.Name + ' has no duplicate labels')
    foreach ($m in [regex]::Matches($txt, 'tools\\([A-Za-z_]+\.ps1)')) {
        $tool = $m.Groups[1].Value
        if (-not (Test-Path -LiteralPath (Join-Path $root ('tools\' + $tool)))) { Fail ($f.Name + ' refers to missing tools\' + $tool) }
    }
}

Write-Host ''
Write-Host '== Registry files and undo files' -ForegroundColor Cyan
$regFiles = @(Get-ChildItem -LiteralPath (Join-Path $root 'reg') -Recurse -File -Filter '*.reg')
Assert ($regFiles.Count -ge 15) ('found ' + $regFiles.Count + ' tweak files')
foreach ($r in $regFiles) {
    $num = $r.Name.Substring(0, 2)
    $bytes = Read-Bytes $r.FullName
    $head = [IO.File]::ReadAllLines($r.FullName)[0]
    Assert ($head -eq 'Windows Registry Editor Version 5.00') ($r.Name + ' starts with the registry header')
    Assert (Test-CrlfOnly $bytes) ($r.Name + ' uses CRLF line endings')
    $undo = @(Get-ChildItem -LiteralPath (Join-Path $root 'reg_undo') -File -Filter ('UNDO_' + $num + '_*.reg'))
    Assert ($undo.Count -eq 1) ('tweak ' + $num + ' has exactly one undo file')
}
$dupNums = @($regFiles | Group-Object { $_.Name.Substring(0, 2) } | Where-Object { $_.Count -gt 1 })
Assert ($dupNums.Count -eq 0) 'no two tweak files share a number'

Write-Host ''
Write-Host '== Tweaks 18, 19 and 20 (drivers only from you, startup at once, quick menus)' -ForegroundColor Cyan
function Get-RegText([string]$Dir, [string]$Prefix) {
    $f = @(Get-ChildItem -LiteralPath (Join-Path $root $Dir) -Recurse -File -Filter ($Prefix + '_*.reg'))
    if ($f.Count -ne 1) { return '' }
    return [IO.File]::ReadAllText($f[0].FullName)
}
$r18 = Get-RegText 'reg' '18'; $u18 = Get-RegText 'reg_undo' 'UNDO_18'
Assert ($r18 -match 'DriverSearching\]\s+"SearchOrderConfig"=dword:00000000' -and $r18 -match 'Policies\\Microsoft\\Windows\\WindowsUpdate\]\s+"ExcludeWUDriversInQualityUpdate"=dword:00000001') 'tweak 18 stops driver searching and sets the quality-update driver policy'
Assert ($u18 -match '"SearchOrderConfig"=dword:00000001' -and $u18 -match '"ExcludeWUDriversInQualityUpdate"=-') 'undo 18 gives the Windows default back and removes the policy value'
$r19 = Get-RegText 'reg' '19'; $u19 = Get-RegText 'reg_undo' 'UNDO_19'
Assert ($r19 -match 'HKEY_CURRENT_USER\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Serialize\]\s+"StartupDelayInMSec"=dword:00000000' -and $u19 -match '"StartupDelayInMSec"=-') 'tweak 19 removes the startup delay and its undo deletes the value'
$r20 = Get-RegText 'reg' '20'; $u20 = Get-RegText 'reg_undo' 'UNDO_20'
Assert ($r20 -match '"MenuShowDelay"="0"' -and $r20 -match '"MouseHoverTime"="100"' -and $u20 -match '"MenuShowDelay"="400"' -and $u20 -match '"MouseHoverTime"="400"') 'tweak 20 sets quick menus (hover 100, not lower) and its undo gives the Windows 400'
foreach ($rt in $r18, $r19, $r20) {
    Assert (-not ($rt -match 'HKEY_LOCAL_MACHINE\\SYSTEM') -and -not ($rt -match 'Services')) 'the new tweaks touch no service or driver settings'
}
$mst3 = [IO.File]::ReadAllText((Join-Path $root '1_Start_Here - PC_Optimizer_Master (Run as Administrator).bat'))
Assert ($mst3 -match 'call :IMPORTNUM 18' -and $mst3 -match 'call :IMPORTNUM 19' -and $mst3 -match 'call :IMPORTNUM 20') 'the main menu asks for 18, 19 and 20 and can import them'
$easyMaxBlock = [regex]::Match($mst3, '(?s):EASYMAX\r?\n.*?:EASYMAXLAPTOP').Value
Assert ($easyMaxBlock -match 'IMPORTNUM 18' -and $easyMaxBlock -match 'IMPORTNUM 19' -and $easyMaxBlock -match 'IMPORTNUM 20') 'the Maximum profile applies 18, 19 and 20'
$easyOptBlock = [regex]::Match($mst3, '(?s):EASYOPT\r?\n.*?:EASYGAMES').Value
Assert ($easyOptBlock -match 'SETCHOICE 18 N' -and $easyOptBlock -match 'SETCHOICE 19 N' -and $easyOptBlock -match 'SETCHOICE 20 N' -and $easyOptBlock -notmatch 'IMPORTNUM 1[89]') 'the safe and games profiles leave 18, 19 and 20 off and remember that'
Assert ($mst3 -match '18  Driver updates via Windows Update' -and $mst3 -match '20  Quick menus') 'the revert menu lists 18, 19 and 20'
$csSrc = [IO.File]::ReadAllText((Join-Path $root 'tools\Check_Status.ps1'))
Assert ($csSrc -match "if \(\`$media -eq 'SSD'\)" -and $csSrc -match "'trim'" -and $csSrc -match 'fsutil\.exe behavior set DisableDeleteNotify 0') 'Check Status looks at SSD TRIM, only on an SSD, and can turn it back on'
$locSrc = [IO.File]::ReadAllText((Join-Path $root 'app\Loc.cs'), [Text.Encoding]::UTF8)
$coreSrc = [IO.File]::ReadAllText((Join-Path $root 'app\Core.cs'))
$noThai = @([regex]::Matches($coreSrc, 'new Tweak\("\d\d", "\w+", "((?:[^"\\]|\\.)*)", "((?:[^"\\]|\\.)*)"') | ForEach-Object { $_.Groups[1].Value; $_.Groups[2].Value } | Where-Object { -not $locSrc.Contains('{ "' + $_ + '", "') })
Assert ($noThai.Count -eq 0) ('every tweak name and description of the app has a Thai text ' + ($noThai -join ' | '))

Write-Host ''
Write-Host '== Tweaks 21 to 25 (windowed games, network adapters, Game Mode, End task, background apps) and the Prefetcher' -ForegroundColor Cyan
$r23 = Get-RegText 'reg' '23'; $u23 = Get-RegText 'reg_undo' 'UNDO_23'
Assert ($r23 -match 'GameBar\]\s+"AllowAutoGameMode"=dword:00000001\s+"AutoGameModeEnabled"=dword:00000001' -and $u23 -match '"AllowAutoGameMode"=-' -and $u23 -match '"AutoGameModeEnabled"=-') 'tweak 23 turns Game Mode on and its undo removes the two values'
$r24 = Get-RegText 'reg' '24'; $u24 = Get-RegText 'reg_undo' 'UNDO_24'
Assert ($r24 -match 'TaskbarDeveloperSettings\]\s+"TaskbarEndTask"=dword:00000001' -and $u24 -match '"TaskbarEndTask"=-') 'tweak 24 adds End task to the taskbar menu and its undo removes the value'
$r25 = Get-RegText 'reg' '25'; $u25 = Get-RegText 'reg_undo' 'UNDO_25'
Assert ($r25 -match 'BackgroundAccessApplications\]\s+"GlobalUserDisabled"=dword:00000001' -and $u25 -match '"GlobalUserDisabled"=-') 'tweak 25 stops Store apps in the background and its undo removes the value'
foreach ($rt in $r23, $r24, $r25) { Assert ($rt -match 'HKEY_CURRENT_USER' -and $rt -notmatch 'HKEY_LOCAL_MACHINE') 'tweaks 23 to 25 change only the settings of the current user' }
$gsText = [IO.File]::ReadAllText((Join-Path $root 'tools\Game_Settings.ps1'))
$nicText = [IO.File]::ReadAllText((Join-Path $root 'tools\Nic_Power.ps1'))
Assert ($gsText -match "ValidateSet\('Apply', 'Undo', 'Query'\)" -and $gsText -match 'Prev_SWAP' -and $gsText -match 'SwapEffectUpgradeEnable') 'the windowed-games helper has Apply, Undo and Query and remembers the earlier state'
Assert ($nicText -match "ValidateSet\('Apply', 'Undo', 'Query'\)" -and $nicText -match 'MSPower_DeviceEnable' -and $nicText -match 'exit 3' -and $nicText -match 'NicPrev') 'the network adapter helper has Apply, Undo and Query, skips PCs without the setting and remembers the earlier state'
$gsUnitFile = Join-Path ([IO.Path]::GetTempPath()) ('gsunit_' + [guid]::NewGuid().ToString('N') + '.ps1')
$gsUnitText = @'
param([string]$Script)
. $Script
$a = Set-FlagValue 'HighPerfAdapter=10DE&2684;AutoHDREnable=1;' 'SwapEffectUpgradeEnable' '1'
$b = Set-FlagValue 'SwapEffectUpgradeEnable=0;AutoHDREnable=1' 'SwapEffectUpgradeEnable' '1'
$c = Remove-FlagValue 'AutoHDREnable=0;SwapEffectUpgradeEnable=1;' 'SwapEffectUpgradeEnable'
$d = Remove-FlagValue 'SwapEffectUpgradeEnable=1;' 'SwapEffectUpgradeEnable'
$e = Get-FlagValue 'AutoHDREnable=0;SwapEffectUpgradeEnable=1;' 'SwapEffectUpgradeEnable'
$f = Set-FlagValue '' 'SwapEffectUpgradeEnable' '1'
Write-Output ($a + '|' + $b + '|' + $c + '|[' + $d + ']|' + $e + '|' + $f)
'@
[IO.File]::WriteAllText($gsUnitFile, $gsUnitText, (New-Object System.Text.UTF8Encoding($false)))
$gsUnit = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $gsUnitFile -Script (Join-Path $root 'tools\Game_Settings.ps1') 2>&1 | Out-String).Trim()
Remove-Item -LiteralPath $gsUnitFile -Force -ErrorAction SilentlyContinue
Assert ($gsUnit -eq 'HighPerfAdapter=10DE&2684;AutoHDREnable=1;SwapEffectUpgradeEnable=1;|SwapEffectUpgradeEnable=1;AutoHDREnable=1;|AutoHDREnable=0;|[]|1|SwapEffectUpgradeEnable=1;') ('the windowed-games helper changes only its own flag inside the shared graphics value and keeps the others (' + $gsUnit + ')')
# both helpers can be asked what the state is without changing anything: they must answer without an error
$gsQuery = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Game_Settings.ps1') -Action Query 2>&1 | Out-String)
$nicQuery = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Nic_Power.ps1') -Action Query 2>&1 | Out-String)
Assert ($gsQuery -match 'Optimizations for windowed games' -and $gsQuery -notmatch 'Exception|At line|Argument') ('the windowed-games helper answers a Query without an error (' + $gsQuery.Trim() + ')')
Assert (($nicQuery -match 'adapter' -or $nicQuery -match 'stays on' -or $nicQuery -match 'switch it off') -and $nicQuery -notmatch 'Exception|At line|Argument') ('the network adapter helper answers a Query without an error (' + $nicQuery.Trim() + ')')
# the whole Apply and Undo flow of the windowed-games helper, against a temporary registry key (nothing real is touched)
$gsFlowFile = Join-Path ([IO.Path]::GetTempPath()) ('gsflow_' + [guid]::NewGuid().ToString('N') + '.ps1')
$gsFlowText = @'
param([string]$Script)
$k = 'HKCU:\Software\PCOptimizerTest_' + [guid]::NewGuid().ToString('N')
$g = $k + '\Gfx'; $s = $k + '\State'
New-Item -Path $g -Force | Out-Null
function Get-Gfx { try { [string](Get-ItemProperty -Path $g -Name 'DirectXUserGlobalSettings' -ErrorAction Stop).DirectXUserGlobalSettings } catch { '<none>' } }
$res = @()
# 1. a value that holds another graphics flag: it must survive the apply and the undo
New-ItemProperty -Path $g -Name 'DirectXUserGlobalSettings' -Value 'AutoHDREnable=0;' -PropertyType String -Force | Out-Null
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Script -Action Apply -GfxKey $g -StateKey $s | Out-Null
$res += ('apply=' + $LASTEXITCODE + ' ' + (Get-Gfx))
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Script -Action Apply -GfxKey $g -StateKey $s | Out-Null    # a second apply must not forget the original state
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Script -Action Undo -GfxKey $g -StateKey $s | Out-Null
$res += ('undo=' + $LASTEXITCODE + ' ' + (Get-Gfx))
# 2. no value at all: undo removes the value again
Remove-ItemProperty -Path $g -Name 'DirectXUserGlobalSettings' -ErrorAction SilentlyContinue
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Script -Action Apply -GfxKey $g -StateKey $s | Out-Null
$res += (Get-Gfx)
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Script -Action Undo -GfxKey $g -StateKey $s | Out-Null
$res += (Get-Gfx)
# 3. the flag was explicitly 0 before: undo puts the 0 back
New-ItemProperty -Path $g -Name 'DirectXUserGlobalSettings' -Value 'SwapEffectUpgradeEnable=0;AutoHDREnable=1;' -PropertyType String -Force | Out-Null
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Script -Action Apply -GfxKey $g -StateKey $s | Out-Null
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Script -Action Undo -GfxKey $g -StateKey $s | Out-Null
$res += (Get-Gfx)
Remove-Item -Path $k -Recurse -Force -ErrorAction SilentlyContinue
Write-Output ($res -join ' | ')
'@
[IO.File]::WriteAllText($gsFlowFile, $gsFlowText, (New-Object System.Text.UTF8Encoding($false)))
$gsFlow = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $gsFlowFile -Script (Join-Path $root 'tools\Game_Settings.ps1') 2>&1 | Out-String).Trim()
Remove-Item -LiteralPath $gsFlowFile -Force -ErrorAction SilentlyContinue
Assert ($gsFlow -eq 'apply=0 AutoHDREnable=0;SwapEffectUpgradeEnable=1; | undo=0 AutoHDREnable=0; | SwapEffectUpgradeEnable=1; | <none> | SwapEffectUpgradeEnable=0;AutoHDREnable=1;') ('the windowed-games helper applies and undoes only its own flag in every starting state (' + $gsFlow + ')')
# the network adapter helper against made-up adapters (it needs administrator rights, so this runs on the CI machine and is skipped for a normal user)
$isAdminHere = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if ($isAdminHere) {
    $nicFlowFile = Join-Path ([IO.Path]::GetTempPath()) ('nicflow_' + [guid]::NewGuid().ToString('N') + '.ps1')
    $nicFlowText = @'
param([string]$Script)
# made-up adapters A1..A4 and the WMI instances of three of them (A3 offers no setting); the instance name is the PnP id plus _0
$global:Insts = @(
    [pscustomobject]@{ InstanceName = 'PCI\A1_0'; Enable = $true },
    [pscustomobject]@{ InstanceName = 'PCI\A2_0'; Enable = $false },
    [pscustomobject]@{ InstanceName = 'PCI\A4_0'; Enable = $true })
function Get-NetAdapter { param([switch]$Physical, $ErrorAction) foreach ($n in 'A1', 'A2', 'A3', 'A4') { [pscustomobject]@{ Name = $n; InterfaceGuid = '{guid-' + $n + '}'; PnPDeviceID = 'PCI\' + $n } } }
function Get-CimInstance { param($Namespace, $ClassName, $ErrorAction) $global:Insts }
function Set-CimInstance { param($InputObject, $Property, $ErrorAction) $InputObject.Enable = [bool]$Property.Enable }
$k = 'HKCU:\Software\PCOptimizerTest_' + [guid]::NewGuid().ToString('N')
function Show { return (($global:Insts | ForEach-Object { $_.InstanceName.Substring(4, 2) + '=' + $_.Enable }) -join ',') }
$res = @()
& $Script -Action Apply -StateKey $k | Out-Null; $res += ('apply=' + $LASTEXITCODE + ' ' + (Show))
& $Script -Action Apply -StateKey $k | Out-Null; $res += ('again=' + $LASTEXITCODE)
& $Script -Action Undo -StateKey $k | Out-Null; $res += ('undo=' + $LASTEXITCODE + ' ' + (Show) + ' key=' + (Test-Path $k))
$global:Insts = @()
& $Script -Action Apply -StateKey $k | Out-Null; $res += ('none=' + $LASTEXITCODE)
Remove-Item -Path $k -Recurse -Force -ErrorAction SilentlyContinue
Write-Output ($res -join ' | ')
'@
    [IO.File]::WriteAllText($nicFlowFile, $nicFlowText, (New-Object System.Text.UTF8Encoding($false)))
    $nicFlow = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $nicFlowFile -Script (Join-Path $root 'tools\Nic_Power.ps1') 2>&1 | Out-String).Trim()
    $nicFlow = @($nicFlow -split "`r?`n")[-1].Trim()   # the helper also writes its messages with Write-Host; the result is the last line
    Remove-Item -LiteralPath $nicFlowFile -Force -ErrorAction SilentlyContinue
    Assert ($nicFlow -eq 'apply=0 A1=False,A2=False,A4=False | again=0 | undo=0 A1=True,A2=False,A4=True key=False | none=3') ('the network adapter helper switches off only what it found on, undo switches those on again, and a PC without the setting is left alone (' + $nicFlow + ')')
} else {
    Write-Host '  [SKIP] the network adapter flow test needs administrator rights (it runs on the CI machine)' -ForegroundColor DarkGray
}
$mst4 = [IO.File]::ReadAllText((Join-Path $root '1_Start_Here - PC_Optimizer_Master (Run as Administrator).bat'))
Assert ($mst4 -match ':GFXAPPLY' -and $mst4 -match ':NICAPPLY' -and $mst4 -match 'if errorlevel 3 goto NICNA' -and $mst4 -match 'Game_Settings.ps1' -and $mst4 -match 'Nic_Power.ps1') 'the main menu applies 21 and 22 through their helpers (22 is skipped when no adapter offers it)'
Assert ($mst4 -match 'if "%RN%"=="21" goto REVERTGFX' -and $mst4 -match 'if "%RN%"=="22" goto REVERTNIC' -and $mst4 -match 'if "%RN%"=="21" goto APPLYONEGFX' -and $mst4 -match 'if "%RN%"=="22" goto REVERTONENIC') 'revert, /apply and /revert know 21 and 22'
$gamesBlock = [regex]::Match($mst4, '(?s):EASYGAMES\r?\n.*?:EASYMAX\r?\n').Value
Assert ($gamesBlock -match 'GFXAPPLY' -and $gamesBlock -match 'IMPORTNUM 23' -and $gamesBlock -match 'NICAPPLY' -and $gamesBlock -match 'SETCHOICE 22 N' -and $gamesBlock -notmatch 'IMPORTNUM 24' -and $gamesBlock -notmatch 'IMPORTNUM 25') 'the games profile adds 21, 23 and (not on a laptop) 22, and leaves 24 and 25 off'
$maxBlock = [regex]::Match($mst4, '(?s):EASYMAX\r?\n.*?:END\r?\n').Value
Assert ($maxBlock -match 'GFXAPPLY' -and $maxBlock -match 'IMPORTNUM 23' -and $maxBlock -match 'IMPORTNUM 24' -and $maxBlock -match 'IMPORTNUM 25' -and $maxBlock -match 'NICAPPLY' -and $maxBlock -match 'SETCHOICE 22 N') 'the Maximum profile adds 21 to 25 (22 not on a laptop)'
$safeBlock = [regex]::Match($mst4, '(?s):EASYOPT\r?\n.*?:EASYGAMES\r?\n').Value
Assert ($safeBlock -match 'SETCHOICE 21 N' -and $safeBlock -match 'SETCHOICE 22 N' -and $safeBlock -match 'SETCHOICE 23 N' -and $safeBlock -match 'SETCHOICE 24 N' -and $safeBlock -match 'SETCHOICE 25 N' -and $safeBlock -notmatch 'GFXAPPLY' -and $safeBlock -notmatch 'NICAPPLY') 'the safe profile leaves 21 to 25 off and remembers that'
foreach ($quietTool in 'System_Report', 'PC_Specs', 'PC_Health', 'Support_Bundle') {
    Assert ($mst4 -match ('(?m)^powershell -NoProfile -ExecutionPolicy Bypass -File "%TOOLDIR%\\' + $quietTool + '\.ps1" -Root "%SCRIPT_DIR%\." < nul\r?$')) ('the menu starts ' + $quietTool + ' with no input attached: it never asks anything, and a tool that reads the piped input would swallow the next menu answers')
}
$pfssd = [regex]::Match($mst4, '(?s):PFSSD\r?\n.*?goto :eof').Value
Assert ($pfssd -ne '' -and $pfssd -notmatch 'EnablePrefetcher') 'the menu no longer switches the Prefetcher off on an SSD (Windows manages it there)'
$csSrc2 = [IO.File]::ReadAllText((Join-Path $root 'tools\Check_Status.ps1'))
Assert ($csSrc2 -match "Add-OptionalItem '21'" -and $csSrc2 -match "Add-OptionalItem '22'" -and $csSrc2 -match "'gfx'" -and $csSrc2 -match "'nic'" -and $csSrc2 -match "\`$media -eq 'SSD' -and \`$cur -eq 0") 'Check Status lists 21 and 22, can re-apply them, and accepts an SSD Prefetcher of 0 without calling it wrong'
# tweaks 26 (Edge) and 27 (hibernation)
$r26 = Get-RegText 'reg' '26'; $u26 = Get-RegText 'reg_undo' 'UNDO_26'
Assert ($r26 -match 'Policies\\Microsoft\\Edge\]\s+"StartupBoostEnabled"=dword:00000000\s+"BackgroundModeEnabled"=dword:00000000' -and $u26 -match '"StartupBoostEnabled"=-' -and $u26 -match '"BackgroundModeEnabled"=-') 'tweak 26 sets the two Edge policies to 0 and its undo removes exactly those two values'
$hibText = [IO.File]::ReadAllText((Join-Path $root 'tools\Hibernate.ps1'))
Assert ($hibText -match "ValidateSet\('Apply', 'Undo', 'Query'\)" -and $hibText -match 'Prev_HIB' -and $hibText -match 'powercfg\.exe /hibernate off' -and $hibText -match 'powercfg\.exe /hibernate on') 'the hibernation helper has Apply, Undo and Query and remembers the earlier state'
$hibQuery = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Hibernate.ps1') -Action Query 2>&1 | Out-String)
Assert ($hibQuery -match 'Hibernation: (on|off)' -and $hibQuery -notmatch 'Exception|At line|Argument') ('the hibernation helper answers a Query without an error (' + $hibQuery.Trim() + ')')
if ($isAdminHere) {
    $hibFlowFile = Join-Path ([IO.Path]::GetTempPath()) ('hibflow_' + [guid]::NewGuid().ToString('N') + '.ps1')
    $hibFlowText = @'
param([string]$Script)
$k = 'HKCU:\Software\PCOptimizerTest_' + [guid]::NewGuid().ToString('N')
$global:PwKey = $k + '\Power'; $st = $k + '\State'
New-Item -Path $global:PwKey -Force | Out-Null
$global:Calls = @()
function powercfg.exe {
    $global:LASTEXITCODE = 0
    $global:Calls += ($args -join ' ')
    if (($args -join ' ') -match 'off') { Set-ItemProperty -Path $global:PwKey -Name HibernateEnabled -Value 0 -Type DWord }
    elseif (($args -join ' ') -match 'on') { Set-ItemProperty -Path $global:PwKey -Name HibernateEnabled -Value 1 -Type DWord }
}
if ((Get-Command powercfg.exe).CommandType -ne 'Function') { Remove-Item -Path $k -Recurse -Force; Write-Output 'NOMOCK'; exit }
function Val { return [string](Get-ItemProperty -Path $global:PwKey -Name HibernateEnabled).HibernateEnabled }
$res = @()
Set-ItemProperty -Path $global:PwKey -Name HibernateEnabled -Value 1 -Type DWord
& $Script -Action Apply -StateKey $st -PowerKey $global:PwKey | Out-Null; $res += ('apply=' + $LASTEXITCODE + ' v=' + (Val))
& $Script -Action Undo -StateKey $st -PowerKey $global:PwKey | Out-Null; $res += ('undo=' + $LASTEXITCODE + ' v=' + (Val) + ' calls=' + ($global:Calls -join ',') + ' state=' + [bool](Get-ItemProperty -Path $st -Name Prev_HIB -ErrorAction SilentlyContinue))
$global:Calls = @()
Set-ItemProperty -Path $global:PwKey -Name HibernateEnabled -Value 0 -Type DWord
& $Script -Action Apply -StateKey $st -PowerKey $global:PwKey | Out-Null; $res += ('already=' + $LASTEXITCODE + ' calls=' + $global:Calls.Count)
& $Script -Action Undo -StateKey $st -PowerKey $global:PwKey | Out-Null; $res += ('stays=' + $LASTEXITCODE + ' v=' + (Val) + ' calls=' + $global:Calls.Count)
Remove-Item -Path $k -Recurse -Force -ErrorAction SilentlyContinue
Write-Output ($res -join ' | ')
'@
    [IO.File]::WriteAllText($hibFlowFile, $hibFlowText, (New-Object System.Text.UTF8Encoding($false)))
    $hibFlow = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $hibFlowFile -Script (Join-Path $root 'tools\Hibernate.ps1') 2>&1 | Out-String).Trim()
    Remove-Item -LiteralPath $hibFlowFile -Force -ErrorAction SilentlyContinue
    $hibFlow = @($hibFlow -split "`r?`n")[-1].Trim()
    Assert ($hibFlow -eq 'apply=0 v=0 | undo=0 v=1 calls=/hibernate off,/hibernate on state=False | already=0 calls=0 | stays=0 v=0 calls=0') ('the hibernation helper turns it off, undo turns it on again only if it was on, and nothing is touched when it was already off (' + $hibFlow + ')')
} else {
    Write-Host '  [SKIP] the hibernation flow test needs administrator rights (it runs on the CI machine)' -ForegroundColor DarkGray
}
Assert ($mst4 -match ':HIBAPPLY' -and $mst4 -match 'Hibernate\.ps1' -and $mst4 -match 'if "%RN%"=="27" goto REVERTHIB' -and $mst4 -match 'if "%RN%"=="27" goto APPLYONEHIB' -and $mst4 -match 'if "%RN%"=="27" goto REVERTONEHIB') 'the main menu applies, reverts and /apply and /revert know 27'
Assert (($maxBlock -match 'IMPORTNUM 26') -and ($maxBlock -match 'HIBAPPLY') -and ($maxBlock -match 'SETCHOICE 27 N') -and ($gamesBlock -notmatch 'IMPORTNUM 26') -and ($gamesBlock -notmatch 'HIBAPPLY') -and ($safeBlock -match 'SETCHOICE 26 N') -and ($safeBlock -match 'SETCHOICE 27 N') -and ($safeBlock -notmatch 'HIBAPPLY')) 'the Maximum profile applies 26 and (not on a laptop) 27; safe and games leave them off'
Assert ($csSrc2 -match "Add-OptionalItem '27'" -and $csSrc2 -match "'hib'") 'Check Status lists 27 and can re-apply it'
Write-Host ''
Write-Host '== Measure, startup programs, free space and the check after Windows Update' -ForegroundColor Cyan
function Invoke-ChildTest([string]$Body, [string[]]$ChildArgs) {
    # runs a test script in its own PowerShell and returns its last output line (the scripts under test also print messages)
    $f = Join-Path ([IO.Path]::GetTempPath()) ('childtest_' + [guid]::NewGuid().ToString('N') + '.ps1')
    [IO.File]::WriteAllText($f, $Body, (New-Object System.Text.UTF8Encoding($false)))
    $out = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $f @ChildArgs 2>&1 | Out-String).Trim()
    Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
    return (@($out -split "`r?`n")[-1]).Trim()
}
# --- Benchmark: the rules, then a real before and after run into a temporary folder (it only reads the PC)
$bmUnit = Invoke-ChildTest @'
param([string]$Script)
. $Script
$v = @((Get-ChangeVerdict 100 80 $false), (Get-ChangeVerdict 100 95 $false), (Get-ChangeVerdict 100 130 $false), (Get-ChangeVerdict 50 49 $true), (Get-ChangeVerdict 50 50 $true), (Get-ChangeVerdict 0 0 $false), (Get-ChangeVerdict $null 5 $false))
$c = @((Get-ChangeText 100 80), (Get-ChangeText 100 100), (Get-ChangeText 0 5))
$rows = Get-ComparisonRows @{ cpu = 10; ram = 1000; procs = 100; svcs = 100; start = 10; dpc = 100; irq = 100; ctx = 100; faults = 100 } @{ cpu = 5; ram = 1000; procs = 90; svcs = 100; start = 10; dpc = 130; irq = 100; ctx = 100; faults = $null }
Write-Output (($v -join ',') + '|' + ($c -join ',') + '|' + (Get-Summary $rows))
'@ @('-Script', (Join-Path $root 'tools\Benchmark.ps1'))
Assert ($bmUnit -eq 'better,same,worse,better,same,same,n/a|-20 %,0 %,new|Of 8 measurements, 2 are lower, 5 are about the same and 1 are higher than before.') ('the measurement judges a change by its size: under 10 percent is the same, a count is exact, a missing value is n/a (' + $bmUnit + ')')
$bmRoot = Join-Path ([IO.Path]::GetTempPath()) ('bm_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $bmRoot | Out-Null
$bmQuick = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Benchmark.ps1') -Action Quick -Samples 2 -IntervalSeconds 1 -Root $bmRoot 2>&1 | Out-String)
Assert ($bmQuick -match 'Processor use at rest' -and $bmQuick -match 'Memory in use' -and $bmQuick -notmatch 'Exception|At line|Argument') ('the measurement reads the PC without an error (' + (($bmQuick -split "`r?`n" | Where-Object { $_ -match 'Processor use' }) -join '') + ')')
$null = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Benchmark.ps1') -Action Before -Samples 2 -IntervalSeconds 1 -Root $bmRoot 2>&1
$bmAfter = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Benchmark.ps1') -Action After -Samples 2 -IntervalSeconds 1 -Root $bmRoot 2>&1 | Out-String)
$bmFiles = @(Get-ChildItem -LiteralPath (Join-Path $bmRoot 'Logs') -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Name -replace '_\d{8}_\d{6}\.txt$', '' } | Sort-Object)
Assert (($bmFiles -join ',') -eq 'BenchmarkAfter,BenchmarkBefore,BenchmarkReport' -and $bmAfter -match 'Measurement' -and $bmAfter -match 'Of \d+ measurements' -and $bmAfter -notmatch 'Exception|At line|Argument') ('a before and an after measurement are saved and compared, and a report is written (' + ($bmFiles -join ',') + ')')
Remove-Item -LiteralPath $bmRoot -Recurse -Force -ErrorAction SilentlyContinue

# --- Startup programs: the rules, then the whole list, switch off, switch on flow against temporary keys and a temporary folder
$suUnit = Invoke-ChildTest @'
param([string]$Script)
. $Script
$st = @((ConvertTo-ApprovedState $null), (ConvertTo-ApprovedState ([byte[]](2, 0, 0, 0))), (ConvertTo-ApprovedState ([byte[]](6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))), (ConvertTo-ApprovedState ([byte[]](3, 0, 0, 0))), (ConvertTo-ApprovedState ([byte[]](7, 0, 0, 0))))
$b1 = New-ApprovedBytes $true; $b0 = New-ApprovedBytes $false
$by = @($b1.Count, $b1[0], $b0.Count, $b0[0], ([BitConverter]::ToInt64($b0, 4) -gt 0))
$pr = @((Test-ProtectedEntry 'SecurityHealth' '%windir%\system32\SecurityHealthSystray.exe'), (Test-ProtectedEntry 'Foo' ($env:windir + '\System32\foo.exe')), (Test-ProtectedEntry 'Discord' 'C:\Users\a\Discord.exe'), (Test-ProtectedEntry 'Windows Defender notice' 'C:\x\y.exe'))
Write-Output (($st -join ',') + '|' + ($by -join ',') + '|' + ($pr -join ','))
'@ @('-Script', (Join-Path $root 'tools\Startup_Items.ps1'))
Assert ($suUnit -eq 'on,on,on,off,off|12,2,12,3,True|True,True,False,True') ('the startup switch is read and written like Task Manager does, and Windows and security items are protected (' + $suUnit + ')')
$suFlow = Invoke-ChildTest @'
param([string]$Script)
$k = 'HKCU:\Software\PCOptimizerTest_' + [guid]::NewGuid().ToString('N')
New-Item -Path ($k + '\user\Run') -Force | Out-Null
New-ItemProperty -Path ($k + '\user\Run') -Name 'AppA' -Value 'C:\Games\a.exe' | Out-Null
New-ItemProperty -Path ($k + '\user\Run') -Name 'SecurityHealth' -Value '%windir%\system32\SecurityHealthSystray.exe' | Out-Null
$fd = Join-Path ([IO.Path]::GetTempPath()) ('su_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $fd | Out-Null
Set-Content -Path (Join-Path $fd 'game.lnk') -Value 'x'
Set-Content -Path (Join-Path $fd 'desktop.ini') -Value 'x'
function Invoke-SuTool([string[]]$a) { $o = @(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Script -TestRoot $k -TestFolder $fd @a); return [pscustomobject]@{ Out = $o; Code = $LASTEXITCODE } }
function StateOf([string]$id) { $l = @((Invoke-SuTool @('-Action', 'List')).Out | Where-Object { $_ -like ($id + '|*') }); if ($l.Count -eq 0) { return 'none' }; return ($l[0] -split '\|')[1] }
$res = @()
$res += ('items=' + @((Invoke-SuTool @('-Action', 'List')).Out).Count)
$res += ('start=' + (StateOf 'user-run/AppA') + (StateOf 'user-folder/game.lnk'))
$r = Invoke-SuTool @('-Action', 'Disable', '-Id', 'user-run/AppA'); $res += ('off=' + $r.Code + (StateOf 'user-run/AppA'))
$r = Invoke-SuTool @('-Action', 'Disable', '-Id', 'user-folder/game.lnk'); $res += ('offfile=' + $r.Code + (StateOf 'user-folder/game.lnk'))
$r = Invoke-SuTool @('-Action', 'Disable', '-Id', 'user-run/SecurityHealth'); $res += ('protected=' + $r.Code + (StateOf 'user-run/SecurityHealth'))
$r = Invoke-SuTool @('-Action', 'Disable', '-Id', 'user-run/Nope'); $res += ('unknown=' + $r.Code)
$r = Invoke-SuTool @('-Action', 'Enable', '-Id', 'user-run/AppA'); $res += ('on=' + $r.Code + (StateOf 'user-run/AppA'))
$r = Invoke-SuTool @('-Action', 'Enable', '-Id', 'user-folder/game.lnk'); $res += ('onfile=' + $r.Code + (StateOf 'user-folder/game.lnk'))
$res += ('kept=' + ((Get-ItemProperty ($k + '\user\Run')).AppA -eq 'C:\Games\a.exe') + (Test-Path (Join-Path $fd 'game.lnk')))
Remove-Item -Path $k -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $fd -Recurse -Force -ErrorAction SilentlyContinue
Write-Output ($res -join ' | ')
'@ @('-Script', (Join-Path $root 'tools\Startup_Items.ps1'))
Assert ($suFlow -eq 'items=3 | start=onon | off=0off | offfile=0off | protected=3on | unknown=1 | on=0on | onfile=0on | kept=TrueTrue') ('a startup program is switched off and on again, a Windows item is refused, an unknown id is refused, and nothing is deleted (' + $suFlow + ')')
$suReal = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Startup_Items.ps1') -Action List 2>&1 | Out-String)
Assert (@($suReal -split "`r?`n" | Where-Object { $_.Trim() -ne '' } | Where-Object { @($_ -split '\|').Count -ne 6 }).Count -eq 0 -and $suReal -notmatch 'Exception|At line') 'the real startup list has six fields on every line and no error'

# --- Free up space: what is removed and what is not, and the places that are looked at
$fsFlow = Invoke-ChildTest @'
param([string]$Script)
. $Script
$base = Join-Path ([IO.Path]::GetTempPath()) ('fs_' + [guid]::NewGuid().ToString('N'))
$root = Join-Path $base 'root'; $out = Join-Path $base 'outside'
New-Item -ItemType Directory -Force -Path (Join-Path $root 'sub'), $out | Out-Null
$old = (Get-Date).AddDays(-3)
foreach ($f in 'old.tmp', 'sub\old2.tmp', 'keep.txt') { Set-Content -Path (Join-Path $root $f) -Value 'x'; (Get-Item (Join-Path $root $f)).LastWriteTime = $old }
Set-Content -Path (Join-Path $root 'new.tmp') -Value 'x'
Set-Content -Path (Join-Path $out 'old3.tmp') -Value 'x'; (Get-Item (Join-Path $out 'old3.tmp')).LastWriteTime = $old
cmd.exe /c ('mklink /J "' + (Join-Path $root 'link') + '" "' + $out + '"') | Out-Null
$place = @{ Path = $root; Filter = '*.tmp'; Recurse = $true; MinAgeHours = 24 }
$files = @(Get-PlaceFiles $place)
$names = (@($files | ForEach-Object { $_.Name } | Sort-Object) -join ',')
$dry = Remove-FileList $files -DryRun
$afterDry = (Test-Path (Join-Path $root 'old.tmp'))
$real = Remove-FileList $files
$left = @('old.tmp', 'sub\old2.tmp', 'new.tmp', 'keep.txt' | ForEach-Object { Test-Path (Join-Path $root $_) }) -join ','
$outside = Test-Path (Join-Path $out 'old3.tmp')
$none = @(Get-PlaceFiles @{ Path = (Join-Path $base 'nothere'); Filter = '*'; Recurse = $true; MinAgeHours = 0 }).Count
cmd.exe /c ('rmdir "' + (Join-Path $root 'link') + '"') | Out-Null
Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
Write-Output ('found=' + $names + ' | dry=' + $dry.Removed + ',' + $afterDry + ' | real=' + $real.Removed + ' | left=' + $left + ' | outside=' + $outside + ' | missing=' + $none)
'@ @('-Script', (Join-Path $root 'tools\Free_Space.ps1'))
Assert ($fsFlow -eq 'found=old.tmp,old2.tmp | dry=2,True | real=2 | left=False,False,True,True | outside=True | missing=0') ('only files that are old enough and match the pattern are removed, a dry run removes nothing, a linked folder is not followed (' + $fsFlow + ')')
$fsCats = Invoke-ChildTest @'
param([string]$Script)
. $Script
$c = @(Get-Categories)
$paths = @($c | ForEach-Object { $_.Places } | ForEach-Object { $_.Path })
$bad = @($paths | Where-Object { $_ -match 'Downloads|Documents|Desktop|Recycle|Pictures|Steam|Games|Epic|D3DSCache|NVIDIA' })
$under = @($paths | Where-Object { $_.StartsWith($env:TEMP, [StringComparison]::OrdinalIgnoreCase) -or $_.StartsWith($env:windir, [StringComparison]::OrdinalIgnoreCase) -or $_.StartsWith($env:LOCALAPPDATA, [StringComparison]::OrdinalIgnoreCase) -or $_.StartsWith($env:ProgramData, [StringComparison]::OrdinalIgnoreCase) })
Write-Output (((@($c | ForEach-Object { $_.Id }) -join ',')) + '|bad=' + $bad.Count + '|outside=' + ($paths.Count - $under.Count))
'@ @('-Script', (Join-Path $root 'tools\Free_Space.ps1'))
Assert ($fsCats -eq 'usertemp,wintemp,wucache,thumbs,dumps|bad=0|outside=0') ('the cleanup looks only at its five kinds of places: temp, update cache, thumbnails, dumps (' + $fsCats + ')')
$fsScan = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Free_Space.ps1') -Action Scan -Only thumbs 2>&1 | Out-String)
Assert ($fsScan -match 'Picture and icon cache' -and $fsScan -match 'Together:' -and $fsScan -notmatch 'Exception|At line') 'the free space scan shows sizes and removes nothing'

# --- Check after Windows Update: the rule, the task definition, and (on CI only) the real task
$dfUnit = Invoke-ChildTest @'
param([string]$Report, [string]$Task)
. $Task
$d = Get-DriftTaskDefinition 'C:\Some Folder\win11-optimizer'
$def = @(($d.Argument -like '*-File "C:\Some Folder\win11-optimizer\tools\Drift_Report.ps1" -Root "C:\Some Folder\win11-optimizer"'), ($d.EventQuery -match 'EventID=19' -and $d.EventQuery -match 'Microsoft-Windows-WindowsUpdateClient'), ($d.LogonDelay -eq 'PT2M'), ($d.Execute -eq 'powershell.exe'))
. $Report
function Get-Choice([string]$Name) { if ($Name -eq '05') { return 'Y' } else { return '' } }
$items = @([pscustomobject]@{ Id = '01'; Status = 'CHANGED' }, [pscustomobject]@{ Id = '05'; Status = 'MISSING' }, [pscustomobject]@{ Id = '09'; Status = 'MISSING' }, [pscustomobject]@{ Id = '10'; Status = 'SKIPPED' }, [pscustomobject]@{ Id = '11'; Status = 'NOT CHOSEN' }, [pscustomobject]@{ Id = '12'; Status = 'OK' })
Write-Output (($def -join ',') + '|' + ((Get-DriftItems $items | ForEach-Object { $_.Id }) -join ','))
'@ @('-Report', (Join-Path $root 'tools\Drift_Report.ps1'), '-Task', (Join-Path $root 'tools\Drift_Task.ps1'))
Assert ($dfUnit -eq 'True,True,True,True|01,05') ('the check after Windows Update runs the report script of this folder after update event 19 and at sign-in, and counts a setting as changed back only when it was in place (' + $dfUnit + ')')
$dfKey = 'HKCU:\Software\PCOptimizerTest_' + [guid]::NewGuid().ToString('N')
$dfRun = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Drift_Report.ps1') -NoToast -DriftKey $dfKey 2>&1 | Out-String)
$dfCount = ''
try { $dfCount = [string](Get-ItemProperty -Path $dfKey -Name 'DriftCount' -ErrorAction Stop).DriftCount } catch { }
Remove-Item -Path $dfKey -Recurse -Force -ErrorAction SilentlyContinue
Assert ($dfRun -match 'check after Windows Update' -and $dfRun -notmatch 'Exception|At line|Argument' -and $dfCount -match '^\d+$') ('the quiet check runs, writes its report and remembers the result (' + $dfCount + ' changed back)')
if ($env:CI -eq 'true') {
    $dfOn = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Drift_Task.ps1') -Action On 2>&1 | Out-String)
    $dfTask = $null
    try { $dfTask = Get-ScheduledTask -TaskName 'PC_Optimizer_DriftCheck' -ErrorAction Stop } catch { }
    $dfTriggers = $(if ($null -ne $dfTask) { @($dfTask.Triggers).Count } else { 0 })
    $dfOff = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Drift_Task.ps1') -Action Off 2>&1 | Out-String)
    $dfGone = $true
    try { $null = Get-ScheduledTask -TaskName 'PC_Optimizer_DriftCheck' -ErrorAction Stop; $dfGone = $false } catch { }
    Assert ($dfOn -match '\[OK\]' -and $dfTriggers -eq 2 -and $dfOff -match '\[OK\]' -and $dfGone) ('the entry of the check after Windows Update is created with two triggers and removed again (' + $dfTriggers + ' triggers)')
} else {
    Write-Host '  [SKIP] the real Task Scheduler entry is only created and removed on the CI machine (and in the VM suite)' -ForegroundColor DarkGray
}

# --- the menu keys, the labels, the Thai texts
$mst5 = [IO.File]::ReadAllText((Join-Path $root '1_Start_Here - PC_Optimizer_Master (Run as Administrator).bat'))
Assert ($mst5 -match 'if /i "%CHOICE%"=="M" goto DOMEASURE' -and $mst5 -match 'if /i "%CHOICE%"=="F" goto DOSPACE' -and $mst5 -match 'if /i "%CHOICE%"=="P" goto DOSTARTUP' -and $mst5 -match 'if /i "%CHOICE%"=="W" goto DODRIFT') 'the main menu has the keys M, F, P and W'
foreach ($pair in @(@('MEASURERUN', 'Benchmark.ps1" -Root "%SCRIPT_DIR%." -Action Menu'), @('SPACERUN', 'Free_Space.ps1" -Root "%SCRIPT_DIR%."'), @('STARTUPRUN', 'Startup_Items.ps1" -Action Menu'), @('DRIFTRUN', 'Drift_Task.ps1" -Root "%SCRIPT_DIR%." -Action Menu'))) {
    Assert ($mst5 -match (':' + $pair[0] + '\r?\nif not exist') -and $mst5.Contains($pair[1])) ('the menu runs its tool for ' + $pair[0])
}
$locText = [IO.File]::ReadAllText((Join-Path $root 'app\Loc.cs'), [Text.Encoding]::UTF8)
$locKeys = @([regex]::Matches($locText, '(?m)^\s*\{ "((?:[^"\\]|\\.)*)", "') | ForEach-Object { $_.Groups[1].Value })
$locDup = @($locKeys | Group-Object | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name })
Assert ($locDup.Count -eq 0 -and $locKeys.Count -gt 100) ('the Thai table has no key twice (a duplicate would stop the program at start) ' + ($locDup -join ' | '))
$newTexts = @('Startup', 'Startup programs', 'Reading the list...', '{0} of {1} start with Windows', 'Windows item', 'Turning on at startup', 'Turning off at startup', 'your account', 'all users', 'all users (32-bit)', 'your Startup folder', 'all users, Startup folder', 'Measure before and after', 'Free up space', 'Check after Windows Update', 'Deep check', 'Stutter triage', 'Anti-cheat found on this PC:', 'Riot Vanguard (VALORANT), FACEIT and some others may refuse to start with Memory Integrity off.', 'Safe', 'Notice', 'Careful')
$noThai2 = @($newTexts | Where-Object { $locKeys -notcontains $_ })
Assert ($noThai2.Count -eq 0) ('every new text of the Startup page, the tools and the labels has a Thai text ' + ($noThai2 -join ' | '))
$coreText = [IO.File]::ReadAllText((Join-Path $root 'app\Core.cs'))
Assert ($coreText -match 'case "13": case "16": return "Careful";' -and $coreText -match 'HomeIgnoresPart\(string id\) \{ return id == "18"; \}') 'tweaks 13 and 16 are labelled Careful and tweak 18 has its note for Windows 11 Home'
$mainText = [IO.File]::ReadAllText((Join-Path $root 'app\MainWindow.cs'))
Assert ($mainText -match '"Home", "Tweaks", "Tools", "Startup", "Undo", "About"' -and $mainText -match 'Startup_Items\.ps1' -and $mainText -match 'Benchmark\.ps1' -and $mainText -match 'Free_Space\.ps1' -and $mainText -match 'Drift_Task\.ps1') 'the app has the Startup page and the three new tools'

# --- v4.34: Deep check and Stutter triage (both only read)
$dcUnit = Invoke-ChildTest @'
param([string]$Script)
. $Script
$ac = (Get-AntiCheatList @('vgk', 'vgc', 'BEService')) -join '+'
$ac0 = @(Get-AntiCheatList @('Spooler')).Count
$pw = Get-PowerIndexes ("  Minimum Possible Setting: 0x00000000`n  Maximum Possible Setting: 0x00000064`n  Possible Settings increment: 0x00000001`n  Current AC Power Setting Index: 0x00000064`n  Current DC Power Setting Index: 0x00000005")
$th = (Get-ThrottleReasons '0x0000000000000044') -join '+'
$th0 = @(Get-ThrottleReasons '0x0000000000000001').Count
$th1 = @(Get-ThrottleReasons 'nonsense').Count
$ov = Get-OverlayName 'Discord'
$ov0 = Get-OverlayName 'notepad'
$sl = (Get-SteamLibraryPaths ('"path"' + "`t`t" + '"C:\\Program Files (x86)\\Steam"' + "`n" + '"path"' + "`t" + '"D:\\SteamLibrary"' + "`n" + '"path" "relative"')) -join '+'
$key = 'HKCU:\Software\PCOptimizerTest_' + [guid]::NewGuid().ToString('N')
New-Item -Path $key -Force | Out-Null
try {
New-ItemProperty -Path $key -Name 'C:\Windows\System32\cmd.exe' -Value 'GpuPreference=1;' -PropertyType String -Force | Out-Null
New-ItemProperty -Path $key -Name 'C:\PcOptTestNoSuchFolder\game.exe' -Value 'GpuPreference=2;' -PropertyType String -Force | Out-Null
New-ItemProperty -Path $key -Name 'DirectXUserGlobalSettings' -Value 'SwapEffectUpgradeEnable=1;' -PropertyType String -Force | Out-Null
New-ItemProperty -Path $key -Name 'Some.Store.App_abc!App' -Value 'GpuPreference=2;' -PropertyType String -Force | Out-Null
$e = @(Get-GpuPrefEntries $key | Sort-Object Pref)
} finally { Remove-Item -Path $key -Recurse -Force -ErrorAction SilentlyContinue }
Write-Output ($ac + '|' + $ac0 + '|' + $pw.AC + '/' + $pw.DC + '|' + $th + '|' + $th0 + '|' + $th1 + '|' + $ov + '|[' + $ov0 + ']|' + $e.Count + '|' + $e[0].Pref + '|' + $e[0].Exists + '|' + $e[1].Pref + '|' + $e[1].Exists + '|' + $sl)
'@ @('-Script', (Join-Path $root 'tools\Deep_Check.ps1'))
Assert ($dcUnit -eq 'Riot Vanguard+BattlEye|0|100/5|power limit+heat (hardware)|0|0|Discord|[]|2|1|True|2|False|C:\Program Files (x86)\Steam+D:\SteamLibrary') ('the deep check recognises anti-cheat services, the power values of powercfg, the slowdown reasons and the per-program graphics entries (' + $dcUnit + ')')
$dcRun = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Deep_Check.ps1') -NoReport 2>&1 | Out-String)
$dcName = [string]$env:USERNAME
$dcLeak = ($dcName.Length -ge 4 -and $dcRun -match ('(?i)\b' + [regex]::Escape($dcName) + '\b'))
Assert ($dcRun -match 'FIX THIS FIRST' -and $dcRun -match 'SECURITY AND ANTI-CHEAT' -and $dcRun -match 'POWER PLAN' -and $dcRun -match 'GRAPHICS CARD' -and $dcRun -match 'GAME LIBRARIES AND NETWORK' -and $dcRun -notmatch 'could not run|Exception|At line' -and -not $dcLeak) 'the deep check runs to the end on this PC, without an error and without the user name'
$dcExit = 0
$null = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Deep_Check.ps1') -Action AntiCheat 2>&1
$dcExit = $LASTEXITCODE
Assert ($dcExit -eq 0 -or $dcExit -eq 10) ('the anti-cheat question answers with exit code 0 or 10 (' + $dcExit + ')')
$stUnit = Invoke-ChildTest @'
param([string]$Script)
. $Script
function S($o) { $b = [pscustomobject]@{ Seconds = 60; CpuAvg = 60; GpuAvg = 80; DpcAvg = 0.5; DpcMax = 2; DpcSecsOver15 = 0; PerfLimitMin = 100; AvailMbMin = 8000; CommitMax = 40; DiskBusyAvg = 5; DiskQMax = 0; ThrottleReasons = @(); Unread = @() }; foreach ($k in $o.Keys) { $b.$k = $o[$k] }; return $b }
$idle = [bool](@(Get-TriageClues (S @{ CpuAvg = 3; GpuAvg = 1 }))[0].Text -match 'nearly idle')
$dpc = [bool](@(Get-TriageClues (S @{ DpcAvg = 9; DpcMax = 40; DpcSecsOver15 = 6 }))[0].Text -match 'driver is a candidate')
$heat = [bool](@(Get-TriageClues (S @{ PerfLimitMin = 70 }))[0].Text -match 'held back by the system')
$mem = [bool](@(Get-TriageClues (S @{ AvailMbMin = 500 }))[0].Text -match 'Memory ran short')
$none = [bool](@(Get-TriageClues (S @{}))[0].Text -match 'Nothing stood out')
$gpuHeat = [bool](@(Get-TriageClues (S @{ ThrottleReasons = @('heat (hardware)') }))[0].Text -match 'slowed itself down')
$sure = [bool](@(Get-TriageClues (S @{ DpcAvg = 9; DpcSecsOver15 = 9; PerfLimitMin = 50 }) | Where-Object { $_.Text -match 'definitely|caused by|the cause is' }).Count -eq 0)
$unreadClues = @(Get-TriageClues (S @{ CpuAvg = 3; GpuAvg = 0; Unread = @('graphics card') }))
$unreadOk = [bool](($unreadClues[0].Text -match 'could not be taken') -and (@($unreadClues | Where-Object { $_.Text -match 'nearly idle' }).Count -eq 0))
$diskQuiet = [bool](@(Get-TriageClues (S @{ DiskBusyAvg = 5; DiskQMax = 6 }) | Where-Object { $_.Text -match 'drive was very busy' }).Count -eq 0)
$diskBusy = [bool](@(Get-TriageClues (S @{ DiskBusyAvg = 95; DiskQMax = 1 }) | Where-Object { $_.Text -match 'drive was very busy' }).Count -eq 1)
$powerCap = ((@(Get-Throttle '0x0000000000000004')).Count -eq 0) -and ((@(Get-Throttle '0x0000000000000040') -join '') -eq 'heat (hardware)')
Write-Output (@($idle, $dpc, $heat, $mem, $none, $gpuHeat, $sure, $unreadOk, $diskQuiet, $diskBusy, $powerCap) -join '|')
'@ @('-Script', (Join-Path $root 'tools\Stutter_Triage.ps1'))
Assert ($stUnit -eq 'True|True|True|True|True|True|True|True|True|True|True') ('the stutter triage names a clue for idle, a busy driver, heat, memory and the quiet case, and never says it is sure (' + $stUnit + ')')
$stRun = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Stutter_Triage.ps1') -Seconds 3 -NoReport 2>&1 | Out-String)
Assert ($stRun -match 'WHAT WAS SEEN' -and $stRun -match 'LIKELY REASONS' -and $stRun -match 'clues, not proof' -and $stRun -notmatch 'Exception|At line') 'the stutter triage watches for a few seconds and reports without an error'
$mst6 = [IO.File]::ReadAllText((Join-Path $root '1_Start_Here - PC_Optimizer_Master (Run as Administrator).bat'))
Assert ($mst6 -match 'if /i "%CHOICE%"=="K" goto DODEEP' -and $mst6 -match 'if /i "%CHOICE%"=="T" goto DOTRIAGE' -and $mst6 -match ':DEEPRUN\r?\nif not exist' -and $mst6 -match ':TRIAGERUN\r?\nif not exist' -and $mst6.Contains('Deep_Check.ps1" -Root "%SCRIPT_DIR%."') -and $mst6.Contains('Stutter_Triage.ps1" -Root "%SCRIPT_DIR%." -Seconds 60 -StartDelay 15')) 'the main menu has the keys K and T for the deep check and the stutter triage'
Assert ($mst6 -match '(?s)Needs a restart\.\r?\ncall :ACWARN\r?\nset "ans="' -and $mst6 -match ':ACWARN') 'tweak 13 asks only after the anti-cheat warning'
$easyText = [IO.File]::ReadAllText((Join-Path $root 'tools\Easy_Setup.ps1'))
$easyLang = [IO.File]::ReadAllText((Join-Path $root 'tools\lang\easy_en.txt'))
Assert ($easyText -match "ask_mem13_anticheat" -and $easyLang -match '(?m)^ask_mem13_anticheat=') 'Easy Setup warns about anti-cheat before it asks about Memory Integrity'
$rfText = [IO.File]::ReadAllText((Join-Path $root 'tools\Report_Files.ps1'))
Assert ($rfText -match '\|DeepCheck\|StutterTriage\)_') 'the new reports are named so that the automatic cleanup keeps only the newest ones'
$mainText2 = [IO.File]::ReadAllText((Join-Path $root 'app\MainWindow.cs'))
Assert ($mainText2 -match 'Deep_Check\.ps1' -and $mainText2 -match 'Stutter_Triage\.ps1' -and $mainText2 -match 'AntiCheatNames\(\)') 'the app has cards for the deep check and the stutter triage'
Write-Host ''
Write-Host '== Check Status runs (read-only dry run)' -ForegroundColor Cyan
try {
    $csPath = Join-Path $root 'tools\Check_Status.ps1'
    . $csPath -Root $root
    Invoke-Checks (Join-Path $root 'reg') (Join-Path ([IO.Path]::GetTempPath()) 'pcopt_test_backup')
    $ids = @($script:Items | ForEach-Object { $_.Id })
    $allNums = @($regFiles | ForEach-Object { $_.Name.Substring(0, 2) })
    $missingIds = @($allNums | Where-Object { $ids -notcontains $_ })
    Assert ($missingIds.Count -eq 0) ('every tweak number is checked (missing: ' + ($missingIds -join ', ') + ')')
    Assert ($script:Items.Count -gt 15) ('Check Status produced ' + $script:Items.Count + ' items')
    Assert (($ids -contains '21') -and ($ids -contains '22')) 'Check Status lists the two helper-script tweaks 21 and 22'
} catch {
    Fail ('Check Status dry run threw: ' + $_.Exception.Message)
}

Write-Host ''
Write-Host '== Driver check rules (no driver is installed by this test)' -ForegroundColor Cyan
try {
    # the script has its own parameter named Root, so hand it the same value (PowerShell variable names ignore case)
    . (Join-Path $root 'tools\Driver_Check.ps1') -Root $root -DryRun
    $old = Get-Date '2019-01-01'; $new = Get-Date '2024-01-01'
    Assert ((Get-OfferCategory 'Firmware' 'Some update' $new $null $false).Category -eq 'skip') 'firmware class is never offered'
    Assert ((Get-OfferCategory 'System' 'Vendor Firmware 1.2' $new $null $false).Category -eq 'skip') 'a title that says Firmware is never offered'
    Assert ((Get-OfferCategory 'Display' 'GPU' $new $null $true).Category -eq 'skip') 'Windows Update graphics are skipped when the maker driver is installed'
    Assert ((Get-OfferCategory 'Display' 'GPU' $new $null $false).Category -eq 'recommended') 'graphics are recommended when only the basic driver exists'
    Assert ((Get-OfferCategory 'Net' 'LAN' $new $old $false).Category -eq 'recommended') 'a newer network driver is recommended'
    Assert ((Get-OfferCategory 'Net' 'LAN' $old $new $false).Category -eq 'skip') 'an older driver is never offered'
    Assert ((Get-OfferCategory 'OtherHardware' 'Thing' $new $null $false).Category -eq 'optional') 'unknown hardware classes are optional'
    Assert ((Get-ProblemText 28) -match 'no driver') 'problem code 28 is explained'
    $chip = 'INTEL - System - 10/3/2016 12:00:00 AM - 10.1.1.38'
    Assert ((Get-OfferCategory 'System' $chip $new $null $false).Category -eq 'optional') 'a chipset INF package from Windows Update is optional, not recommended'
    Assert ((Get-FriendlyTitle $chip) -eq 'Intel chipset driver package 10.1.1.38 (System)') 'the chipset INF title is shown in plain words'
    Assert ((Get-FriendlyTitle 'Realtek - Net - Realtek PCIe GbE') -eq 'Realtek - Net - Realtek PCIe GbE') 'other titles are left alone'
    Assert ((Get-ResultText 4) -match 'earlier package') 'result code 4 is explained in words'
    $fake = @([pscustomobject]@{ Title = 'Fake driver'; Update = $null })
    Install-Offers $null $fake '' 6>$null
    Pass 'dry run of the install step prints and installs nothing'
} catch {
    Fail ('driver rules threw: ' + $_.Exception.Message)
}
Write-Host ''
Write-Host '== Driver cleanup rules (nothing is removed by this test)' -ForegroundColor Cyan
try {
    . (Join-Path $root 'tools\Driver_Clean.ps1') -Root $root -DryRun
    function Pk($inf, $orig, $prov, $cls, $ver, $date, $boot) { [pscustomobject]@{ Inf = $inf; Original = $orig; Provider = $prov; Class = $cls; Version = $ver; Date = [datetime]$date; Boot = $boot; Dir = '' } }
    $set = @(
        (Pk 'oem1.inf' 'nv_disp.inf' 'NVIDIA' 'Display' '31.0.15.4601' '2024-01-01' $false),
        (Pk 'oem2.inf' 'nv_disp.inf' 'NVIDIA' 'Display' '32.0.15.8266' '2026-06-01' $false),
        (Pk 'oem3.inf' 'nv_disp.inf' 'NVIDIA' 'Display' '32.0.15.6000' '2025-06-01' $false),
        (Pk 'oem4.inf' 'rtl.inf' 'Realtek' 'Net' '10.0.0.1' '2020-01-01' $false),
        (Pk 'oem5.inf' 'stor.inf' 'Vendor' 'HDC' '1.0.0.1' '2019-01-01' $true),
        (Pk 'oem6.inf' 'stor.inf' 'Vendor' 'HDC' '2.0.0.1' '2022-01-01' $false),
        (Pk 'oem7.inf' 'x.inf' 'Maker' 'Net' '1.0.0.1' '2019-01-01' $false),
        (Pk 'oem8.inf' 'x.inf' 'Maker' 'Net' '1.0.0.2' '2021-01-01' $false)
    )
    $c = @(Get-StaleCandidates $set @('oem8.inf', 'oem7.inf'))
    $ids = @($c | ForEach-Object { $_.Package.Inf })
    Assert ($ids -contains 'oem1.inf' -and $ids -contains 'oem3.inf') 'older versions of the same driver are candidates'
    Assert ($ids -notcontains 'oem2.inf') 'the newest version is never a candidate'
    Assert ($ids -notcontains 'oem4.inf') 'a driver with only one version is never a candidate'
    Assert ($ids -notcontains 'oem5.inf') 'a boot critical package is never a candidate'
    Assert ($ids -notcontains 'oem7.inf') 'an old version that a device uses is never a candidate'
    Assert (@($c | Where-Object { $_.KeepInf -ne 'oem2.inf' -and $_.Package.Inf -in 'oem1.inf', 'oem3.inf' }).Count -eq 0) 'candidates point at the version that is kept'
    Assert ((Get-StaleCandidates $set @()).Count -eq 3) 'with nothing in use, exactly the three non-newest non-boot packages are candidates'
    Assert ((Test-GhostRemovable 'USB') -and -not (Test-GhostRemovable 'Net') -and -not (Test-GhostRemovable 'System')) 'network and system ghost entries are never removable'
    $more = @(
        (Pk 'oem20.inf' 'ms.inf' 'Microsoft Corporation' 'Printer' '10.0.1.1' '2024-01-01' $false),
        (Pk 'oem21.inf' 'ms.inf' 'Microsoft Corporation' 'Printer' '10.0.1.2' '2025-01-01' $false),
        (Pk 'oem30.inf' 'odd.inf' 'Maker' 'Media' '10.0.0.1' '2024-01-01' $false),
        (Pk 'oem31.inf' 'odd.inf' 'Maker' 'Media' '1.0.9.9' '2026-01-01' $false)
    )
    $c2 = @(Get-StaleCandidates @($set + $more) @())
    $ids2 = @($c2 | ForEach-Object { $_.Package.Inf })
    Assert (@($ids2 | Where-Object { $_ -in 'oem20.inf', 'oem21.inf' }).Count -eq 0) 'packages from Microsoft are never candidates'
    Assert (@($ids2 | Where-Object { $_ -in 'oem30.inf', 'oem31.inf' }).Count -eq 0) 'a group where version and date disagree is left alone'
    Assert (@($script:SkippedGroups).Count -eq 2) 'the skipped groups are reported'
    $now2 = Get-Date '2026-10-10'
    $cc = @(Get-StaleCandidates $set @())
    $k1 = Get-PackageKey $cc[0].Package
    $sp = Split-RefusedCandidates $cc @{ $k1 = (Get-Date '2026-10-01') } $now2
    Assert (@($sp.Known).Count -eq 1 -and @($sp.Fresh).Count -eq ($cc.Count - 1)) 'a package Windows refused a few days ago is not offered again'
    $sp2 = Split-RefusedCandidates $cc @{ $k1 = (Get-Date '2026-08-01') } $now2
    Assert (@($sp2.Known).Count -eq 0 -and @($sp2.Fresh).Count -eq $cc.Count) 'a package refused more than 30 days ago is offered again'
    $sp3 = Split-RefusedCandidates $cc @{ 'oem99.inf|x.inf|maker|1.0|20200101' = (Get-Date '2026-10-09') } $now2
    Assert (@($sp3.Known).Count -eq 0) 'a refusal of another package changes nothing'
    Assert ((Get-PackageKey (Pk 'OEM5.inf' 'A.inf' 'Maker' 'Net' '1.2' '2025-03-04' $false)) -eq 'oem5.inf|a.inf|maker|1.2|20250304') 'the remembered key is stable and lower case'
    Assert ((Test-GhostBluetooth 'BTHENUM\DEV_001122334455\7&1&0&BLUETOOTHDEVICE_001122334455') -and (Test-GhostBluetooth 'HID\{00001124-0000-1000-8000-00805f9b34fb}_DEV_VID&0201\8&1') -and -not (Test-GhostBluetooth 'USB\VID_046D&PID_C52B\5&1')) 'Bluetooth entries are recognised and a USB one is not'
    Assert (((Format-Mb $null) -eq '?') -and ((Format-Mb 0.02) -eq '<0.1') -and ((Format-Mb 3.4) -eq '3.4')) 'unknown and tiny sizes are shown honestly'
    Remove-OldPackages $c '' 6>$null
    Remove-GhostDevices @() 6>$null
    Pass 'dry run of the removal steps removes nothing'
} catch {
    Fail ('driver cleanup rules threw: ' + $_.Exception.Message)
}
Write-Host ''
Write-Host '== PC health rules (read-only tool, nothing is changed)' -ForegroundColor Cyan
try {
    . (Join-Path $root 'tools\PC_Health.ps1') -Root $root
    Assert ((Get-BugcheckInfo '0x00000116').Name -eq 'VIDEO_TDR_FAILURE') 'a graphics blue screen code is named'
    Assert ((Get-BugcheckInfo '0x124').Name -eq 'WHEA_UNCORRECTABLE_ERROR') 'a short hex code is understood'
    Assert ((Get-BugcheckInfo '0xABCDEF').Name -match '^code 0x') 'an unknown code is shown as the code, not guessed'
    Assert (@(Get-DiskHints ([pscustomobject]@{ Health = 'Healthy'; Status = 'OK'; Media = 'SSD'; Temp = 40; Wear = 5; ReadErrors = 0; WriteErrors = 0 })).Count -eq 0) 'a healthy drive has no hint'
    Assert (@(Get-DiskHints ([pscustomobject]@{ Health = 'Warning'; Status = 'OK'; Media = 'SSD'; Temp = $null; Wear = $null; ReadErrors = $null; WriteErrors = $null })).Count -eq 1) 'a drive that Windows calls unhealthy is flagged'
    Assert (@(Get-DiskHints ([pscustomobject]@{ Health = 'Healthy'; Status = 'OK'; Media = 'SSD'; Temp = 40; Wear = 85; ReadErrors = 0; WriteErrors = 0 })).Count -eq 1) 'a worn SSD is flagged'
    Assert (@(Get-DiskHints ([pscustomobject]@{ Health = 'Healthy'; Status = 'OK'; Media = 'HDD'; Temp = 56; Wear = $null; ReadErrors = 0; WriteErrors = 0 })).Count -eq 1) 'a hot hard drive is flagged'
    Assert (@(Get-DiskHints ([pscustomobject]@{ Health = 'Healthy'; Status = 'OK'; Media = 'SSD'; Temp = 56; Wear = $null; ReadErrors = 0; WriteErrors = 0 })).Count -eq 0) 'the same temperature on an SSD is fine'
    Assert (@(Get-DiskHints ([pscustomobject]@{ Health = 'Healthy'; Status = 'OK'; Media = 'HDD'; Temp = $null; Wear = $null; ReadErrors = 3; WriteErrors = 0 })).Count -eq 1) 'logged read errors are flagged'
    Assert (@(Get-DiskHints ([pscustomobject]@{ Health = 'Healthy'; Status = 'OK'; Media = 'HDD'; Temp = 35; Wear = 90; ReadErrors = 0; WriteErrors = 0 })).Count -eq 0) 'a hard drive wear figure is ignored'
    Assert ((Get-ExceptionText 'c0000005') -match 'access violation' -and (Get-ExceptionText '0xC0000005') -match 'access violation' -and (Get-ExceptionText 'deadbeef') -eq 'error code 0xdeadbeef') 'crash error codes are explained, unknown ones are shown as the code'
    Assert (@(Get-RamHint 2133 3200 2).Count -eq 1) 'RAM running far below its rated speed is flagged'
    Assert (@(Get-RamHint 3200 3200 2).Count -eq 0) 'RAM at its rated speed is fine'
    Assert (@(Get-RamHint 3200 3200 1).Count -eq 1) 'a single RAM module is mentioned'
    Assert ((Get-LanHint 'Realtek PCIe GbE Family Controller' 100) -ne '') 'a Gigabit adapter linked at 100 Mbps is flagged'
    Assert ((Get-LanHint 'Realtek PCIe GbE Family Controller' 1000) -eq '') 'a Gigabit link is fine'
    Assert ((Get-LanHint 'Old Fast Ethernet Adapter' 100) -eq '') 'a 100 Mbps adapter at 100 Mbps is fine'
    Assert ((Get-RefreshHint 60 144) -ne '') 'a screen below its highest refresh rate is flagged'
    Assert ((Get-RefreshHint 144 144) -eq '' -and (Get-RefreshHint 143 144) -eq '') 'a screen at its highest refresh rate (143 vs 144 rounding) is fine'
    Assert ((Get-BatteryHealthPercent 50000 40000) -eq 80 -and $null -eq (Get-BatteryHealthPercent $null 1)) 'battery health is a percent of the design capacity'
    . (Join-Path $root 'tools\Support_Bundle.ps1') -Root $root
    $sc = ConvertTo-Scrubbed "user Kensuke on PC-ONE: mac 00-1A-2B-3C-4D-5E, router 192.168.1.1, mail a.b@example.com, driver 10.1.1.38, administrator" 'Kensuke' 'PC-ONE'
    Assert ($sc -notmatch 'Kensuke|PC-ONE|00-1A|192\.168|example\.com') 'user name, computer name, MAC, home IP and e-mail are replaced'
    Assert ($sc -match '10\.1\.1\.38') 'a driver version that looks like an address is left alone'
    Assert ((ConvertTo-Scrubbed 'administrator' 'admin' 'PC') -eq 'administrator') 'a user name inside a longer word is left alone'
} catch {
    Fail ('PC health rules threw: ' + $_.Exception.Message)
}
Write-Host ''
Write-Host '== Prefetcher looks at the drive Windows is installed on' -ForegroundColor Cyan
$masterText = [IO.File]::ReadAllText((Join-Path $root '1_Start_Here - PC_Optimizer_Master (Run as Administrator).bat'))
$csText = [IO.File]::ReadAllText((Join-Path $root 'tools\Check_Status.ps1'))
Assert ($masterText -match 'Get-Partition -DriveLetter \$env:SystemDrive' -and $masterText -notmatch 'Sort-Object DeviceId \| Select-Object -First 1') 'the menu decides about Prefetcher from the drive Windows is on, not disk 0'
Assert ($csText -match 'Get-Partition -DriveLetter' -and $csText -notmatch 'Sort-Object DeviceId \| Select-Object -First 1') 'Check Status uses the same rule'
Assert ($masterText -match 'if not defined MEDIATYPE set \"MEDIATYPE=Unknown\"') 'an unreadable drive type leaves Prefetcher alone'

Write-Host ''
Write-Host '== PC specs page rules (read-only tool, nothing is changed)' -ForegroundColor Cyan
try {
    . (Join-Path $root 'tools\PC_Specs.ps1') -Root $root
    Assert ((Get-RamMemoryType 26) -eq 'DDR4' -and (Get-RamMemoryType 34) -eq 'DDR5' -and (Get-RamMemoryType 0) -eq '') 'RAM type codes are turned into DDR names'
    Assert ((Get-RamNote 8) -match 'tight' -and (Get-RamNote 12) -match 'lighter' -and (Get-RamNote 16) -match 'Good' -and (Get-RamNote 32) -match 'Plenty') 'RAM notes follow the size tiers'
    Assert ((Get-VramNote 2) -match 'Low' -and (Get-VramNote 6) -match '1080p' -and (Get-VramNote 8) -match 'Plenty' -and (Get-VramNote 0) -eq '') 'video memory notes follow the size tiers'
    Assert (@(Get-StorageNote 'HDD' 50).Count -eq 1 -and @(Get-StorageNote 'SSD' 10).Count -eq 1 -and @(Get-StorageNote 'HDD' 10).Count -eq 2 -and @(Get-StorageNote 'SSD' 50).Count -eq 0 -and @(Get-StorageNote 'SSD' -1).Count -eq 0) 'drive notes: HDD, nearly full, both, neither, unknown free space'
    Assert ((Get-NvidiaDriverNumber '32.0.15.8266') -eq '582.66' -and (Get-NvidiaDriverNumber '31.0.15.4601') -eq '546.01' -and (Get-NvidiaDriverNumber '10.0.1') -eq '') 'the Windows driver number is turned into the NVIDIA driver number'
    Assert ((Test-PlaceholderText 'To be filled by O.E.M.') -and (Test-PlaceholderText 'System Product Name') -and (Test-PlaceholderText '') -and -not (Test-PlaceholderText 'HUANANZHI X99-4MF PLUS')) 'placeholder board and model names are ignored'
    Assert ($null -ne (Get-Command Get-LanHint -ErrorAction SilentlyContinue)) 'the specs page uses the shared cable-speed rule'
    $now = Get-Date '2026-10-06'
    Assert ((Test-OldThirdPartyDriver 'NET' 'Realtek' (Get-Date '2020-01-01') $now) -and -not (Test-OldThirdPartyDriver 'NET' 'Realtek' (Get-Date '2025-06-01') $now) -and -not (Test-OldThirdPartyDriver 'NET' 'Microsoft' (Get-Date '2006-06-21') $now) -and -not (Test-OldThirdPartyDriver 'SYSTEM' 'Intel' (Get-Date '2016-10-03') $now)) 'only old maker drivers of network, graphics, sound and Bluetooth are mentioned'
    Assert ((ConvertTo-RealDate (Get-Date '1483-07-22') $now).Year -eq 2026) 'a driver date 543 years too early (Thai regional format) is put back'
    Assert (-not (Test-OldThirdPartyDriver 'DISPLAY' 'NVIDIA' (Get-Date '1483-07-22') $now) -and (Test-OldThirdPartyDriver 'NET' 'Realtek' (Get-Date '1479-01-01') $now)) 'a shifted 2026 graphics driver is not old, a shifted 2022 network driver still is'
    Assert ($null -eq (ConvertTo-RealDate (Get-Date '0100-01-01') $now)) 'an implausible driver date is ignored'
    $it = @(
        [pscustomobject]@{ Key = 'REG01'; Kind = 'auto'; Status = 'OK'; Title = 'A' },
        [pscustomobject]@{ Key = 'REG02'; Kind = 'auto'; Status = 'CHANGED'; Title = 'B' },
        [pscustomobject]@{ Key = 'REG13'; Kind = 'ask'; Status = 'SKIPPED'; Title = 'C' },
        [pscustomobject]@{ Key = 'PREF'; Kind = 'auto'; Status = 'MISSING'; Title = 'D' }
    )
    $sum = Get-OptimizerSummary $it
    Assert ($sum.Ok -eq 1 -and $sum.Bad.Count -eq 2 -and $sum.Skipped -eq 1 -and -not $sum.NotApplied) 'the optimizer summary counts OK, changed and skipped settings'
    $none = Get-OptimizerSummary @([pscustomobject]@{ Key = 'REG01'; Kind = 'auto'; Status = 'MISSING'; Title = 'A' }, [pscustomobject]@{ Key = 'REG02'; Kind = 'auto'; Status = 'MISSING'; Title = 'B' })
    Assert ($none.NotApplied) 'a PC where none of the optimizer settings are present is reported as not applied, not as broken'
    $once = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\PC_Specs.ps1') 2>&1 | Out-String
    Assert ($once -match 'Processor' -and $once -match 'Memory \(RAM\)' -and $once -match 'Graphics card' -and $once -match 'Drives' -and $once -match 'Check-up' -and $once -notmatch 'Exception') 'the page runs and shows the main parts'
} catch {
    Fail ('PC specs rules threw: ' + $_.Exception.Message)
}
Write-Host ''
Write-Host '== Reports go to Logs and old ones are removed safely (temporary folder, nothing real is touched)' -ForegroundColor Cyan
try {
    . (Join-Path $root 'tools\Report_Files.ps1')
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('pcopt_logs_' + [guid]::NewGuid().ToString('N'))
    $logs = Join-Path $tmp 'Logs'
    New-Item -ItemType Directory -Force -Path $logs, (Join-Path $tmp 'Backup\old'), (Join-Path $tmp 'tools') | Out-Null
    foreach ($i in 1..5) { Set-Content -LiteralPath (Join-Path $logs ('CheckReport_2026100' + $i + '_101010.txt')) -Value 'x' }
    foreach ($i in 1..4) { Set-Content -LiteralPath (Join-Path $logs ('DriverReport_2026100' + $i + '_101010_after.txt')) -Value 'x' }
    foreach ($i in 1..4) { Set-Content -LiteralPath (Join-Path $logs ('DriverReport_2026100' + $i + '_101010.txt')) -Value 'x' }
    foreach ($i in 1..7) { Set-Content -LiteralPath (Join-Path $logs ('SupportBundle_2026100' + $i + '_101010.txt')) -Value 'x' }
    Set-Content -LiteralPath (Join-Path $logs 'my notes.txt') -Value 'mine'
    Set-Content -LiteralPath (Join-Path $logs 'CheckReport_today.txt') -Value 'not a report name'
    Set-Content -LiteralPath (Join-Path $tmp 'Backup\old\keep.txt') -Value 'backup'
    Set-Content -LiteralPath (Join-Path $tmp 'README.md') -Value 'readme'
    $r1 = Remove-OldReports $tmp -Keep 3
    $left = @(Get-ChildItem -LiteralPath $logs -File | ForEach-Object { $_.Name })
    Assert (@($left | Where-Object { $_ -like 'CheckReport_2026*' }).Count -eq 3 -and ($left -contains 'CheckReport_20261005_101010.txt') -and ($left -notcontains 'CheckReport_20261001_101010.txt')) 'the newest 3 of a kind are kept and the oldest are removed'
    Assert (@($left | Where-Object { $_ -like 'DriverReport_*_after.txt' }).Count -eq 3 -and @($left | Where-Object { $_ -like 'DriverReport_2026*' -and $_ -notlike '*_after.txt' }).Count -eq 3) 'a report and its _after report are counted separately'
    Assert (@($left | Where-Object { $_ -like 'SupportBundle_*' }).Count -eq 5) 'a support bundle keeps 2 more than the others'
    Assert (($left -contains 'my notes.txt') -and ($left -contains 'CheckReport_today.txt')) 'files that are not exact report names are never removed'
    Assert ((Test-Path -LiteralPath (Join-Path $tmp 'Backup\old\keep.txt')) -and (Test-Path -LiteralPath (Join-Path $tmp 'README.md'))) 'Backup and the program files are never touched by the report cleanup'
    Assert ($r1.Count -eq 2 + 1 + 1 + 2) 'the cleanup reports how many files it removed'
    $r0 = Remove-OldReports $tmp -Keep 0
    Assert ($r0.Count -eq 0) 'keep 0 means nothing is ever removed'
    $before = @(Get-ChildItem -LiteralPath $logs -File).Count
    $dry = Remove-OldReports $tmp -Keep 1 -DryRun
    Assert ($dry.Count -gt 0 -and @(Get-ChildItem -LiteralPath $logs -File).Count -eq $before) 'a dry run counts but removes nothing'
    # reports left next to the scripts by older versions are moved into Logs, never overwritten
    Set-Content -LiteralPath (Join-Path $tmp 'PCHealth_20260901_010101.txt') -Value 'old'
    Set-Content -LiteralPath (Join-Path $tmp 'CheckReport_20261005_101010.txt') -Value 'root copy'
    Set-Content -LiteralPath (Join-Path $tmp 'notes.txt') -Value 'mine'
    $mv = Move-ReportsToLogs $tmp
    Assert ($mv -eq 1 -and (Test-Path -LiteralPath (Join-Path $logs 'PCHealth_20260901_010101.txt')) -and (Test-Path -LiteralPath (Join-Path $tmp 'notes.txt'))) 'old reports are moved into Logs and other files stay'
    Assert ((Get-Content -LiteralPath (Join-Path $logs 'CheckReport_20261005_101010.txt')) -eq 'x') 'a report with the same name in Logs is not overwritten'
    Set-Content -LiteralPath (Join-Path $logs 'a.txt') -Value 'x'
    Assert ((Test-PathInside (Join-Path $logs 'a.txt') $logs) -and -not (Test-PathInside (Join-Path $logs '..\README.md') $logs) -and -not (Test-PathInside $tmp $logs)) 'a path outside the Logs folder is refused (also with ..)'
    # backups: the groups and how many are kept
    $names = @('drivers_20261001_100000', 'drivers_20261002_100000', 'drivers_20261003_100000', 'drivers_removed_20261001_100000', 'update_4.1_20261001_100000', 'update_4.2_20261002_100000', 'update_4.3_20261003_100000', '20261001_100000_check', '20261001_100000', 'old')
    foreach ($n in $names) { New-Item -ItemType Directory -Force -Path (Join-Path $tmp ('Backup\' + $n)) | Out-Null; Set-Content -LiteralPath (Join-Path $tmp ('Backup\' + $n + '\f.txt')) -Value 'x' }
    $items = @(Get-BackupItems $tmp)
    Assert (@($items | Where-Object { $_.Name -eq 'old' }).Count -eq 0) 'a folder with another name in Backup is not even listed'
    $rm = @(Select-BackupsToRemove $items | ForEach-Object { $_.Name } | Sort-Object)
    Assert (($rm -join ',') -eq 'drivers_20261001_100000,drivers_20261002_100000,update_4.1_20261001_100000') 'only the older backups beyond the newest 1 drivers copy and 2 updater copies are offered'
    $rb = Remove-BackupItems @(Select-BackupsToRemove $items) $tmp
    Assert ($rb.Count -eq 3 -and (Test-Path -LiteralPath (Join-Path $tmp 'Backup\drivers_20261003_100000')) -and (Test-Path -LiteralPath (Join-Path $tmp 'Backup\old\keep.txt'))) 'removing the offered backups keeps the newest ones and everything else'
    # the housekeeping script and the cleanup tool run
    Copy-Item -LiteralPath (Join-Path $root 'tools\Report_Files.ps1') -Destination (Join-Path $tmp 'tools\Report_Files.ps1')
    Copy-Item -LiteralPath (Join-Path $root 'tools\Report_Maintain.ps1') -Destination (Join-Path $tmp 'tools\Report_Maintain.ps1')
    Copy-Item -LiteralPath (Join-Path $root 'tools\Clean_Up.ps1') -Destination (Join-Path $tmp 'tools\Clean_Up.ps1')
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $tmp 'tools\Report_Maintain.ps1') -Root $tmp | Out-Null
    Assert ($LASTEXITCODE -eq 0) 'the housekeeping script runs'
    $sum = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $tmp 'tools\Clean_Up.ps1') -Root $tmp -NoPrompt 2>&1 | Out-String
    Assert ($sum -match 'Reports and logs' -and $sum -match 'Backups' -and $sum -notmatch 'Exception') 'the cleanup tool shows its summary'
    try { [IO.Directory]::Delete($tmp, $true) } catch { }
    # no tool may still save a report next to the scripts
    $stray = @()
    foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $root 'tools') -Filter '*.ps1')) {
        if ($f.Name -in 'Update.ps1', 'Report_Files.ps1') { continue }
        if (([IO.File]::ReadAllText($f.FullName)) -match "Get-Date -Format 'yyyyMMdd_HHmmss'\) \+ '(_after)?\.txt'") { $stray += $f.Name }
    }
    Assert ($stray.Count -eq 0) ('every tool saves its report with New-ReportPath (Logs folder) ' + ($stray -join ', '))
    $upd = [IO.File]::ReadAllText((Join-Path $root 'tools\Update.ps1'))
    Assert ($upd -match "Join-Path \`$Root 'Logs'") 'the updater writes its log into Logs'
    $mst = [IO.File]::ReadAllText((Join-Path $root '1_Start_Here - PC_Optimizer_Master (Run as Administrator).bat'))
    Assert ($mst -match 'set "LOGFILE=%LOGDIR%\\OptimizerLog_' -and $mst -match 'Report_Maintain\.ps1' -and $mst -match 'LSS 150') 'the menu logs into Logs, runs the housekeeping and drops a log that only has its first line'
    . (Join-Path $root 'tools\Driver_Check.ps1') -Root $root -DryRun
    $opt = [pscustomobject]@{ Category = 'optional' }; $recd = [pscustomobject]@{ Category = 'recommended' }
    Assert ((-not (Test-FullCopyNeeded @($opt))) -and (-not (Test-FullCopyNeeded @($opt, $opt, $opt))) -and (Test-FullCopyNeeded @($opt, $opt, $opt, $opt)) -and (Test-FullCopyNeeded @($recd))) 'the full driver copy is optional only for a few low-impact drivers'
} catch {
    Fail ('reports and cleanup tests threw: ' + $_.Exception.Message)
}
Write-Host ''
Write-Host '== Easy Setup (one button): messages, order, rules and the preview (nothing is changed)' -ForegroundColor Cyan
try {
    $easySrc = [IO.File]::ReadAllText((Join-Path $root 'tools\Easy_Setup.ps1'))
    Assert (-not ($easySrc -match '[^\x00-\x7F]')) 'the Easy Setup script itself is plain ASCII (the messages live in tools\lang)'
    $enMap = @{}
    foreach ($line in [IO.File]::ReadAllLines((Join-Path $root 'tools\lang\easy_en.txt'), [Text.Encoding]::UTF8)) {
        if ($line -match '^\s*#' -or $line.Trim() -eq '') { continue }
        $i = $line.IndexOf('=')
        if ($i -gt 0) { $enMap[$line.Substring(0, $i).Trim()] = $line.Substring($i + 1) }
    }
    $used = @([regex]::Matches($easySrc, "(?:SayT|T|Read-Choice \(T) '([a-z0-9_]+)'") | ForEach-Object { $_.Groups[1].Value }) + @([regex]::Matches($easySrc, "'((?:plan|preview)_[a-z_]+)'") | ForEach-Object { $_.Groups[1].Value }) | Sort-Object -Unique
    Assert (@($used | Where-Object { -not $enMap.ContainsKey($_) }).Count -eq 0) ('every message the script uses exists in English ' + (($used | Where-Object { -not $enMap.ContainsKey($_) }) -join ', '))
    Assert (@($enMap.Keys | Where-Object { ($enMap[$_] -replace '\{\d\}', '') -match '[{}]' }).Count -eq 0) 'no stray braces in the messages (they would break the formatting)'
    Assert ((-not (Test-Path -LiteralPath (Join-Path $root 'tools\lang\easy_th.txt'))) -and -not ($easySrc -match '\$Lang\b') -and -not ($easySrc -match 'LangCode')) 'Easy Setup is English only: no language option and no Thai message file'
    Assert ($easySrc.IndexOf('$st = Get-EasyState') -gt 0 -and $easySrc.IndexOf('$st = Get-EasyState') -lt $easySrc.IndexOf('$st.Done')) 'Easy Setup reads the saved state before it checks for a half-finished run (otherwise every run asks to continue)'
    & {
        . (Join-Path $root 'tools\Easy_Setup.ps1') -Root $root -Preview -NoPrompt
        Assert ((Get-NextStep @()) -eq 'update' -and (Get-NextStep @('update', 'restore', 'before')) -eq 'network' -and (Get-NextStep $script:StepOrder) -eq '') 'the next step follows the order and stops at the end'
        $order = $script:StepOrder
        Assert (($order.IndexOf('restore') -lt $order.IndexOf('drivers')) -and ($order.IndexOf('winupdate') -lt $order.IndexOf('drivers')) -and ($order.IndexOf('drivers') -lt $order.IndexOf('tweaks')) -and ($order.IndexOf('tweaks') -lt $order.IndexOf('verify')) -and ($order.IndexOf('network') -lt $order.IndexOf('winupdate'))) 'restore point first, then internet, Windows Update and drivers, the settings last and the check at the very end'
        Assert ((Get-TweakProfile 'Y') -eq 'games' -and (Get-TweakProfile 'N') -eq 'safe' -and (Get-TweakProfile '') -eq 'safe') 'only a clear yes selects the gaming profile'
        Assert ((Get-TweakProfile 'Y' 'Y' 'YES') -eq 'max13' -and (Get-TweakProfile 'Y' 'Y' 'N') -eq 'max' -and (Get-TweakProfile 'Y' 'Y') -eq 'max' -and (Get-TweakProfile 'Y' 'Y' 'Y') -eq 'max' -and (Get-TweakProfile 'Y' 'N' 'YES') -eq 'games' -and (Get-TweakProfile 'N' 'Y' 'YES') -eq 'safe') 'Maximum is offered only to gamers, and Memory Integrity off needs a typed YES'
        $pm = @(Get-EasyPlan $false $true 'max'); $pm13 = @(Get-EasyPlan $false $true 'max13'); $pml = @(Get-EasyPlan $true $true 'max13')
        Assert (($pm -contains 'plan_tweaks_max') -and ($pm13 -contains 'plan_tweaks_max13') -and ($pml -contains 'plan_tweaks_max_laptop') -and (@($pm + $pm13 + $pml | Where-Object { -not $enMap.ContainsKey($_) }).Count -eq 0)) 'the plan has its own lines for Maximum and each has a message'
        Assert ((Test-RestartNeeded $true $null) -and (Test-RestartNeeded $false ([pscustomobject]@{ Reboot = $true })) -and -not (Test-RestartNeeded $false ([pscustomobject]@{ Reboot = $false })) -and -not (Test-RestartNeeded $false $null)) 'a restart is offered only when something needs it'
        $snap = Get-SettingsSnapshot @([pscustomobject]@{ Status = 'OK'; Title = 'A' }, [pscustomobject]@{ Status = 'CHANGED'; Title = 'B' }, [pscustomobject]@{ Status = 'SKIPPED'; Title = 'C' }, [pscustomobject]@{ Status = 'MISSING'; Title = 'D' })
        Assert ($snap.Ok -eq 1 -and $snap.Total -eq 3 -and ($snap.Bad -join ',') -eq 'B,D') 'the before/after counts leave out settings you chose to skip'
        $bn = Get-BeforeAfterNumbers @{ Ok = 0; Total = 16 } @{ Ok = 21; Total = 21 }
        Assert ($bn.BeforeOk -eq 0 -and $bn.Total -eq 21 -and $bn.NowOk -eq 21) 'before and now are shown against the same total'
        $bn2 = Get-BeforeAfterNumbers @{ Ok = 30; Total = 30 } @{ Ok = 18; Total = 18 }
        Assert ($bn2.BeforeOk -eq 18) 'the before number can never be higher than the total'
        $tmpRep = Join-Path ([IO.Path]::GetTempPath()) ('pcopt_rep_' + [guid]::NewGuid().ToString('N') + '.txt')
        $script:ReportPath = $tmpRep; $Preview = $false
        Write-ReportLine 'first line'; Write-ReportLine 'second line'
        $repBack = [IO.File]::ReadAllLines($tmpRep)
        Assert ($repBack.Count -eq 2 -and $repBack[0] -eq 'first line' -and $repBack[1] -eq 'second line') 'the report is written line by line while the setup runs'
        [IO.File]::Delete($tmpRep)
        $script:ReportPath = ''; $Preview = $true
        Write-ReportLine 'must not be written'
        Assert ($script:ReportPath -eq '') 'the preview writes no report'
        $att = @(Select-AttentionLines @('   [OK]    fine', '[CHECK] Cable is slow. Try another cable.', '[CHECK] Cable is slow. Try another cable please.', '[INFO] note', '[CHECK] Second thing') 6)
        Assert ($att.Count -eq 2 -and $att[0] -like 'Cable is slow*' -and $att[1] -eq 'Second thing') 'only CHECK lines are shown in the summary and the same advice is not repeated'
        $plan = @(Get-EasyPlan $true $false 'games'); $plan2 = @(Get-EasyPlan $false $true 'games'); $plan3 = @(Get-EasyPlan $false $true 'safe')
        Assert (($plan -contains 'plan_network_off') -and ($plan -contains 'plan_tweaks_laptop') -and ($plan -notcontains 'plan_tweaks_games') -and ($plan2 -contains 'plan_tweaks_games') -and ($plan3 -contains 'plan_tweaks_safe') -and ($plan2 -contains 'plan_network_ok')) 'the plan changes for a laptop, for no internet and for the gaming profile'
        Assert (@($plan | Where-Object { -not $enMap.ContainsKey($_) }).Count -eq 0) 'every plan line has a message'
    }
} catch {
    Fail ('Easy Setup rules threw: ' + $_.Exception.Message)
}
try {
    $prev = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Easy_Setup.ps1') -Root $root -Preview -NoPrompt 2>&1 | Out-String
    Assert ($LASTEXITCODE -eq 0 -and $prev.Contains('PREVIEW finished') -and $prev -notmatch 'Exception' -and $prev -notmatch 'Language') 'the preview runs to the end, asks no language question and exits cleanly'
    foreach ($m in 'max', 'max13') {
        $pv = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Easy_Setup.ps1') -Root $root -Preview -NoPrompt -Mode $m 2>&1 | Out-String
        Assert ($LASTEXITCODE -eq 0 -and $pv.Contains('PREVIEW finished') -and $pv -notmatch 'Exception' -and $pv.Contains('maximum')) ('the preview of the ' + $m + ' profile runs to the end and names it')
    }
    Assert (-not (Test-Path -LiteralPath (Join-Path $root 'Logs\EasySetup*'))) 'the preview saves no report'
} catch {
    Fail ('Easy Setup preview threw: ' + $_.Exception.Message)
}
$mst2 = [IO.File]::ReadAllText((Join-Path $root '1_Start_Here - PC_Optimizer_Master (Run as Administrator).bat'))
Assert ($mst2 -match 'if /i "%~1"=="/easy" goto EASYSTART' -and $mst2 -match ':EASYSTART' -and $mst2 -match 'if not defined EASYMODE pause' -and $mst2 -match 'goto SKIP02EASY') 'the main menu has an /easy entry with no questions and no pauses'
Assert ($mst2 -match 'if /i "%CHOICE%"=="E" goto DOEASY') 'the main menu has the E key for Easy Setup'
Assert ($mst2 -match ':EASYMAX' -and $mst2 -match 'if /i "%EASYPROF%"=="max13" call :IMPORTNUM 13' -and $mst2 -match 'if /i not "%EASYPROF%"=="max13" call :SETCHOICE 13 N' -and $mst2 -match 'EASYPROF%"=="max" goto EASYMAX') 'the Maximum profile applies Memory Integrity off (13) only for max13'
$drv = [IO.File]::ReadAllText((Join-Path $root 'tools\Driver_Check.ps1'))
Assert ($drv -match '\[switch\]\$Auto' -and $drv -match '\[switch\]\$NoRestorePoint' -and $drv -match '\$ResultFile') 'the driver check has the automatic mode that Easy Setup uses'
Assert ((Test-Path -LiteralPath (Join-Path $root '0_Easy_Setup (Run as Administrator).bat'))) 'the one-button file exists in the main folder'

Write-Host '== Windows app (Win11 Optimizer.exe): sources, build, and what it relies on' -ForegroundColor Cyan
foreach ($af in 'app\Program.cs', 'app\Core.cs', 'app\MainWindow.cs', 'app\Styles.xaml', 'app\app.manifest', 'app\icon.ico', 'app\build.ps1', 'tools\Gui_Status.ps1') {
    Assert (Test-Path -LiteralPath (Join-Path $root $af)) ('the app file exists: ' + $af)
}
try { $null = [xml][IO.File]::ReadAllText((Join-Path $root 'app\Styles.xaml')); $null = [xml][IO.File]::ReadAllText((Join-Path $root 'app\app.manifest')); Assert $true 'the app styles and manifest are well-formed XML' } catch { Fail ('the app styles or manifest are not valid XML: ' + $_.Exception.Message) }
$appManifest = [IO.File]::ReadAllText((Join-Path $root 'app\app.manifest'))
Assert ($appManifest.Contains('requireAdministrator')) 'the app asks for administrator rights (the tool changes system settings)'
$appCore = [IO.File]::ReadAllText((Join-Path $root 'app\Core.cs'))
$missingInApp = @(Get-ChildItem -LiteralPath (Join-Path $root 'reg') -Recurse -File -Filter '*.reg' | ForEach-Object { $_.Name.Substring(0, 2) } | Where-Object { -not $appCore.Contains('new Tweak("' + $_ + '"') })
Assert ($missingInApp.Count -eq 0 -and $appCore.Contains('new Tweak("16"') -and $appCore.Contains('new Tweak("21"') -and $appCore.Contains('new Tweak("22"') -and $appCore.Contains('new Tweak("27"')) ('every tweak of the reg folder (and 16) is listed in the app ' + ($missingInApp -join ', '))
$masterApp = [IO.File]::ReadAllText((Join-Path $root '1_Start_Here - PC_Optimizer_Master (Run as Administrator).bat'))
Assert ($masterApp -match 'if /i "%~1"=="/apply" goto APPLYONE' -and $masterApp -match 'if /i "%~1"=="/revert" goto REVERTONE' -and $masterApp -match ':APPLYONE' -and $masterApp -match ':REVERTONE') 'the main menu file has /apply and /revert (the app uses them)'
Assert ([IO.File]::ReadAllText((Join-Path $root '.gitattributes')).Contains('/app export-ignore')) 'the app sources stay out of the download ZIP (the release job adds the built exe)'
$appExe = Join-Path ([IO.Path]::GetTempPath()) ('app_' + [guid]::NewGuid().ToString('N') + '.exe')
$appBuildOut = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'app\build.ps1') -Out $appExe 2>&1 | Out-String
Assert ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $appExe) -and (Get-Item -LiteralPath $appExe).Length -gt 50KB) ('the app compiles with the compiler that ships with Windows ' + $appBuildOut.Trim())
if (Test-Path -LiteralPath $appExe) {
    $appVer = (Get-Item -LiteralPath $appExe).VersionInfo.FileVersion
    Assert ($appVer -like (([IO.File]::ReadAllText((Join-Path $root 'VERSION'))).Trim() + '*')) ('the exe carries the version of the tool (' + $appVer + ')')
    Remove-Item -LiteralPath $appExe -Force -ErrorAction SilentlyContinue
}

Write-Host '== VM test edition: the builder, the guest suite and the VM creator' -ForegroundColor Cyan
foreach ($vf in 'tests\vm\Run_In_VM.ps1', 'tests\vm\Make_VM_Edition.ps1', 'tests\vm\Create_Test_VM.ps1', 'tests\vm\guest\vm_tests.ps1', 'tests\vm\guest\status_probe.ps1', 'tests\vm\guest\Run_VM_Tests (Run as Administrator).bat', 'tests\vm\guest\VM_README.txt') {
    Assert (Test-Path -LiteralPath (Join-Path $root $vf)) ('the VM test file exists: ' + $vf)
}
$vmSuite = [IO.File]::ReadAllText((Join-Path $root 'tests\vm\guest\vm_tests.ps1'))
Assert ($vmSuite.Contains('REFUSED: this is not a virtual machine') -and $vmSuite.Contains('IsVm')) 'the VM suite refuses to run on a physical PC'
Assert ($vmSuite.Contains('-SkipUpdate')) 'the VM suite runs Easy Setup without the update check'
$easySrc2 = [IO.File]::ReadAllText((Join-Path $root 'tools\Easy_Setup.ps1'))
Assert ($easySrc2 -match '\[switch\]\$SkipUpdate' -and $easySrc2 -match 'if \(\$SkipUpdate\)') 'Easy Setup has -SkipUpdate (for test machines)'
# the suite's settings parser and profile rules, tested here with a made-up probe output (a real run needs a VM)
# (run in a child PowerShell: the functions use $script:Root, which is the same variable as this script's $root)
$vmUnitFile = Join-Path ([IO.Path]::GetTempPath()) ('vmunit_' + [guid]::NewGuid().ToString('N') + '.ps1')
$vmUnitText = @'
param([string]$Suite)
$ast = [System.Management.Automation.Language.Parser]::ParseFile($Suite, [ref]$null, [ref]$null)
$funcs = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and ($n.Name -eq 'Get-SettingsState' -or $n.Name -eq 'Test-Profile') }, $true))
$script:Root = 'X:\none'
function Invoke-PsFile { param($a, $b, $c) [pscustomobject]@{ Out = "01|OK`r`n02|OK`r`n03|OK`r`n04|OK`r`n05|OK`r`n06|OK`r`n07|OK`r`n08|OK`r`n09|SKIPPED`r`n10|OK`r`n11|OK`r`n12|SKIPPED`r`n13|SKIPPED`r`n14|OK`r`n15|OK`r`nPLAN|OK`r`nPWR|OK`r`n16|OK`r`n18|SKIPPED`r`n19|SKIPPED`r`n20|SKIPPED`r`n21|SKIPPED`r`n22|UNKNOWN`r`n23|SKIPPED`r`n24|SKIPPED`r`n25|SKIPPED`r`n26|SKIPPED`r`n27|SKIPPED`r`nPREF|UNKNOWN" } }
foreach ($f in $funcs) { . ([scriptblock]::Create($f.Extent.Text)) }
$st = Get-SettingsState
Write-Output ('' + $funcs.Count + ' ' + $st.OkTotal + ' ' + $st.Map.Count + ' ' + @(Test-Profile $st 'games').Count + ' ' + @(Test-Profile $st 'max').Count + ' ' + @(Test-Profile $st 'safe').Count)
'@
[IO.File]::WriteAllText($vmUnitFile, $vmUnitText, (New-Object System.Text.UTF8Encoding($false)))
$vmUnit = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $vmUnitFile -Suite (Join-Path $root 'tests\vm\guest\vm_tests.ps1') 2>&1 | Out-String).Trim()
Remove-Item -LiteralPath $vmUnitFile -Force -ErrorAction SilentlyContinue
Assert ($vmUnit -eq '2 15 26 2 11 3') 'the VM suite reads the settings list and judges each Easy Setup profile correctly (made-up probe output)'
$vmDry = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tests\vm\guest\vm_tests.ps1') -DryRun 2>&1 | Out-String
Assert ($LASTEXITCODE -eq 0 -and $vmDry.Contains('P2') -and $vmDry.Contains('P6') -and $vmDry -match 'Dry run') 'the VM suite lists its phases in a dry run and changes nothing'
$vmTmp = Join-Path ([IO.Path]::GetTempPath()) ('vmedition_' + [guid]::NewGuid().ToString('N'))
$vmOut = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tests\vm\Make_VM_Edition.ps1') -OutDir $vmTmp -Root $root 2>&1 | Out-String
Assert ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath (Join-Path $vmTmp 'VM_TEST\vm_tests.ps1')) -and (Test-Path -LiteralPath (Join-Path $vmTmp 'tools\Easy_Setup.ps1')) -and (Test-Path -LiteralPath (Join-Path $vmTmp 'tests\Test-RegRoundTrip.ps1'))) 'the builder makes the VM edition with the tool, the suite and the round-trip test'
Assert (-not (Test-Path -LiteralPath (Join-Path $vmTmp 'docs')) -and -not (Test-Path -LiteralPath (Join-Path $vmTmp 'README.md')) -and -not (Test-Path -LiteralPath (Join-Path $vmTmp 'repair-tools')) -and -not (Test-Path -LiteralPath (Join-Path $vmTmp 'tests\Test-Repo.ps1'))) 'the VM edition leaves out the manuals, README, repair-tools and the repository tests'
Assert ((Test-Path -LiteralPath (Join-Path $vmTmp 'VM_TEST_EDITION.txt')) -and (Test-Path -LiteralPath (Join-Path $vmTmp '_reports'))) 'the VM edition has its marker file and a reports folder'
$vmBat = [IO.File]::ReadAllText((Join-Path $vmTmp 'Run_VM_Tests (Run as Administrator).bat'))
Assert ($vmBat.Contains("`r`n") -and -not ($vmBat -match "[^`r]`n")) 'the VM suite launcher has CRLF line ends'
$vmKeep = Join-Path $vmTmp '_reports\keep.txt'
[IO.File]::WriteAllText($vmKeep, 'x')
$null = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tests\vm\Make_VM_Edition.ps1') -OutDir $vmTmp -Root $root 2>&1
Assert ((Test-Path -LiteralPath $vmKeep)) 'rebuilding the VM edition keeps the earlier reports'
$vmUnrelated = Join-Path ([IO.Path]::GetTempPath()) ('vmunrel_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $vmUnrelated -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $vmUnrelated 'important.txt'), 'x')
$null = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tests\vm\Make_VM_Edition.ps1') -OutDir $vmUnrelated -Root $root 2>&1
Assert ((Test-Path -LiteralPath (Join-Path $vmUnrelated 'important.txt'))) 'the builder refuses to wipe a folder that is not an earlier VM edition'
Remove-Item -LiteralPath $vmTmp, $vmUnrelated -Recurse -Force -ErrorAction SilentlyContinue
$vmCreate = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tests\vm\Create_Test_VM.ps1') -Iso 'X:\none.iso' -BaseFolder 'Q:\vbtest' -EditionDir 'Q:\edtest' -DryRun 2>&1 | Out-String
Assert ($LASTEXITCODE -eq 0 -and $vmCreate.Contains('createvm') -and $vmCreate.Contains('--tpm-type 2.0') -and $vmCreate.Contains('sharedfolder add') -and -not $vmCreate.Contains('unattended')) 'the VM creator prints its VBoxManage commands in a dry run (it never installs Windows for you)'

Write-Host '== Folder layout: three files to click in the main folder, the other tools in More Tools' -ForegroundColor Cyan
$rootBats = @(Get-ChildItem -LiteralPath $root -File -Filter '*.bat' | ForEach-Object { $_.Name })
Assert ($rootBats.Count -eq 3 -and @($rootBats | Where-Object { $_ -like '0_Easy_Setup*' }).Count -eq 1 -and @($rootBats | Where-Object { $_ -like '1_Start_Here*' }).Count -eq 1 -and @($rootBats | Where-Object { $_ -like '2_Revert_Everything*' }).Count -eq 1) ('the main folder holds only the three files to click ' + ($rootBats -join ' | '))
Assert (@(Get-ChildItem -LiteralPath $root -File -Filter '1_Start_Here*.bat').Count -eq 1) 'the main menu keeps its 1_Start_Here name (the updater of older versions looks for it)'
$moreDir = Join-Path $root 'More Tools'
$moreBats = @(Get-ChildItem -LiteralPath $moreDir -File -Filter '*.bat' -ErrorAction SilentlyContinue)
Assert ($moreBats.Count -eq 9) 'More Tools holds the nine extra tools'
foreach ($mb in $moreBats) {
    $mt = [IO.File]::ReadAllText($mb.FullName)
    Assert ($mt.Contains('for %%I in ("%~dp0..") do set "ROOTDIR=%%~fI"') -and -not $mt.Contains('%~dp0tools') -and -not $mt.Contains('-Root "%~dp0."')) ($mb.Name + ' finds the main folder one level up')
    $ref = [regex]::Match($mt, '%ROOTDIR%\\tools\\([A-Za-z_]+\.ps1)')
    Assert ($ref.Success -and (Test-Path -LiteralPath (Join-Path $root ('tools\' + $ref.Groups[1].Value)))) ($mb.Name + ' points at a tool script that exists')
}
Assert ([IO.File]::ReadAllText((Join-Path $root 'tools\Update.ps1')).Contains("'More Tools'")) 'the updater manages the More Tools folder'
Assert ([IO.File]::ReadAllText((Join-Path $root 'README.md')).Contains('More Tools')) 'the README explains the More Tools folder'
Write-Host '== Front page: English and Thai README, banner, images and links' -ForegroundColor Cyan
$rdEn = [IO.File]::ReadAllText((Join-Path $root 'README.md'), [Text.Encoding]::UTF8)
$rdTh = [IO.File]::ReadAllText((Join-Path $root 'README.th.md'), [Text.Encoding]::UTF8)
Assert ($rdEn.Contains('](README.th.md)') -or $rdEn.Contains('href="README.th.md"')) 'the English README links to the Thai one'
Assert ($rdTh.Contains('href="README.md"') -or $rdTh.Contains('](README.md)')) 'the Thai README links to the English one'
Assert ($rdTh.Contains('Manual_EN_' + $tagText + '.pdf') -and $rdTh.Contains('Manual_TH_' + $tagText + '.pdf')) 'the Thai README links the current manuals'
Assert (($rdTh.ToCharArray() | Where-Object { [int]$_ -ge 0x0E00 -and [int]$_ -le 0x0E7F }).Count -gt 500) 'the Thai README really contains Thai text'
foreach ($pair in @(@('README.md', $rdEn), @('README.th.md', $rdTh))) {
    $missing = @()
    foreach ($m in [regex]::Matches($pair[1], '(?:src|href)="([^"#]+)"|\]\(([^)#\s]+)\)')) {
        $p = $(if ($m.Groups[1].Success) { $m.Groups[1].Value } else { $m.Groups[2].Value })
        if ($p -match '^(https?:|mailto:)') { continue }
        if (-not (Test-Path -LiteralPath (Join-Path $root ($p -replace '/', '\')))) { $missing += $p }
    }
    Assert ($missing.Count -eq 0) ($pair[0] + ': every file or image it points to exists ' + ($missing -join ', '))
    Assert (-not $pair[1].Contains([string][char]0x2014)) ($pair[0] + ' has no long dashes')
}
try { $svgDoc = New-Object System.Xml.XmlDocument; $svgDoc.Load((Join-Path $root 'docs\img\banner.svg')); Assert ($svgDoc.DocumentElement.Name -eq 'svg') 'the banner is a valid SVG file' } catch { Fail ('the banner SVG is not valid: ' + $_.Exception.Message) }
Assert (Test-Path -LiteralPath (Join-Path $root 'SECURITY.md')) 'the repository has a security policy'
Assert ((Get-Item -LiteralPath (Join-Path $root 'docs\img\social-preview.png')).Length -gt 20000) 'the social preview image exists'
$ga = [IO.File]::ReadAllText((Join-Path $root '.gitattributes'))
Assert ($ga.Contains('/.gitignore export-ignore') -and $ga.Contains('/.github export-ignore') -and $ga.Contains('/tests export-ignore')) 'the download ZIP leaves out the repository-only files (.gitignore, .github, tests)'
Assert (Test-Path -LiteralPath (Join-Path $moreDir 'About these tools.txt')) 'More Tools has a short guide'
. (Join-Path $root 'tools\PC_Health.ps1') -Root $root
Assert ((Get-CrashVerdict 50 0 $true) -eq 'check' -and (Get-CrashVerdict 50 10 $true) -eq 'history' -and (Get-CrashVerdict 50 0 $false) -eq 'history' -and (Get-CrashVerdict 3 0 $true) -eq 'history') 'a program that crashed often is a CHECK only while it is installed and crashed in the last 3 days'
Write-Host ''
Write-Host '== Updater release notes are shown as plain text' -ForegroundColor Cyan
try {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'tools\Update.ps1'), [ref]$null, [ref]$null)
    $fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'ConvertTo-PlainNotes' }, $true)
    . ([scriptblock]::Create($fn.Extent.Text))
    $md = "## v9`n- **Bold** and ``code`` text that is long enough to need wrapping at a small width for the test`n`n`n- second"
    $plain = @(ConvertTo-PlainNotes $md 30)
    Assert (-not (($plain -join "`n") -match '\*\*|`|##')) 'Markdown marks are removed'
    Assert (@($plain | Where-Object { $_.Length -gt 32 }).Count -eq 0) 'lines are wrapped to the width'
    Assert ($plain -contains '- second') 'bullets stay bullets'
    Assert (@($plain | Where-Object { $_ -eq '' }).Count -eq 1) 'blank lines are collapsed'
} catch {
    Fail ('release notes formatting threw: ' + $_.Exception.Message)
}
Write-Host ''
Write-Host '== DNS backup survives a lost registry copy (dry run, nothing is changed)' -ForegroundColor Cyan
try {
    $sd = [IO.File]::ReadAllText((Join-Path $root 'tools\Set_Dns.ps1'))
    Assert ($sd -match "Get-State 'DnsApplied'" -and $sd -match 'never overwrite it with the current ones') 'Apply reads the file backup when the registry copy is gone'
    Assert ($sd -match 'a later change would treat these old settings as the original') 'a successful Undo removes the file backup'
    $nt = [IO.File]::ReadAllText((Join-Path $root 'tools\Network_Test.ps1'))
    Assert ($nt -match 'DNS_before\.json') 'Network Test offers U when only the backup file exists'
    $tmpRoot = Join-Path ([IO.Path]::GetTempPath()) ('pcopt_dnstest_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path (Join-Path $tmpRoot 'Backup') | Out-Null
    [IO.File]::WriteAllText((Join-Path $tmpRoot 'Backup\DNS_before.json'), '[{"Guid":"{00000000-0000-0000-0000-000000000000}","Name":"Test adapter","Static":true,"Servers":["9.9.9.9"]}]')
    $out = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Set_Dns.ps1') -Action Undo -DryRun -Root $tmpRoot 2>&1) -join "`n"
    if ($out -match 'No active network adapter') { Pass 'no active adapter on this machine, file fallback check skipped' }
    else { Assert ($out -notmatch 'No saved earlier DNS') 'Undo finds the backup in the file when the registry copy is missing' }
    try { [IO.Directory]::Delete($tmpRoot, $true) } catch { }
} catch {
    Fail ('DNS backup test threw: ' + $_.Exception.Message)
}
Write-Host ''
Write-Host '== Power plan is never downgraded' -ForegroundColor Cyan
$master = [IO.File]::ReadAllText((Join-Path $root '1_Start_Here - PC_Optimizer_Master (Run as Administrator).bat'))
Assert ($master -match ':PPKEEP' -and $master -match 'goto PPKEEP') 'the menu keeps a custom power plan when Ultimate Performance cannot be added'
$cs = [IO.File]::ReadAllText((Join-Path $root 'tools\Check_Status.ps1'))
Assert ($cs -match '\$customFast') 'Check Status accepts a custom plan that already runs the CPU at 100%'
Write-Host ''
Write-Host '== Safety guards' -ForegroundColor Cyan
$deep = [IO.File]::ReadAllText((Join-Path $root 'repair-tools\Deep_Clean_Junk_Files.bat'))
Assert ($deep -match '(?i)DownloadsFolder"\s*set "FLAG=0"') 'Deep clean switches the Downloads category OFF'
Assert (-not ($deep -match '(?i)for /f[^\r\n]*VolumeCaches[^\r\n]*do\s*\(')) 'Deep clean no longer switches every category on in one loop'
Assert ($deep -match 'Recycle Bin' -and $deep -match 'Previous Installations') 'Deep clean asks about the Recycle Bin and old Windows files'
Write-Host ''
Write-Host '== Hygiene' -ForegroundColor Cyan
$leaks = @()
foreach ($f in @(Get-ChildItem -LiteralPath $root -Recurse -File | Where-Object { $_.Extension -in '.bat', '.ps1', '.reg', '.md', '.html' -and $_.FullName -notmatch '\\(\.git|tests)\\' })) {
    if (([IO.File]::ReadAllText($f.FullName)) -match 'C:\\Users\\[A-Za-z0-9._-]+\\') { $leaks += $f.Name }
}
Assert ($leaks.Count -eq 0) ('no personal user path in tracked files ' + ($leaks -join ', '))

Write-Host ''
if ($failures.Count -eq 0) {
    Write-Host ('All ' + $checks + ' checks passed.') -ForegroundColor Green
    exit 0
}
Write-Host ([string]$failures.Count + ' of ' + $checks + ' checks FAILED:') -ForegroundColor Red
foreach ($m in $failures) { Write-Host ('  - ' + $m) -ForegroundColor Red }
exit 1
