# Local test server for the AI recommend slot.
# - Serves the app files from -Root on http://localhost:<Port>/ (localhost only).
# - GET /config.js is generated here (provider 'proxy' -> /api/recommend), so the repo's config.js stays 'none'.
# - /api/account/* (sign up, log in, records) stores data in <Root>\server-data (git-ignored).
# - POST /api/chat (chatbot, body kind "chat") goes through the same queue as /api/recommend.
# - POST /api/recommend writes the request to <Queue>\req-<id>.json and waits for <Queue>\res-<id>.json,
#   which a helper (a sub-agent acting as the AI) writes. See tools\test-ai\wait-request.ps1.
# ASCII only on purpose (Windows PowerShell 5.1 reads BOM-less files as ANSI).
param(
  [Parameter(Mandatory = $true)][string]$Root,
  [Parameter(Mandatory = $true)][string]$Queue,
  [int]$Port = 8787,
  [int]$WaitSec = 140,
  [int]$AgentStaleSec = 240
)
$ErrorActionPreference = 'Stop'
$Root = [IO.Path]::GetFullPath($Root).TrimEnd('\')
New-Item -ItemType Directory -Force -Path $Queue | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $Queue 'log') | Out-Null
$utf8 = New-Object Text.UTF8Encoding($false)
$logFile = Join-Path $Queue 'server.log'
function Log([string]$m) { [IO.File]::AppendAllText($logFile, ((Get-Date).ToString('HH:mm:ss') + ' ' + $m + "`r`n"), $utf8) }

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://localhost:$Port/")
$listener.Start()
[IO.File]::WriteAllText((Join-Path $Queue 'server.pid'), "$PID", $utf8)
Log "server started on port $Port, root $Root"

$mime = @{ '.html' = 'text/html; charset=utf-8'; '.js' = 'application/javascript; charset=utf-8'; '.json' = 'application/json; charset=utf-8';
           '.md' = 'text/markdown; charset=utf-8'; '.css' = 'text/css; charset=utf-8'; '.txt' = 'text/plain; charset=utf-8' }
$testConfig = "window.JEJU_CONFIG = { ai: { provider: 'proxy', endpoint: '/api/recommend', timeoutMs: 150000, systemPromptPath: 'prompts/system-prompt.md', maxPicks: 3, mock: { behavior: 'ok' } }, chat: { provider: 'proxy', endpoint: '/api/chat', timeoutMs: 150000 }, account: { provider: 'proxy', endpoint: '/api/account', timeoutMs: 10000 } };"

function Send([System.Net.HttpListenerContext]$ctx, [byte[]]$bytes, [string]$type, [int]$status = 200) {
  $ctx.Response.StatusCode = $status
  $ctx.Response.ContentType = $type
  $ctx.Response.Headers.Add('Cache-Control', 'no-store')
  $ctx.Response.ContentLength64 = $bytes.Length
  $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
  $ctx.Response.Close()
}
function SendJson($ctx, [string]$json, [int]$status) { Send $ctx ($utf8.GetBytes($json)) 'application/json; charset=utf-8' $status }

# Runs in its own runspace so a slow AI answer never blocks the other requests.
$aiHandler = {
  param($ctx, [string]$Queue, [int]$WaitSec)
  $utf8 = New-Object Text.UTF8Encoding($false)
  function Reply($ctx, [string]$json, [int]$status) {
    $b = $utf8.GetBytes($json)
    $ctx.Response.StatusCode = $status; $ctx.Response.ContentType = 'application/json; charset=utf-8'
    $ctx.Response.Headers.Add('Cache-Control', 'no-store'); $ctx.Response.ContentLength64 = $b.Length
    $ctx.Response.OutputStream.Write($b, 0, $b.Length); $ctx.Response.Close()
  }
  try {
    $reader = New-Object IO.StreamReader($ctx.Request.InputStream, [Text.Encoding]::UTF8)
    $body = $reader.ReadToEnd()
    $id = (Get-Date).ToString('yyyyMMddHHmmssfff') + '-' + (Get-Random -Maximum 9999)
    $req = Join-Path $Queue "req-$id.json"; $work = Join-Path $Queue "work-$id.json"; $res = Join-Path $Queue "res-$id.json"
    [IO.File]::WriteAllText($req, $body, $utf8)
    $deadline = (Get-Date).AddSeconds($WaitSec)
    $answer = $null
    while ((Get-Date) -lt $deadline) {
      if (Test-Path -LiteralPath $res) {
        for ($i = 0; $i -lt 4; $i++) {   # the writer may still be flushing: retry until it parses
          Start-Sleep -Milliseconds 300
          $answer = [IO.File]::ReadAllText($res, [Text.Encoding]::UTF8)
          try { $null = $answer | ConvertFrom-Json; break } catch { }
        }
        break
      }
      Start-Sleep -Milliseconds 400
    }
    if ($null -eq $answer) {
      Remove-Item -LiteralPath $req, $work -Force -ErrorAction SilentlyContinue
      Reply $ctx '{"error":"timeout"}' 504
    } else {
      $log = Join-Path $Queue 'log'
      foreach ($f in @($req, $work, $res)) { if (Test-Path -LiteralPath $f) { Move-Item -LiteralPath $f -Destination $log -Force -ErrorAction SilentlyContinue } }
      Reply $ctx $answer 200
    }
  } catch {
    try { Reply $ctx '{"error":"server"}' 500 } catch { }
  }
}

