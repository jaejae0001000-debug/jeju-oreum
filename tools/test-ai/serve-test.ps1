# Local test server for the AI recommend slot.
# - Serves the app files from -Root on http://localhost:<Port>/ (localhost only).
# - GET /config.js is generated here (provider 'proxy' -> /api/recommend), so the repo's config.js stays 'none'.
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
$testConfig = "window.JEJU_CONFIG = { ai: { provider: 'proxy', endpoint: '/api/recommend', timeoutMs: 150000, systemPromptPath: 'prompts/system-prompt.md', maxPicks: 3, mock: { behavior: 'ok' } }, chat: { provider: 'proxy', endpoint: '/api/chat', timeoutMs: 150000 } };"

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
    if ($method -ne 'GET' -and $method -ne 'HEAD') { SendJson $ctx '{"error":"method"}' 405; continue }
    if ($path -eq '/config.js') { Send $ctx ($utf8.GetBytes($testConfig)) $mime['.js']; continue }

    $rel = [Uri]::UnescapeDataString($path.TrimStart('/'))
    if ($rel -eq '') { $rel = 'index.html' }
    $full = [IO.Path]::GetFullPath((Join-Path $Root $rel))
    $blocked = (-not $full.StartsWith($Root + '\')) -or ($full.Substring($Root.Length) -match '\\\.git(\\|$)')
    if ($blocked -or -not (Test-Path -LiteralPath $full -PathType Leaf)) { Send $ctx ($utf8.GetBytes('not found')) 'text/plain; charset=utf-8' 404; continue }
    $ext = [IO.Path]::GetExtension($full).ToLower()
    $type = if ($mime.ContainsKey($ext)) { $mime[$ext] } else { 'application/octet-stream' }
    Send $ctx ([IO.File]::ReadAllBytes($full)) $type
  } catch {
    Log ('error: ' + $_.Exception.Message)
    try { $ctx.Response.Abort() } catch { }
  }
}
