# PC Optimizer v4.34 - stutter triage: watches the PC for a minute and lists the likely reasons for stutter. It only READS.
# It samples once a second: processor use and speed limit, DPC and interrupt time (a driver that holds a processor), memory,
# drive use, graphics card use and (NVIDIA only) why the card slowed down. Then it gives clues, not proof.
# Start it, then switch to your game: the result only means something while the game runs.
#   -Seconds 60        how long to watch (3 to 300)
#   -StartDelay 15     seconds to wait first, so you can switch to the game
#   -NoReport          do not save the report file
param(
    [ValidateRange(3, 300)][int]$Seconds = 60,
    [ValidateRange(0, 120)][int]$StartDelay = 0,
    [string]$Root = '',
    [switch]$NoReport
)

$ErrorActionPreference = 'SilentlyContinue'
if ($Root -eq '') { $Root = Split-Path -Parent $PSScriptRoot }
. (Join-Path $PSScriptRoot 'Report_Files.ps1')

function Get-TriageClues($S) {
    # Pure rules. $S: Seconds, CpuAvg, GpuAvg, DpcAvg, DpcMax (both of the busiest processor), DpcSecsOver15, PerfLimitMin, AvailMbMin,
    # CommitMax, DiskBusyAvg, DiskQMax, ThrottleReasons, Unread (names of readings that could not be taken).
    # Returns clues ordered most important first. A clue is a candidate, never a diagnosis.
    $clues = @()
    $unread = @($S.Unread)
    if ($unread.Count -gt 0) {
        $clues += [pscustomobject]@{ Rank = 0; Text = ('These readings could not be taken on this PC: ' + ($unread -join ', ') + '. The result is incomplete.'); Hint = 'Run it as administrator, or on a PC where the performance counters work.' }
    }
    $busy = ($S.CpuAvg -ge 15 -or $S.GpuAvg -ge 15)
    $knowsLoad = ($unread -notcontains 'processor' -and $unread -notcontains 'graphics card')
    if (-not $busy -and $knowsLoad) {
        $clues += [pscustomobject]@{ Rank = 0; Text = 'The PC was nearly idle while it was watched, so this result says very little.'; Hint = 'Run it again while the game is running (use the start delay to switch to the game).' }
    }
    if ($S.DpcAvg -ge 8 -or $S.DpcSecsOver15 -ge 3) {
        $clues += [pscustomobject]@{ Rank = 1; Text = ('A driver is a candidate: on the busiest processor, DPC time averaged ' + $S.DpcAvg + '%, peaked at ' + $S.DpcMax + '% and was above 15% for ' + $S.DpcSecsOver15 + ' seconds.'); Hint = 'Network, audio, USB and graphics drivers are the usual suspects. This reading cannot say which one. Update or reinstall the drivers (menu D) or try unplugging USB devices.' }
    }
    if ($S.PerfLimitMin -lt 90 -and $S.CpuAvg -ge 30) {
        $clues += [pscustomobject]@{ Rank = 1; Text = ('The processor was held back by the system (down to ' + $S.PerfLimitMin + '% of its speed) while it was busy.'); Hint = 'Heat or a power limit. Clean the cooler, check the fans and the power plan (Deep Check, menu K). A Windows tweak does not fix heat.' }
    }
    if (@($S.ThrottleReasons).Count -gt 0) {
        $clues += [pscustomobject]@{ Rank = 1; Text = ('The graphics card slowed itself down: ' + (@($S.ThrottleReasons) -join ', ') + '.'); Hint = 'Better cooling is the fix. Reaching the power limit at full load is normal and is not listed here.' }
    }
    if ($S.AvailMbMin -lt 1024 -or $S.CommitMax -ge 90) {
        $clues += [pscustomobject]@{ Rank = 2; Text = ('Memory ran short: at the lowest only ' + $S.AvailMbMin + ' MB were free, and the commit reached ' + $S.CommitMax + '% of its limit.'); Hint = 'Close browsers and other programs while you play, or add RAM.' }
    }
    if ($S.DiskBusyAvg -ge 90 -or ($S.DiskBusyAvg -ge 70 -and $S.DiskQMax -ge 4)) {
        $clues += [pscustomobject]@{ Rank = 2; Text = ('The drive was very busy (' + $S.DiskBusyAvg + '% on average, queue up to ' + $S.DiskQMax + ').'); Hint = 'A scan, an update or a download may be running. Stutter while a level loads can also mean a slow or nearly full drive.' }
    }
    if ($busy -and $knowsLoad -and $S.GpuAvg -lt 50 -and $S.CpuAvg -lt 40 -and $clues.Count -eq 0) {
        $clues += [pscustomobject]@{ Rank = 3; Text = 'Neither the processor nor the graphics card was working hard. The limit may be the game itself, a frame cap, V-Sync or the network.'; Hint = 'Check the in-game frame limit and the network test (menu N).' }
    }
    if ($busy -and $clues.Count -eq 0) {
        $clues += [pscustomobject]@{ Rank = 3; Text = 'Nothing stood out in this time. Spikes shorter than a second can be missed by a sampler like this.'; Hint = 'Run it again for longer, or while the stutter happens.' }
    }
    return @($clues | Sort-Object Rank)
}