# ---- Accounts (sign up / log in / per-user records) -------------------------------------------
# - Users and records live in <Root>\server-data\users.json and records.json (git-ignored, never served as static files).
# - Only a salted PBKDF2-SHA256 hash of the password is stored; the password itself is never written or logged.
# - Sessions are random tokens kept in memory only (a server restart logs everybody out).
Add-Type -AssemblyName System.Web.Extensions
$json = New-Object System.Web.Script.Serialization.JavaScriptSerializer
$json.MaxJsonLength = 1048576
$DataDir = Join-Path $Root 'server-data'
New-Item -ItemType Directory -Force -Path $DataDir | Out-Null
$usersFile = Join-Path $DataDir 'users.json'
$recordsFile = Join-Path $DataDir 'records.json'
$HashIter = 150000
function LoadJson([string]$f) {
  if (-not (Test-Path -LiteralPath $f)) { return (New-Object 'System.Collections.Generic.Dictionary[string,object]') }
  $o = $json.DeserializeObject([IO.File]::ReadAllText($f, $utf8))   # a damaged file stops the server instead of being overwritten
  if ($null -eq $o) { return (New-Object 'System.Collections.Generic.Dictionary[string,object]') }
  return $o
}
function SaveJson([string]$f, $obj) {
  $tmp = $f + '.tmp'
  [IO.File]::WriteAllText($tmp, (ConvertTo-Json -InputObject $obj -Depth 8 -Compress), $utf8)
  Move-Item -LiteralPath $tmp -Destination $f -Force
}
$users = LoadJson $usersFile
$records = LoadJson $recordsFile
$sessions = @{}
$fails = @{}
$rng = New-Object Security.Cryptography.RNGCryptoServiceProvider
function RandBytes([int]$n) { $b = New-Object byte[] $n; $rng.GetBytes($b); return ,$b }
function HashPw([string]$pw, [byte[]]$salt, [int]$iter) {
  $k = New-Object Security.Cryptography.Rfc2898DeriveBytes($pw, $salt, $iter, [Security.Cryptography.HashAlgorithmName]::SHA256)
  try { return ,$k.GetBytes(32) } finally { $k.Dispose() }
}
function SameBytes([byte[]]$a, [byte[]]$b) {
  if ($a.Length -ne $b.Length) { return $false }
  $d = 0; for ($i = 0; $i -lt $a.Length; $i++) { $d = $d -bor ($a[$i] -bxor $b[$i]) }
  return ($d -eq 0)
}
$dummySalt = RandBytes 16
function ReadJsonBody($ctx) {
  $len = $ctx.Request.ContentLength64
  if ($len -lt 0 -or $len -gt 8192) { return $null }
  $r = New-Object IO.StreamReader($ctx.Request.InputStream, [Text.Encoding]::UTF8)
  $t = $r.ReadToEnd()
  try { return $json.DeserializeObject($t) } catch { return $null }
}
$whoOk = @('\uD63C\uC790', '\uCEE4\uD50C', '\uAC00\uC871', '\uCE5C\uAD6C') | ForEach-Object { [regex]::Unescape($_) }
function Get-Field($o, [string]$k) { if ($o -is [System.Collections.Generic.Dictionary[string,object]] -and $o.ContainsKey($k)) { return ,$o[$k] } return $null }
function NewSession([string]$id) {
  $t = [Convert]::ToBase64String((RandBytes 32)).TrimEnd('=').Replace('+', '-').Replace('/', '_')
  $sessions[$t] = @{ id = $id; exp = (Get-Date).AddHours(8) }
  return $t
}
function AuthId($ctx) {
  $h = [string]$ctx.Request.Headers['Authorization']
  if (-not $h.StartsWith('Bearer ')) { return $null }
  $t = $h.Substring(7)
  if (-not $sessions.ContainsKey($t)) { return $null }
  $s = $sessions[$t]
  if ((Get-Date) -gt $s.exp) { $sessions.Remove($t); return $null }
  return $s.id
}
function UserList($id) {
  $list = New-Object Collections.ArrayList
  if ($records.ContainsKey($id)) { foreach ($x in $records[$id]) { [void]$list.Add($x) } }
  return ,$list
}
function IntList($v, [int]$max, [int]$hi) {
  $out = New-Object Collections.ArrayList
  if ($v -is [System.Collections.IEnumerable] -and $v -isnot [string]) {
    foreach ($x in $v) { if ($x -is [int] -and $x -ge 1 -and $x -le $hi -and $out.Count -lt $max -and -not $out.Contains($x)) { [void]$out.Add($x) } }
  }
  return ,$out
}
function NewDict { return (New-Object 'System.Collections.Generic.Dictionary[string,object]') }
function Short($v, [int]$n) { $s = [string]$v; if ($s.Length -gt $n) { return $s.Substring(0, $n) } return $s }

