# PC Optimizer v4.34 - deep check: looks at the things a registry tweak cannot fix and says what they mean. It only READS.
# Nothing is changed, nothing is installed, nothing is switched off. Where a value cannot be read it says "could not check", never "OK".
# Sections: security and anti-cheat, power plan, storage, graphics card, memory and CPU, programs running in the background.
#   -Action Run (default)    the full report; saved to Logs\DeepCheck_<time>.txt
#   -Action AntiCheat        only look for an installed anti-cheat (exit code 10 = one was found, 0 = none); used before tweak 13
#   -NoReport                do not save the report file
# Several checks give a different answer while a game is running (graphics card link, VRAM, throttling). Run it again then.
param(
    [ValidateSet('Run', 'AntiCheat')][string]$Action = 'Run',
    [string]$Root = '',
    [switch]$NoReport
)

$ErrorActionPreference = 'SilentlyContinue'
if ($Root -eq '') { $Root = Split-Path -Parent $PSScriptRoot }
. (Join-Path $PSScriptRoot 'Report_Files.ps1')

$script:Findings = New-Object System.Collections.Generic.List[object]

function Add-Finding([string]$Section, [string]$Level, [string]$Text, [string]$Hint = '', [int]$Rank = 5) {
    # Level: IMPORTANT (can stop a game or lose data), CHECK (worth a look), NOTE (information), OK, UNKNOWN (could not be read)
    $script:Findings.Add([pscustomobject]@{ Section = $Section; Level = $Level; Text = $Text; Hint = $Hint; Rank = $Rank })
}

function Mask-Private([string]$Text) {
    # reports are shared with other people: no user name, no computer name
    $t = $Text
    foreach ($pair in @(@($env:USERPROFILE, '%USERPROFILE%'), @($env:COMPUTERNAME, '<computer>'), @($env:USERNAME, '<user>'))) {
        if ($pair[0] -and $pair[0].Length -ge 3) { $t = [regex]::Replace($t, '(?<![A-Za-z0-9])' + [regex]::Escape($pair[0]) + '(?![A-Za-z0-9])', $pair[1], 'IgnoreCase') }
    }
    return $t
}

