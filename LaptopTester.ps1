# Used laptop tester. Runs the automatic checks, then opens a page for the hands-on tests
# (screen, keyboard, touchpad, speakers, mic, webcam). Based on MakeUseOf's
# "7 Tests to Run Before Buying a Used Windows PC or Laptop".
# Keep this file ASCII-only: Windows PowerShell 5.1 misreads UTF-8 without a BOM.
param([int]$StressSeconds = 60, [switch]$NoOpen)

Write-Host 'Laptop tester starting... (first checks can take up to a minute)' -ForegroundColor Cyan
$ErrorActionPreference = 'Continue'
$out = Join-Path $env:TEMP 'LaptopTester'
New-Item -ItemType Directory -Force $out | Out-Null
Start-Transcript (Join-Path $out 'log.txt') -Force | Out-Null
$results = New-Object System.Collections.ArrayList
function Add-Result($group, $name, $value, $status = 'info', $tip = '') {
    [void]$results.Add([pscustomobject]@{ group = $group; name = $name; value = "$value"; status = $status; tip = $tip })
    $color = @{ ok = 'Green'; warn = 'Yellow'; bad = 'Red'; info = 'Gray' }[$status]
    Write-Host ("[{0,-4}] {1}: {2}" -f $status.ToUpper(), $name, $value) -ForegroundColor $color
}
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole('Administrators')
if (-not $isAdmin) { Write-Host 'Not running as admin: disk health and temperature will be limited. Use Run-Tester.bat.' -ForegroundColor Yellow }

# --- System ---
$cs = Get-CimInstance Win32_ComputerSystem
$os = Get-CimInstance Win32_OperatingSystem
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
$bios = Get-CimInstance Win32_BIOS
Add-Result 'System' 'Model' "$($cs.Manufacturer) $($cs.Model)"
Add-Result 'System' 'Serial number' $bios.SerialNumber 'info' 'Should match the sticker under the laptop.'
Add-Result 'System' 'CPU' "$($cpu.Name.Trim()) ($($cpu.NumberOfCores) cores / $($cpu.NumberOfLogicalProcessors) threads)"
Add-Result 'System' 'Windows' "$($os.Caption) build $($os.BuildNumber)" $(if ([int]$os.BuildNumber -ge 22000) { 'ok' } else { 'warn' })
Add-Result 'System' 'Windows installed on' $os.InstallDate.ToString('yyyy-MM-dd') 'info' 'A very recent date means it was just reset; older usage history is gone.'
$gpus = (Get-CimInstance Win32_VideoController | ForEach-Object { $_.Name }) -join ', '
Add-Result 'System' 'Graphics' $gpus

$lic = Get-CimInstance SoftwareLicensingProduct -Filter "PartialProductKey IS NOT NULL AND Name LIKE 'Windows%'" | Select-Object -First 1
if ($lic -and $lic.LicenseStatus -eq 1) { Add-Result 'System' 'Windows activation' 'Activated' 'ok' }
else { Add-Result 'System' 'Windows activation' 'NOT activated' 'bad' 'Ask the seller to fix this before paying.' }

# --- RAM ---
$sticks = @(Get-CimInstance Win32_PhysicalMemory)
$totalGB = [math]::Round(($sticks | Measure-Object Capacity -Sum).Sum / 1GB)
$slots = (Get-CimInstance Win32_PhysicalMemoryArray | Measure-Object MemoryDevices -Sum).Sum
$layout = ($sticks | ForEach-Object { "$([math]::Round($_.Capacity / 1GB))GB" }) -join ' + '
Add-Result 'RAM' 'Installed' "$totalGB GB ($layout, $($sticks.Count) of $slots slots, $($sticks[0].Speed) MT/s)" $(if ($totalGB -ge 16) { 'ok' } elseif ($totalGB -ge 8) { 'warn' } else { 'bad' })
$md = Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-MemoryDiagnostics-Results' } -MaxEvents 1 -ErrorAction SilentlyContinue
if ($md) { Add-Result 'RAM' 'Last memory test' "$($md.TimeCreated.ToString('yyyy-MM-dd')): $($md.Message)" $(if ($md.Id -eq 1101) { 'ok' } else { 'bad' }) }
else { Add-Result 'RAM' 'Last memory test' 'Never run' 'info' 'Optional full test: Win+R, type mdsched, Restart now (takes ~15 min, reboots twice).' }

