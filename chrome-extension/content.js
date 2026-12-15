/**
 * 구글 폼 수정 화면에 질문을 자동 입력합니다. (페이지 컨텍스트에서 실행)
 * popup.js 가 window.__jejuFormPayload 에 해석된 설문 데이터를 넣어 줍니다.
 */
(function () {
  if (window.__jejuFormRunning) { return; }
  var payload = window.__jejuFormPayload;
  if (!payload || !payload.questions) { return; }
  window.__jejuFormRunning = true;

  var sleep = function (ms) { return new Promise(function (r) { setTimeout(r, ms); }); };
  var visible = function (el) { return !!el && el.offsetParent !== null; };

  // ---- 진행 상황 표시 ----
  var badge = document.createElement('div');
  badge.style.cssText = 'position:fixed;right:16px;bottom:16px;z-index:2147483647;background:#0f6f7a;color:#fff;' +
    'padding:10px 14px;border-radius:10px;font:600 14px/1.4 sans-serif;box-shadow:0 4px 14px rgba(0,0,0,.3);max-width:280px';
  document.body.appendChild(badge);
  function status(t) { badge.textContent = t; }

  async function waitFor(fn, timeout, step) {
    var end = Date.now() + (timeout || 4000);
    while (Date.now() < end) { var v = fn(); if (v) return v; await sleep(step || 100); }
    return null;
  }

  // ---- 도우미 ----
  function typeInto(el, text) {
    el.focus();
    document.execCommand('selectAll', false, null);
    document.execCommand('insertText', false, text);
  }
  function lastOf(selector) {
    var list = Array.prototype.slice.call(document.querySelectorAll(selector));
    return list[list.length - 1];
  }
  function typeBoxes() { return document.querySelectorAll('[role="listbox"][aria-label="질문 유형"]'); }

  async function addQuestion() {
    var btns = Array.prototype.slice.call(document.querySelectorAll('[aria-label="질문 추가"]')).filter(visible);
    if (!btns.length) throw new Error('"질문 추가" 버튼을 찾지 못했어요. 구글 폼 수정 화면인지 확인해 주세요.');
    var before = typeBoxes().length;
    btns[btns.length - 1].click();
    await waitFor(function () { return typeBoxes().length > before; }, 4000);
    await sleep(250);
  }

  async function setType(label) {
    var box = lastOf('[role="listbox"][aria-label="질문 유형"]');
    if (!box) return;
    var sel = box.querySelector('[aria-selected="true"]');
    if (sel && sel.innerText.trim() === label) return;       // 이미 원하는 유형
    box.click();
    await sleep(300);
    var opt = Array.prototype.slice.call(document.querySelectorAll('[role="option"]'))
      .filter(visible).filter(function (o) { return o.innerText.trim() === label; })[0];
    if (opt) { opt.click(); await sleep(400); }
  }

  async function fillOptions(options) {
    var inputs = document.querySelectorAll('input[aria-label="옵션 값"]');
    var first = inputs[inputs.length - 1];
    if (!first) return;
    first.focus();
    await sleep(100);
    var dt = new DataTransfer();
    dt.setData('text/plain', options.join('\n'));
    first.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }));
    await sleep(400);

    // 마지막 선택지 끝에 남는 기본 문구("옵션 1") 정리
    var all = Array.prototype.slice.call(document.querySelectorAll('input[aria-label="옵션 값"]'));
    var mine = all.slice(all.length - options.length);
    for (var i = 0; i < mine.length; i++) {
      var el = mine[i];
      if (el.value !== options[i] && /옵션 \d+$/.test(el.value)) {
        el.focus(); await sleep(60);
        var n = el.value.length, extra = el.value.match(/옵션 \d+$/)[0].length;
        el.setSelectionRange(n - extra, n);
        document.execCommand('delete');
        await sleep(100);
      }
    }
  }

  async function setRequired(wantRequired) {
    var cb = lastOf('[role="checkbox"][aria-label="필수"], input[aria-label="필수"]');
    if (!cb) return;
    var isOn = cb.getAttribute('aria-checked') === 'true' || cb.checked === true;
    if (isOn !== wantRequired) { cb.click(); await sleep(150); }
  }

  async function run() {
    try {
      var qs = payload.questions;

      if (payload.fillHeader) {
        var boxes = Array.prototype.slice.call(document.querySelectorAll('[role="textbox"]')).filter(visible);
        if (payload.title && boxes[0]) { typeInto(boxes[0], payload.title); await sleep(200); }
        if (payload.description && boxes[1]) { typeInto(boxes[1], payload.description); await sleep(200); }
      }

      // 새 양식의 기본 빈 질문이 하나 있으면 그것부터 사용
      var reuse = typeBoxes().length === 1 &&
        !!document.querySelector('[role="textbox"][aria-label="제목 없는 질문"]');

      for (var i = 0; i < qs.length; i++) {
        var q = qs[i];
        status('입력 중… ' + (i + 1) + ' / ' + qs.length);

        if (i === 0 && reuse) {
          document.querySelector('[role="textbox"][aria-label="제목 없는 질문"]').focus();
          await sleep(200);
        } else {
          await addQuestion();
        }

        document.execCommand('insertText', false, q.title);
        await sleep(300);

        var typeLabel = { multi: '체크박스', text: '장문형', short: '단답형' }[q.type] || '객관식 질문';
        await setType(typeLabel);
        if (q.type === 'single' || q.type === 'multi') { await fillOptions(q.options); }
        await setRequired(!!q.required);
      }

      status('완료! ' + qs.length + '개 질문을 입력했어요. 내용을 한 번 확인해 주세요.');
    } catch (e) {
      status('중단됨: ' + e.message);
      console.error('[설문지 자동 입력]', e);
    } finally {
      window.__jejuFormRunning = false;
      window.__jejuFormPayload = null;
      setTimeout(function () { badge.remove(); }, 15000);
    }
  }

  run();
})();
