// ─────────────────────────────────────────────────────────────
//  가입·로그인·기록 (서버와 주고받는 부분)
//  설정은 config.js 의 account 한 곳에 있어요.
//  - 가입 정보(아이디, 비밀번호 해시)와 기록은 브라우저가 아니라 서버의 JSON 파일에 저장돼요.
//  - 브라우저에는 로그인 확인용 임시 열쇠(토큰)만 이 탭이 열려 있는 동안 둬요. 비밀번호는 어디에도 저장하지 않아요.
//  - 로그인 없이 쓰는 사람의 정보는 서버로 보내지 않아요. (아래 함수들은 로그인했을 때만 불러요.)
// ─────────────────────────────────────────────────────────────
(function () {
  'use strict';

  var TOKEN_KEY = 'jeju.session';
  var memToken = '';   // sessionStorage를 못 쓰는 환경을 위한 대비

  function cfg() { return (window.JEJU_CONFIG && window.JEJU_CONFIG.account) || { provider: 'none', endpoint: '', timeoutMs: 10000 }; }

  // 연결 상태. usable 이 false 이면 가입·로그인은 못 하지만 '로그인 없이 쓰기'는 그대로 돼요.
  function status() {
    var c = cfg();
    return { provider: c.provider || 'none', usable: c.provider === 'proxy' && !!c.endpoint };
  }

  function getToken() {
    try { return window.sessionStorage.getItem(TOKEN_KEY) || memToken; } catch (e) { return memToken; }
  }
  function setToken(t) {
    memToken = t || '';
    try { if (t) window.sessionStorage.setItem(TOKEN_KEY, t); else window.sessionStorage.removeItem(TOKEN_KEY); } catch (e) { /* 없어도 돼요 */ }
  }

  // 서버 호출. 실패하면 { code, status } 를 던져요. code: off | network | timeout | server | 서버가 준 오류 이름(bad-login, exists, locked …)
  function call(method, path, body) {
    var s = status();
    if (!s.usable) return Promise.reject({ code: 'off' });
    var c = cfg(), ctl = typeof AbortController === 'function' ? new AbortController() : null;
    var timer = setTimeout(function () { if (ctl) ctl.abort(); }, c.timeoutMs || 10000);
    var headers = { 'Content-Type': 'application/json; charset=utf-8' }, t = getToken();
    if (t) headers.Authorization = 'Bearer ' + t;
    return fetch(c.endpoint.replace(/\/$/, '') + '/' + path, { method: method, headers: headers, cache: 'no-store',
      body: body === undefined ? undefined : JSON.stringify(body), signal: ctl ? ctl.signal : undefined })
      .then(function (r) {
        clearTimeout(timer);
        return r.json().catch(function () { return {}; }).then(function (j) {
          if (!r.ok) throw { code: j.error || 'server', status: r.status };
          return j;
        });
      }, function (e) {
        clearTimeout(timer);
        throw { code: e && e.name === 'AbortError' ? 'timeout' : 'network' };
      });
  }

  function start(path, id, pw) {
    return call('POST', path, { id: String(id || ''), pw: String(pw || '') }).then(function (j) {
      setToken(j.token);
      return { id: j.id };
    });
  }

  window.JejuAccount = {
    status: status,
    hasToken: function () { return !!getToken(); },
    signup: function (id, pw) { return start('signup', id, pw); },
    login: function (id, pw) { return start('login', id, pw); },
    // 서버에서 로그인 확인. 서버가 다시 켜졌거나 시간이 지났으면 실패하고 토큰을 지워요.
    me: function () {
      return call('GET', 'me').then(function (j) { return { id: j.id }; }, function (e) { if (e && e.code === 'auth') setToken(''); throw e; });
    },
    logout: function () {
      var done = function () { setToken(''); };
      return call('POST', 'logout').then(done, done);
    },
    records: function () { return call('GET', 'records').then(function (j) { return j.records || []; }); },
    // rec: { type:'recs', ids:[…], prefs:{…} } 또는 { type:'course', ids:[…], summary:{…} }
    addRecord: function (rec) { return call('POST', 'records', rec); },
    clearRecords: function () { return call('POST', 'records/clear'); },
    _setToken: setToken   // 시험용
  };
})();