# --- Storage ---
foreach ($d in Get-PhysicalDisk) {
    $st = if ($d.HealthStatus -eq 'Healthy') { 'ok' } else { 'bad' }
    Add-Result 'Storage' "Drive: $($d.FriendlyName)" "$([math]::Round($d.Size / 1GB)) GB $($d.MediaType) $($d.BusType), health $($d.HealthStatus)" $st
    $rc = $d | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue
    if ($rc) {
        # some drives report 0-1 C, meaning "not available"
        if ($rc.Temperature -ge 10) { Add-Result 'Storage' 'Drive temperature' "$($rc.Temperature) C" $(if ($rc.Temperature -le 50) { 'ok' } elseif ($rc.Temperature -le 70) { 'warn' } else { 'bad' }) '30-50 C is normal; above 70 C is bad.' }
        if ($null -ne $rc.Wear) { Add-Result 'Storage' 'SSD wear used' "$($rc.Wear)%" $(if ($rc.Wear -le 20) { 'ok' } elseif ($rc.Wear -le 60) { 'warn' } else { 'bad' }) }
        if ($rc.PowerOnHours) { Add-Result 'Storage' 'Drive power-on hours' "$($rc.PowerOnHours) h (~$([math]::Round($rc.PowerOnHours / 8 / 22)) months of 8h workdays)" 'info' 'Shows real age even if Windows was reset. Huge numbers on a "like new" laptop = red flag.' }
        if ($rc.ReadErrorsUncorrected -gt 0) { Add-Result 'Storage' 'Uncorrected read errors' $rc.ReadErrorsUncorrected 'bad' }
    }
}
$c = Get-PSDrive C
Add-Result 'Storage' 'C: free space' "$([math]::Round($c.Free / 1GB)) GB free of $([math]::Round(($c.Used + $c.Free) / 1GB)) GB"

# --- Battery ---
$bxml = Join-Path $out 'battery.xml'
powercfg /batteryreport /xml /output $bxml | Out-Null
powercfg /batteryreport /output (Join-Path $out 'battery-report.html') | Out-Null
if (Test-Path $bxml) {
    $bats = @(([xml](Get-Content $bxml)).BatteryReport.Batteries.Battery)
    if (-not $bats[0]) { Add-Result 'Battery' 'Battery' 'No battery found' 'bad' }
    foreach ($b in $bats | Where-Object { $_ }) {
        $design = [double]$b.DesignCapacity; $full = [double]$b.FullChargeCapacity
        if ($design -gt 0) {
            $pct = [math]::Round($full / $design * 100)
            Add-Result 'Battery' 'Battery health' "$pct% ($([math]::Round($full / 1000, 1)) of $([math]::Round($design / 1000, 1)) Wh)" $(if ($pct -ge 80) { 'ok' } elseif ($pct -ge 65) { 'warn' } else { 'bad' }) 'Below ~70%: expect short battery life; ask for a discount (replacement ~PHP 2-3k).'
        }
        # 0 cycles usually means "not reported"
        if ([int]$b.CycleCount -gt 0) { Add-Result 'Battery' 'Charge cycles' $b.CycleCount $(if ([int]$b.CycleCount -le 300) { 'ok' } elseif ([int]$b.CycleCount -le 600) { 'warn' } else { 'bad' }) }
    }
}

