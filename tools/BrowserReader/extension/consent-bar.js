// 初回ドメインを AI が開いたときだけページ上部へ表示する Closed Shadow DOM 確認バー

(() => {
  'use strict';

  const HOST_ID = '__ai_skills_browser_reader_consent__';

  globalThis.__aiSkillsBrowserReaderShowConsentBar = function showConsentBar(options = {}) {
    const nonce = typeof options?.nonce === 'string' ? options.nonce : '';
    const expectedOrigin = typeof options?.expectedOrigin === 'string' ? options.expectedOrigin : '';
    if (!nonce || !expectedOrigin) {
      return { shown: false, reason: 'missing_binding' };
    }
    if (location.origin !== expectedOrigin) {
      return { shown: false, reason: 'origin_mismatch' };
    }

    // 古い nonce の確認バーが残っていれば差し替える
    const existing = document.getElementById(HOST_ID);
    if (existing) {
      existing.remove();
    }

    const host = document.createElement('div');
    host.id = HOST_ID;
    host.setAttribute('data-ai-skills-consent', 'true');
    Object.assign(host.style, {
      position: 'fixed',
      top: '0',
      left: '0',
      right: '0',
      zIndex: '2147483647',
      pointerEvents: 'auto',
      all: 'initial',
    });

    const shadow = host.attachShadow({ mode: 'closed' });
    const hostname = location.hostname || location.href;
    const shownOrigin = location.origin;
    const shownUrl = location.href;

    const style = document.createElement('style');
    style.textContent = `
      .bar {
        position: fixed;
        top: 0;
        left: 0;
        right: 0;
        z-index: 2147483647;
        display: flex;
        flex-wrap: wrap;
        align-items: center;
        justify-content: space-between;
        gap: 10px 16px;
        padding: 10px 16px;
        background: #0f172a;
        color: #f8fafc;
        border-bottom: 2px solid #38bdf8;
        box-shadow: 0 6px 20px rgba(0, 0, 0, 0.35);
        font-family: "Segoe UI", "Hiragino Sans", "Yu Gothic UI", sans-serif;
        font-size: 13px;
        line-height: 1.4;
        box-sizing: border-box;
      }
      .msg {
        display: flex;
        align-items: center;
        gap: 8px;
        flex: 1 1 280px;
      }
      .badge {
        display: inline-block;
        padding: 2px 6px;
        border-radius: 4px;
        background: #0284c7;
        color: #fff;
        font-size: 11px;
        font-weight: 700;
        letter-spacing: 0.03em;
      }
      .host {
        font-weight: 700;
        color: #7dd3fc;
        word-break: break-all;
      }
      .actions {
        display: flex;
        flex-wrap: wrap;
        gap: 8px;
      }
      button {
        cursor: pointer;
        border: 1px solid transparent;
        border-radius: 6px;
        padding: 6px 12px;
        font-size: 12px;
        font-weight: 600;
        font-family: inherit;
        transition: opacity 0.15s ease;
      }
      button:hover { opacity: 0.9; }
      .allow-once {
        background: #0ea5e9;
        color: #0b1120;
      }
      .allow-domain {
        background: #10b981;
        color: #062118;
      }
      .deny {
        background: transparent;
        color: #fca5a5;
        border-color: #ef4444;
      }
    `;

    const bar = document.createElement('div');
    bar.className = 'bar';
    bar.setAttribute('role', 'region');
    bar.setAttribute('aria-label', 'AI Browser Reader 読み取り許可確認');

    const msg = document.createElement('div');
    msg.className = 'msg';
    const badge = document.createElement('span');
    badge.className = 'badge';
    badge.textContent = 'AI読取確認';
    const text = document.createElement('span');
    text.append('AI (Browser Reader) が ');
    const hostEl = document.createElement('span');
    hostEl.className = 'host';
    hostEl.textContent = hostname;
    text.append(hostEl, ' の読み取り許可を求めています（読み取り専用）');
    msg.append(badge, text);

    const actions = document.createElement('div');
    actions.className = 'actions';

    function sendDecision(decision) {
      for (const btn of actions.querySelectorAll('button')) {
        btn.disabled = true;
      }
      chrome.runtime.sendMessage(
        {
          type: 'consent_decision',
          decision,
          nonce,
          shownOrigin,
          shownUrl,
        },
        () => {
          host.remove();
        },
      );
    }

    const btnOnce = document.createElement('button');
    btnOnce.type = 'button';
    btnOnce.className = 'allow-once';
    btnOnce.textContent = 'このタブだけ許可';
    btnOnce.addEventListener('click', () => sendDecision('allow_once'));

    const btnDomain = document.createElement('button');
    btnDomain.type = 'button';
    btnDomain.className = 'allow-domain';
    btnDomain.textContent = 'このドメインを今後自動許可';
    btnDomain.addEventListener('click', () => sendDecision('allow_domain'));

    const btnDeny = document.createElement('button');
    btnDeny.type = 'button';
    btnDeny.className = 'deny';
    btnDeny.textContent = '拒否';
    btnDeny.addEventListener('click', () => sendDecision('deny'));

    actions.append(btnOnce, btnDomain, btnDeny);
    bar.append(msg, actions);
    shadow.append(style, bar);

    (document.documentElement || document.body).appendChild(host);
    return { shown: true, origin: shownOrigin, nonce };
  };
})();
