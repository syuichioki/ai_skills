// AI Skills Browser Reader - Manifest V3 Service Worker

importScripts('policy.js');

const {
  DEFAULT_SETTINGS,
  normalizeSettings,
  mergeSettingsChanges,
  normalizeDomainPattern,
  normalizeUrlForMatch,
  getOriginSafe,
  classifyUrlPolicy,
  shouldRevokeOnNavigation,
} = BrowserReaderPolicy;

const MENU_TOGGLE_SHARE = 'ai-skills-toggle-share';
const RECONNECT_ALARM = 'bridge-reconnect';
const STORAGE_KEY_SETTINGS = 'browserReaderSettings';
const STORAGE_KEY_INSTANCE_ID = 'browserReaderInstanceId';
const SESSION_KEY_TAB_STATES = 'browserReaderTabStates';
const SESSION_KEY_TAB_VERSIONS = 'browserReaderTabVersions';
const SESSION_KEY_AI_TABS = 'browserReaderAiTabs';

let socket = null;
let connected = false;
let connecting = false;
let connectSeq = 0;
let reconnectTimer = null;
let pingTimer = null;
let reconnectAttempt = 0;
let lastError = null;
let clientId = null;

// 状態更新・設定更新・open_url 枠確保をそれぞれ直列化する
let tabStateLock = Promise.resolve();
let settingsLock = Promise.resolve();
let openUrlLock = Promise.resolve();
const inFlightOpenPromises = new Map();
const pendingConsentWaiters = new Map();
const pendingRpcAborts = new Map();

function resolveConsentWaiters(tabId, result) {
  const waiters = pendingConsentWaiters.get(tabId);
  if (!waiters || waiters.size === 0) return;
  pendingConsentWaiters.delete(tabId);
  for (const waiter of [...waiters]) {
    waiter.cleanup();
    waiter.resolve(result);
  }
}

function waitForConsentDecision(tabId, timeoutMs, signal) {
  if (signal?.aborted) {
    return Promise.resolve({ outcome: 'cancelled' });
  }
  if (!Number.isFinite(timeoutMs) || timeoutMs <= 0) {
    return Promise.resolve({ outcome: 'timeout' });
  }
  return new Promise((resolve) => {
    let settled = false;
    let onAbort = null;
    const finish = (result) => {
      if (settled) return;
      settled = true;
      cleanup();
      resolve(result);
    };
    const timer = setTimeout(() => finish({ outcome: 'timeout' }), timeoutMs);
    const waiter = { resolve: finish, cleanup };
    function cleanup() {
      clearTimeout(timer);
      if (signal && onAbort) {
        signal.removeEventListener('abort', onAbort);
        onAbort = null;
      }
      const set = pendingConsentWaiters.get(tabId);
      if (set) {
        set.delete(waiter);
        if (set.size === 0) pendingConsentWaiters.delete(tabId);
      }
    }
    if (signal) {
      onAbort = () => finish({ outcome: 'cancelled' });
      signal.addEventListener('abort', onAbort, { once: true });
    }
    if (!pendingConsentWaiters.has(tabId)) {
      pendingConsentWaiters.set(tabId, new Set());
    }
    pendingConsentWaiters.get(tabId).add(waiter);
  });
}

async function bringTabToForeground(tabId) {
  try {
    const tab = await chrome.tabs.get(tabId);
    await chrome.tabs.update(tabId, { active: true });
    if (tab?.windowId !== undefined && chrome.windows && typeof chrome.windows.update === 'function') {
      let isMinimized = false;
      if (typeof chrome.windows.get === 'function') {
        try {
          const win = await chrome.windows.get(tab.windowId);
          isMinimized = win?.state === 'minimized';
        } catch {
          isMinimized = false;
        }
      }
      const patch = isMinimized
        ? { state: 'normal', focused: true, drawAttention: true }
        : { focused: true, drawAttention: true };
      await chrome.windows.update(tab.windowId, patch);
    }
  } catch {
    // ウィンドウ前面化に失敗しても承認・確認フロー本体は中断しない
  }
}

function withTabStateLock(fn) {
  const run = tabStateLock.then(() => fn());
  tabStateLock = run.catch(() => {});
  return run;
}

function withSettingsLock(fn) {
  const run = settingsLock.then(() => fn());
  settingsLock = run.catch(() => {});
  return run;
}

async function updateSettingsSerialized(mutator) {
  return withSettingsLock(async () => {
    const latest = await readSettings();
    const next = normalizeSettings(await mutator(latest));
    await chrome.storage.local.set({ [STORAGE_KEY_SETTINGS]: next });
    return { latest, next };
  });
}

function withOpenUrlLock(fn) {
  const run = openUrlLock.then(() => fn());
  openUrlLock = run.catch(() => {});
  return run;
}

function createConsentNonce() {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return crypto.randomUUID();
  }
  return `${Date.now().toString(16)}-${Math.random().toString(16).slice(2)}`;
}

async function getOrCreateInstanceId() {
  const stored = await chrome.storage.local.get(STORAGE_KEY_INSTANCE_ID);
  const existing = stored?.[STORAGE_KEY_INSTANCE_ID];
  if (typeof existing === 'string' && /^[A-Za-z0-9_-]{6,64}$/.test(existing)) {
    return existing;
  }
  let hex = '';
  if (typeof crypto !== 'undefined' && typeof crypto.getRandomValues === 'function') {
    const bytes = new Uint8Array(8);
    crypto.getRandomValues(bytes);
    hex = [...bytes].map((b) => b.toString(16).padStart(2, '0')).join('');
  } else {
    hex = `${Date.now().toString(16)}${Math.random().toString(16).slice(2)}`.slice(0, 16);
  }
  const nextId = `br-${hex}`;
  await chrome.storage.local.set({ [STORAGE_KEY_INSTANCE_ID]: nextId });
  return nextId;
}

function detectBrowserName() {
  const ua = String(navigator.userAgent || '');
  if (ua.includes('Edg/')) return 'Edge';
  if (ua.includes('Chrome/')) return 'Chrome';
  return 'Chromium';
}

async function readSettings() {
  const stored = await chrome.storage.local.get(STORAGE_KEY_SETTINGS);
  return normalizeSettings(stored?.[STORAGE_KEY_SETTINGS] ?? DEFAULT_SETTINGS);
}

async function saveSettings(next) {
  const normalized = normalizeSettings(next);
  await chrome.storage.local.set({ [STORAGE_KEY_SETTINGS]: normalized });
  return normalized;
}

async function readSessionBundle() {
  const data = await chrome.storage.session.get([
    SESSION_KEY_TAB_STATES,
    SESSION_KEY_TAB_VERSIONS,
    SESSION_KEY_AI_TABS,
  ]);
  const states = data?.[SESSION_KEY_TAB_STATES];
  const versions = data?.[SESSION_KEY_TAB_VERSIONS];
  const aiTabs = data?.[SESSION_KEY_AI_TABS];
  return {
    states: states && typeof states === 'object' ? { ...states } : {},
    versions: versions && typeof versions === 'object' ? { ...versions } : {},
    aiTabs: aiTabs && typeof aiTabs === 'object' ? { ...aiTabs } : {},
  };
}

async function readTabStates() {
  return withTabStateLock(async () => (await readSessionBundle()).states);
}

async function readAiOpenedTabs() {
  return withTabStateLock(async () => (await readSessionBundle()).aiTabs);
}

async function readTabVersion(tabId) {
  return withTabStateLock(async () => {
    const { versions } = await readSessionBundle();
    return Number(versions[String(tabId)] || 0);
  });
}

async function setBadgeForTab(tabId, state) {
  try {
    if (state === 'shared') {
      await chrome.action.setBadgeText({ tabId, text: 'ON' });
      await chrome.action.setBadgeBackgroundColor({ tabId, color: '#10b981' });
    } else if (state === 'needs_human_verification') {
      await chrome.action.setBadgeText({ tabId, text: 'CF' });
      await chrome.action.setBadgeBackgroundColor({ tabId, color: '#f59e0b' });
    } else if (state === 'awaiting_user_consent') {
      await chrome.action.setBadgeText({ tabId, text: '?' });
      await chrome.action.setBadgeBackgroundColor({ tabId, color: '#0284c7' });
    } else {
      await chrome.action.setBadgeText({ tabId, text: '' });
    }
  } catch {
    // すでに閉じられたタブのバッジ操作は無視する
  }
}

/**
 * 状態世代（version）による CAS 書き込みを行う
 * expectedVersion が指定されていて現在世代と異なる場合は古い更新を破棄する
 */