# --- Hardware problems ---
$bad = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Status -in 'Error', 'Degraded', 'Unknown' })
if ($bad.Count) { Add-Result 'Hardware' 'Devices with problems' (($bad | ForEach-Object { $_.FriendlyName }) -join '; ') 'warn' 'Missing driver or broken part. Ask the seller.' }
else { Add-Result 'Hardware' 'Devices with problems' 'None' 'ok' }
foreach ($cls in 'Camera', 'Image') { $cam = Get-PnpDevice -Class $cls -PresentOnly -ErrorAction SilentlyContinue | Select-Object -First 1; if ($cam) { break } }
Add-Result 'Hardware' 'Webcam detected' $(if ($cam) { $cam.FriendlyName } else { 'No' }) $(if ($cam) { 'ok' } else { 'bad' })
$wifi = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceDescription -match 'Wi-?Fi|Wireless|802\.11' } | Select-Object -First 1
Add-Result 'Hardware' 'Wi-Fi adapter' $(if ($wifi) { "$($wifi.InterfaceDescription) ($($wifi.Status))" } else { 'Not found' }) $(if ($wifi) { 'ok' } else { 'bad' })

# Built-in screen size, used to guess whether the keyboard has a number pad
$inches = $null
$conn = Get-CimInstance -Namespace root/wmi WmiMonitorConnectionParams -ErrorAction SilentlyContinue | Where-Object { $_.VideoOutputTechnology -eq 2147483648 }  # "internal"; the hex literal 0x80000000 is negative in PowerShell | Select-Object -First 1
if ($conn) {
    # Windows often reports size 0, so read the screen's own EDID: bytes 66-68 = size in mm, bytes 21-22 = size in cm
    $reg = 'HKLM:\SYSTEM\CurrentControlSet\Enum\' + ($conn.InstanceName -replace '_\d+$', '') + '\Device Parameters'
    $e = (Get-ItemProperty $reg -ErrorAction SilentlyContinue).EDID
    if ($e) {
        $w = ((($e[68] -band 0xF0) -shl 4) + $e[66]) / 10; $h = ((($e[68] -band 0x0F) -shl 8) + $e[67]) / 10
        if ($w -lt 15) { $w = $e[21]; $h = $e[22] }
        if ($w -gt 15) { $inches = [math]::Round([math]::Sqrt($w * $w + $h * $h) / 2.54, 1) }
    }
}
Add-Result 'Hardware' 'Built-in screen size' $(if ($inches) { "$inches inch" } else { 'Unknown' })
$kb = @{ model = "$($cs.Manufacturer) $($cs.Model)"; inches = $inches; numpad = [bool]($inches -ge 15) }

$since = (Get-Date).AddDays(-60)
function Count-Events($filter) { @(Get-WinEvent -FilterHashtable ($filter + @{ LogName = 'System'; StartTime = $since }) -ErrorAction SilentlyContinue).Count }
$crashes = Count-Events @{ ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41 }
Add-Result 'Hardware' 'Sudden shutdowns/crashes (60 days)' $crashes $(if ($crashes -eq 0) { 'ok' } elseif ($crashes -le 2) { 'warn' } else { 'bad' }) 'Can mean overheating, a bad battery, or a faulty part.'
$whea = Count-Events @{ ProviderName = 'Microsoft-Windows-WHEA-Logger' }
Add-Result 'Hardware' 'Hardware error reports (60 days)' $whea $(if ($whea -eq 0) { 'ok' } else { 'warn' })
$diskErr = Count-Events @{ ProviderName = 'disk', 'Ntfs'; Level = 1, 2, 3 }
Add-Result 'Storage' 'Disk error events (60 days)' $diskErr $(if ($diskErr -eq 0) { 'ok' } elseif ($diskErr -le 3) { 'warn' } else { 'bad' })