function HandleAccount($ctx, [string]$method, [string]$path) {
  $act = $path.Substring('/api/account/'.Length).TrimEnd('/')
  try {
    if ($method -eq 'POST' -and ($act -eq 'signup' -or $act -eq 'login')) {
      $b = ReadJsonBody $ctx
      $id = [string](Get-Field $b 'id'); $pw = [string](Get-Field $b 'pw')
      $id = $id.Trim().ToLowerInvariant()
      if ($null -eq $b) { SendJson $ctx '{"error":"bad-request"}' 400; return }
      if ($id -notmatch '^[a-z0-9_]{4,20}$') { SendJson $ctx '{"error":"invalid-id"}' 400; return }
      if ($pw.Length -lt 8 -or $pw.Length -gt 64) { SendJson $ctx '{"error":"invalid-pw"}' 400; return }
      $f = $fails[$id]
      if ($f -and $f.until -gt (Get-Date)) { SendJson $ctx '{"error":"locked"}' 429; return }
      if ($act -eq 'signup') {
        if ($pw -eq $id) { SendJson $ctx '{"error":"invalid-pw"}' 400; return }
        if ($users.ContainsKey($id)) { SendJson $ctx '{"error":"exists"}' 409; return }
        $salt = RandBytes 16
        $h = HashPw $pw $salt $HashIter
        $users[$id] = @{ algo = 'PBKDF2-SHA256'; iter = $HashIter; salt = [Convert]::ToBase64String($salt); hash = [Convert]::ToBase64String($h); created = (Get-Date).ToString('s') }
        SaveJson $usersFile $users
        Log 'account: signup ok'
        SendJson $ctx ('{"ok":true,"id":"' + $id + '","token":"' + (NewSession $id) + '"}') 200; return
      }
      $u = if ($users.ContainsKey($id)) { $users[$id] } else { $null }
      if ($u) { $salt = [Convert]::FromBase64String($u.salt); $iter = [int]$u.iter } else { $salt = $dummySalt; $iter = $HashIter }   # same work for unknown ids
      $h = HashPw $pw $salt $iter
      if ($u -and (SameBytes $h ([Convert]::FromBase64String($u.hash)))) {
        $fails.Remove($id)
        Log 'account: login ok'
        SendJson $ctx ('{"ok":true,"id":"' + $id + '","token":"' + (NewSession $id) + '"}') 200; return
      }
      $n = if ($f) { $f.n + 1 } else { 1 }
      $fails[$id] = @{ n = $n; until = $(if ($n -ge 5) { (Get-Date).AddSeconds(60) } else { [datetime]::MinValue }) }
      if ($n -ge 5) { $fails[$id].n = 0 }
      Log 'account: login failed'
      SendJson $ctx '{"error":"bad-login"}' 401; return
    }

    $me = AuthId $ctx
    if ($act -eq 'logout' -and $method -eq 'POST') {
      $t = ([string]$ctx.Request.Headers['Authorization']).Replace('Bearer ', '')
      $sessions.Remove($t); SendJson $ctx '{"ok":true}' 200; return
    }
    if ($null -eq $me) { SendJson $ctx '{"error":"auth"}' 401; return }
    if ($act -eq 'me' -and $method -eq 'GET') { SendJson $ctx ('{"ok":true,"id":"' + $me + '"}') 200; return }
    if ($act -eq 'records' -and $method -eq 'GET') {
      $out = NewDict; $out['ok'] = $true; $out['records'] = [object[]](UserList $me).ToArray(); SendJson $ctx (ConvertTo-Json -InputObject $out -Depth 8 -Compress) 200; return
    }
    if ($act -eq 'records/clear' -and $method -eq 'POST') {
      $records[$me] = [object[]]@(); SaveJson $recordsFile $records
      SendJson $ctx '{"ok":true}' 200; return
    }
    if ($act -eq 'records' -and $method -eq 'POST') {
      $b = ReadJsonBody $ctx
      if ($null -eq $b) { SendJson $ctx '{"error":"bad-request"}' 400; return }
      $type = [string](Get-Field $b 'type')
      $ids = IntList (Get-Field $b 'ids') 3 999
      if (($type -ne 'recs' -and $type -ne 'course') -or $ids.Count -lt 1) { SendJson $ctx '{"error":"bad-record"}' 400; return }
      $rec = NewDict; $rec['type'] = $type; $rec['at'] = [string](Get-Date).ToString('s'); $rec['ids'] = [int[]]$ids.ToArray()
      if ($type -eq 'recs') {
        $p = Get-Field $b 'prefs'
        $who = [string](Get-Field $p 'who'); $view = [string](Get-Field $p 'view')
        $walk = Get-Field $p 'walk'; $time = Get-Field $p 'time'
        if ($whoOk -notcontains $who -or @('sea', 'susuki', 'sun', 'forest') -notcontains $view -or $walk -isnot [int] -or $time -isnot [int] -or $walk -lt 0 -or $walk -gt 2 -or $time -lt 0 -or $time -gt 2) {
          SendJson $ctx '{"error":"bad-record"}' 400; return
        }
        $pd = NewDict; $pd['who'] = [string]$who; $pd['walk'] = [int]$walk; $pd['time'] = [int]$time; $pd['view'] = [string]$view; $rec['prefs'] = $pd
      } else {
        $s = Get-Field $b 'summary'
        $sd = NewDict; $sd['mobility'] = [string](Short (Get-Field $s 'mobility') 20); $sd['time'] = [string](Short (Get-Field $s 'time') 20); $sd['who'] = [string](Short (Get-Field $s 'who') 20); $rec['summary'] = $sd
      }
      $list = UserList $me
      [void]$list.Add($rec)
      while ($list.Count -gt 50) { $list.RemoveAt(0) }
      $records[$me] = [object[]]$list.ToArray(); SaveJson $recordsFile $records
      SendJson $ctx '{"ok":true}' 200; return
    }
    SendJson $ctx '{"error":"not-found"}' 404
  } catch {
    Log ('account error: ' + $_.Exception.Message)
    try { SendJson $ctx '{"error":"server"}' 500 } catch { }
  }
}
Log "accounts: $($users.Count) user(s) loaded from server-data"