async function setTabStateWithResult(tabId, entry, { expectedVersion, waiterOutcome = 'revoked' } = {}) {
  const outcome = await withTabStateLock(async () => {
    const bundle = await readSessionBundle();
    const key = String(tabId);
    const currentVersion = Number(bundle.versions[key] || 0);

    if (expectedVersion !== undefined && currentVersion !== expectedVersion) {
      return {
        applied: false,
        record: bundle.states[key] || null,
        version: currentVersion,
      };
    }

    const nextVersion = currentVersion + 1;
    bundle.versions[key] = nextVersion;

    if (entry === null) {
      delete bundle.states[key];
      await chrome.storage.session.set({
        [SESSION_KEY_TAB_STATES]: bundle.states,
        [SESSION_KEY_TAB_VERSIONS]: bundle.versions,
      });
      return {
        applied: true,
        record: null,
        version: nextVersion,
        badgeState: null,
      };
    }

    // openedBy は aiOpenedTabs（タブが閉じるまで維持される所有記録）だけを真実の源にする
    const openedBy = bundle.aiTabs[key] ? 'ai' : 'user';
    const record = {
      ...entry,
      openedBy,
      tabId,
      version: nextVersion,
      updatedAt: new Date().toISOString(),
    };
    bundle.states[key] = record;
    await chrome.storage.session.set({
      [SESSION_KEY_TAB_STATES]: bundle.states,
      [SESSION_KEY_TAB_VERSIONS]: bundle.versions,
    });
    return {
      applied: true,
      record,
      version: nextVersion,
      badgeState: record.state,
    };
  });

  if (outcome.applied) {
    if (entry === null) {
      resolveConsentWaiters(tabId, { outcome: waiterOutcome });
    }
    await setBadgeForTab(tabId, outcome.badgeState);
  }
  return outcome;
}

async function setTabState(tabId, entry, options = {}) {
  const result = await setTabStateWithResult(tabId, entry, options);
  return result.applied ? result.record : null;
}

/**
 * AI が開いたタブとして登録する（open_url での chrome.tabs.create 直後専用）
 */
async function registerAiOpenedTab(tabId, entry) {
  const outcome = await withTabStateLock(async () => {
    const bundle = await readSessionBundle();
    const key = String(tabId);
    const nextVersion = Number(bundle.versions[key] || 0) + 1;
    bundle.versions[key] = nextVersion;
    bundle.aiTabs[key] = { tabId, createdAt: new Date().toISOString() };
    const record = {
      ...entry,
      openedBy: 'ai',
      tabId,
      version: nextVersion,
      updatedAt: new Date().toISOString(),
    };
    bundle.states[key] = record;
    await chrome.storage.session.set({
      [SESSION_KEY_TAB_STATES]: bundle.states,
      [SESSION_KEY_TAB_VERSIONS]: bundle.versions,
      [SESSION_KEY_AI_TABS]: bundle.aiTabs,
    });
    return record;
  });
  await setBadgeForTab(tabId, outcome.state);
  return outcome;
}

/**
 * タブが実際に閉じられたときだけ、共有状態・所有記録・世代をまとめて削除する
 */
async function removeClosedTabRecord(tabId) {
  await withTabStateLock(async () => {
    const bundle = await readSessionBundle();
    const key = String(tabId);
    delete bundle.states[key];
    delete bundle.aiTabs[key];
    bundle.versions[key] = Number(bundle.versions[key] || 0) + 1;
    await chrome.storage.session.set({
      [SESSION_KEY_TAB_STATES]: bundle.states,
      [SESSION_KEY_TAB_VERSIONS]: bundle.versions,
      [SESSION_KEY_AI_TABS]: bundle.aiTabs,
    });
  });
  resolveConsentWaiters(tabId, { outcome: 'closed' });
  await setBadgeForTab(tabId, null);
}

/**
 * すでに閉じられているタブだけを状態・aiOpenedTabs の両方から掃除する
 */
async function pruneClosedTabs() {
  const snapshot = await withTabStateLock(async () => readSessionBundle());
  const keysToCheck = new Set([...Object.keys(snapshot.states), ...Object.keys(snapshot.aiTabs)]);
  const removedKeys = [];

  for (const key of keysToCheck) {
    const tabId = Number(key);
    if (!Number.isInteger(tabId)) {
      removedKeys.push(key);
      continue;
    }
    try {
      await chrome.tabs.get(tabId);
    } catch {
      removedKeys.push(key);
    }
  }

  if (removedKeys.length === 0) {
    return snapshot;
  }

  return withTabStateLock(async () => {
    const bundle = await readSessionBundle();
    for (const key of removedKeys) {
      delete bundle.states[key];
      delete bundle.aiTabs[key];
      bundle.versions[key] = Number(bundle.versions[key] || 0) + 1;
    }
    await chrome.storage.session.set({
      [SESSION_KEY_TAB_STATES]: bundle.states,
      [SESSION_KEY_TAB_VERSIONS]: bundle.versions,
      [SESSION_KEY_AI_TABS]: bundle.aiTabs,
    });
    return bundle;
  });
}

async function loadBridgeConfig() {
  let fileConfig = null;
  try {
    const resp = await fetch(chrome.runtime.getURL('config.local.json'));
    if (resp.ok) {
      fileConfig = await resp.json();
    }
  } catch {
    fileConfig = null;
  }

  const settings = await readSettings();
  const port = settings.bridgePortOverride || fileConfig?.port || null;
  const token = settings.bridgeTokenOverride || fileConfig?.token || '';
  return {
    port: Number.isInteger(Number(port)) ? Number(port) : null,
    token: String(token || '').trim(),
    source: settings.bridgePortOverride || settings.bridgeTokenOverride ? 'manual' : fileConfig ? 'auto' : 'missing',
  };
}

function stopTimers() {
  if (pingTimer) {
    clearInterval(pingTimer);
    pingTimer = null;
  }
  if (reconnectTimer) {
    clearTimeout(reconnectTimer);
    reconnectTimer = null;
  }
}

function scheduleReconnect() {
  if (reconnectTimer) return;
  const delay = Math.min(30000, 1000 * Math.pow(2, reconnectAttempt));
  reconnectAttempt = Math.min(reconnectAttempt + 1, 5);
  reconnectTimer = setTimeout(() => {
    reconnectTimer = null;
    void connectBridge();
  }, delay);
}

async function connectBridge({ force = false } = {}) {
  if (force) {
    connectSeq += 1;
    if (socket) {
      try {
        socket.close();
      } catch {
        // 無視
      }
    }
    socket = null;
    connected = false;
    connecting = false;
    stopTimers();
  }

  if (connecting || (connected && socket && socket.readyState === WebSocket.OPEN)) {
    return;
  }

  // 非同期の設定読み込みより前に接続中フラグを立て、二重接続を防ぐ
  connecting = true;
  const mySeq = ++connectSeq;

  let cfg;
  let instanceId;
  try {
    [cfg, instanceId] = await Promise.all([loadBridgeConfig(), getOrCreateInstanceId()]);
  } catch (err) {
    if (mySeq === connectSeq) {
      connecting = false;
      lastError = `設定読み込み失敗: ${err?.message ?? err}`;
    }
    return;
  }

  if (mySeq !== connectSeq) {
    return;
  }

  if (!cfg.port || !cfg.token) {
    connecting = false;
    lastError = '接続設定 (config.local.json) が見つかりません。Manage-Skills.ps1 で再導入するか設定画面で入力してください。';
    return;
  }

  stopTimers();
  // 接続エラーログへのトークン露出を防ぐため URL クエリにはトークンを含めない
  const wsUrl = `ws://127.0.0.1:${cfg.port}/ws`;

  let ws;
  try {
    ws = new WebSocket(wsUrl);
  } catch (err) {
    if (mySeq === connectSeq) {
      connecting = false;
      lastError = `WebSocket 作成失敗: ${err?.message ?? err}`;
      scheduleReconnect();
    }
    return;
  }

  socket = ws;

  ws.addEventListener('open', () => {
    if (socket !== ws || mySeq !== connectSeq) return;
    const manifest = chrome.runtime.getManifest();
    // 接続確立後の hello メッセージで認証を行い、認証完了 (hello_ack) まで接続済み扱いしない
    ws.send(
      JSON.stringify({
        type: 'hello',
        token: cfg.token,
        instanceId,
        browserName: detectBrowserName(),
        extensionVersion: manifest.version,
      }),
    );
  });

  ws.addEventListener('message', (event) => {
    if (socket !== ws) return;
    void handleBridgeMessage(ws, event.data);
  });

  ws.addEventListener('error', () => {
    if (socket !== ws) return;
    lastError = 'ローカルブリッジへ接続できませんでした（MCP 起動待ちまたは停止中）。';
  });

  ws.addEventListener('close', () => {
    if (socket === ws) {
      socket = null;
      connected = false;
      connecting = false;
      clientId = null;
      if (pingTimer) {
        clearInterval(pingTimer);
        pingTimer = null;
      }
      scheduleReconnect();
    }
  });
}

