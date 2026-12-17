# oreums.json을 고친 뒤 실행하세요.
# index.html과 data.html 안에 들어 있는 oreums.json 사본(oreums-fallback)을 같은 내용으로 맞춰 줍니다.
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\sync-embedded.ps1
$root = Split-Path -Parent $PSScriptRoot
$json = [IO.File]::ReadAllText((Join-Path $root 'oreums.json'), [Text.Encoding]::UTF8).Trim()
if ($json.Contains('</')) { throw 'oreums.json contains "</" and cannot be embedded in a script tag' }
$parsed = $json | ConvertFrom-Json   # stops here if the JSON is broken
$open = '<script type="application/json" id="oreums-fallback">'
foreach ($name in 'index.html', 'data.html') {
  $path = Join-Path $root $name
  if (-not (Test-Path $path)) { continue }
  $h = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
  $s = $h.IndexOf($open)
  if ($s -lt 0) { throw "$name has no oreums-fallback script tag" }
  $e = $h.IndexOf('</script>', $s)
  $new = $h.Substring(0, $s + $open.Length) + $json + $h.Substring($e)
  [IO.File]::WriteAllText($path, $new, [Text.UTF8Encoding]::new($false))
  "synced $name ($($parsed.oreums.Count) oreums)"
}