# --- CPU stress test ---
function Get-Temp {
    $z = Get-CimInstance -Namespace root/wmi MSAcpi_ThermalZoneTemperature -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($z) { [math]::Round($z.CurrentTemperature / 10 - 273.15) }
}
function Get-Perf { try { [math]::Round((Get-Counter '\Processor Information(_Total)\% Processor Performance' -ErrorAction Stop).CounterSamples[0].CookedValue) } catch { $null } }
$onAC = (Get-CimInstance -Namespace root/wmi BatteryStatus -ErrorAction SilentlyContinue | Select-Object -First 1).PowerOnline
Write-Host "`nStress testing all CPU cores for $StressSeconds s. Put your hand near the fan vent: it should blow warm air." -ForegroundColor Cyan
$t0 = Get-Temp
$jobs = 1..$cpu.NumberOfLogicalProcessors | ForEach-Object { Start-Job { $end = (Get-Date).AddSeconds($using:StressSeconds); $n = 0; while ((Get-Date) -lt $end) { $n++ } ; $n } }
Start-Sleep 5
$perf = @(); $temps = @()
$stop = (Get-Date).AddSeconds($StressSeconds - 5)
while ((Get-Date) -lt $stop) {
    $p = Get-Perf; if ($p) { $perf += $p }
    $t = Get-Temp; if ($t) { $temps += $t }
    Write-Host "  CPU speed: $p% of base   temp: $(if ($t) { "$t C" } else { 'n/a' })"
    Start-Sleep 4
}
$score = ($jobs | Wait-Job | Receive-Job | Measure-Object -Sum).Sum
$jobs | Remove-Job
Add-Result 'CPU' 'Stress test' "Survived $StressSeconds s at full load (score $([math]::Round($score / 1000))k)" 'ok' 'If the laptop freezes or shuts off during this test, do not buy it.'
if ($perf.Count -ge 4) {
    $early = ($perf[0..1] | Measure-Object -Average).Average; $late = ($perf[-2..-1] | Measure-Object -Average).Average
    $drop = [math]::Round((1 - $late / $early) * 100)
    $st = if ($drop -le 30) { 'ok' } elseif ($drop -le 50) { 'warn' } else { 'bad' }
    if ($onAC -eq $false -and $st -ne 'ok') { $st = 'info' }
    Add-Result 'CPU' 'Speed drop under heat' "$drop% (from $([math]::Round($early))% to $([math]::Round($late))%)$(if ($onAC -eq $false) { ' - on battery' })" $st 'Some drop is normal for thin laptops. A big drop on charger = dusty fan or dried thermal paste.'
}
$max = ($temps | Measure-Object -Maximum).Maximum
# Many laptops expose a fixed placeholder (e.g. always 25 C) instead of the real CPU temperature
if ($temps.Count -and ($max - ($temps | Measure-Object -Minimum).Minimum -lt 3) -and $max -lt 50) { $temps = @() }
if ($temps.Count) {
    Add-Result 'CPU' 'Max temperature' "$max C (idle $t0 C)" $(if ($max -le 90) { 'ok' } elseif ($max -le 97) { 'warn' } else { 'bad' })
} else { Add-Result 'CPU' 'Temperature' 'Not exposed by this laptop' 'info' 'Optional: install HWiNFO and watch CPU Package temp during the test (under 95 C is OK).' }
Add-Result 'Power' 'Charger connected' $(if ($onAC) { 'Yes' } elseif ($onAC -eq $false) { 'No' } else { 'Unknown' }) $(if ($onAC) { 'ok' } else { 'info' }) 'Unplug and replug: the charging icon should appear right away.'

# --- Report ---
$json = $results | ConvertTo-Json -Depth 3 -Compress
$page = Get-Content (Join-Path $PSScriptRoot 'tester.html') -Raw -Encoding UTF8
$page = $page.Replace('/*DATA*/null', $json).Replace('/*KB*/null', ($kb | ConvertTo-Json -Compress)).Replace('/*WHEN*/', (Get-Date).ToString('yyyy-MM-dd HH:mm'))
$report = Join-Path $out 'report.html'
Set-Content $report $page -Encoding UTF8
Write-Host "`nReport: $report" -ForegroundColor Cyan
Stop-Transcript | Out-Null
if (-not $NoOpen) { Start-Process $report; Read-Host 'Done. Press Enter to close' }