async function handleBridgeMessage(ws, raw) {
  let msg;
  try {
    msg = JSON.parse(String(raw));
  } catch {
    return;
  }
  if (!msg || typeof msg !== 'object') return;

  if (msg.type === 'hello_ack') {
    if (socket !== ws) return;
    connecting = false;
    connected = true;
    reconnectAttempt = 0;
    lastError = null;
    clientId = msg.clientId ?? null;
    if (pingTimer) {
      clearInterval(pingTimer);
      pingTimer = null;
    }
    pingTimer = setInterval(() => {
      if (ws.readyState === WebSocket.OPEN) {
        ws.send(JSON.stringify({ type: 'ping', ts: Date.now() }));
      }
    }, 20000);
    return;
  }

  if (msg.type === 'auth_error') {
    lastError = 'ブリッジ認証トークンが一致しません。Manage-Skills.ps1 で再導入するか設定を確認してください。';
    return;
  }

  if (msg.type === 'pong') {
    return;
  }

  if (msg.type === 'rpc_cancel' && typeof msg.id === 'string') {
    const controller = pendingRpcAborts.get(msg.id);
    if (controller) {
      controller.abort();
    }
    return;
  }

  if (msg.type === 'rpc_request' && typeof msg.id === 'string') {
    const controller = new AbortController();
    pendingRpcAborts.set(msg.id, controller);
    try {
      const result = await dispatchExtensionRpc(msg.method, msg.params ?? {}, { signal: controller.signal });
      if (ws.readyState === WebSocket.OPEN && !controller.signal.aborted) {
        ws.send(JSON.stringify({ type: 'rpc_response', id: msg.id, ok: true, result }));
      }
    } catch (err) {
      if (ws.readyState === WebSocket.OPEN && !controller.signal.aborted) {
        ws.send(
          JSON.stringify({
            type: 'rpc_response',
            id: msg.id,
            ok: false,
            error: {
              code: err?.code ?? 'INTERNAL_ERROR',
              message: err?.message ?? String(err),
              details: err?.details,
            },
          }),
        );
      }
    } finally {
      if (pendingRpcAborts.get(msg.id) === controller) {
        pendingRpcAborts.delete(msg.id);
      }
    }
  }
}

function makeExtError(code, message, details = undefined) {
  const err = new Error(message);
  err.code = code;
  if (details !== undefined) err.details = details;
  return err;
}

async function getCurrentTopDocumentInfo(tabId) {
  const results = await chrome.scripting.executeScript({
    target: { tabId, frameIds: [0] },
    func: () => ({ origin: location.origin, url: location.href }),
  });
  const first = results?.[0];
  return {
    documentId: first?.documentId ?? null,
    origin: first?.result?.origin ?? null,
    url: first?.result?.url ?? '',
  };
}

async function detectChallengeInTab(tabId, expectedOrigin) {
  await chrome.scripting.executeScript({
    target: { tabId, frameIds: [0] },
    files: ['extractor.js'],
  });
  const results = await chrome.scripting.executeScript({
    target: { tabId, frameIds: [0] },
    func: (origin) => {
      if (origin && location.origin !== origin) {
        return {
          __originMismatch: true,
          actualOrigin: location.origin,
          actualUrl: location.href,
        };
      }
      const ext = globalThis.BrowserReaderExtractor;
      if (!ext || typeof ext.detectChallengeInDocument !== 'function') {
        return { isChallenge: false };
      }
      return ext.detectChallengeInDocument(document);
    },
    args: [expectedOrigin || ''],
  });
  return results?.[0]?.result ?? { isChallenge: false };
}

/**
 * 単一の executeScript 内でオリジン照合・チャレンジ検知・データ抽出を一括実行し TOCTOU を防ぐ
 */
async function runAtomicReadInTab(tabId, { expectedOrigin, method, params }) {
  await chrome.scripting.executeScript({
    target: { tabId, frameIds: [0] },
    files: ['extractor.js'],
  });
  const fnName =
    method === 'inspect_dom'
      ? 'inspectDomInDocument'
      : method === 'query_elements'
        ? 'queryElementsInDocument'
        : 'extractTextInDocument';
  const payload =
    method === 'inspect_dom'
      ? {
          selector: params.selector || 'body',
          maxDepth: params.max_depth,
          maxNodes: params.max_nodes,
          textPreviewLength: params.text_preview_length,
        }
      : method === 'query_elements'
        ? {
            selector: params.selector,
            attrs: params.attrs,
            includeHtml: params.include_html,
            maxHtmlChars: params.max_html_chars,
            maxAttrChars: params.max_attr_chars,
            limit: params.limit,
          }
        : {
            selector: params.selector,
            format: params.format,
            maxChars: params.max_chars,
            offset: params.offset,
          };

  const results = await chrome.scripting.executeScript({
    target: { tabId, frameIds: [0] },
    func: (origin, targetFn, arg) => {
      if (!origin || location.origin !== origin) {
        return {
          __originMismatch: true,
          actualOrigin: location.origin,
          actualUrl: location.href,
        };
      }
      const ext = globalThis.BrowserReaderExtractor;
      if (!ext || typeof ext[targetFn] !== 'function') {
        return { error: `Extractor function not found: ${targetFn}` };
      }
      const challenge =
        typeof ext.detectChallengeInDocument === 'function'
          ? ext.detectChallengeInDocument(document)
          : { isChallenge: false };
      if (challenge && challenge.isChallenge) {
        return {
          __challenge: challenge,
          url: location.href,
          title: document.title || '',
        };
      }
      return ext[targetFn](document, arg ?? {});
    },
    args: [expectedOrigin || '', fnName, payload],
  });
  return results?.[0]?.result ?? null;
}

async function injectConsentBar(tabId, { nonce, expectedOrigin }) {
  try {
    await chrome.scripting.executeScript({
      target: { tabId, frameIds: [0] },
      files: ['consent-bar.js'],
    });
    const results = await chrome.scripting.executeScript({
      target: { tabId, frameIds: [0] },
      func: (payload) => {
        if (typeof globalThis.__aiSkillsBrowserReaderShowConsentBar === 'function') {
          return globalThis.__aiSkillsBrowserReaderShowConsentBar(payload);
        }
        return { shown: false, reason: 'missing_function' };
      },
      args: [{ nonce, expectedOrigin }],
    });
    const first = results?.[0];
    return {
      shown: Boolean(first?.result?.shown),
      documentId: first?.documentId ?? null,
    };
  } catch (err) {
    console.warn('BrowserReader consent bar inject failed:', err?.message ?? err);
    return { shown: false, documentId: null };
  }
}

/**
 * 拒否設定変更時に管理対象タブから新規拒否ドメインを即座に外す
 */
async function revokeDeniedTabs(settings) {
  const effective = normalizeSettings(settings);
  const states = await readTabStates();
  for (const entry of Object.values(states)) {
    const candidateUrl = entry.requestedUrl || entry.url || '';
    const policy = classifyUrlPolicy(candidateUrl, effective);
    if (policy === 'denied' || policy === 'invalid_scheme') {
      await setTabStateWithResult(entry.tabId, null, { expectedVersion: entry.version });
      continue;
    }
    try {
      const live = await chrome.tabs.get(entry.tabId);
      const livePolicy = classifyUrlPolicy(live?.url || '', effective);
      if (livePolicy === 'denied' || livePolicy === 'invalid_scheme') {
        await setTabStateWithResult(entry.tabId, null, { expectedVersion: entry.version });
      }
    } catch {
      // タブがすでに閉じられている場合は掃除に任せる
    }
  }
}

/**
 * shared タブおよび確認待ちタブの現在 URL を検証し、未許可遷移があれば即座に状態を外す
 */
async function reconcileTabEntry(tabId, entry, settings) {
  if (!entry) return null;
  let live;
  try {
    live = await chrome.tabs.get(tabId);
  } catch {
    await removeClosedTabRecord(tabId);
    return null;
  }

  const liveUrl = live.url || '';
  const liveOrigin = getOriginSafe(liveUrl);
  const expectedOrigin = entry.requestedOrigin || entry.origin || entry.consentOrigin || null;

  // 遅いページの初回読み込み中は about:blank のままなので解除せず維持する
  if (entry.state === 'opening' && (!liveUrl || liveUrl === 'about:blank')) {
    const pendingOrigin = getOriginSafe(live.pendingUrl || '');
    if (live.status === 'loading' || (pendingOrigin && expectedOrigin && pendingOrigin === expectedOrigin)) {
      return { live, entry };
    }
  }

  const policy = classifyUrlPolicy(liveUrl, settings);

  if (policy === 'invalid_scheme' || policy === 'denied') {
    await setTabStateWithResult(tabId, null, { expectedVersion: entry.version });
    return null;
  }

  if (entry.state === 'shared') {
    const baseOrigin = entry.origin || entry.approvedOrigin || liveOrigin;
    if (shouldRevokeOnNavigation(baseOrigin, liveUrl, settings)) {
      await setTabStateWithResult(tabId, null, { expectedVersion: entry.version });
      return null;
    }
    return { live, entry };
  }

  // 確認待ちタブ（opening / needs_human_verification / awaiting_user_consent）も未許可遷移を検知して外す
  if (expectedOrigin && liveOrigin && liveOrigin !== expectedOrigin) {
    if (policy !== 'auto_allow') {
      await setTabStateWithResult(tabId, null, { expectedVersion: entry.version });
      return null;
    }
  }

  return { live, entry };
}

