/**
 * 설문지 마크다운(docs/설문지.md 형식) 해석기
 *
 * 인식하는 형식
 *   # 제목                      → 폼 제목
 *   제목 아래 첫 일반 문장        → 폼 설명
 *   **Q1. 질문 내용**            → 질문
 *   - ① 선택지 / - 선택지         → 선택지 (질문 바로 아래 목록)
 *   선택지가 없으면 주관식(장문형), 질문에 "모두 선택"이 있으면 체크박스
 */
function parseSurveyMd(text) {
  var lines = String(text).replace(/^﻿/, '').replace(/\r/g, '').split('\n');
  var title = '';
  var description = '';
  var questions = [];
  var cur = null;

  for (var i = 0; i < lines.length; i++) {
    var line = lines[i].trim();
    var m;
    if (!line) continue;

    if (!title && (m = line.match(/^#\s+(.+)$/))) { title = m[1].trim(); continue; }

    if ((m = line.match(/^\*\*Q(\d+)\.\s*(.+?)\*\*$/))) {
      cur = { no: Number(m[1]), title: m[2].trim(), options: [] };
      questions.push(cur);
      continue;
    }

    if (cur && (m = line.match(/^[-*]\s+(?:[①-⑳]\s*|\d+[.)]\s*)?(.+)$/))) {
      cur.options.push(m[1].trim());
      continue;
    }

    if (!cur && title && !description && !/^(#|---|>|[-*]\s)/.test(line)) {
      description = line;
    }
  }

  questions.forEach(function (q) {
    if (q.options.length === 0) q.type = 'text';
    else if (/모두\s*선택/.test(q.title)) q.type = 'multi';
    else q.type = 'single';
    q.required = q.type !== 'text';
  });

  return { title: title, description: description, questions: questions };
}

if (typeof module !== 'undefined') module.exports = { parseSurveyMd: parseSurveyMd };
