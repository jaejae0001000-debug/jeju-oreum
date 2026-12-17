# Blocks until the test server has a new AI request, then prints ONE line and exits.
#   REQUEST <work-file> <answer-file>   a request is waiting: read <work-file>, write the answer JSON to <answer-file>
#   NONE                                nothing arrived within -MaxSec: call this script again
#   STOP                                <Queue>\stop.flag exists: stop working
#   IDLE                                no request for -IdleLimitSec: stop working
# Every poll refreshes <Queue>\heartbeat.txt, which tells the server that an "AI" is listening.
# ASCII only on purpose (Windows PowerShell 5.1 reads BOM-less files as ANSI).
param(
  [Parameter(Mandatory = $true)][string]$Queue,
  [int]$MaxSec = 240,
  [int]$IdleLimitSec = 1200
)
$ErrorActionPreference = 'Stop'
$hb = Join-Path $Queue 'heartbeat.txt'
$act = Join-Path $Queue 'last-activity.txt'
$stop = Join-Path $Queue 'stop.flag'
if (-not (Test-Path -LiteralPath $act)) { Set-Content -LiteralPath $act -Value (Get-Date).ToString('o') }
$end = (Get-Date).AddSeconds($MaxSec)
while ((Get-Date) -lt $end) {
  Set-Content -LiteralPath $hb -Value (Get-Date).ToString('o')
  if (Test-Path -LiteralPath $stop) { 'STOP'; exit 0 }
  $last = [datetime]::Parse((Get-Content -LiteralPath $act -Raw).Trim())
  if (((Get-Date) - $last).TotalSeconds -gt $IdleLimitSec) { 'IDLE'; exit 0 }
  $req = Get-ChildItem -LiteralPath $Queue -Filter 'req-*.json' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -First 1
  if ($req) {
    $id = $req.BaseName.Substring(4)
    $work = Join-Path $Queue "work-$id.json"
    try { Move-Item -LiteralPath $req.FullName -Destination $work -ErrorAction Stop } catch { continue }
    Set-Content -LiteralPath $act -Value (Get-Date).ToString('o')
    'REQUEST ' + $work + ' ' + (Join-Path $Queue "res-$id.json")
    exit 0
  }
  Start-Sleep -Milliseconds 700
}
'NONE'