function formatTabForListing(live, entry) {
  if (entry.state === 'shared') {
    return {
      tabId: entry.tabId,
      url: live.url || entry.url,
      title: live.title || entry.title || '',
      state: entry.state,
      openedBy: entry.openedBy,
    };
  }
  // 許可確定前のタブは遷移先の URL・タイトルを露出させない
  return {
    tabId: entry.tabId,
    url: entry.requestedUrl || entry.url,
    title: '',
    state: entry.state,
    openedBy: entry.openedBy,
  };
}

function waitForTabComplete(tabId, waitMs) {
  return new Promise((resolve) => {
    let settled = false;
    const finish = () => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      chrome.tabs.onUpdated.removeListener(onUpdated);
      resolve();
    };
    const onUpdated = (updatedId, info) => {
      if (updatedId === tabId && info.status === 'complete') {
        finish();
      }
    };
    const timer = setTimeout(finish, waitMs);
    chrome.tabs.onUpdated.addListener(onUpdated);
    chrome.tabs
      .get(tabId)
      .then((tab) => {
        // 初回ロード中に about:blank + pendingUrl の状態では完了扱いにせず遷移完了を待つ
        const stillPendingBlank = (!tab?.url || tab.url === 'about:blank') && Boolean(tab?.pendingUrl);
        if (tab?.status === 'complete' && !stillPendingBlank) finish();
      })
      .catch(finish);
  });
}

async function evaluateManagedTabState(tabId, { expectedVersion } = {}) {
  const bundleBefore = await withTabStateLock(async () => readSessionBundle());
  const key = String(tabId);
  const existing = bundleBefore.states[key] || null;
  const targetVersion =
    expectedVersion !== undefined ? expectedVersion : Number(bundleBefore.versions[key] || 0);

  if (expectedVersion !== undefined && Number(bundleBefore.versions[key] || 0) !== expectedVersion) {
    return { status: 'stale', tabId };
  }

  const openedBy = bundleBefore.aiTabs[key] ? 'ai' : 'user';
  const approvedOrigin =
    existing?.approvedOrigin || (existing?.state === 'shared' ? existing?.origin : null) || null;

  let tab;
  try {
    tab = await chrome.tabs.get(tabId);
  } catch {
    await removeClosedTabRecord(tabId);
    return { status: 'denied', tabId, url: '', title: '', policy: 'closed' };
  }

  const url = tab.url || '';
  const title = tab.title || '';
  const origin = getOriginSafe(url);
  const settings = await readSettings();
  const policy = classifyUrlPolicy(url, settings);

  // 初回読み込み中 (opening) および確認待ち中に未許可の別オリジンへ遷移した場合、遷移先 URL を保存せず対象から外す
  const isAwaiting =
    existing &&
    (existing.state === 'opening' ||
      existing.state === 'awaiting_user_consent' ||
      existing.state === 'needs_human_verification');
  const previousRequestedUrl = existing?.requestedUrl || existing?.url || null;
  const previousRequestedOrigin = existing?.requestedOrigin || existing?.origin || existing?.consentOrigin || null;

  // 遅いページが待機時間終了時にまだ about:blank 読み込み中の場合は管理を破棄せず onUpdated での復帰を待つ
  if (existing?.state === 'opening' && (!url || url === 'about:blank')) {
    const pendingOrigin = getOriginSafe(tab.pendingUrl || '');
    if (tab.status === 'loading' || (pendingOrigin && previousRequestedOrigin && pendingOrigin === previousRequestedOrigin)) {
      const res = await setTabStateWithResult(
        tabId,
        { ...existing, awaitingLoad: true },
        { expectedVersion: targetVersion },
      );
      if (!res.applied) return { status: 'stale', tabId };
      return {
        status: 'loading',
        tabId,
        url: previousRequestedUrl || '',
        title: '',
        message: 'ページがまだ読み込み中です。読み込み完了後に再度確認してください。',
      };
    }
  }

  if (isAwaiting && previousRequestedOrigin && origin !== previousRequestedOrigin && policy !== 'auto_allow') {
    const res = await setTabStateWithResult(tabId, null, { expectedVersion: targetVersion });
    if (!res.applied) return { status: 'stale', tabId };
    return {
      status: 'revoked',
      tabId,
      url: previousRequestedUrl || '',
      title: '',
      message: '別オリジンへリダイレクトされたため共有対象から外しました。',
    };
  }

  if (policy === 'invalid_scheme' || policy === 'denied') {
    const res = await setTabStateWithResult(tabId, null, { expectedVersion: targetVersion });
    if (!res.applied) return { status: 'stale', tabId };
    return { status: 'denied', tabId, url: previousRequestedUrl ? previousRequestedUrl : '', title: '', policy };
  }

  let challenge = { isChallenge: false };
  try {
    const detected = await detectChallengeInTab(tabId, origin);
    if (detected?.__originMismatch) {
      return evaluateManagedTabState(tabId, { expectedVersion: targetVersion });
    }
    if (detected && detected.isChallenge) {
      challenge = detected;
    }
  } catch {
    // ロード直後等で注入できない場合はチャレンジ未判定として続行する
  }

  const requestedUrlForOrigin =
    previousRequestedOrigin && origin && previousRequestedOrigin === origin && previousRequestedUrl
      ? previousRequestedUrl
      : url;

  if (challenge.isChallenge) {
    const res = await setTabStateWithResult(
      tabId,
      {
        state: 'needs_human_verification',
        openedBy,
        approvedOrigin,
        url: requestedUrlForOrigin,
        requestedUrl: requestedUrlForOrigin,
        requestedOrigin: origin,
        origin,
        title,
        consentNonce: null,
        consentOrigin: null,
        consentDocumentId: null,
      },
      { expectedVersion: targetVersion },
    );
    if (!res.applied) return { status: 'stale', tabId };
    await bringTabToForeground(tabId);
    return {
      status: 'needs_human_verification',
      openedBy,
      tabId,
      url: requestedUrlForOrigin,
      title: '',
      provider: challenge.provider,
      reason: challenge.reason,
      message: 'Cloudflare 等の人間確認画面を検知しました。ブラウザ上で手動チェックを完了した後、ユーザーに確認してから再度読み取ってください。',
    };
  }

  if (policy === 'auto_allow' || (approvedOrigin && origin && approvedOrigin === origin)) {
    const res = await setTabStateWithResult(
      tabId,
      {
        state: 'shared',
        openedBy,
        approvedOrigin: approvedOrigin || origin,
        url,
        requestedUrl: url,
        requestedOrigin: origin,
        origin,
        title,
        consentNonce: null,
        consentOrigin: null,
        consentDocumentId: null,
      },
      { expectedVersion: targetVersion },
    );
    if (!res.applied) return { status: 'stale', tabId };
    return {
      status: 'ready',
      reused: false,
      openedBy,
      tabId,
      url,
      title,
    };
  }

  // ユーザーが手動共有済みのタブが別オリジンへ遷移していた場合のみ自動解除する
  // （既存の未共有ユーザータブを open_url で初回アタッチした場合は approvedOrigin === null のため確認バーへ進む）
  if (openedBy === 'user' && approvedOrigin) {
    const res = await setTabStateWithResult(tabId, null, { expectedVersion: targetVersion });
    if (!res.applied) return { status: 'stale', tabId };
    return {
      status: 'revoked',
      openedBy,
      tabId,
      url: previousRequestedUrl || '',
      title: '',
      message: '別オリジンへ遷移したため共有を解除しました。必要なら再度共有してください。',
    };
  }

  // 毎回新しい nonce を発行し、確認バーを表示したドキュメント ID にひも付ける
  const consentNonce = createConsentNonce();
  const staged = await setTabStateWithResult(
    tabId,
    {
      state: 'awaiting_user_consent',
      openedBy,
      approvedOrigin: null,
      url: requestedUrlForOrigin,
      requestedUrl: requestedUrlForOrigin,
      requestedOrigin: origin,
      origin,
      title,
      consentNonce,
      consentOrigin: origin,
      consentDocumentId: null,
    },
    { expectedVersion: targetVersion },
  );
  if (!staged.applied) {
    return { status: 'stale', tabId };
  }

  const injected = await injectConsentBar(tabId, { nonce: consentNonce, expectedOrigin: origin });
  if (!injected.shown) {
    // 操作できる確認バーを出せなかった場合は許可待ちにせず明示エラーを返す
    await setTabStateWithResult(tabId, null, { expectedVersion: staged.version });
    throw makeExtError(
      'CONSENT_UI_INJECTION_FAILED',
      '確認バーをページへ表示できませんでした。拡張ポップアップまたは右クリックメニューから手動共有してください。',
    );
  }
  if (injected.documentId) {
    const bound = await setTabStateWithResult(
      tabId,
      {
        ...staged.record,
        consentDocumentId: injected.documentId,
      },
      { expectedVersion: staged.version },
    );
    if (!bound.applied) {
      return { status: 'stale', tabId };
    }
  }

  await bringTabToForeground(tabId);
  return {
    status: 'awaiting_user_consent',
    openedBy,
    tabId,
    url: requestedUrlForOrigin,
    title: '',
    message: '初回ドメインのため、ページ上部の確認バーで [このタブだけ許可 / このドメインを今後自動許可 / 拒否] を選択してください。',
  };
}