function Get-Throttle([string]$Mask) {
    # the reasons that matter; "power limit" (0x4) is left out on purpose: it is set at any full load and is not a fault
    $v = [uint64]0
    if ($Mask.Trim() -match '^0x([0-9a-fA-F]+)$') { $v = [Convert]::ToUInt64($Matches[1], 16) } else { return @() }
    $n = @()
    if ($v -band 0x8) { $n += 'hardware slowdown' }
    if ($v -band 0x20) { $n += 'heat (software)' }
    if ($v -band 0x40) { $n += 'heat (hardware)' }
    if ($v -band 0x80) { $n += 'power brake' }
    return $n
}

function Find-Smi {
    foreach ($p in @((Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'), (Join-Path $env:ProgramFiles 'NVIDIA Corporation\NVSMI\nvidia-smi.exe'))) { if (Test-Path -LiteralPath $p) { return $p } }
    return ''
}

function Read-SmiThrottle([string]$Smi, [string]$Field) {
    # one reading of the slowdown reasons for one field name; returns '' when it did not work
    try {
        $psi = New-Object Diagnostics.ProcessStartInfo
        $psi.FileName = $Smi; $psi.Arguments = '--query-gpu=' + $Field + ' --format=csv,noheader'; $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
        $p = [Diagnostics.Process]::Start($psi)
        $t = $p.StandardOutput.ReadToEndAsync()
        $null = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit(5000)) { try { $p.Kill() } catch { }; return '' }
        if ($p.ExitCode -eq 0 -and $t.Result.Trim() -match '^0x') { return $t.Result.Trim().Split("`n")[0].Trim() }
    } catch { }
    return ''
}

if ($MyInvocation.InvocationName -eq '.') { return }   # loaded by a test

Write-Host '=================================================================='
Write-Host '   PC OPTIMIZER - STUTTER TRIAGE (reads only, changes nothing)'
Write-Host '=================================================================='
Write-Host ''
if ($StartDelay -gt 0) {
    Write-Host ('   Watching starts in ' + $StartDelay + ' seconds. Switch to your game now (Ctrl+C cancels).') -ForegroundColor Yellow
    Start-Sleep -Seconds $StartDelay
}
Write-Host ('   Watching for ' + $Seconds + ' seconds...') -ForegroundColor DarkGray
$smi = Find-Smi
$smiField = ''
$cpu = @(); $dpcWorst = @(); $perfLimit = @(); $avail = @(); $commit = @(); $diskBusy = @(); $diskQ = @(); $gpu = @()
$reasons = @()
# the graphics card is read at the start, in the middle and at the end only: every call wakes a laptop graphics card
$smiAt = @(0, [int]($Seconds / 2), ($Seconds - 1))
for ($i = 0; $i -lt $Seconds; $i++) {
    $tick = Get-Date
    try {
        $c1 = Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -ErrorAction Stop | Where-Object { $_.Name -eq '_Total' }
        if ($c1) { $cpu += [double]$c1.PercentProcessorTime }
    } catch { }
    try {
        $pi = @(Get-CimInstance Win32_PerfFormattedData_Counters_ProcessorInformation -ErrorAction Stop)
        $cores = @($pi | Where-Object { $_.Name -match '^\d+,\d+$' })
        if ($cores.Count -gt 0) { $dpcWorst += [double](($cores | Measure-Object PercentDPCTime -Maximum).Maximum) }
        $tot = $pi | Where-Object { $_.Name -eq '_Total' }
        if ($tot) { $perfLimit += [double]$tot.PercentPerformanceLimit }
    } catch { }
    try {
        $m = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory -ErrorAction Stop
        if ($m) { $avail += [double]$m.AvailableMBytes; $commit += [double]$m.PercentCommittedBytesInUse }
    } catch { }
    try {
        $d = Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk -ErrorAction Stop | Where-Object { $_.Name -eq '_Total' }
        if ($d) { $diskBusy += [math]::Min(100.0, [double]$d.PercentDiskTime); $diskQ += [double]$d.CurrentDiskQueueLength }
    } catch { }
    try {
        $g = @(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine -ErrorAction Stop | Where-Object { $_.Name -match 'engtype_3D' })
        if ($g.Count -gt 0) { $gpu += [math]::Min(100.0, [double](($g | Measure-Object UtilizationPercentage -Sum).Sum)) }
    } catch { }
    if ($smi -ne '' -and $smiAt -contains $i) {
        $fields = @('clocks_event_reasons.active', 'clocks_throttle_reasons.active')
        if ($smiField -ne '') { $fields = @($smiField) }
        foreach ($fld in $fields) {
            $mask = Read-SmiThrottle $smi $fld
            if ($mask -ne '') { $smiField = $fld; foreach ($r in @(Get-Throttle $mask)) { if ($reasons -notcontains $r) { $reasons += $r } }; break }
        }
    }
    $left = 1000 - [int]((Get-Date) - $tick).TotalMilliseconds
    if ($left -gt 0) { Start-Sleep -Milliseconds $left }
}

function Avg($a) { if (@($a).Count -eq 0) { return 0 }; return [math]::Round((@($a) | Measure-Object -Average).Average, 1) }
function Mx($a) { if (@($a).Count -eq 0) { return 0 }; return [math]::Round((@($a) | Measure-Object -Maximum).Maximum, 1) }
function Mn($a, $def) { if (@($a).Count -eq 0) { return $def }; return [math]::Round((@($a) | Measure-Object -Minimum).Minimum, 1) }

$unread = @()
if ($cpu.Count -eq 0) { $unread += 'processor' }
if ($gpu.Count -eq 0) { $unread += 'graphics card' }
if ($dpcWorst.Count -eq 0) { $unread += 'DPC time' }
if ($avail.Count -eq 0) { $unread += 'memory' }
if ($diskBusy.Count -eq 0) { $unread += 'drive' }
$stats = [pscustomobject]@{
    Seconds = $Seconds; CpuAvg = (Avg $cpu); GpuAvg = (Avg $gpu); DpcAvg = (Avg $dpcWorst); DpcMax = (Mx $dpcWorst)
    DpcSecsOver15 = @($dpcWorst | Where-Object { $_ -gt 15 }).Count; PerfLimitMin = (Mn $perfLimit 100); AvailMbMin = [int](Mn $avail 99999)
    CommitMax = [int](Mx $commit); DiskBusyAvg = (Avg $diskBusy); DiskQMax = (Mx $diskQ); ThrottleReasons = $reasons; Unread = $unread
}
$clues = @(Get-TriageClues $stats)

function Shown($Name, $Text) { if ($unread -contains $Name) { return 'not read' } else { return $Text } }
$report = New-Object System.Collections.Generic.List[string]
function Out-Line([string]$Text, [string]$Color = 'Gray') { Write-Host $Text -ForegroundColor $Color; $report.Add($Text) }
Out-Line ''
Out-Line ('   WHAT WAS SEEN (' + $Seconds + ' seconds)') 'White'
Out-Line ('   Processor use: ' + (Shown 'processor' ($stats.CpuAvg.ToString() + '% on average')) + '.  Graphics card (3D): ' + (Shown 'graphics card' ($stats.GpuAvg.ToString() + '%')) + '.')
Out-Line ('   DPC time of the busiest processor: ' + (Shown 'DPC time' ($stats.DpcAvg.ToString() + '% on average, peak ' + $stats.DpcMax + '%')) + '.  Processor speed limit: lowest ' + $stats.PerfLimitMin + '%.')
Out-Line ('   Free memory: ' + (Shown 'memory' ('lowest ' + $stats.AvailMbMin + ' MB')) + '.  Commit: ' + (Shown 'memory' ('up to ' + $stats.CommitMax + '%')) + '.  Drive busy: ' + (Shown 'drive' ($stats.DiskBusyAvg.ToString() + '% on average')) + '.')
Out-Line ''
Out-Line '   LIKELY REASONS (clues, not proof)' 'White'
$n = 1
foreach ($c in $clues) {
    $col = $(if ($c.Rank -ge 1 -and $c.Rank -le 2) { 'Yellow' } else { 'Gray' })
    Out-Line ('   ' + $n + '. ' + $c.Text) $col
    Out-Line ('      ' + $c.Hint) 'DarkGray'
    $n++
}
Out-Line ''
Out-Line '   A reading once a second misses very short spikes. No setting was changed.' 'DarkGray'
if (-not $NoReport) {
    try {
        $path = New-ReportPath $Root 'StutterTriage'
        [IO.File]::WriteAllLines($path, $report)
        Remove-OldReports $Root | Out-Null
        Write-Host ('   Saved: Logs\' + (Split-Path -Leaf $path)) -ForegroundColor DarkGray
    } catch { }
}
exit 0