$pending = New-Object System.Collections.ArrayList
while ($listener.IsListening) {
  $ctx = $listener.GetContext()
  try {
    $path = $ctx.Request.Url.AbsolutePath
    $method = $ctx.Request.HttpMethod
    # tidy finished handlers
    for ($i = $pending.Count - 1; $i -ge 0; $i--) { if ($pending[$i].Handle.IsCompleted) { $pending[$i].Ps.Dispose(); $pending.RemoveAt($i) } }

    # /api/recommend (recommend slot) and /api/chat (chatbot) share one queue; the body's "kind" tells the helper which role to play.
    if ($method -eq 'POST' -and ($path -eq '/api/recommend' -or $path -eq '/api/chat')) {
      $hb = Join-Path $Queue 'heartbeat.txt'
      $alive = (Test-Path -LiteralPath $hb) -and (((Get-Date) - (Get-Item -LiteralPath $hb).LastWriteTime).TotalSeconds -lt $AgentStaleSec)
      if (-not $alive) { Log "POST $path -> 503 (no agent)"; SendJson $ctx '{"error":"no-agent"}' 503; continue }
      Log "POST $path -> queued"
      $ps = [powershell]::Create()
      [void]$ps.AddScript($aiHandler).AddArgument($ctx).AddArgument($Queue).AddArgument($WaitSec)
      [void]$pending.Add([pscustomobject]@{ Ps = $ps; Handle = $ps.BeginInvoke() })
      continue
    }
    if ($path.StartsWith('/api/account/')) { HandleAccount $ctx $method $path; continue }
    if ($method -ne 'GET' -and $method -ne 'HEAD') { SendJson $ctx '{"error":"method"}' 405; continue }
    if ($path -eq '/config.js') { Send $ctx ($utf8.GetBytes($testConfig)) $mime['.js']; continue }

    $rel = [Uri]::UnescapeDataString($path.TrimStart('/'))
    if ($rel -eq '') { $rel = 'index.html' }
    $full = [IO.Path]::GetFullPath((Join-Path $Root $rel))
    $blocked = (-not $full.StartsWith($Root + '\')) -or ($full.Substring($Root.Length) -match '\\(\.git|server-data)(\\|$)')
    if ($blocked -or -not (Test-Path -LiteralPath $full -PathType Leaf)) { Send $ctx ($utf8.GetBytes('not found')) 'text/plain; charset=utf-8' 404; continue }
    $ext = [IO.Path]::GetExtension($full).ToLower()
    $type = if ($mime.ContainsKey($ext)) { $mime[$ext] } else { 'application/octet-stream' }
    Send $ctx ([IO.File]::ReadAllBytes($full)) $type
  } catch {
    Log ('error: ' + $_.Exception.Message)
    try { $ctx.Response.Abort() } catch { }
  }
}
