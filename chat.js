// ─────────────────────────────────────────────────────────────
//  오름 도우미(챗봇) 연결 — 설정은 config.js의 chat 한 곳, 고정 지시는 prompts/chatbot-prompt.md
//  ※ 이 파일에는 비밀번호·API 키를 쓰지 않아요. 키는 서버(프록시)에만 두어요.
//  이 파일이 하는 일: 질문과 앞선 대화를 서버로 보내고, 돌아온 답이 약속한 형식인지 검사해요.
//  오름 정보는 보내지 않아요. 답의 근거는 서버에 저장된 oreums.json이에요.
// ─────────────────────────────────────────────────────────────
(function () {
  'use strict';

  var DEFAULTS = { provider: 'none', endpoint: '', timeoutMs: 15000, historyMax: 10, questionMax: 200 };
  var ANSWER_MAX = 400;   // 말풍선에 쓸 답의 글자 수 상한 (지시는 150자 안팎)

  function config() {
    var c = (window.JEJU_CONFIG && window.JEJU_CONFIG.chat) || {}, o = {}, k;
    for (k in DEFAULTS) o[k] = c[k] !== undefined ? c[k] : DEFAULTS[k];
    return o;
  }

  // 연결 상태: 화면에서 입력창을 열지 말지 정해요.
  function status() {
    var c = config();
    if (c.provider === 'proxy' && c.endpoint) return { usable: true, label: '연결됨' };
    return { usable: false, label: '연결 안 함' };
  }

  function fail(code, msg) { var e = new Error(msg || code); e.code = code; return e; }

  // 답 검사: { answer: 글, ids: [번호], found: true|false } 만 받아요.
  function validate(d) {
    if (!d || typeof d !== 'object') throw fail('invalid', 'not-object');
    if (typeof d.answer !== 'string' || !d.answer.trim()) throw fail('invalid', 'answer');
    if (d.answer.length > ANSWER_MAX) throw fail('invalid', 'answer-too-long');
    if (d.ids !== undefined && !(Array.isArray(d.ids) && d.ids.every(function (n) { return typeof n === 'number'; }))) throw fail('invalid', 'ids');
    var out = { answer: d.answer.trim(), ids: d.ids || [], found: d.found !== false, stage: typeof d.stage === 'string' ? d.stage : '' };
    if (d.course !== undefined && d.course !== null) out.course = validateCourse(d.course);
    return out;
  }

  // 코스 카드용 답 검사: summary(조건 3가지) + stops(순서·id·이유) + note(선택). 모양이 틀리면 거절해요.
  function validateCourse(c) {
    function text(v, max) { return typeof v === 'string' && v.trim() && v.length <= max ? v.trim() : null; }
    if (!c || typeof c !== 'object' || !c.summary || typeof c.summary !== 'object') throw fail('invalid', 'course');
    var s = { mobility: text(c.summary.mobility, 20), time: text(c.summary.time, 20), who: text(c.summary.who, 20) };
    if (!s.mobility || !s.time || !s.who) throw fail('invalid', 'course-summary');
    if (!Array.isArray(c.stops) || c.stops.length < 1 || c.stops.length > 3) throw fail('invalid', 'course-stops');
    var seen = {}, stops = c.stops.map(function (x) {
      var reason = x && text(x.reason, 120);
      if (!x || typeof x.id !== 'number' || !reason || seen[x.id]) throw fail('invalid', 'course-stop');
      seen[x.id] = 1;
      return { id: x.id, reason: reason };
    });
    var note = c.note === undefined || c.note === null ? '' : text(c.note, 120);
    if (note === null) throw fail('invalid', 'course-note');
    return { summary: s, stops: stops, note: note };
  }

  // 질문 한 개를 보내고 답을 돌려줘요. 실패하면 code가 붙은 오류로 거절해요.
  //   off(연결 안 함) | timeout(시간 초과) | network(연결 실패) | server(서버 오류) | invalid(답 형식 틀림)
  function ask(question, history) {
    var c = config();
    if (!status().usable) return Promise.reject(fail('off'));
    var q = String(question || '').trim().slice(0, c.questionMax);
    if (!q) return Promise.reject(fail('invalid', 'empty-question'));
    var request = {
      schemaVersion: 1,
      kind: 'chat',
      question: q,
      history: (history || []).slice(-c.historyMax).map(function (m) { return { role: m.role === 'user' ? 'user' : 'bot', text: String(m.text || '').slice(0, 400) }; })
    };
    var ctl = typeof AbortController !== 'undefined' ? new AbortController() : null;
    var timer = null, timedOut = false;
    var timeout = new Promise(function (_, reject) {
      timer = setTimeout(function () { timedOut = true; if (ctl) ctl.abort(); reject(fail('timeout')); }, c.timeoutMs);
    });
    var call = fetch(c.endpoint, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(request), signal: ctl && ctl.signal })
      .then(function (r) {
        if (r.status === 504) throw fail('timeout');
        if (!r.ok) throw fail('server', 'http-' + r.status);
        return r.json().catch(function () { throw fail('invalid', 'json'); });
      })
      .then(validate)
      .catch(function (e) {
        if (e && e.code) throw e;
        throw fail(timedOut ? 'timeout' : 'network', e && e.message);
      });
    return Promise.race([call, timeout]).then(function (v) { clearTimeout(timer); return v; }, function (e) { clearTimeout(timer); throw e; });
  }

  window.JejuChat = { status: status, ask: ask, config: config, _validate: validate };
})();