async function dispatchExtensionRpc(method, params, { signal } = {}) {
  const settings = await readSettings();
  const bundle = await pruneClosedTabs();
  const states = bundle.states;

  if (method === 'list_tabs') {
    const collected = [];
    for (const entry of Object.values(states)) {
      const reconciled = await reconcileTabEntry(entry.tabId, entry, settings);
      if (!reconciled) continue;
      const formatted = formatTabForListing(reconciled.live, reconciled.entry);
      collected.push({
        ...formatted,
        _version: reconciled.entry.version,
        _checkUrl:
          reconciled.entry.state === 'shared'
            ? reconciled.live.url || reconciled.entry.url
            : reconciled.entry.requestedUrl || reconciled.entry.url,
      });
    }
    // 返却直前に最新の共有状態・拒否設定を再照合し、進行中の解除・拒否変更を即座に反映する
    const [finalStates, finalSettings] = await Promise.all([readTabStates(), readSettings()]);
    const tabs = [];
    for (const item of collected) {
      const current = finalStates[String(item.tabId)];
      if (!current || current.state !== item.state || current.version !== item._version) continue;
      const policy = classifyUrlPolicy(item._checkUrl, finalSettings);
      if (policy === 'denied' || policy === 'invalid_scheme') continue;
      const { _version, _checkUrl, ...clean } = item;
      tabs.push(clean);
    }
    return { tabs, maxAiTabs: finalSettings.maxAiTabs };
  }

  if (method === 'open_url') {
    const targetUrl = String(params.url || '');
    const waitMs = typeof params.wait_ms === 'number' ? params.wait_ms : 6000;
    const consentWaitMs =
      typeof params.consent_wait_ms === 'number' && params.consent_wait_ms > 0 ? params.consent_wait_ms : 0;
    const policy = classifyUrlPolicy(targetUrl, settings);
    if (policy === 'invalid_scheme') {
      throw makeExtError('INVALID_URL_SCHEME', `許可されていない URL スキームです: ${targetUrl}`);
    }
    if (policy === 'denied') {
      throw makeExtError('DOMAIN_DENIED', `拒否リストに含まれるドメインのため開けません: ${targetUrl}`);
    }

    async function awaitConsentAndFinalize(tabId, fallbackResponse, { attachedExistingUserTab = false } = {}) {
      if (consentWaitMs <= 0) {
        return fallbackResponse;
      }
      await bringTabToForeground(tabId);
      const waitRes = await waitForConsentDecision(tabId, consentWaitMs, signal);
      if (waitRes.outcome === 'timeout') {
        return fallbackResponse;
      }
      if (waitRes.outcome === 'denied') {
        throw makeExtError('USER_DENIED', 'ユーザーが確認バーでこのページの共有を拒否しました。');
      }
      if (waitRes.outcome === 'cancelled') {
        throw makeExtError('INTERNAL_ERROR', 'リクエストがキャンセルされました。');
      }
      if (waitRes.outcome !== 'approved') {
        throw makeExtError('TAB_NOT_SHARED', '承認待ち中にタブが閉じられたか共有対象から外れました。');
      }
      const [finalStates, finalSettings] = await Promise.all([readTabStates(), readSettings()]);
      const finalEntry = finalStates[String(tabId)];
      if (!finalEntry || finalEntry.state !== 'shared') {
        throw makeExtError('TAB_NOT_SHARED', '承認後の共有状態を確認できませんでした。');
      }
      let live;
      try {
        live = await chrome.tabs.get(tabId);
      } catch {
        await removeClosedTabRecord(tabId);
        throw makeExtError('TAB_NOT_SHARED', '承認後にタブが閉じられました。');
      }
      const liveUrl = live.url || finalEntry.url;
      const finalPolicy = classifyUrlPolicy(liveUrl, finalSettings);
      if (finalPolicy === 'denied' || finalPolicy === 'invalid_scheme') {
        await setTabStateWithResult(tabId, null, { expectedVersion: finalEntry.version });
        throw makeExtError(
          finalPolicy === 'denied' ? 'DOMAIN_DENIED' : 'INVALID_URL_SCHEME',
          '許可ポリシーが変更され、このページは読み取り対象外になりました。',
        );
      }
      return {
        status: 'ready',
        reused: attachedExistingUserTab,
        openedBy: finalEntry.openedBy,
        tabId,
        url: liveUrl,
        title: live.title || finalEntry.title || '',
      };
    }

    const matchUrl = normalizeUrlForMatch(targetUrl);
    // 共有済み・確認待ち・読み込み中タブ再利用確認〜既存ユーザータブ連携〜AI タブ上限確認〜タブ作成を直列化する
    const reservation = await withOpenUrlLock(async () => {
      const latestSettings = await readSettings();
      if (classifyUrlPolicy(targetUrl, latestSettings) === 'denied') {
        throw makeExtError('DOMAIN_DENIED', `拒否リストに含まれるドメインのため開けません: ${targetUrl}`);
      }
      const latestBundle = await pruneClosedTabs();

      for (const entry of Object.values(latestBundle.states)) {
        const reconciled = await reconcileTabEntry(entry.tabId, entry, latestSettings);
        if (!reconciled) continue;
        // reconcile 完了後に最新状態・拒否設定を再照合し、進行中の共有解除・拒否変更をすり抜けさせない
        const [freshStates, freshSettings] = await Promise.all([readTabStates(), readSettings()]);
        if (classifyUrlPolicy(targetUrl, freshSettings) === 'denied') {
          throw makeExtError('DOMAIN_DENIED', `拒否リストに含まれるドメインのため開けません: ${targetUrl}`);
        }
        const freshEntry = freshStates[String(entry.tabId)];
        if (!freshEntry) {
          continue;
        }
        // reconcile 中に opening -> awaiting_user_consent / shared へ進んだ場合も同一タブを再利用する
        const candidateEntry = freshEntry;
        if (candidateEntry.state === 'shared') {
          const liveUrl = reconciled.live.url || candidateEntry.url;
          const livePolicy = classifyUrlPolicy(liveUrl, freshSettings);
          if (livePolicy === 'denied' || livePolicy === 'invalid_scheme') {
            await setTabStateWithResult(entry.tabId, null, { expectedVersion: candidateEntry.version });
            continue;
          }
          if (normalizeUrlForMatch(liveUrl) === matchUrl) {
            return {
              reused: true,
              expectedVersion: candidateEntry.version,
              response: {
                status: 'ready',
                reused: true,
                openedBy: candidateEntry.openedBy,
                tabId: entry.tabId,
                url: liveUrl,
                title: reconciled.live.title || candidateEntry.title || '',
              },
            };
          }
          continue;
        }
        const reqUrl = candidateEntry.requestedUrl || candidateEntry.url;
        const reqPolicy = classifyUrlPolicy(reqUrl, freshSettings);
        if (reqPolicy === 'denied' || reqPolicy === 'invalid_scheme') {
          await setTabStateWithResult(entry.tabId, null, { expectedVersion: candidateEntry.version });
          continue;
        }
        if (normalizeUrlForMatch(reqUrl) !== matchUrl) continue;
        if (candidateEntry.state === 'opening') {
          return { reused: true, joinTabId: entry.tabId };
        }
        if (candidateEntry.state === 'awaiting_user_consent') {
          const fallbackResponse = {
            status: 'awaiting_user_consent',
            reused: true,
            openedBy: candidateEntry.openedBy,
            tabId: entry.tabId,
            url: reqUrl,
            title: '',
            message: '初回ドメインのため、ページ上部の確認バーで [このタブだけ許可 / このドメインを今後自動許可 / 拒否] を選択してください。',
          };
          if (consentWaitMs > 0) {
            return {
              reused: true,
              awaitConsentTabId: entry.tabId,
              attachedExistingUserTab: candidateEntry.openedBy === 'user',
              response: fallbackResponse,
            };
          }
          return {
            reused: true,
            expectedVersion: candidateEntry.version,
            response: fallbackResponse,
          };
        }
        if (candidateEntry.state === 'needs_human_verification') {
          return {
            reused: true,
            expectedVersion: candidateEntry.version,
            response: {
              status: 'needs_human_verification',
              reused: true,
              openedBy: candidateEntry.openedBy,
              tabId: entry.tabId,
              url: reqUrl,
              title: '',
              message: 'Cloudflare 等の人間確認画面を検知しました。ブラウザ上で手動チェックを完了した後、ユーザーに確認してから再度読み取ってください。',
            },
          };
        }
      }

      // すでに開いている未共有のユーザータブに同一 URL があれば、aiOpenedTabs に登録せず再利用して閉じない
      if (matchUrl && chrome.tabs && typeof chrome.tabs.query === 'function') {
        const allTabs = await chrome.tabs.query({});
        const matches = allTabs.filter(
          (t) =>
            Number.isInteger(t?.id) &&
            !latestBundle.states[String(t.id)] &&
            normalizeUrlForMatch(t.url) === matchUrl,
        );
        if (matches.length > 0) {
          const existingTab = matches.find((t) => t.active) || matches[0];
          const targetOrigin = getOriginSafe(targetUrl);
          const staged = await setTabStateWithResult(existingTab.id, {
            state: 'opening',
            awaitingLoad: false,
            approvedOrigin: null,
            url: targetUrl,
            requestedUrl: targetUrl,
            requestedOrigin: targetOrigin,
            origin: targetOrigin,
            title: '',
            consentNonce: null,
            consentOrigin: null,
            consentDocumentId: null,
          });
          if (staged.applied) {
            return {
              reused: false,
              attachedExistingUserTab: true,
              tabId: existingTab.id,
              version: staged.version,
            };
          }
        }
      }

      const activeAiCount = Object.keys(latestBundle.aiTabs).length;
      if (activeAiCount >= latestSettings.maxAiTabs) {
        throw makeExtError(
          'MAX_AI_TABS_REACHED',
          `AI が開ける同時タブ上限（${latestSettings.maxAiTabs}）に達しました。不要な AI タブを閉じるか、オプションで上限を変更してください。`,
        );
      }

      const created = await chrome.tabs.create({ url: targetUrl, active: true });
      const targetOrigin = getOriginSafe(targetUrl);
      const initialRecord = await registerAiOpenedTab(created.id, {
        state: 'opening',
        awaitingLoad: false,
        approvedOrigin: null,
        url: targetUrl,
        requestedUrl: targetUrl,
        requestedOrigin: targetOrigin,
        origin: targetOrigin,
        title: '',
        consentNonce: null,
        consentOrigin: null,
        consentDocumentId: null,
      });
      return { reused: false, attachedExistingUserTab: false, tabId: created.id, version: initialRecord.version };
    });

    if (reservation.reused) {
      if (reservation.awaitConsentTabId !== undefined) {
        return awaitConsentAndFinalize(reservation.awaitConsentTabId, reservation.response, {
          attachedExistingUserTab: reservation.attachedExistingUserTab,
        });
      }
      if (reservation.joinTabId !== undefined) {
        const pendingOpen = inFlightOpenPromises.get(reservation.joinTabId);
        let joinedResult;
        if (pendingOpen) {
          joinedResult = { ...(await pendingOpen), reused: true };
        } else {
          const latestStates = await readTabStates();
          const latest = latestStates[String(reservation.joinTabId)];
          if (!latest) {
            throw makeExtError('TAB_NOT_SHARED', 'ページの評価中にタブが共有解除または閉じられました。');
          }
          if (latest.state === 'shared') {
            joinedResult = {
              status: 'ready',
              reused: true,
              openedBy: latest.openedBy,
              tabId: reservation.joinTabId,
              url: latest.url,
              title: latest.title || '',
            };
          } else if (latest.state === 'opening') {
            joinedResult = {
              status: 'loading',
              reused: true,
              openedBy: latest.openedBy,
              tabId: reservation.joinTabId,
              url: latest.requestedUrl || latest.url,
              title: '',
              message: 'ページがまだ読み込み中です。読み込み完了後に再度確認してください。',
            };
          } else {
            joinedResult = {
              status: latest.state,
              reused: true,
              openedBy: latest.openedBy,
              tabId: reservation.joinTabId,
              url: latest.requestedUrl || latest.url,
              title: '',
            };
          }
        }
        if (joinedResult.status === 'awaiting_user_consent' && consentWaitMs > 0) {
          return awaitConsentAndFinalize(reservation.joinTabId, joinedResult, {
            attachedExistingUserTab: joinedResult.openedBy === 'user',
          });
        }
        return joinedResult;
      }
      // 再利用応答の返却直前にも最新の共有状態・拒否設定を確認し、解除後のタイトル・URL 露出を防ぐ
      const [finalStates, finalSettings] = await Promise.all([readTabStates(), readSettings()]);
      if (classifyUrlPolicy(targetUrl, finalSettings) === 'denied') {
        throw makeExtError('DOMAIN_DENIED', `拒否リストに含まれるドメインのため開けません: ${targetUrl}`);
      }
      const finalEntry = finalStates[String(reservation.response.tabId)];
      const expectedState = reservation.response.status === 'ready' ? 'shared' : reservation.response.status;
      if (
        !finalEntry ||
        finalEntry.state !== expectedState ||
        (reservation.expectedVersion !== undefined && finalEntry.version !== reservation.expectedVersion)
      ) {
        throw makeExtError('TAB_NOT_SHARED', '再利用直前に共有が解除または変更されたため応答を破棄しました。');
      }
      const finalPolicy = classifyUrlPolicy(reservation.response.url, finalSettings);
      if (finalPolicy === 'denied' || finalPolicy === 'invalid_scheme') {
        await setTabStateWithResult(finalEntry.tabId, null, { expectedVersion: finalEntry.version });
        throw makeExtError(
          finalPolicy === 'denied' ? 'DOMAIN_DENIED' : 'INVALID_URL_SCHEME',
          '許可ポリシーが変更され、このページは対象外になりました。',
        );
      }
      if (reservation.response.status === 'needs_human_verification') {
        await bringTabToForeground(finalEntry.tabId);
      }
      return reservation.response;
    }

    const evalPromise = (async () => {
      await waitForTabComplete(reservation.tabId, waitMs);
      const evalResult = await evaluateManagedTabState(reservation.tabId, { expectedVersion: reservation.version });
      if (evalResult && evalResult.status === 'stale') {
        const latestStates = await readTabStates();
        const latest = latestStates[String(reservation.tabId)];
        if (!latest) {
          throw makeExtError('TAB_NOT_SHARED', 'ページの評価中にタブが共有解除または閉じられました。');
        }
        if (latest.state === 'shared') {
          return {
            status: 'ready',
            reused: Boolean(reservation.attachedExistingUserTab),
            openedBy: latest.openedBy,
            tabId: reservation.tabId,
            url: latest.url,
            title: latest.title || '',
          };
        }
        if (latest.state === 'opening') {
          return {
            status: 'loading',
            reused: Boolean(reservation.attachedExistingUserTab),
            openedBy: latest.openedBy,
            tabId: reservation.tabId,
            url: latest.requestedUrl || latest.url,
            title: '',
            message: 'ページがまだ読み込み中です。読み込み完了後に再度確認してください。',
          };
        }
        if (latest.state === 'needs_human_verification') {
          await bringTabToForeground(reservation.tabId);
          return {
            status: 'needs_human_verification',
            openedBy: latest.openedBy,
            tabId: reservation.tabId,
            url: latest.requestedUrl || latest.url,
            title: '',
            message: 'Cloudflare 等の人間確認画面を検知しました。ブラウザ上で手動チェックを完了した後、ユーザーに確認してから再度読み取ってください。',
          };
        }
        if (latest.state === 'awaiting_user_consent') {
          return {
            status: 'awaiting_user_consent',
            reused: Boolean(reservation.attachedExistingUserTab),
            openedBy: latest.openedBy,
            tabId: reservation.tabId,
            url: latest.requestedUrl || latest.url,
            title: '',
            message: '初回ドメインのため、ページ上部の確認バーで [このタブだけ許可 / このドメインを今後自動許可 / 拒否] を選択してください。',
          };
        }
        throw makeExtError('TAB_NOT_SHARED', 'このタブは現在共有状態ではありません。');
      }
      if (evalResult && evalResult.status === 'ready' && reservation.attachedExistingUserTab) {
        return { ...evalResult, reused: true };
      }
      return evalResult;
    })();

    inFlightOpenPromises.set(reservation.tabId, evalPromise);
    let initialResult;
    try {
      initialResult = await evalPromise;
    } finally {
      if (inFlightOpenPromises.get(reservation.tabId) === evalPromise) {
        inFlightOpenPromises.delete(reservation.tabId);
      }
    }

    if (initialResult && initialResult.status === 'awaiting_user_consent' && consentWaitMs > 0) {
      return awaitConsentAndFinalize(reservation.tabId, initialResult, {
        attachedExistingUserTab: Boolean(reservation.attachedExistingUserTab),
      });
    }
    return initialResult;
  }

  if (method === 'inspect_dom' || method === 'query_elements' || method === 'get_text') {
    const tabId = Number(params.tabId);
    const entry = states[String(tabId)];
    if (!entry) {
      throw makeExtError('TAB_NOT_SHARED', `このタブ (${tabId}) は AI に共有されていません。ブラウザ上で共有を許可してください。`);
    }

    const reconciled = await reconcileTabEntry(tabId, entry, settings);
    if (!reconciled) {
      throw makeExtError('TAB_NOT_SHARED', '遷移先のページが許可対象外のため共有を解除しました。');
    }
    const { live } = reconciled;

    if (entry.state !== 'shared') {
      const recheck = await evaluateManagedTabState(tabId, { expectedVersion: entry.version });
      if (recheck.status !== 'ready') {
        if (recheck.status === 'revoked' || recheck.status === 'denied' || recheck.status === 'stale') {
          throw makeExtError('TAB_NOT_SHARED', 'このタブは現在共有状態ではありません。');
        }
        return recheck;
      }
    }

    const latestStates = await readTabStates();
    const latestEntry = latestStates[String(tabId)];
    if (!latestEntry || latestEntry.state !== 'shared') {
      throw makeExtError('TAB_NOT_SHARED', 'このタブは現在共有状態ではありません。');
    }

    const expectedOrigin = getOriginSafe(live.url || latestEntry.url);
    if (
      !expectedOrigin ||
      (latestEntry.origin && expectedOrigin !== latestEntry.origin && classifyUrlPolicy(live.url, settings) !== 'auto_allow')
    ) {
      await setTabStateWithResult(tabId, null, { expectedVersion: latestEntry.version });
      throw makeExtError('TAB_NOT_SHARED', '遷移先のページが許可対象外のため共有を解除しました。');
    }

    const readVersion = latestEntry.version;
    const atomicResult = await runAtomicReadInTab(tabId, {
      expectedOrigin,
      method,
      params,
    });

    // 抽出中に共有解除・状態変更・拒否ドメイン追加が発生した場合は結果を破棄する
    const [afterStates, afterSettings] = await Promise.all([readTabStates(), readSettings()]);
    const afterEntry = afterStates[String(tabId)];
    if (!afterEntry || afterEntry.state !== 'shared' || afterEntry.version !== readVersion) {
      throw makeExtError('TAB_NOT_SHARED', '読み取り中に共有が解除または変更されたため結果を破棄しました。');
    }
    const postReadUrl = atomicResult?.url || live.url || afterEntry.url;
    const postReadPolicy = classifyUrlPolicy(postReadUrl, afterSettings);
    if (postReadPolicy === 'denied' || postReadPolicy === 'invalid_scheme') {
      await setTabStateWithResult(tabId, null, { expectedVersion: readVersion });
      throw makeExtError(
        postReadPolicy === 'denied' ? 'DOMAIN_DENIED' : 'INVALID_URL_SCHEME',
        '許可ポリシーが変更され、このページは読み取り対象外になりました。',
      );
    }

    if (atomicResult && atomicResult.__originMismatch) {
      await reconcileTabEntry(tabId, latestEntry, afterSettings);
      throw makeExtError('TAB_NOT_SHARED', '読み取り中に別オリジンへ遷移したため処理を中断し、共有状態を再検証しました。');
    }

    if (atomicResult && atomicResult.__challenge) {
      const check = atomicResult.__challenge;
      const changed = await setTabStateWithResult(
        tabId,
        {
          ...latestEntry,
          state: 'needs_human_verification',
          approvedOrigin: latestEntry.approvedOrigin || latestEntry.origin || expectedOrigin,
          url: atomicResult.url || live.url || latestEntry.url,
          origin: getOriginSafe(atomicResult.url || live.url || latestEntry.url),
          title: atomicResult.title || live.title || latestEntry.title,
          consentNonce: null,
          consentOrigin: null,
          consentDocumentId: null,
        },
        { expectedVersion: latestEntry.version },
      );
      if (!changed.applied) {
        throw makeExtError('TAB_NOT_SHARED', 'このタブの共有状態が変更されたため処理を中断しました。');
      }
      await bringTabToForeground(tabId);
      return {
        status: 'needs_human_verification',
        openedBy: latestEntry.openedBy,
        tabId,
        url: atomicResult.url || live.url || latestEntry.url,
        title: '',
        provider: check.provider,
        reason: check.reason,
        message: 'Cloudflare 等の人間確認画面を検知しました。手動チェックを完了してください。',
      };
    }

    if (atomicResult && (atomicResult.__errorCode || typeof atomicResult.error === 'string')) {
      throw makeExtError(
        atomicResult.__errorCode || 'INVALID_PARAMS',
        atomicResult.error || 'DOM 抽出エラーが発生しました。',
      );
    }

    return atomicResult;
  }

  if (method === 'close_tab') {
    const tabId = Number(params.tabId);
    const latestBundle = await withTabStateLock(async () => readSessionBundle());
    const key = String(tabId);
    if (!latestBundle.states[key] && !latestBundle.aiTabs[key]) {
      throw makeExtError('TAB_NOT_FOUND', `対象タブ (${tabId}) が共有管理下にありません。`);
    }
    if (!latestBundle.aiTabs[key]) {
      throw makeExtError('CANNOT_CLOSE_USER_TAB', 'ユーザーが自分で開いたタブは AI から閉じられません。');
    }
    await chrome.tabs.remove(tabId);
    await removeClosedTabRecord(tabId);
    return { closed: true, tabId };
  }

  throw makeExtError('INVALID_PARAMS', `未対応のメソッドです: ${method}`);
}

