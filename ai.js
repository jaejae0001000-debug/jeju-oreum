// ─────────────────────────────────────────────────────────────
//  AI 추천 연결 코드 — 요청 만들기 · 보내기 · 답 검사하기
//  설정은 config.js, 고정 지시는 prompts/system-prompt.md 에 있어요.
//
//  ■ 보내는 요청 (JSON, schemaVersion 1)
//    {
//      schemaVersion: 1,
//      systemPrompt:  "…prompts/system-prompt.md 내용 그대로…",
//      preferences:   { who, walk:{label,meaning}, time:{label,meaning}, view:{label,meaning} },
//      candidates:    [ { id, name, location, area, elevationM, relativeHeightM, climbMinutes, difficulty,
//                         companions[], moodTags[], rainyDay, tagline, verifyStatus, checkNeeded[],
//                         today:{ state, message, demo:true } } … ]      ← oreums.json 의 오름 전부
//    }
//
//  ■ 받아야 하는 답 (JSON, schemaVersion 1)
//    { schemaVersion: 1,
//      picks: [ { id, reason, course } × 3 ],     ← id 는 candidates 안의 정수, 서로 달라야 하고 통제(stop)는 안 됨
//      caution?: "전체 주의 한 줄" }              ← reason ≤ 80자, course ≤ 300자, caution ≤ 120자
//
//  답이 이 형식에 맞지 않거나, 연결이 없거나, 시간 안에 오지 않으면 오류(code)를 던지고,
//  화면은 규칙 추천을 대신 보여 줘요.  code: off | timeout | network | http | prompt | format
// ─────────────────────────────────────────────────────────────
(function () {
  'use strict';
  var SCHEMA_VERSION = 1;
  var LIMIT = { reason: 80, course: 300, caution: 120 };
  var DEFAULTS = { provider: 'none', endpoint: '', timeoutMs: 15000, systemPromptPath: 'prompts/system-prompt.md', maxPicks: 3, mock: { behavior: 'ok' } };
  var promptCache = null;

  function err(code, detail) { var e = new Error(detail || code); e.code = code; return e; }

  // config.js 가 없거나 깨져도 '연결 안 함'으로 안전하게 동작해요.
  function cfg() {
    var c = (window.JEJU_CONFIG && window.JEJU_CONFIG.ai) || {}, o = {};
    Object.keys(DEFAULTS).forEach(function (k) { o[k] = c[k] !== undefined ? c[k] : DEFAULTS[k]; });
    return o;
  }
  // usable: 눌러서 시도해 볼 수 있는 상태 / test: 시험용 가짜 답 / label: 화면에 쓰는 말
  function status() {
    var c = cfg();
    if (c.provider === 'proxy' && c.endpoint) return { provider: 'proxy', usable: true, test: false, label: '연결됨' };
    if (c.provider === 'mock') return { provider: 'mock', usable: true, test: true, label: '시험용 응답' };
    return { provider: 'none', usable: false, test: false, label: '연결 안 함' };
  }

  // ---- 고정 지시 불러오기 ----
  function loadSystemPrompt() {
    var c = cfg();
    if (c.provider === 'mock') return Promise.resolve('');
    if (promptCache) return Promise.resolve(promptCache);
    if (!/^https?:$/.test(location.protocol)) return Promise.reject(err('prompt', '파일로 열면 고정 지시를 불러올 수 없어요.'));
    return fetch(c.systemPromptPath, { cache: 'no-store' })
      .then(function (r) { if (!r.ok) throw 0; return r.text(); })
      .then(function (t) { if (!t.trim()) throw 0; promptCache = t; return t; })
      .catch(function () { throw err('prompt', '고정 지시 파일을 불러오지 못했어요.'); });
  }

  // ---- 요청 만들기 ----
  // input: { preferences, places, todayOf(place), systemPrompt }
  function buildRequest(input) {
    return {
      schemaVersion: SCHEMA_VERSION,
      systemPrompt: input.systemPrompt || '',
      preferences: input.preferences,
      candidates: input.places.map(function (p) {
        var d = input.todayOf(p);
        return {
          id: p.id, name: p.name, location: p.location, area: p.area,
          elevationM: p.elevationM, relativeHeightM: p.relativeHeightM, climbMinutes: p.climbMinutes,
          difficulty: p.difficulty, companions: p.companions || [], moodTags: p.moodTags || [],
          rainyDay: p.rainyDay, tagline: p.tagline, verifyStatus: p.verifyStatus, checkNeeded: p.checkNeeded || [],
          today: { state: d.s, message: d.msg, demo: true }
        };
      })
    };
  }

  // ---- 답 검사하기 ----
  function validate(raw, request) {
    var obj = raw;
    if (typeof raw === 'string') {
      var t = raw.trim().replace(/^```(?:json)?\s*/i, '').replace(/\s*```$/, '');
      try { obj = JSON.parse(t); } catch (e) { throw err('format', '답이 JSON이 아니에요.'); }
    }
    if (!obj || typeof obj !== 'object' || Array.isArray(obj)) throw err('format', '답이 객체가 아니에요.');
    if (obj.schemaVersion !== SCHEMA_VERSION) throw err('format', 'schemaVersion이 맞지 않아요.');
    var want = cfg().maxPicks;
    if (!Array.isArray(obj.picks) || obj.picks.length !== want) throw err('format', 'picks가 정확히 ' + want + '개가 아니에요.');
    var byId = {}; request.candidates.forEach(function (c) { byId[c.id] = c; });
    var seen = {}, picks = obj.picks.map(function (p, i) {
      if (!p || typeof p !== 'object') throw err('format', 'picks[' + i + ']가 객체가 아니에요.');
      if (!Number.isInteger(p.id) || !byId[p.id]) throw err('format', 'picks[' + i + '].id가 후보에 없어요.');
      if (seen[p.id]) throw err('format', '같은 장소를 두 번 골랐어요.');
      seen[p.id] = 1;
      if (byId[p.id].today.state === 'stop') throw err('format', '통제된 곳을 골랐어요.');
      if (typeof p.reason !== 'string' || !p.reason.trim() || p.reason.length > LIMIT.reason || /[\r\n]/.test(p.reason)) throw err('format', 'reason이 형식에 맞지 않아요.');
      if (typeof p.course !== 'string' || !p.course.trim() || p.course.length > LIMIT.course) throw err('format', 'course가 형식에 맞지 않아요.');
      return { id: p.id, reason: p.reason.trim(), course: p.course.trim() };
    });
    var caution = null;
    if (obj.caution !== undefined && obj.caution !== null) {
      if (typeof obj.caution !== 'string' || obj.caution.length > LIMIT.caution) throw err('format', 'caution이 형식에 맞지 않아요.');
      caution = obj.caution.trim() || null;
    }
    return { picks: picks, caution: caution };
  }

  // ---- 보내기 ----
  function race(promise, ms) {
    return new Promise(function (resolve, reject) {
      var timer = setTimeout(function () { reject(err('timeout', '시간 안에 답이 오지 않았어요.')); }, ms);
      promise.then(function (v) { clearTimeout(timer); resolve(v); }, function (e) { clearTimeout(timer); reject(e); });
    });
  }
  function viaProxy(request, c) {
    var ctl = typeof AbortController === 'function' ? new AbortController() : null;
    return fetch(c.endpoint, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(request), signal: ctl && ctl.signal })
      .catch(function () { throw err('network', '서버에 연결하지 못했어요.'); })
      .then(function (r) { if (!r.ok) throw err('http', '서버가 ' + r.status + '으로 답했어요.'); return r.text(); });
  }
  // 시험용 가짜 답: 실제 AI가 아니에요. 답 검사·화면 흐름을 확인하려는 용도예요.
  function viaMock(request, c) {
    var b = (c.mock && c.mock.behavior) || 'ok';
    if (b === 'fail') return Promise.reject(err('network', '시험용: 연결 실패'));
    if (b === 'slow') return new Promise(function () {});   // 끝내 답하지 않아 시간 초과가 나요
    if (b === 'invalid') return Promise.resolve({ schemaVersion: 1, picks: [{ id: 99999, reason: '없는 장소', course: '없는 장소' }] });
    var open = request.candidates.filter(function (x) { return x.today.state !== 'stop'; }).slice(0, c.maxPicks);
    return Promise.resolve({
      schemaVersion: SCHEMA_VERSION,
      picks: open.map(function (x) { return { id: x.id, reason: '시험용 응답이에요. 실제 AI가 쓴 글이 아니에요.', course: '시험용 코스 설명이에요. ' + x.name + '은(는) ' + (x.climbMinutes != null ? '정상까지 약 ' + x.climbMinutes + '분이에요.' : '걷는 시간은 확인 못 했어요.') }; }),
      caution: '시험용 응답이라 실제 추천이 아니에요.'
    });
  }
  function ask(request) {
    var c = cfg(), s = status();
    if (!s.usable) return Promise.reject(err('off', 'AI가 연결되어 있지 않아요.'));
    var p = c.provider === 'mock' ? viaMock(request, c) : viaProxy(request, c);
    return race(p, c.timeoutMs).then(function (raw) { return validate(raw, request); });
  }

  window.JejuAI = { SCHEMA_VERSION: SCHEMA_VERSION, cfg: cfg, status: status, loadSystemPrompt: loadSystemPrompt, buildRequest: buildRequest, validate: validate, ask: ask };
})();
