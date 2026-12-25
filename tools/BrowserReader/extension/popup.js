(() => {
  'use strict';

  const connDot = document.getElementById('conn-dot');
  const connLabel = document.getElementById('conn-label');
  const connDetail = document.getElementById('conn-detail');
  const btnReconnect = document.getElementById('btn-reconnect');
  const openOptions = document.getElementById('open-options');
  const activeTitle = document.getElementById('active-title');
  const activeUrl = document.getElementById('active-url');
  const btnToggleShare = document.getElementById('btn-toggle-share');
  const emptyTabs = document.getElementById('empty-tabs');
  const tabList = document.getElementById('tab-list');
  const errorBox = document.getElementById('popup-error');

  let currentActiveTab = null;

  function showError(message) {
    if (!message) {
      errorBox.hidden = true;
      errorBox.textContent = '';
      return;
    }
    errorBox.textContent = message;
    errorBox.hidden = false;
  }

  function stateLabel(state) {
    if (state === 'shared') return '共有中';
    if (state === 'needs_human_verification') return 'CF待ち';
    if (state === 'awaiting_user_consent') return '許可待ち';
    return state;
  }

  async function send(message) {
    return chrome.runtime.sendMessage(message);
  }

  async function refresh() {
    showError('');
    const resp = await send({ type: 'get_popup_state' });
    if (!resp || !resp.ok) {
      showError(resp?.error || '状態の取得に失敗しました。');
      return;
    }

    connDot.className = `dot ${resp.connected ? 'connected' : 'disconnected'}`;
    connLabel.textContent = resp.connected ? 'ブリッジ接続済み' : '未接続';
    if (resp.connected) {
      connDetail.textContent = `127.0.0.1:${resp.port}（設定: ${resp.configSource === 'manual' ? '手動上書き' : '自動連携'}）`;
    } else {
      connDetail.textContent = resp.lastError || `127.0.0.1:${resp.port ?? '-'} への接続待ち`;
    }

    currentActiveTab = resp.activeTab;
    if (currentActiveTab && /^https?:\/\//i.test(currentActiveTab.url || '')) {
      activeTitle.textContent = currentActiveTab.title || '(無題)';
      activeUrl.textContent = currentActiveTab.url;
      btnToggleShare.disabled = false;
      const isShared = currentActiveTab.state === 'shared';
      btnToggleShare.textContent = isShared ? 'このタブの AI 共有を解除' : 'このタブを AI に共有';
      btnToggleShare.classList.toggle('shared', isShared);
    } else {
      activeTitle.textContent = currentActiveTab?.title || '対象外のページ';
      activeUrl.textContent = currentActiveTab?.url || '';
      btnToggleShare.disabled = true;
      btnToggleShare.textContent = 'このページは共有対象外です';
      btnToggleShare.classList.remove('shared');
    }

    tabList.textContent = '';
    const tabs = Array.isArray(resp.tabs) ? resp.tabs : [];
    emptyTabs.hidden = tabs.length > 0;

    for (const tab of tabs) {
      const li = document.createElement('li');
      li.className = 'tab-item';

      const badge = document.createElement('span');
      badge.className = `tab-badge ${tab.state}`;
      badge.textContent = stateLabel(tab.state);

      const mainBtn = document.createElement('button');
      mainBtn.type = 'button';
      mainBtn.className = 'tab-item-main';
      const titleSpan = document.createElement('span');
      titleSpan.className = 'tab-item-title';
      titleSpan.textContent = tab.title || tab.url || `Tab ${tab.tabId}`;
      mainBtn.appendChild(titleSpan);
      mainBtn.addEventListener('click', async () => {
        await send({ type: 'focus_tab', tabId: tab.tabId });
      });

      const closeBtn = document.createElement('button');
      closeBtn.type = 'button';
      closeBtn.className = 'small-btn';
      closeBtn.textContent = '解除';
      closeBtn.addEventListener('click', async () => {
        await send({ type: 'unshare_tab', tabId: tab.tabId });
        await refresh();
      });

      li.append(badge, mainBtn, closeBtn);
      tabList.appendChild(li);
    }
  }

  btnToggleShare.addEventListener('click', async () => {
    if (!currentActiveTab) return;
    btnToggleShare.disabled = true;
    try {
      const resp = await send({ type: 'toggle_share_tab', tabId: currentActiveTab.id });
      if (!resp?.ok) {
        showError(resp?.error || '共有の切り替えに失敗しました。');
      }
    } finally {
      await refresh();
    }
  });

  btnReconnect.addEventListener('click', async () => {
    btnReconnect.disabled = true;
    try {
      await send({ type: 'reconnect_bridge' });
      await new Promise((r) => setTimeout(r, 350));
    } finally {
      btnReconnect.disabled = false;
      await refresh();
    }
  });

  openOptions.addEventListener('click', () => {
    chrome.runtime.openOptionsPage();
  });

  void refresh();
})();