async function ensureContextMenu() {
  try {
    await chrome.contextMenus.removeAll();
    chrome.contextMenus.create({
      id: MENU_TOGGLE_SHARE,
      title: 'このタブを AI に共有 / 共有解除',
      contexts: ['page'],
    });
  } catch (err) {
    console.warn('BrowserReader contextMenu error:', err?.message ?? err);
  }
}

async function toggleShareForTab(tabId) {
  const bundle = await pruneClosedTabs();
  const key = String(tabId);
  if (bundle.states[key] && bundle.states[key].state === 'shared') {
    await setTabState(tabId, null);
    return { shared: false };
  }
  const tab = await chrome.tabs.get(tabId);
  const url = tab.url || '';
  const settings = await readSettings();
  const policy = classifyUrlPolicy(url, settings);
  if (policy === 'invalid_scheme') {
    throw new Error('このページ (http/https 以外) は共有できません。');
  }
  if (policy === 'denied') {
    throw new Error('拒否リストに含まれるドメインのため共有できません。');
  }
  const origin = getOriginSafe(url);
  await setTabState(tabId, {
    state: 'shared',
    approvedOrigin: origin,
    url,
    requestedUrl: url,
    requestedOrigin: origin,
    origin,
    title: tab.title || '',
    consentNonce: null,
    consentOrigin: null,
    consentDocumentId: null,
  });
  return { shared: true };
}

