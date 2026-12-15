/**
 * 엑셀(.xlsx) 양식 읽기 — 외부 라이브러리 없이 브라우저 기능만 사용합니다.
 * 엑셀 양식: "기본정보" 시트(폼 제목·설명), "질문" 시트(번호/질문/유형/필수/선택지1~10)
 */

// ---------- ZIP 읽기 ----------
async function xlsxUnzip(buf) {
  var dv = new DataView(buf);
  var u8 = new Uint8Array(buf);
  var eocd = -1;
  for (var i = buf.byteLength - 22; i >= Math.max(0, buf.byteLength - 70000); i--) {
    if (dv.getUint32(i, true) === 0x06054b50) { eocd = i; break; }
  }
  if (eocd < 0) throw new Error('엑셀(.xlsx) 파일이 아니에요.');
  var count = dv.getUint16(eocd + 10, true);
  var pos = dv.getUint32(eocd + 16, true);
  var td = new TextDecoder('utf-8');
  var files = {};
  for (var n = 0; n < count; n++) {
    if (dv.getUint32(pos, true) !== 0x02014b50) throw new Error('엑셀 파일 구조를 읽지 못했어요.');
    var method = dv.getUint16(pos + 10, true);
    var csize = dv.getUint32(pos + 20, true);
    var nlen = dv.getUint16(pos + 28, true);
    var elen = dv.getUint16(pos + 30, true);
    var clen = dv.getUint16(pos + 32, true);
    var off = dv.getUint32(pos + 42, true);
    var name = td.decode(u8.subarray(pos + 46, pos + 46 + nlen));
    var lnlen = dv.getUint16(off + 26, true);
    var lelen = dv.getUint16(off + 28, true);
    var start = off + 30 + lnlen + lelen;
    files[name] = { method: method, data: u8.subarray(start, start + csize) };
    pos += 46 + nlen + elen + clen;
  }
  return files;
}

async function xlsxText(entry) {
  if (!entry) return null;
  var bytes = entry.data;
  if (entry.method === 8) {
    var stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream('deflate-raw'));
    bytes = new Uint8Array(await new Response(stream).arrayBuffer());
  } else if (entry.method !== 0) {
    throw new Error('지원하지 않는 압축 방식이에요.');
  }
  return new TextDecoder('utf-8').decode(bytes);
}

function xmlDoc(text) { return new DOMParser().parseFromString(text, 'application/xml'); }
function byTag(node, tag) { return Array.prototype.slice.call(node.getElementsByTagNameNS('*', tag)); }

// <si> 또는 <is> 안의 글자 모으기 (루비/발음 표기 <rPh> 는 제외)
function xlsxRichText(node) {
  return byTag(node, 't').filter(function (t) { return !t.parentNode || t.parentNode.localName !== 'rPh'; })
    .map(function (t) { return t.textContent; }).join('');
}

function xlsxColIndex(ref) {
  var letters = ref.replace(/[0-9]/g, '');
  var n = 0;
  for (var i = 0; i < letters.length; i++) n = n * 26 + (letters.charCodeAt(i) - 64);
  return n - 1;
}

