(() => {
  'use strict';

  const STORAGE_KEY_SETTINGS = 'browserReaderSettings';
  const {
    DEFAULT_SETTINGS,
    normalizeDomainPattern,
    normalizeSettings,
    DEFAULT_DENY_DOMAINS,
  } = BrowserReaderPolicy;

  const autoAllowInput = document.getElementById('auto-allow-input');
  const btnAddAllow = document.getElementById('btn-add-allow');
  const autoAllowEmpty = document.getElementById('auto-allow-empty');
  const autoAllowList = document.getElementById('auto-allow-list');

  const denyInput = document.getElementById('deny-input');
  const btnAddDeny = document.getElementById('btn-add-deny');
  const btnResetDeny = document.getElementById('btn-reset-deny');
  const denyList = document.getElementById('deny-list');

  const maxAiTabsInput = document.getElementById('max-ai-tabs');
  const configStatus = document.getElementById('config-status');
  const portOverrideInput = document.getElementById('port-override');
  const tokenOverrideInput = document.getElementById('token-override');
  const btnSave = document.getElementById('btn-save');
  const statusMsg = document.getElementById('status-msg');

  let state = normalizeSettings(DEFAULT_SETTINGS);
  let baseState = normalizeSettings(DEFAULT_SETTINGS);
  let deltas = createEmptyDeltas();

  function createEmptyDeltas() {
    return {
      addedAllow: new Set(),
      removedAllow: new Set(),
      addedDeny: new Set(),
      removedDeny: new Set(),
      resetDeny: false,
    };
  }

  function showStatus(text, isError = false) {
    statusMsg.textContent = text;
    statusMsg.classList.toggle('error', isError);
  }

  function renderDomainList(ul, domains, onRemove) {
    ul.textContent = '';
    for (const domain of domains) {
      const li = document.createElement('li');
      li.className = 'domain-item';
      const code = document.createElement('code');
      code.textContent = domain;
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'secondary-btn';
      btn.textContent = '削除';
      btn.addEventListener('click', () => onRemove(domain));
      li.append(code, btn);
      ul.appendChild(li);
    }
  }

  function render() {
    autoAllowEmpty.hidden = state.autoAllowDomains.length > 0;
    renderDomainList(autoAllowList, state.autoAllowDomains, (domain) => {
      state.autoAllowDomains = state.autoAllowDomains.filter((d) => d !== domain);
      deltas.addedAllow.delete(domain);
      deltas.removedAllow.add(domain);
      render();
    });
    renderDomainList(denyList, state.denyDomains, (domain) => {
      state.denyDomains = state.denyDomains.filter((d) => d !== domain);
      deltas.addedDeny.delete(domain);
      deltas.removedDeny.add(domain);
      render();
    });
    maxAiTabsInput.value = String(state.maxAiTabs);
    portOverrideInput.value = state.bridgePortOverride ? String(state.bridgePortOverride) : '';
    tokenOverrideInput.value = state.bridgeTokenOverride || '';
  }

  async function inspectLocalConfig() {
    try {
      const resp = await fetch(chrome.runtime.getURL('config.local.json'));
      if (!resp.ok) throw new Error('missing');
      const cfg = await resp.json();
      configStatus.textContent = `自動連携済み: 127.0.0.1:${cfg.port}（共有トークン設定済み）`;
    } catch {
      configStatus.textContent = 'config.local.json が未配置です。Manage-Skills.ps1 で導入するか下で手動指定してください。';
    }
  }

  btnAddAllow.addEventListener('click', () => {
    const normalized = normalizeDomainPattern(autoAllowInput.value);
    if (!normalized) {
      showStatus('有効なドメイン名を入力してください。', true);
      return;
    }
    if (!state.autoAllowDomains.includes(normalized)) {
      state.autoAllowDomains.push(normalized);
    }
    deltas.removedAllow.delete(normalized);
    deltas.addedAllow.add(normalized);
    autoAllowInput.value = '';
    showStatus('');
    render();
  });

  btnAddDeny.addEventListener('click', () => {
    const normalized = normalizeDomainPattern(denyInput.value);
    if (!normalized) {
      showStatus('有効なドメイン名を入力してください。', true);
      return;
    }
    if (!state.denyDomains.includes(normalized)) {
      state.denyDomains.push(normalized);
    }
    deltas.removedDeny.delete(normalized);
    deltas.addedDeny.add(normalized);
    denyInput.value = '';
    showStatus('');
    render();
  });

  btnResetDeny.addEventListener('click', () => {
    state.denyDomains = [...DEFAULT_DENY_DOMAINS];
    deltas.resetDeny = true;
    deltas.addedDeny.clear();
    deltas.removedDeny.clear();
    render();
    showStatus('拒否ドメインを既定値へ戻しました（「設定を保存」で確定します）。');
  });

  btnSave.addEventListener('click', async () => {
    const draft = normalizeSettings({
      autoAllowDomains: state.autoAllowDomains,
      denyDomains: state.denyDomains,
      maxAiTabs: Number(maxAiTabsInput.value),
      bridgePortOverride: portOverrideInput.value.trim() ? Number(portOverrideInput.value) : null,
      bridgeTokenOverride: tokenOverrideInput.value.trim(),
    });

    try {
      // 複数設定画面からの同時保存によるロストアップデートを防ぐため Service Worker 側で直列マージする
      const resp = await chrome.runtime.sendMessage({
        type: 'save_settings_delta',
        base: baseState,
        draft,
        deltas: {
          addedAllow: [...deltas.addedAllow],
          removedAllow: [...deltas.removedAllow],
          addedDeny: [...deltas.addedDeny],
          removedDeny: [...deltas.removedDeny],
          resetDeny: deltas.resetDeny,
        },
      });
      if (!resp?.ok) {
        throw new Error(resp?.error || '設定の保存に失敗しました。');
      }
      const next = normalizeSettings(resp.settings);
      baseState = normalizeSettings(next);
      state = normalizeSettings(next);
      deltas = createEmptyDeltas();
      render();
      showStatus('設定を保存しました。');
    } catch (err) {
      showStatus(`設定の保存に失敗しました: ${err?.message ?? err}`, true);
    }
  });

  (async () => {
    await inspectLocalConfig();
    const stored = await chrome.storage.local.get(STORAGE_KEY_SETTINGS);
    const loaded = normalizeSettings(stored?.[STORAGE_KEY_SETTINGS] ?? DEFAULT_SETTINGS);
    baseState = normalizeSettings(loaded);
    state = normalizeSettings(loaded);
    deltas = createEmptyDeltas();
    render();
  })();
})();