chrome.runtime.onInstalled.addListener(() => {
  void ensureContextMenu();
  void chrome.alarms.create(RECONNECT_ALARM, { periodInMinutes: 0.5 });
  void connectBridge();
});

chrome.runtime.onStartup.addListener(() => {
  void ensureContextMenu();
  void chrome.alarms.create(RECONNECT_ALARM, { periodInMinutes: 0.5 });
  void connectBridge();
});

chrome.alarms.onAlarm.addListener((alarm) => {
  if (alarm.name === RECONNECT_ALARM) {
    void connectBridge();
  }
});

chrome.contextMenus.onClicked.addListener((info, tab) => {
  if (info.menuItemId !== MENU_TOGGLE_SHARE || !Number.isInteger(tab?.id)) return;
  void toggleShareForTab(tab.id).catch((err) => {
    console.warn('BrowserReader toggle share error:', err?.message ?? err);
  });
});

chrome.tabs.onRemoved.addListener((tabId) => {
  void removeClosedTabRecord(tabId);
});

chrome.tabs.onUpdated.addListener((tabId, changeInfo, tab) => {
  void (async () => {
    const states = await readTabStates();
    const entry = states[String(tabId)];
    if (!entry) return;

    const currentUrl = changeInfo.url || tab?.url || entry.url;
    const settings = await readSettings();

    if (entry.state === 'shared' && changeInfo.url) {
      if (shouldRevokeOnNavigation(entry.origin, currentUrl, settings)) {
        await setTabStateWithResult(tabId, null, { expectedVersion: entry.version });
        return;
      }
      await setTabStateWithResult(
        tabId,
        {
          ...entry,
          url: currentUrl,
          origin: getOriginSafe(currentUrl),
          title: tab?.title || entry.title,
        },
        { expectedVersion: entry.version },
      );
      return;
    }

    if (entry.state === 'opening') {
      if (entry.awaitingLoad && changeInfo.status === 'complete') {
        await evaluateManagedTabState(tabId, { expectedVersion: entry.version }).catch(() => {});
      }
      return;
    }

    if (entry.state === 'needs_human_verification' && changeInfo.status === 'complete') {
      await evaluateManagedTabState(tabId, { expectedVersion: entry.version }).catch(() => {});
      return;
    }

    // 同一オリジン再読み込みを含め、awaiting_user_consent 中のページ読み込み完了時は新しい nonce/documentId を発行し直す
    if (entry.state === 'awaiting_user_consent' && changeInfo.status === 'complete') {
      await evaluateManagedTabState(tabId, { expectedVersion: entry.version }).catch(() => {});
    }
  })();
});

chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  (async () => {
    if (!message || typeof message !== 'object') {
      sendResponse({ ok: false, error: 'Invalid message' });
      return;
    }

    if (message.type === 'consent_decision') {
      const tabId = sender?.tab?.id;
      if (!Number.isInteger(tabId)) {
        sendResponse({ ok: false, error: 'Missing tab ID' });
        return;
      }
      if (sender?.frameId !== undefined && sender.frameId !== 0) {
        sendResponse({ ok: false, error: 'Consent decision must come from top frame' });
        return;
      }
      const states = await readTabStates();
      const entry = states[String(tabId)];
      if (!entry || entry.state !== 'awaiting_user_consent' || !entry.consentNonce || !entry.consentOrigin) {
        sendResponse({ ok: false, error: 'Tab is not awaiting consent' });
        return;
      }

      let live;
      try {
        live = await chrome.tabs.get(tabId);
      } catch {
        await removeClosedTabRecord(tabId);
        sendResponse({ ok: false, error: 'Tab closed' });
        return;
      }

      const senderOrigin = getOriginSafe(sender?.url || sender?.origin || '');
      const shownOrigin = getOriginSafe(message.shownOrigin || message.shownUrl || '');
      const liveOrigin = getOriginSafe(live.url || '');
      const expectedOrigin = entry.consentOrigin;

      let currentDoc = { documentId: null, origin: liveOrigin };
      try {
        currentDoc = await getCurrentTopDocumentInfo(tabId);
      } catch {
        currentDoc = { documentId: null, origin: liveOrigin };
      }

      const docIdMatches =
        !entry.consentDocumentId ||
        (sender?.documentId === entry.consentDocumentId && currentDoc.documentId === entry.consentDocumentId);

      const bindingMatches =
        message.nonce === entry.consentNonce &&
        senderOrigin === expectedOrigin &&
        shownOrigin === expectedOrigin &&
        liveOrigin === expectedOrigin &&
        currentDoc.origin === expectedOrigin &&
        docIdMatches;

      if (!bindingMatches) {
        // 表示時とドキュメント/オリジンが一致しない場合は一切許可せず再確認へ回す
        await evaluateManagedTabState(tabId, { expectedVersion: entry.version });
        sendResponse({ ok: false, reconfirm: true, error: 'Consent document mismatch; reconfirmation required' });
        return;
      }

      const decision = message.decision;

      if (decision === 'deny') {
        const res = await setTabStateWithResult(tabId, null, {
          expectedVersion: entry.version,
          waiterOutcome: 'denied',
        });
        if (res.applied) {
          const aiTabs = await readAiOpenedTabs();
          if (aiTabs[String(tabId)]) {
            let removed = false;
            try {
              await chrome.tabs.remove(tabId);
              removed = true;
            } catch {
              try {
                await chrome.tabs.get(tabId);
              } catch {
                removed = true;
              }
            }
            if (removed) {
              await removeClosedTabRecord(tabId);
            }
          }
        }
        sendResponse({ ok: res.applied, decision: 'deny' });
        return;
      }

      const promoted = await setTabStateWithResult(
        tabId,
        {
          ...entry,
          state: 'shared',
          approvedOrigin: expectedOrigin,
          url: live.url || entry.url,
          requestedUrl: live.url || entry.url,
          requestedOrigin: expectedOrigin,
          origin: expectedOrigin,
          title: live.title || entry.title,
          consentNonce: null,
          consentOrigin: null,
          consentDocumentId: null,
        },
        { expectedVersion: entry.version },
      );

      if (!promoted.applied) {
        sendResponse({ ok: false, reconfirm: true, error: 'Consent state changed' });
        return;
      }

      if (decision === 'allow_domain') {
        const hostname = normalizeDomainPattern(new URL(expectedOrigin).hostname);
        if (hostname) {
          await updateSettingsSerialized((current) => {
            if (!current.autoAllowDomains.includes(hostname)) {
              return { ...current, autoAllowDomains: [...current.autoAllowDomains, hostname] };
            }
            return current;
          });
        }
      }

      resolveConsentWaiters(tabId, { outcome: 'approved' });
      sendResponse({ ok: true, decision });
      return;
    }

    if (message.type === 'get_popup_state') {
      const bundle = await pruneClosedTabs();
      const settings = await readSettings();
      const [activeTab] = await chrome.tabs.query({ active: true, currentWindow: true });
      const cfg = await loadBridgeConfig();
      const tabs = [];
      const activeStates = {};
      for (const entry of Object.values(bundle.states)) {
        const reconciled = await reconcileTabEntry(entry.tabId, entry, settings);
        if (!reconciled) continue;
        const formatted = formatTabForListing(reconciled.live, reconciled.entry);
        activeStates[String(formatted.tabId)] = reconciled.entry;
        tabs.push(formatted);
      }
      sendResponse({
        ok: true,
        connected,
        clientId,
        port: cfg.port,
        configSource: cfg.source,
        lastError,
        activeTab: activeTab
          ? {
              id: activeTab.id,
              title: activeTab.title || '',
              url: activeTab.url || '',
              state: activeStates[String(activeTab.id)]?.state || null,
            }
          : null,
        tabs,
      });
      return;
    }

    if (message.type === 'toggle_share_tab') {
      const tabId = Number(message.tabId);
      const result = await toggleShareForTab(tabId);
      sendResponse({ ok: true, ...result });
      return;
    }

    if (message.type === 'unshare_tab') {
      // 共有状態のみ解除し、aiOpenedTabs の所有記録はタブが閉じるまで維持する
      await setTabState(Number(message.tabId), null);
      sendResponse({ ok: true });
      return;
    }

    if (message.type === 'focus_tab') {
      const tabId = Number(message.tabId);
      const tab = await chrome.tabs.update(tabId, { active: true });
      if (tab?.windowId !== undefined) {
        await chrome.windows.update(tab.windowId, { focused: true });
      }
      sendResponse({ ok: true });
      return;
    }

    if (message.type === 'reconnect_bridge') {
      await connectBridge({ force: true });
      sendResponse({ ok: true, connected });
      return;
    }

    if (message.type === 'save_settings_delta') {
      const { latest, next } = await updateSettingsSerialized((current) =>
        mergeSettingsChanges(current, message.base, message.draft, message.deltas),
      );
      await revokeDeniedTabs(next);
      const reconnect =
        next.bridgePortOverride !== latest.bridgePortOverride ||
        next.bridgeTokenOverride !== latest.bridgeTokenOverride;
      if (reconnect) {
        await connectBridge({ force: true });
      }
      sendResponse({ ok: true, settings: next, reconnect });
      return;
    }

    if (message.type === 'settings_updated') {
      await revokeDeniedTabs(await readSettings());
      if (message.reconnect) {
        await connectBridge({ force: true });
      }
      sendResponse({ ok: true });
      return;
    }

    sendResponse({ ok: false, error: `Unknown message type: ${message.type}` });
  })().catch((err) => {
    sendResponse({ ok: false, error: err?.message ?? String(err) });
  });
  return true;
});

// 設定変更時に拒否ドメインを即座に共有対象から外す
if (typeof chrome !== 'undefined' && chrome.storage && chrome.storage.onChanged) {
  chrome.storage.onChanged.addListener((changes, areaName) => {
    if (areaName === 'local' && changes?.[STORAGE_KEY_SETTINGS]) {
      const next = normalizeSettings(changes[STORAGE_KEY_SETTINGS].newValue ?? DEFAULT_SETTINGS);
      void revokeDeniedTabs(next);
    }
  });
}

// Service Worker 起動時にすぐ接続を試みる（テスト環境では自動接続をスキップし検証用フックを公開）
if (typeof globalThis !== 'undefined' && globalThis.__BROWSER_READER_TEST_MODE__) {
  globalThis.__BrowserReaderBackgroundTestExports = {
    dispatchExtensionRpc,
    toggleShareForTab,
    setTabState,
    setTabStateWithResult,
    readTabStates,
    readAiOpenedTabs,
    readTabVersion,
    readSettings,
    evaluateManagedTabState,
    connectBridge,
  };
} else {
  void connectBridge();
}