// ---------- 시트 → 2차원 배열 ----------
async function xlsxReadSheets(buf) {
  var files = await xlsxUnzip(buf);
  var wbText = await xlsxText(files['xl/workbook.xml']);
  if (!wbText) throw new Error('엑셀 파일 구조를 읽지 못했어요.');
  var relsText = await xlsxText(files['xl/_rels/workbook.xml.rels']);
  var rels = {};
  byTag(xmlDoc(relsText), 'Relationship').forEach(function (r) {
    var target = r.getAttribute('Target');
    rels[r.getAttribute('Id')] = target.charAt(0) === '/' ? target.slice(1) : 'xl/' + target;
  });

  var shared = [];
  var ssText = await xlsxText(files['xl/sharedStrings.xml']);
  if (ssText) byTag(xmlDoc(ssText), 'si').forEach(function (si) { shared.push(xlsxRichText(si)); });

  var sheets = {};
  var list = byTag(xmlDoc(wbText), 'sheet');
  for (var s = 0; s < list.length; s++) {
    var name = list[s].getAttribute('name');
    var rid = list[s].getAttributeNS('http://schemas.openxmlformats.org/officeDocument/2006/relationships', 'id');
    var text = await xlsxText(files[rels[rid]]);
    if (!text) continue;
    var rows = [];
    byTag(xmlDoc(text), 'row').forEach(function (row) {
      var r = Number(row.getAttribute('r')) - 1;
      var cells = [];
      byTag(row, 'c').forEach(function (c) {
        var idx = xlsxColIndex(c.getAttribute('r'));
        var t = c.getAttribute('t');
        var v = '';
        if (t === 'inlineStr') {
          var is = byTag(c, 'is')[0]; v = is ? xlsxRichText(is) : '';
        } else {
          var ve = byTag(c, 'v')[0];
          var raw = ve ? ve.textContent : '';
          if (t === 's') v = shared[Number(raw)] || '';
          else if (t === 'b') v = raw === '1' ? 'TRUE' : 'FALSE';
          else v = raw;
        }
        cells[idx] = String(v).trim();
      });
      rows[r] = cells;
    });
    sheets[name] = rows;
  }
  return sheets;
}

// ---------- 시트 → 설문 데이터 ----------
function xlsxCell(row, i) { return row && row[i] != null ? String(row[i]).trim() : ''; }

function xlsxType(raw, optionCount) {
  var t = raw.replace(/\s/g, '');
  if (/체크|복수|다중|checkbox/i.test(t)) return 'multi';
  if (/장문|서술|주관|paragraph/i.test(t)) return 'text';
  if (/단답|short/i.test(t)) return 'short';
  if (/객관|단일|radio|choice/i.test(t)) return 'single';
  return optionCount > 0 ? 'single' : 'text';
}

function xlsxRequired(raw, type) {
  var r = raw.replace(/\s/g, '').toLowerCase();
  if (/^(y|yes|o|true|1|예|네|필수)$/.test(r)) return true;
  if (/^(n|no|x|false|0|아니오|아니요|선택)$/.test(r)) return false;
  return type === 'single' || type === 'multi';
}

async function parseSurveyXlsx(buf) {
  var sheets = await xlsxReadSheets(buf);
  var names = Object.keys(sheets);
  var qRows = sheets['질문'] || sheets[names[names.length - 1]];
  var info = sheets['기본정보'] || [];
  var title = '', description = '';
  info.forEach(function (row) {
    var label = xlsxCell(row, 0), value = xlsxCell(row, 1);
    if (/제목/.test(label)) title = value;
    else if (/설명/.test(label)) description = value;
  });

  var questions = [];
  (qRows || []).forEach(function (row, i) {
    if (i === 0 || !row) return;                       // 맨 윗줄은 제목 줄
    var qTitle = xlsxCell(row, 1);
    if (!qTitle) return;
    var options = [];
    for (var c = 4; c < row.length; c++) { var o = xlsxCell(row, c); if (o) options.push(o); }
    var type = xlsxType(xlsxCell(row, 2), options.length);
    if (type === 'text' || type === 'short') options = [];
    if ((type === 'single' || type === 'multi') && options.length === 0) {
      throw new Error((questions.length + 1) + '번째 질문("' + qTitle + '")에 선택지가 없어요.');
    }
    questions.push({
      no: Number(xlsxCell(row, 0)) || questions.length + 1,
      title: qTitle, options: options, type: type,
      required: xlsxRequired(xlsxCell(row, 3), type)
    });
  });
  return { title: title, description: description, questions: questions };
}

if (typeof module !== 'undefined') module.exports = { parseSurveyXlsx: parseSurveyXlsx };
