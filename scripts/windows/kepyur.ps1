# Kepyur on Windows: a menu around kp_live (build/windows, scripts/build-windows.sh) and watch.cmd.
# Started by Kepyur.bat in the repository's top folder (double-click it). Windows PowerShell 5.1 or newer.
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$exe = Join-Path $root 'build\windows\kp_live.exe'
$watch = Join-Path $PSScriptRoot 'watch.cmd'
$lastFile = Join-Path $root 'build\windows\last-watch.txt'

# The 5.8 GHz channels, as pilots call them (the radio's own table: native/radio)
$channels = [ordered]@{}
$bands = @{
  R = 5658, 5695, 5732, 5769, 5806, 5843, 5880, 5917
  F = 5740, 5760, 5780, 5800, 5820, 5840, 5860, 5880
  E = 5705, 5685, 5665, 5645, 5885, 5905, 5925, 5945
  B = 5733, 5752, 5771, 5790, 5809, 5828, 5847, 5866
  A = 5865, 5845, 5825, 5805, 5785, 5765, 5745, 5725
  L = 5362, 5399, 5436, 5473, 5510, 5547, 5584, 5621
}
foreach ($b in 'R', 'F', 'E', 'B', 'A', 'L') { for ($i = 0; $i -lt 8; $i++) { $channels["$b$($i + 1)"] = $bands[$b][$i] } }

function Stop-WithMessage($text) {
  Write-Host ''
  Write-Host $text -ForegroundColor Red
  Read-Host 'Press Enter to close'
  exit 1
}

if (-not (Test-Path $exe)) {
  Stop-WithMessage "kp_live.exe is not built yet. In Git Bash, in the kepyur folder, run: scripts/build-windows.sh"
}
if (-not (Get-Command ffplay -ErrorAction SilentlyContinue)) {
  Stop-WithMessage "ffplay is missing. Install it with: winget install Gyan.FFmpeg.Essentials (then open this again)"
}

function Read-Mhz($prompt) {
  while ($true) {
    $v = (Read-Host $prompt).Trim().ToUpper()
    if ($channels.Contains($v)) { return $channels[$v] }
    $n = 0
    if ([int]::TryParse($v, [ref]$n) -and $n -ge 5000 -and $n -le 6100) { return $n }
    Write-Host '  Type a channel such as R4, F2, L1, or a frequency such as 5769.' -ForegroundColor Yellow
  }
}

function Read-Hdz540 {
  $v = (Read-Host 'HDZero picture: 1 = 720p (most VTXs), 2 = 540p  [1]').Trim()
  return $v -eq '2'
}

function Start-Watch($mhz, $hdz, $is540) {
  $kind = 'analog'; $size = '720x484'
  if ($hdz) { $kind = 'hdz'; $size = '960x720'; if ($is540) { $size = '720x540' } }
  "$mhz $kind $size" | Set-Content -Encoding ascii $lastFile
  Write-Host ''
  Write-Host "Watching $mhz MHz ($kind). The picture window opens once the signal is locked." -ForegroundColor Green
  Write-Host 'In the picture: F = full screen, Q = quit. Here: Ctrl+C stops.'
  Write-Host 'Status once a second below ("locked":true and "fps" mean a picture is coming).'
  Write-Host ''
  # through cmd: Windows PowerShell 5.1 would corrupt the binary video piped from kp_live to ffplay
  & cmd.exe /c "`"$watch`" $mhz $kind $size"
}

function Start-Scan {
  # a freshly plugged adapter comes up at USB 2 (5 MS/s at most): switch it to USB 3 first (watch.cmd does the same)
  $usb3 = (& $exe --usb3 | Select-Object -First 1)
  if ($usb3 -eq 'NotFound') { Write-Host 'No adapter found. Is it plugged in?' -ForegroundColor Red; return }
  if ($usb3 -like 'requested*') { Write-Host 'Switching the adapter to USB 3...'; Start-Sleep -Seconds 4 }
  $log = Join-Path $env:TEMP 'kepyur-scan.log'
  Write-Host ''
  Write-Host 'Scanning analog and HDZero (about 20 seconds)...' -ForegroundColor Green
  & cmd.exe /c "`"$exe`" --scan both --stop-after 20 2> `"$log`" > nul"
  $last = Get-Content $log | Where-Object { $_.StartsWith('{') } | Select-Object -Last 1
  $pilots = @()
  if ($last) { $pilots = @(($last | ConvertFrom-Json).pilots) }
  if ($last -and ($last | ConvertFrom-Json).rx_state -eq 'error') {
    Write-Host ('The adapter reported an error: ' + ($last | ConvertFrom-Json).rx_error) -ForegroundColor Red
  }
  if (-not $pilots.Count) {
    Write-Host "Nothing found. Is the VTX on, and near? (Full log: $log)" -ForegroundColor Yellow
    return
  }
  Write-Host ''
  for ($i = 0; $i -lt $pilots.Count; $i++) {
    $p = $pilots[$i]
    $bars = ('#' * [int]$p.bars).PadRight(4, '.')
    Write-Host ('  {0}. {1,-4} {2,6:0} MHz  {3,-7} {4}' -f ($i + 1), $p.name, $p.mhz, $p.kind, $bars)
  }
  Write-Host ''
  $pick = (Read-Host 'Number to watch (Enter = back to the menu)').Trim()
  $n = 0
  if ([int]::TryParse($pick, [ref]$n) -and $n -ge 1 -and $n -le $pilots.Count) {
    $p = $pilots[$n - 1]
    $hdz = $p.kind -eq 'hdzero'
    $is540 = $false
    if ($hdz) { $is540 = Read-Hdz540 }
    Start-Watch ([math]::Round($p.mhz)) $hdz $is540
  }
}

while ($true) {
  Write-Host ''
  Write-Host '=== Kepyur ===' -ForegroundColor Cyan
  Write-Host '  1. Scan for video (analog and HDZero), then pick one'
  Write-Host '  2. Watch an analog channel'
  Write-Host '  3. Watch an HDZero channel'
  $last = $null
  if (Test-Path $lastFile) { $last = (Get-Content $lastFile -TotalCount 1).Trim() }
  if ($last) { Write-Host "  4. Watch again: $last" }
  Write-Host '  Q. Quit'
  $c = (Read-Host 'Choose').Trim().ToUpper()
  switch ($c) {
    '1' { Start-Scan }
    '2' { Start-Watch (Read-Mhz 'Channel (e.g. R4) or MHz') $false $false }
    '3' { $m = Read-Mhz 'Channel (e.g. R1) or MHz'; Start-Watch $m $true (Read-Hdz540) }
    '4' { if ($last) { $a = $last -split ' '; & cmd.exe /c "`"$watch`" $($a[0]) $($a[1]) $($a[2])" } }
    'Q' { exit 0 }
  }
}
