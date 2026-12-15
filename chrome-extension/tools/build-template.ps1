# 엑셀 양식(빈 양식)과 예시 파일(제주 설문 10문항)을 만듭니다.
# 사용법: powershell -ExecutionPolicy Bypass -File tools\build-template.ps1
# 결과:   template\survey-template.xlsx , template\survey-sample.xlsx
#
# 설문지.md 를 엑셀 양식으로 바꾸려면:
#   powershell -ExecutionPolicy Bypass -File tools\build-template.ps1 -FromMd ..\docs\설문지.md -Out ..\docs\설문지.xlsx
param(
  [string]$FromMd = '',
  [string]$Out = ''
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$root = Split-Path -Parent $PSScriptRoot
$outDir = Join-Path $root 'template'
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

function Esc([string]$s) { [System.Security.SecurityElement]::Escape($s) }
function ColName([int]$i) { $n = ''; $i++; while ($i -gt 0) { $r = ($i - 1) % 26; $n = [char](65 + $r) + $n; $i = [math]::Floor(($i - 1) / 26) }; $n }

# 한 행을 XML 로: 값은 문자열이면 inlineStr, 숫자면 숫자 셀
function RowXml([int]$rowNo, $values, [int]$style = 0) {
  $cells = ''
  for ($c = 0; $c -lt $values.Count; $c++) {
    $v = $values[$c]
    if ($null -eq $v -or "$v" -eq '') { continue }
    $ref = (ColName $c) + $rowNo
    $s = if ($style) { " s=`"$style`"" } else { '' }
    if ($v -is [int]) { $cells += "<c r=`"$ref`"$s><v>$v</v></c>" }
    else { $cells += "<c r=`"$ref`"$s t=`"inlineStr`"><is><t xml:space=`"preserve`">$(Esc $v)</t></is></c>" }
  }
  "<row r=`"$rowNo`">$cells</row>"
}

function SheetXml($rows, $widths, [string]$extra = '', [bool]$freeze = $false) {
  $cols = '<cols>' + (($widths | ForEach-Object -Begin { $i = 1 } -Process { "<col min=`"$i`" max=`"$i`" width=`"$_`" customWidth=`"1`"/>"; $i++ }) -join '') + '</cols>'
  $view = if ($freeze) { '<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>' } else { '<sheetViews><sheetView workbookViewId="0"/></sheetViews>' }
  '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
  '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">' +
  $view + $cols + '<sheetData>' + ($rows -join '') + '</sheetData>' + $extra + '</worksheet>'
}

$styles = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
  '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">' +
  '<fonts count="2"><font><sz val="11"/><name val="맑은 고딕"/></font><font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="맑은 고딕"/></font></fonts>' +
  '<fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FF0F6F7A"/><bgColor indexed="64"/></patternFill></fill></fills>' +
  '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>' +
  '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>' +
  '<cellXfs count="3"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>' +
  '<xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1" applyAlignment="1"><alignment horizontal="center" vertical="center" wrapText="1"/></xf>' +
  '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" applyAlignment="1"><alignment vertical="top" wrapText="1"/></xf></cellXfs>' +
  '</styleSheet>'

function New-Xlsx([string]$path, [string]$formTitle, [string]$formDesc, $questions) {
  $helpRows = @(
    (RowXml 1 @('엑셀로 구글 폼 만들기 - 작성 방법') 1),
    (RowXml 2 @('1. "기본정보" 시트에 폼 제목과 설명을 적습니다.') 2),
    (RowXml 3 @('2. "질문" 시트에 질문을 한 줄에 하나씩 적습니다.') 2),
    (RowXml 4 @('   - 유형: 객관식(하나만 선택) / 체크박스(여러 개 선택) / 장문형(길게 적기) / 단답형(짧게 적기). 칸을 누르면 목록에서 고를 수 있습니다.') 2),
    (RowXml 5 @('   - 필수: Y 이면 반드시 답해야 하고, N 이면 건너뛸 수 있습니다. 비우면 객관식·체크박스는 Y, 장문형·단답형은 N 으로 처리합니다.') 2),
    (RowXml 6 @('   - 선택지1~선택지10: 객관식·체크박스일 때만 적습니다. 비어 있는 칸은 건너뜁니다.') 2),
    (RowXml 7 @('3. 파일을 저장한 뒤 확장 프로그램에서 이 엑셀 파일(.xlsx)을 선택합니다.') 2),
    (RowXml 8 @('※ 시트 이름과 맨 윗줄(제목 줄)은 바꾸지 마세요. 예시는 "survey-sample.xlsx" 파일을 참고하세요.') 2)
  )
  $infoRows = @(
    (RowXml 1 @('항목', '내용') 1),
    (RowXml 2 @('폼 제목', $formTitle) 2),
    (RowXml 3 @('폼 설명', $formDesc) 2)
  )
  $header = @('번호', '질문', '유형', '필수') + (1..10 | ForEach-Object { "선택지$_" })
  $qRows = @((RowXml 1 $header 1))
  $n = 2
  foreach ($q in $questions) { $qRows += (RowXml $n $q 2); $n++ }
  $valid = '<dataValidations count="2">' +
    '<dataValidation type="list" allowBlank="1" showErrorMessage="1" sqref="C2:C101"><formula1>"객관식,체크박스,장문형,단답형"</formula1></dataValidation>' +
    '<dataValidation type="list" allowBlank="1" showErrorMessage="1" sqref="D2:D101"><formula1>"Y,N"</formula1></dataValidation>' +
    '</dataValidations>'
  $qWidths = @(7, 52, 12, 8) + (1..10 | ForEach-Object { 24 })

  $parts = [ordered]@{
    '[Content_Types].xml' = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/worksheets/sheet3.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/></Types>'
    '_rels/.rels' = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>'
    'xl/workbook.xml' = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="작성 방법" sheetId="1" r:id="rId1"/><sheet name="기본정보" sheetId="2" r:id="rId2"/><sheet name="질문" sheetId="3" r:id="rId3"/></sheets></workbook>'
    'xl/_rels/workbook.xml.rels' = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet2.xml"/><Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet3.xml"/><Relationship Id="rId4" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>'
    'xl/styles.xml' = $styles
    'xl/worksheets/sheet1.xml' = (SheetXml $helpRows @(120))
    'xl/worksheets/sheet2.xml' = (SheetXml $infoRows @(14, 80))
    'xl/worksheets/sheet3.xml' = (SheetXml $qRows $qWidths $valid $true)
  }

  if (Test-Path $path) { Remove-Item $path -Force }
  $fs = [System.IO.File]::Open($path, [System.IO.FileMode]::CreateNew)
  $zip = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Create)
  $utf8 = New-Object System.Text.UTF8Encoding($false)
  foreach ($name in $parts.Keys) {
    $entry = $zip.CreateEntry($name, [System.IO.Compression.CompressionLevel]::Optimal)
    $s = $entry.Open(); $b = $utf8.GetBytes($parts[$name]); $s.Write($b, 0, $b.Length); $s.Dispose()
  }
  $zip.Dispose(); $fs.Dispose()
  Write-Host "만듦: $path"
}

# ---- 마크다운(설문지.md) → 엑셀 ----
if ($FromMd) {
  if (-not $Out) { throw '-Out (저장할 .xlsx 경로)를 함께 지정해 주세요.' }
  $mdPath = (Resolve-Path $FromMd).Path
  $lines = [IO.File]::ReadAllLines($mdPath, [Text.Encoding]::UTF8)
  $mdTitle = ''; $mdDesc = ''; $qs = @(); $cur = $null
  foreach ($raw in $lines) {
    $line = $raw.Trim()
    if (-not $line) { continue }
    if (-not $mdTitle -and $line -match '^#\s+(.+)$') { $mdTitle = $Matches[1].Trim(); continue }
    if ($line -match '^\*\*Q(\d+)\.\s*(.+?)\*\*$') {
      $cur = [pscustomobject]@{ No = [int]$Matches[1]; Title = $Matches[2].Trim(); Options = New-Object System.Collections.ArrayList }
      $qs += $cur; continue
    }
    if ($cur -and $line -match '^[-*]\s+(?:[①-⑳]\s*|\d+[.)]\s*)?(.+)$') { [void]$cur.Options.Add($Matches[1].Trim()); continue }
    if (-not $cur -and $mdTitle -and -not $mdDesc -and $line -notmatch '^(#|---|>|[-*]\s)') { $mdDesc = $line }
  }
  $rows = @()
  foreach ($q in $qs) {
    if ($q.Options.Count -eq 0) { $type = '장문형'; $req = 'N' }
    elseif ($q.Title -match '모두\s*선택') { $type = '체크박스'; $req = 'Y' }
    else { $type = '객관식'; $req = 'Y' }
    $rows += ,(@($q.No, $q.Title, $type, $req) + @($q.Options))
  }
  $outPath = if ([IO.Path]::IsPathRooted($Out)) { $Out } else { Join-Path (Get-Location) $Out }
  New-Xlsx $outPath $mdTitle $mdDesc $rows
  return
}

# ---- 빈 양식 ----
New-Xlsx (Join-Path $outDir 'survey-template.xlsx') '' '' @()

# ---- 예시: 제주 여행자 불편 사항 설문 (10문항) ----
$S = '객관식'; $M = '체크박스'; $L = '장문형'
$sample = @(
  ,@(1, '연령대를 선택해 주세요.', $S, 'Y', '10대~20대', '30대', '40대', '50대', '60대 이상')
  ,@(2, '제주에는 어떻게 오셨나요?', $S, 'Y', '혼자', '연인·부부', '친구', '가족(아이 동반)', '가족(성인만)', '단체·직장 모임')
  ,@(3, '제주에서 주로 어떻게 이동하셨나요?', $S, 'Y', '렌터카', '택시', '버스 등 대중교통', '자전거·전동 킥보드', '도보', '투어·셔틀 이용')
  ,@(4, '이동할 때 가장 불편했던 점은 무엇인가요? (하나만 선택)', $S, 'Y', '대중교통 배차 간격이 길다', '버스 노선·시간표 정보를 찾기 어렵다', '택시가 잘 잡히지 않는다', '주차할 곳이 부족하다', '운전·길 찾기가 어렵다(내비게이션 오류, 좁은 길 등)', '불편한 점이 없었다')
  ,@(5, '여행 일정을 짤 때 가장 불편했던 점은 무엇인가요? (하나만 선택)', $S, 'Y', '정보가 너무 많아 믿을 만한 곳을 고르기 어렵다', '지역별 거리·이동 시간을 가늠하기 어렵다', '날씨 변화에 맞춰 일정을 바꾸기 어렵다', '예약이 필요한 곳을 놓치거나 마감되어 있다', '여러 앱을 오가야 해서 번거롭다', '불편한 점이 없었다')
  ,@(6, '식당·카페를 찾을 때 가장 불편했던 점은 무엇인가요? (하나만 선택)', $S, 'Y', '광고성 후기가 많아 믿기 어렵다', '대기 시간이 길고 미리 알기 어렵다', '영업시간·휴무일 정보가 정확하지 않다', '현지인이 가는 숨은 맛집을 찾기 어렵다', '가격이 예상보다 높다', '불편한 점이 없었다')
  ,@(7, '관광지·오름 등을 방문할 때 가장 불편했던 점은 무엇인가요? (하나만 선택)', $S, 'Y', '탐방로 통제·휴장 정보를 미리 알기 어렵다', '혼잡도(사람이 얼마나 많은지)를 알 수 없다', '주차장·화장실 등 편의시설 정보가 부족하다', '난이도·소요 시간 정보가 부정확하다', '안내 표지판·설명이 부족하다', '불편한 점이 없었다')
  ,@(8, '제주에서 갑자기 생기는 변수 중 가장 곤란했던 것은 무엇인가요? (하나만 선택)', $S, 'Y', '갑작스러운 비·바람·안개', '항공편·배편 결항이나 지연', '렌터카·숙소 관련 문제', '가려던 곳의 임시 휴업·통제', '응급 상황(병원·약국을 찾기 어려움)', '겪은 적 없다')
  ,@(9, '현재 여행 중 사용하는 정보 수단은 무엇인가요? (모두 선택)', $M, 'Y', '지도 앱(네이버·카카오·구글 등)', '포털 검색·블로그', 'SNS(인스타그램·유튜브 등)', '여행 전문 앱', '관광 안내소·지인 추천', '기타')
  ,@(10, '제주 여행 중 "이런 앱이 있었다면 좋겠다"고 느낀 점을 자유롭게 적어 주세요.', $L, 'N')
)
New-Xlsx (Join-Path $outDir 'survey-sample.xlsx') '제주 여행자 불편 사항 설문' '제주 여행 중 겪는 불편을 알아보기 위한 설문입니다. 응답은 앱 기획에만 사용하며, 약 3분이 걸립니다.' $sample
