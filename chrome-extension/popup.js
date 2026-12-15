(function () {
  var fileEl = document.getElementById('file');
  var runBtn = document.getElementById('run');
  var preview = document.getElementById('preview');
  var msg = document.getElementById('msg');
  var parsed = null;

  function say(text, cls) { msg.textContent = text; msg.className = cls || ''; }

  fileEl.addEventListener('change', function () {
    parsed = null; runBtn.disabled = true; preview.style.display = 'none'; say('');
    var f = fileEl.files[0];
    if (!f) return;
    var reader = new FileReader();
    reader.onload = function () {
      parsed = parseSurveyMd(reader.result);
      if (!parsed.questions.length) {
        say('질문을 찾지 못했어요. "**Q1. 질문**" 형식인지 확인해 주세요.', 'err');
        parsed = null; return;
      }
      var names = { single: '객관식', multi: '체크박스', text: '장문형' };
      var html = '<b>' + escapeHtml(parsed.title || '(제목 없음)') + '</b> · 질문 ' + parsed.questions.length + '개<ol>';
      parsed.questions.forEach(function (q) {
        html += '<li>' + escapeHtml(q.title) + ' <i>(' + names[q.type] + (q.options.length ? ', 선택지 ' + q.options.length : '') + ')</i></li>';
      });
      preview.innerHTML = html + '</ol>';
      preview.style.display = 'block';
      runBtn.disabled = false;
    };
    reader.readAsText(f, 'utf-8');
  });

  runBtn.addEventListener('click', async function () {
    if (!parsed) return;
    runBtn.disabled = true;
    say('입력을 시작합니다. 이 창을 닫아도 계속 진행돼요.');
    try {
      var tabs = await chrome.tabs.query({ active: true, currentWindow: true });
      var tab = tabs[0];
      if (!tab || !/^https:\/\/docs\.google\.com\/forms\/d\/[^/]+\/edit/.test(tab.url || '')) {
        say('구글 폼 "수정 화면"(…/forms/d/…/edit)을 연 탭에서 실행해 주세요.', 'err');
        runBtn.disabled = false; return;
      }
      var payload = {
        title: parsed.title, description: parsed.description,
        fillHeader: document.getElementById('optTitle').checked,
        questions: parsed.questions
      };
      await chrome.scripting.executeScript({ target: { tabId: tab.id }, world: 'MAIN', func: function (p) { window.__jejuFormPayload = p; }, args: [payload] });
      await chrome.scripting.executeScript({ target: { tabId: tab.id }, world: 'MAIN', files: ['content.js'] });
      say('폼 화면에서 진행 상황을 확인하세요.', 'ok');
    } catch (e) {
      say('실행하지 못했어요: ' + e.message, 'err');
      runBtn.disabled = false;
    }
  });

  function escapeHtml(s) {
    return String(s).replace(/[&<>"]/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]; });
  }
})();