function Test-IsAdmin {
    $p = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-RegValue([string]$Path, [string]$Name) {
    try { return (Get-ItemProperty -Path $Path -Name $Name -ErrorAction Stop).$Name } catch { return $null }
}

function Test-IsPortable {
    # a laptop, notebook or tablet: judged by the chassis type; a battery counts only when the chassis type says nothing
    # (a desktop with a USB battery backup has a battery too)
    $types = @()
    try { $types = @((Get-CimInstance Win32_SystemEnclosure -ErrorAction Stop).ChassisTypes | ForEach-Object { [int]$_ }) } catch { }
    foreach ($c in $types) { if (@(8, 9, 10, 14, 30, 31, 32) -contains $c) { return $true } }
    foreach ($c in $types) { if (@(3, 4, 5, 6, 7, 13, 15, 16, 17, 23, 24, 34, 35, 36) -contains $c) { return $false } }
    try { if (@(Get-CimInstance Win32_Battery -ErrorAction Stop).Count -gt 0) { return $true } } catch { }
    return $false
}

function Test-IsVirtualMachine {
    try { return ([string](Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).Model -match 'Virtual|VMware|KVM|HVM|QEMU|Parallels|Hyper-V') } catch { return $false }
}

function Get-PlanName([string]$Guid) {
    # the plan name from powercfg is translated; the GUIDs are not
    switch ($Guid) {
        '381b4222-f694-41f0-9685-ff5bb260df2e' { return 'Balanced' }
        '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' { return 'High performance' }
        'a1841308-3541-4fab-bc81-f71556f20b4a' { return 'Power saver' }
        'e9a42b02-d5df-448d-aa00-03f14749eb61' { return 'Ultimate Performance' }
        default { return 'a custom plan' }
    }
}
# ---------------------------------------------------------------- pure helpers (also used by the tests)

function Get-AntiCheatList($ServiceNames) {
    # which anti-cheat is installed, from the names of the services that exist. A service that exists means "installed", not "running".
    $map = @(
        @{ Service = 'vgk'; Name = 'Riot Vanguard' }, @{ Service = 'vgc'; Name = 'Riot Vanguard' },
        @{ Service = 'EasyAntiCheat'; Name = 'Easy Anti-Cheat' }, @{ Service = 'EasyAntiCheat_EOS'; Name = 'Easy Anti-Cheat' },
        @{ Service = 'BEService'; Name = 'BattlEye' }, @{ Service = 'FACEITService'; Name = 'FACEIT' }
    )
    $found = @()
    foreach ($m in $map) {
        if (@($ServiceNames) -contains $m.Service -and $found -notcontains $m.Name) { $found += $m.Name }
    }
    return $found
}

function Get-PowerIndexes([string]$PowercfgText) {
    # the last two 0x........ values of a powercfg /query block are the AC and the DC setting (labels are translated, the numbers are not)
    $hex = @([regex]::Matches($PowercfgText, '0x[0-9a-fA-F]{8}') | ForEach-Object { $_.Value })
    if ($hex.Count -lt 2) { return $null }
    return @{ AC = [Convert]::ToInt32($hex[$hex.Count - 2].Substring(2), 16); DC = [Convert]::ToInt32($hex[$hex.Count - 1].Substring(2), 16) }
}

function Get-ThrottleReasons([string]$Mask) {
    # nvidia-smi reports the reasons as a bit mask such as 0x0000000000000004
    $v = [uint64]0
    $s = $Mask.Trim()
    if ($s -match '^0x([0-9a-fA-F]+)$') { $v = [Convert]::ToUInt64($Matches[1], 16) } else { return @() }
    $names = @()
    if ($v -band 0x4) { $names += 'power limit' }
    if ($v -band 0x8) { $names += 'hardware slowdown' }
    if ($v -band 0x20) { $names += 'heat (software)' }
    if ($v -band 0x40) { $names += 'heat (hardware)' }
    if ($v -band 0x80) { $names += 'power brake' }
    return $names
}

function Get-GpuPrefEntries([string]$Key = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences') {
    # per-program graphics card choice: name = path of the program, value like "GpuPreference=2;"
    $out = @()
    try {
        $p = Get-ItemProperty -Path $Key -ErrorAction Stop
        foreach ($prop in $p.PSObject.Properties) {
            if ($prop.Name -like 'PS*' -or $prop.Name -eq 'DirectXUserGlobalSettings' -or $prop.Name -like 'GraphicsFeatures*') { continue }
            if ($prop.Name -notmatch '^[A-Za-z]:\\') { continue }   # store apps are listed by an id, not a path
            $m = [regex]::Match([string]$prop.Value, 'GpuPreference=(\d)')
            if ($m.Success) { $out += [pscustomobject]@{ Path = $prop.Name; Pref = [int]$m.Groups[1].Value; Exists = (Test-Path -LiteralPath $prop.Name); DriveReady = (Test-Path -LiteralPath ([IO.Path]::GetPathRoot($prop.Name))) } }
        }
    } catch { }
    return $out
}

function Get-OverlayName([string]$ProcessName) {
    $map = @{
        'discord' = 'Discord'; 'steamwebhelper' = 'Steam'; 'gamebar' = 'Xbox Game Bar'; 'gamebarftserver' = 'Xbox Game Bar'
        'msiafterburner' = 'MSI Afterburner'; 'rtss' = 'RivaTuner (RTSS)'; 'obs64' = 'OBS Studio'; 'medal' = 'Medal'; 'overwolf' = 'Overwolf'
        'icue' = 'Corsair iCUE'; 'armourycrate.service' = 'ASUS Armoury Crate'; 'lghub' = 'Logitech G Hub'; 'razer synapse 3' = 'Razer Synapse'
        'signalrgb' = 'SignalRGB'; 'nvidia app' = 'NVIDIA app'; 'nvidia share' = 'NVIDIA overlay'; 'nvcontainer' = 'NVIDIA container'; 'radeonsoftware' = 'AMD Software'
    }
    $k = $ProcessName.ToLower()
    if ($map.ContainsKey($k)) { return [string]$map[$k] }
    return ''
}

function Get-SteamLibraryPaths([string]$VdfText) {
    # the folders of the Steam libraries, from libraryfolders.vdf (the path lines look like:  "path"  "D:\\SteamLibrary")
    $out = @()
    foreach ($m in [regex]::Matches($VdfText, '"path"\s+"([^"]+)"')) {
        $p = $m.Groups[1].Value.Replace('\\', '\')
        if ($p -match '^[A-Za-z]:\\' -and $out -notcontains $p) { $out += $p }
    }
    return $out
}
# ---------------------------------------------------------------- nvidia-smi

function Find-Smi {
    foreach ($p in @((Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'), (Join-Path $env:ProgramFiles 'NVIDIA Corporation\NVSMI\nvidia-smi.exe'))) {
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return ''
}

function Invoke-Smi([string]$Smi, [string]$ArgText) {
    # runs nvidia-smi with a time limit; returns the output lines, or $null when it failed
    try {
        $psi = New-Object Diagnostics.ProcessStartInfo
        $psi.FileName = $Smi; $psi.Arguments = $ArgText; $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
        $proc = [Diagnostics.Process]::Start($psi)
        $task = $proc.StandardOutput.ReadToEndAsync()
        $null = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit(10000)) { try { $proc.Kill() } catch { }; return $null }
        $text = $task.Result
        if ($proc.ExitCode -ne 0) { return $null }
        return @($text -split "`r?`n" | Where-Object { $_.Trim() -ne '' })
    } catch { return $null }
}

# ---------------------------------------------------------------- the sections

function Check-Security {
    $s = 'Security and anti-cheat'
    $sb = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' 'UEFISecureBootEnabled'
    if ($null -eq $sb) { Add-Finding $s 'UNKNOWN' 'Secure Boot: could not be read (an old BIOS mode, or no access).' }
    elseif ([int]$sb -eq 1) { Add-Finding $s 'OK' 'Secure Boot is on.' }
    else { Add-Finding $s 'NOTE' 'Secure Boot is off. Some anti-cheat (for example Riot Vanguard on Windows 11) wants it on.' 'Look in your BIOS / UEFI settings. The tool never changes it.' 4 }

    $tpmText = ''
    if (Test-IsAdmin) {
        try {
            $t = Get-CimInstance -Namespace 'root\cimv2\Security\MicrosoftTpm' -ClassName Win32_Tpm -ErrorAction Stop
            if ($t) { $tpmText = 'TPM found, specification ' + [string]$t.SpecVersion } else { $tpmText = 'no TPM reported' }
        } catch { }
    }
    if ($tpmText -eq '') {
        $dev = @(Get-CimInstance Win32_PnPEntity -Filter "PNPClass='SecurityDevices'" -ErrorAction SilentlyContinue | Where-Object { (@($_.HardwareID) -join ' ') -match 'TPM|MSFT0101|MSFT0200' })
        if ($dev.Count -gt 0) { $tpmText = 'a TPM is present (its version needs administrator rights to read)' }
    }
    if ($tpmText -eq '') { Add-Finding $s 'UNKNOWN' 'TPM: could not be read.' }
    elseif ($tpmText -match 'no TPM') { Add-Finding $s 'NOTE' 'No TPM was reported. Windows 11 and some anti-cheat expect one (often switched off in the BIOS as fTPM or PTT).' '' 4 }
    else { Add-Finding $s 'OK' ('TPM: ' + $tpmText + '.') }

    $hvci = $false; $vbs = $false; $hvciKnown = $false
    try {
        $dg = Get-CimInstance -Namespace 'root\Microsoft\Windows\DeviceGuard' -ClassName Win32_DeviceGuard -ErrorAction Stop
        if ($dg) {
            $hvciKnown = $true
            $hvci = (@($dg.SecurityServicesRunning) -contains 2)
            $vbs = ([int]$dg.VirtualBasedSecurityStatus -eq 2 -or [int]$dg.VirtualizationBasedSecurityStatus -eq 2)
            if ($hvci) { Add-Finding $s 'NOTE' 'Memory Integrity (HVCI) is running. Leave it on if you play VALORANT, FACEIT or similar: their anti-cheat may refuse to start without it.' 'Tweak 13 switches it off. Check your game first. On modern CPUs the cost is usually small.' 3 }
            elseif ($vbs) { Add-Finding $s 'NOTE' 'Virtualization-based security is running, Memory Integrity is not.' }
            else { Add-Finding $s 'NOTE' 'Memory Integrity is off. Riot Vanguard and some other anti-cheat may ask for it to be on.' 'Windows Security > Device security > Core isolation.' 4 }
        } else { Add-Finding $s 'UNKNOWN' 'Memory Integrity: could not be read.' }
    } catch { Add-Finding $s 'UNKNOWN' 'Memory Integrity: could not be read.' }
    $bl = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Config' 'VulnerableDriverBlocklistEnable'
    if ($null -eq $bl) { Add-Finding $s 'NOTE' 'Vulnerable driver blocklist: no setting stored, Windows uses its default.' }
    elseif ([int]$bl -eq 1) { Add-Finding $s 'OK' 'The vulnerable driver blocklist is on.' }
    else { Add-Finding $s 'NOTE' 'The vulnerable driver blocklist is off. Some anti-cheat wants it on.' }

    $names = @(Get-Service -Name vgk, vgc, EasyAntiCheat, EasyAntiCheat_EOS, BEService, FACEITService -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
    $ac = @(Get-AntiCheatList $names)
    if ($ac.Count -eq 0) { Add-Finding $s 'OK' 'No known anti-cheat service is installed. Games you install later may bring one.' }
    else {
        Add-Finding $s 'NOTE' ('Anti-cheat installed: ' + ($ac -join ', ') + '. (Installed does not mean running.)' ) 'Each game publisher sets its own rules. Read the page of your game before changing security settings.' 3
        if ($ac -contains 'Riot Vanguard' -and $hvciKnown -and -not $hvci) { Add-Finding $s 'IMPORTANT' 'Riot Vanguard is installed and Memory Integrity is not running. Riot lists Memory Integrity among the things Vanguard may need, so VALORANT may refuse to start.' 'If it complains, turn Memory Integrity on (Windows Security > Device security > Core isolation) and restart.' 1 }
        if ($ac -contains 'Riot Vanguard' -and $null -ne $sb -and [int]$sb -ne 1) { Add-Finding $s 'IMPORTANT' 'Riot Vanguard is installed and Secure Boot is off. VALORANT on Windows 11 may refuse to start.' 'Turn Secure Boot on in the BIOS / UEFI (your board maker has a guide).' 1 }
    }
}

function Check-Power {
    $s = 'Power plan'
    $portable = Test-IsPortable
    $onBattery = $false
    try { $b = @(Get-CimInstance Win32_Battery -ErrorAction Stop); if ($b.Count -gt 0 -and [int]$b[0].BatteryStatus -eq 1) { $onBattery = $true } } catch { }
    $scheme = ''
    try { $scheme = (powercfg /getactivescheme 2>$null | Out-String) } catch { }
    $guid = [regex]::Match($scheme, '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}').Value.ToLower()
    $nm = Get-PlanName $guid
    if ($guid -eq '') { Add-Finding $s 'UNKNOWN' 'The active power plan could not be read.'; return }
    Add-Finding $s 'NOTE' ('Active plan: ' + $nm + ' (' + $guid + ').')
    if ($guid -eq 'a1841308-3541-4fab-bc81-f71556f20b4a' -and -not $portable) { Add-Finding $s 'CHECK' 'The Power saver plan is active on a desktop PC. It holds the processor back.' 'Windows Settings > System > Power: choose Balanced or High performance.' 2 }
    $max = Get-PowerIndexes ((powercfg /query SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 2>$null) | Out-String)
    if ($null -eq $max) { Add-Finding $s 'UNKNOWN' 'Maximum processor state: could not be read.' }
    else {
        if ($max.AC -lt 100) { Add-Finding $s 'CHECK' ('The maximum processor state is ' + $max.AC + '% on mains power: the CPU is held back by this plan.') 'Windows power settings > your plan > Change advanced settings > Processor power management > Maximum processor state: 100%.' 2 }
        else { Add-Finding $s 'OK' 'The maximum processor state is 100% on mains power.' }
        if ($max.DC -lt 100 -and $portable) { Add-Finding $s 'NOTE' ('On battery the maximum is ' + $max.DC + '%. That saves battery; the tool does not change it.') }
    }
    if ($portable -and $onBattery) { Add-Finding $s 'CHECK' 'This laptop runs on battery now. Games run slower on battery; plug in before you test or play.' '' 2 }
    elseif ($portable) { Add-Finding $s 'NOTE' 'This is a laptop. Measure and play while plugged in, results on battery are not comparable.' }
}

function Check-Storage {
    $s = 'Storage and memory use'
    foreach ($d in @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue)) {
        if (-not $d.Size) { continue }
        $freePct = 100.0 * $d.FreeSpace / $d.Size
        $pct = [math]::Round($freePct)
        $txt = ($d.DeviceID + ' ' + [math]::Round($d.FreeSpace / 1GB) + ' GB free of ' + [math]::Round($d.Size / 1GB) + ' GB (' + $pct + '%)')
        if ($freePct -lt 10) { Add-Finding $s 'CHECK' ('Drive ' + $txt + ' is nearly full. A full drive slows writes and shader-cache builds.') 'Menu F shows what can be freed.' 2 }
        else { Add-Finding $s 'OK' ('Drive ' + $txt + '.') }
    }
    try {
        $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
        $pf = @(Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue)
        if ($pf.Count -eq 0 -and -not $cs.AutomaticManagedPagefile) { Add-Finding $s 'CHECK' 'There is no page file. Some games and programs crash when memory runs out.' 'Leave the page file system-managed (Advanced system settings > Performance > Virtual memory).' 2 }
        elseif ($cs.AutomaticManagedPagefile) { Add-Finding $s 'OK' 'The page file is system-managed (the recommended setting).' }
        else { Add-Finding $s 'OK' 'A page file is set.' }
    } catch { Add-Finding $s 'UNKNOWN' 'Page file: could not be read.' }
    try {
        $m = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory -ErrorAction Stop
        if ($m) {
            $c = [int]$m.PercentCommittedBytesInUse
            if ($c -ge 85) { Add-Finding $s 'CHECK' ('Memory commit is at ' + $c + '% of its limit right now. A game may run out of memory.') 'Close programs, or add RAM.' 2 }
            else { Add-Finding $s 'OK' ('Memory commit is at ' + $c + '% of its limit right now.') }
        }
    } catch { }
    foreach ($pd in @(Get-PhysicalDisk -ErrorAction SilentlyContinue)) {
        $h = [string]$pd.HealthStatus
        if ($h -eq 'Warning' -or $h -eq 'Unhealthy') { Add-Finding $s 'IMPORTANT' ('A drive reports its health as "' + $h + '". Back up your files.') 'Menu H (PC health) shows more.' 0 }
    }
}

function Check-Graphics {
    $s = 'Graphics card'
    $portable = Test-IsPortable
    $ads = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.Name -and $_.Name -notmatch 'Basic|Remote|Virtual|Parsec' })
    if ($ads.Count -eq 0) { Add-Finding $s 'UNKNOWN' 'No graphics card was reported.'; return }
    Add-Finding $s 'NOTE' ('Graphics: ' + (($ads | ForEach-Object { $_.Name }) -join '; ') + '.')
    $smi = Find-Smi
    $vramMb = 0
    $util = -1
    if ($smi -ne '') {
        $q = @(Invoke-Smi $smi '--query-gpu=memory.total,pcie.link.gen.current,pcie.link.gen.max,pcie.link.width.current,pcie.link.width.max,utilization.gpu --format=csv,noheader,nounits')
        if ($q.Count -ge 1) {
            $f = @(([string]$q[0] -split ',') | ForEach-Object { $_.Trim() })
            if ($f.Count -ge 6) {
                $tmp = 0
                if ([int]::TryParse($f[0], [ref]$tmp)) { $vramMb = $tmp }
                if ([int]::TryParse($f[5], [ref]$tmp)) { $util = $tmp }
                $curW = 0; $maxW = 0
                if ([int]::TryParse($f[3], [ref]$curW) -and [int]::TryParse($f[4], [ref]$maxW) -and $maxW -gt 0) {
                    if ($curW -lt $maxW -and $util -ge 60) { Add-Finding $s 'CHECK' ('The graphics card runs at x' + $curW + ' while it can do x' + $maxW + ', and it is busy now. It may sit in the wrong slot or be badly seated.') 'Power off, reseat the card, use the top x16 slot. Mind the cables and dust.' 2 }
                    elseif ($curW -lt $maxW) { Add-Finding $s 'NOTE' ('The link shows x' + $curW + ' of x' + $maxW + ' now. At idle that is normal power saving. Run this check again while a game runs.') }
                    else { Add-Finding $s 'OK' ('The graphics card link is x' + $curW + ' (full width). Generation ' + $f[1] + ' of ' + $f[2] + ' now; it drops at idle.') }
                }
            }
        }
        $mem = @(Invoke-Smi $smi '-q -d MEMORY')
        if ($mem.Count -gt 0) {
            $bar = 0; $seen = $false
            foreach ($line in $mem) {
                if ($line -match 'BAR1') { $seen = $true; continue }
                if ($seen -and $line -match 'Total\s*:\s*(\d+)\s*MiB') { $bar = [int]$Matches[1]; break }
            }
            if ($bar -gt 0 -and $vramMb -gt 0) {
                if ($bar -ge ($vramMb * 0.9)) { Add-Finding $s 'OK' ('Resizable BAR is on (BAR1 ' + $bar + ' MiB of ' + $vramMb + ' MiB).') }
                else { Add-Finding $s 'NOTE' ('Resizable BAR looks off (BAR1 ' + $bar + ' MiB of ' + $vramMb + ' MiB). Cards and boards that support it may gain 0 to 5% on average, a little more in a few games; older cards cannot use it.') 'It is a BIOS setting (Above 4G Decoding and Re-Size BAR). The tool never changes it.' 4 }
            }
        }
        $th = $null
        foreach ($field in @('clocks_event_reasons.active', 'clocks_throttle_reasons.active')) {
            $r = @(Invoke-Smi $smi ('--query-gpu=' + $field + ' --format=csv,noheader'))
            if ($r.Count -ge 1 -and [string]$r[0] -ne '') { $th = ([string]$r[0]).Trim(); break }
        }
        if ($null -ne $th) {
            $all = @(Get-ThrottleReasons $th)
            $why = @($all | Where-Object { $_ -ne 'power limit' })
            if ($why.Count -eq 0 -and $all.Count -gt 0) { Add-Finding $s 'NOTE' 'The graphics card is at its power limit right now. That is normal when it runs at full load; it is not a fault.' }
            elseif ($why.Count -gt 0) { Add-Finding $s 'CHECK' ('The graphics card is slowed down right now by: ' + ($why -join ', ') + '.') 'Better cooling or a lower power limit target is the fix, not a Windows tweak.' 2 }
            else { Add-Finding $s 'NOTE' 'The graphics card reports no slowdown right now. Check again while a game runs; an idle reading proves little.' }
        }
    } elseif ($ads | Where-Object { $_.Name -match 'NVIDIA' }) {
        Add-Finding $s 'UNKNOWN' 'nvidia-smi was not found, so the link, Resizable BAR and slowdown readings are skipped.'
    }
    # video memory in use right now (counters, English property names)
    try {
        $am = @(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUAdapterMemory -ErrorAction Stop | Sort-Object DedicatedUsage -Descending)
        if ($am.Count -gt 0 -and [int64]$am[0].DedicatedUsage -gt 0) {
            $usedMb = [int]([int64]$am[0].DedicatedUsage / 1MB); $shMb = [int]([int64]$am[0].SharedUsage / 1MB)
            if ($vramMb -gt 0) {
                if ($usedMb -ge ($vramMb * 0.9)) { Add-Finding $s 'CHECK' ('Video memory is nearly full right now (' + $usedMb + ' of ' + $vramMb + ' MB; shared graphics memory in use: ' + $shMb + ' MB).') 'Lower the texture quality in the game. No Windows setting helps here.' 2 }
                else { Add-Finding $s 'OK' ('Video memory in use right now: ' + $usedMb + ' of ' + $vramMb + ' MB.') }
            } else { Add-Finding $s 'NOTE' ('Video memory in use right now: ' + $usedMb + ' MB (the total could not be read).') }
        }
    } catch { }
    # leftovers of old guides
    $ov = Get-RegValue 'HKLM:\SOFTWARE\Microsoft\Windows\Dwm' 'OverlayTestMode'
    if ($null -ne $ov) { Add-Finding $s 'CHECK' ('The setting OverlayTestMode = ' + $ov + ' exists. Old guides use it to switch off Multiplane Overlay. It can be intentional.') 'If you did not set it on purpose, deleting it returns Windows to its default. The tool never removes it.' 3 }
    $tdr = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'TdrDelay'
    $tdl = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'TdrLevel'
    if ($null -ne $tdr -or $null -ne $tdl) { Add-Finding $s 'NOTE' 'A graphics timeout setting (TdrDelay or TdrLevel) is set. It changes how Windows reacts when the graphics driver stops answering; it is often left over from an old guide.' }
    # laptops with two graphics cards: which one does each game use
    if ($ads.Count -ge 2 -and $portable) {
        $prefs = @(Get-GpuPrefEntries)
        $low = @($prefs | Where-Object { $_.Pref -eq 1 -and $_.Exists })
        $gone = @($prefs | Where-Object { -not $_.Exists -and $_.DriveReady })
        if ($low.Count -gt 0) { Add-Finding $s 'CHECK' ('These programs are set to use the power-saving graphics card: ' + (Mask-Private (($low | ForEach-Object { Split-Path -Leaf $_.Path }) -join ', ')) + '.') 'Windows Settings > System > Display > Graphics: set a game to High performance.' 2 }
        else { Add-Finding $s 'OK' 'No program is forced onto the power-saving graphics card.' }
        if ($gone.Count -gt 0) { Add-Finding $s 'NOTE' ($gone.Count.ToString() + ' per-program graphics entries point to programs that no longer exist.') }
    }
    # shader caches: report only
    $sum = [int64]0
    foreach ($p in @((Join-Path $env:LOCALAPPDATA 'NVIDIA\DXCache'), (Join-Path $env:LOCALAPPDATA 'NVIDIA\GLCache'), (Join-Path $env:LOCALAPPDATA 'AMD\DxCache'), (Join-Path $env:LOCALAPPDATA 'Intel\ShaderCache'), (Join-Path $env:LOCALAPPDATA 'D3DSCache'))) {
        if (Test-Path -LiteralPath $p) { $sum += Get-FolderBytes $p }
    }
    if ($sum -gt 0) { Add-Finding $s 'NOTE' ('Shader caches take ' + (Format-Size $sum) + '. Do not clear them before a play session: the games then rebuild them and stutter.') }
}

function Check-CpuMemory {
    $s = 'Processor and memory'
    $cpu = ''
    try { $cpu = [string](Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -First 1).Name } catch { }
    if ($cpu -match '\b(79|99)[05]0X3D') {
        $svc = @(Get-Service -Name 'amd3dvcache*' -ErrorAction SilentlyContinue)
        if ($svc.Count -eq 0) { Add-Finding $s 'CHECK' 'This is a Ryzen X3D processor, but no AMD 3D V-Cache service was found. The AMD chipset driver may be missing.' 'Install the chipset driver from AMD or your board maker.' 2 }
        else { Add-Finding $s 'OK' 'The AMD 3D V-Cache service is installed.' }
        $gm = Get-RegValue 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled'
        if ($null -ne $gm -and [int]$gm -eq 0) { Add-Finding $s 'CHECK' 'Game Mode is off. Dual-cache Ryzen CPUs use Game Bar and Game Mode to place games on the cache cores.' 'Windows Settings > Gaming > Game Mode (tweak 23 switches it on).' 2 }
    }
    try {
        $mods = @(Get-CimInstance Win32_PhysicalMemory -ErrorAction Stop)
        if ($mods.Count -eq 1 -and -not (Test-IsPortable) -and -not (Test-IsVirtualMachine)) { Add-Finding $s 'CHECK' 'Only one memory stick was found, so the memory runs in single channel. Two equal sticks are usually faster in games, and much faster on integrated graphics.' 'The slot layout cannot be read exactly; check the board manual.' 3 }
        elseif ($mods.Count -ge 2) {
            $sizes = @($mods | ForEach-Object { [int64]$_.Capacity } | Select-Object -Unique)
            if ($sizes.Count -gt 1) { Add-Finding $s 'NOTE' 'The memory sticks have different sizes. The part that does not match runs in single channel.' }
            else { Add-Finding $s 'OK' ($mods.Count.ToString() + ' memory sticks of the same size.') }
        }
    } catch { }
}

function Check-Games {
    $s = 'Game libraries and network'
    # where the games are installed: loading from a hard disk is far slower than from an SSD (advice only; Steam moves games itself)
    $steam = ''
    foreach ($k in @('HKCU:\Software\Valve\Steam', 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam')) {
        $v = Get-RegValue $k 'SteamPath'; if (-not $v) { $v = Get-RegValue $k 'InstallPath' }
        if ($v) { $steam = ([string]$v).Replace('/', '\'); break }
    }
    $libs = @()
    if ($steam -ne '') {
        $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
        if (Test-Path -LiteralPath $vdf) { try { $libs = @(Get-SteamLibraryPaths ([IO.File]::ReadAllText($vdf))) } catch { } }
    }
    $disks = @(Get-PhysicalDisk -ErrorAction SilentlyContinue)
    $ssdFree = @()
    foreach ($lib in $libs) {
        $letter = $lib.Substring(0, 1)
        $kind = ''; $bus = ''
        try {
            $part = Get-Partition -DriveLetter $letter -ErrorAction Stop
            $pd = $disks | Where-Object { [string]$_.DeviceId -eq [string]$part.DiskNumber } | Select-Object -First 1
            if ($pd) { $kind = [string]$pd.MediaType; $bus = [string]$pd.BusType }
        } catch { }
        $name = 'Steam library ' + $lib
        if ($kind -eq 'HDD') { Add-Finding $s 'CHECK' ($name + ' is on a hard disk. Games load much slower from a hard disk than from an SSD.') 'Move the games you play most to an SSD (Steam > Settings > Storage). The tool never moves files.' 2 }
        elseif ($bus -eq 'USB') { Add-Finding $s 'CHECK' ($name + ' is on a USB drive. Loading and streaming can be slow and uneven.') 'An internal SSD is better for games.' 3 }
        elseif ($kind -eq '' ) { Add-Finding $s 'UNKNOWN' ($name + ': the drive type could not be read.') }
        else { Add-Finding $s 'OK' ($name + ' is on an SSD' + $(if ($bus -ne '') { ' (' + $bus + ')' } else { '' }) + '.') }
    }
    if ($libs.Count -eq 0) { Add-Finding $s 'NOTE' 'No Steam library was found. Games from other stores are not checked.' }
    # the network adapter that carries the traffic now (the one with a default gateway)
    try {
        foreach ($cfg in @(Get-NetIPConfiguration -ErrorAction Stop | Where-Object { $_.IPv4DefaultGateway })) {
            $ad = Get-NetAdapter -InterfaceIndex $cfg.InterfaceIndex -ErrorAction SilentlyContinue
            if (-not $ad) { continue }
            $mbps = [int]([int64]$ad.Speed / 1000000)
            $media = [string]$ad.PhysicalMediaType
            if ($media -match '802\.3' -and $mbps -gt 0 -and $mbps -le 100) { Add-Finding $s 'CHECK' ('The network cable in use is linked at only ' + $mbps + ' Mbps. A cable or port that works well gives 1000 Mbps.') 'Try another cable (Cat5e or better) or another port on the router. It will not lower ping, but downloads and game updates become much faster.' 3 }
            elseif ($media -match '802\.3') { Add-Finding $s 'OK' ('The network cable is linked at ' + $mbps + ' Mbps.') }
            elseif ($media -match '802\.11') { Add-Finding $s 'NOTE' 'You play over Wi-Fi. A cable is usually steadier for games (less jitter and fewer spikes).' 'Menu N tests ping, jitter and packet loss.' 4 }
        }
    } catch { }
}
function Check-Background {
    $s = 'Programs running now (list only)'
    try {
        $groups = @(Get-Process -ErrorAction SilentlyContinue | Group-Object ProcessName | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Count = $_.Count; Mb = [int](($_.Group | Measure-Object WorkingSet64 -Sum).Sum / 1MB) } })
        $over = @()
        foreach ($g in $groups) { $n = Get-OverlayName $g.Name; if ($n -ne '' -and $over -notcontains $n) { $over += ($n + ' (' + $g.Mb + ' MB)') } }
        if ($over.Count -gt 0) { Add-Finding $s 'NOTE' ('Overlay, capture or lighting software is running: ' + ($over -join ', ') + '. These can cost a little speed or collide with an anti-cheat, but some are needed by your hardware.') 'Close what you do not need while you play. The tool never closes anything.' 4 }
        $top = @($groups | Where-Object { $_.Mb -ge 300 } | Sort-Object Mb -Descending | Select-Object -First 5)
        if ($top.Count -gt 0) { Add-Finding $s 'NOTE' ('Largest memory users: ' + (($top | ForEach-Object { $_.Name + ' ' + $_.Mb + ' MB' }) -join ', ') + '.') }
    } catch { }
}

# ---------------------------------------------------------------- run

if ($MyInvocation.InvocationName -eq '.') { return }   # loaded by a test

if ($Action -eq 'AntiCheat') {
    $names = @(Get-Service -Name vgk, vgc, EasyAntiCheat, EasyAntiCheat_EOS, BEService, FACEITService -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
    $ac = @(Get-AntiCheatList $names)
    if ($ac.Count -gt 0) { Write-Output ($ac -join ', '); exit 10 }
    exit 0
}

Write-Host '=================================================================='
Write-Host '   PC OPTIMIZER - DEEP CHECK (reads only, changes nothing)'
Write-Host '=================================================================='
Write-Host ''
Write-Host '   Looking, please wait...' -ForegroundColor DarkGray
foreach ($fn in @('Check-Security', 'Check-Power', 'Check-Storage', 'Check-Graphics', 'Check-CpuMemory', 'Check-Games', 'Check-Background')) {
    try { & $fn } catch { Add-Finding ($fn -replace '^Check-', '') 'UNKNOWN' 'This part of the check could not run on this PC.' }
}

$colors = @{ IMPORTANT = 'Red'; CHECK = 'Yellow'; NOTE = 'Gray'; OK = 'Green'; UNKNOWN = 'DarkGray' }
$report = New-Object System.Collections.Generic.List[string]
function Out-Line([string]$Text, [string]$Color = 'Gray') { $t = Mask-Private $Text; Write-Host $t -ForegroundColor $Color; $report.Add($t) }

$top = @($script:Findings | Where-Object { $_.Level -eq 'IMPORTANT' -or $_.Level -eq 'CHECK' } | Sort-Object Rank | Select-Object -First 5)
Out-Line ''
Out-Line '   FIX THIS FIRST' 'White'
if ($top.Count -eq 0) { Out-Line '   Nothing here needs fixing. The tweaks do the rest.' 'Green' }
else {
    $i = 1
    foreach ($f in $top) {
        Out-Line ('   ' + $i + '. [' + $f.Level + '] ' + $f.Text) $colors[$f.Level]
        if ($f.Hint -ne '') { Out-Line ('      ' + $f.Hint) 'DarkGray' }
        $i++
    }
}
Out-Line '   (Ordered by how much it can matter, not by a promised gain in FPS.)' 'DarkGray'
foreach ($sec in @($script:Findings | ForEach-Object { $_.Section } | Select-Object -Unique)) {
    Out-Line ''
    Out-Line ('   ' + $sec.ToUpper()) 'White'
    foreach ($f in @($script:Findings | Where-Object { $_.Section -eq $sec })) {
        Out-Line ('   [' + $f.Level.PadRight(9) + '] ' + $f.Text) $colors[$f.Level]
        if ($f.Hint -ne '' -and $f.Level -ne 'OK') { Out-Line ('                 ' + $f.Hint) 'DarkGray' }
    }
}
Out-Line ''
Out-Line '   Some answers change while a game runs (card link, video memory, slowdown). Run this again then.' 'DarkGray'
Out-Line '   This check only reads. No setting was changed.' 'DarkGray'
if (-not $NoReport) {
    try {
        $path = New-ReportPath $Root 'DeepCheck'
        [IO.File]::WriteAllLines($path, $report)
        Remove-OldReports $Root | Out-Null
        Write-Host ('   Saved: Logs\' + (Split-Path -Leaf $path)) -ForegroundColor DarkGray
    } catch { }
}
exit 0
