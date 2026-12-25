import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { describe, it } from 'node:test';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const THIS_DIR = path.dirname(fileURLToPath(import.meta.url));
const EXT_DIR = path.resolve(THIS_DIR, '..', 'extension');
const POLICY_SRC = fs.readFileSync(path.join(EXT_DIR, 'policy.js'), 'utf8');
const BACKGROUND_SRC = fs.readFileSync(path.join(EXT_DIR, 'background.js'), 'utf8');

function createMockChromeEnvironment({
  initialTabs = [],
  initialWindows = [],
  initialSettings = undefined,
  onCreateTab = undefined,
  onGetTab = undefined,
  onRemoveTab = undefined,
  onExecuteScript = undefined,
  onGetDocumentInfo = undefined,
  onInjectConsentBar = undefined,
  onFetch = undefined,
  storageWriteDelayMs = 0,
} = {}) {
  let nextTabId = 1000;
  let nextDocId = 1;
  const tabs = new Map();
  const docIds = new Map();
  const windows = new Map();
  const windowUpdateCalls = [];
  const tabUpdateCalls = [];

  for (const w of initialWindows) {
    windows.set(w.id, { state: 'normal', focused: false, ...w });
  }

  function setTab(t) {
    const record = { status: 'complete', title: t.title || '', ...t };
    tabs.set(record.id, record);
    if (!docIds.has(record.id)) {
      docIds.set(record.id, `doc-${nextDocId++}`);
    }
    return record;
  }

  for (const t of initialTabs) {
    setTab(t);
  }

  function rotateDocument(tabId, newUrl = undefined, newTitle = undefined) {
    const t = tabs.get(tabId);
    if (!t) throw new Error(`No tab ${tabId}`);
    if (newUrl !== undefined) t.url = newUrl;
    if (newTitle !== undefined) t.title = newTitle;
    const newDocId = `doc-${nextDocId++}`;
    docIds.set(tabId, newDocId);
    return newDocId;
  }

  const localStore = {};
  if (initialSettings) {
    localStore.browserReaderSettings = structuredClone(initialSettings);
  }
  const sessionStore = {};
  const badges = new Map();
  const listeners = {
    onInstalled: [],
    onStartup: [],
    onAlarm: [],
    onMenuClicked: [],
    onTabRemoved: [],
    onTabUpdated: [],
    onMessage: [],
    onStorageChanged: [],
  };
  const removedTabs = [];
  const consentBarCalls = [];
  const executeScriptCalls = [];

  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

  const chrome = {
    runtime: {
      getManifest: () => ({ version: '0.1.0' }),
      getURL: (p) => `chrome-extension://mock-id/${p}`,
      onInstalled: { addListener: (fn) => listeners.onInstalled.push(fn) },
      onStartup: { addListener: (fn) => listeners.onStartup.push(fn) },
      onMessage: { addListener: (fn) => listeners.onMessage.push(fn) },
    },
    alarms: {
      create: async () => {},
      onAlarm: { addListener: (fn) => listeners.onAlarm.push(fn) },
    },
    contextMenus: {
      removeAll: async () => {},
      create: () => {},
      onClicked: { addListener: (fn) => listeners.onMenuClicked.push(fn) },
    },
    action: {
      setBadgeText: async ({ tabId, text }) => {
        badges.set(tabId, text);
      },
      setBadgeBackgroundColor: async () => {},
    },
    storage: {
      onChanged: { addListener: (fn) => listeners.onStorageChanged.push(fn) },
      local: {
        get: async (key) => {
          if (typeof key === 'string') return { [key]: structuredClone(localStore[key]) };
          if (Array.isArray(key)) {
            const out = {};
            for (const k of key) out[k] = structuredClone(localStore[k]);
            return out;
          }
          return structuredClone(localStore);
        },
        set: async (obj) => {
          if (storageWriteDelayMs > 0) await sleep(storageWriteDelayMs);
          Object.assign(localStore, structuredClone(obj));
        },
      },
      session: {
        get: async (key) => {
          if (typeof key === 'string') return { [key]: structuredClone(sessionStore[key]) };
          if (Array.isArray(key)) {
            const out = {};
            for (const k of key) out[k] = structuredClone(sessionStore[k]);
            return out;
          }
          return structuredClone(sessionStore);
        },
        set: async (obj) => {
          if (storageWriteDelayMs > 0) await sleep(storageWriteDelayMs);
          Object.assign(sessionStore, structuredClone(obj));
        },
      },
    },
    tabs: {
      get: async (tabId) => {
        if (onGetTab) {
          await onGetTab(tabId, tabs);
        }
        const t = tabs.get(tabId);
        if (!t) throw new Error(`No tab with id ${tabId}`);
        return { ...t };
      },
      query: async () => [...tabs.values()].map((t) => ({ ...t })),
      create: async ({ url, active }) => {
        if (onCreateTab) {
          const tab = await onCreateTab({ url, active, allocateId: () => ++nextTabId });
          return { ...setTab(tab) };
        }
        return { ...setTab({ id: ++nextTabId, url, title: `Title: ${url}`, status: 'complete', active }) };
      },
      update: async (tabId, patch) => {
        tabUpdateCalls.push({ tabId, patch });
        const t = tabs.get(tabId);
        if (!t) throw new Error(`No tab with id ${tabId}`);
        Object.assign(t, patch);
        return { ...t };
      },
      remove: async (tabId) => {
        if (onRemoveTab) {
          await onRemoveTab(tabId, tabs);
        }
        removedTabs.push(tabId);
        tabs.delete(tabId);
        docIds.delete(tabId);
      },
      onRemoved: { addListener: (fn) => listeners.onTabRemoved.push(fn) },
      onUpdated: {
        addListener: (fn) => listeners.onTabUpdated.push(fn),
        removeListener: (fn) => {
          const idx = listeners.onTabUpdated.indexOf(fn);
          if (idx >= 0) listeners.onTabUpdated.splice(idx, 1);
        },
      },
    },
    windows: {
      get: async (windowId) => {
        const w = windows.get(windowId);
        if (!w) throw new Error(`No window with id ${windowId}`);
        return { ...w };
      },
      update: async (windowId, patch) => {
        windowUpdateCalls.push({ windowId, patch });
        const w = windows.get(windowId) || { id: windowId, state: 'normal', focused: false };
        Object.assign(w, patch);
        windows.set(windowId, w);
        return { ...w };
      },
    },
    scripting: {
      executeScript: async (spec) => {
        executeScriptCalls.push(spec);
        const tabId = spec.target.tabId;
        const documentId = docIds.get(tabId) || null;
        if (spec.files) {
          return [{ documentId, result: null }];
        }
        if (spec.func) {
          const fnStr = spec.func.toString();
          if (fnStr.includes('__aiSkillsBrowserReaderShowConsentBar')) {
            const payload = spec.args?.[0];
            consentBarCalls.push({ tabId, documentId, ...payload });
            if (onInjectConsentBar) {
              return [{ documentId, result: await onInjectConsentBar(tabId, payload) }];
            }
            return [{ documentId, result: { shown: true, origin: payload.expectedOrigin, nonce: payload.nonce } }];
          }
          // getCurrentTopDocumentInfo() の軽量実行
          if (fnStr.includes('origin: location.origin, url: location.href')) {
            if (onGetDocumentInfo) {
              await onGetDocumentInfo(tabId, documentId);
            }
            const tab = tabs.get(tabId);
            const url = tab?.url || '';
            let origin = null;
            try {
              origin = new URL(url).origin;
            } catch {
              origin = null;
            }
            return [{ documentId, result: { origin, url } }];
          }
          if (onExecuteScript) {
            return [{ documentId, result: await onExecuteScript(spec, documentId) }];
          }
          const tab = tabs.get(tabId);
          return [{ documentId, result: { found: true, url: tab?.url || '', content: 'sample' } }];
        }
        return [{ documentId, result: null }];
      },
    },
  };

  const createdSockets = [];
  class MockWebSocket {
    constructor(url) {
      this.url = url;
      this.readyState = 0;
      this.handlers = new Map();
      this.sentMessages = [];
      createdSockets.push(this);
    }
    addEventListener(type, fn) {
      if (!this.handlers.has(type)) this.handlers.set(type, []);
      this.handlers.get(type).push(fn);
    }
    emit(type, event = {}) {
      for (const fn of this.handlers.get(type) || []) fn(event);
    }
    send(data) {
      this.sentMessages.push(data);
    }
    close() {
      this.readyState = 3;
      this.emit('close');
    }
  }
  MockWebSocket.OPEN = 1;

  const sandbox = {
    chrome,
    URL,
    Date,
    Math,
    Promise,
    Set,
    Map,
    JSON,
    Object,
    Array,
    Number,
    String,
    Boolean,
    RegExp,
    Error,
    Uint8Array,
    AbortController,
    WebSocket: MockWebSocket,
    console,
    navigator: { userAgent: 'Chrome/140.0.0.0' },
    crypto: globalThis.crypto,
    setTimeout,
    clearTimeout,
    setInterval,
    clearInterval,
    __BROWSER_READER_TEST_MODE__: true,
    fetch: async (url) => (onFetch ? onFetch(url) : { ok: false }),
    importScripts: (file) => {
      if (file === 'policy.js') {
        vm.runInContext(POLICY_SRC, sandbox, { filename: 'policy.js' });
      }
    },
  };
  sandbox.globalThis = sandbox;
  vm.createContext(sandbox);
  vm.runInContext(BACKGROUND_SRC, sandbox, { filename: 'background.js' });

  const api = sandbox.__BrowserReaderBackgroundTestExports;
  assert.ok(api, 'test exports must be attached');

  async function sendRuntimeMessage(message, sender) {
    return new Promise((resolve) => {
      let responded = false;
      const sendResponse = (resp) => {
        if (responded) return;
        responded = true;
        resolve(resp);
      };
      for (const fn of listeners.onMessage) {
        const keepOpen = fn(message, sender, sendResponse);
        if (!keepOpen && !responded) resolve(undefined);
      }
    });
  }

  function emitTabUpdated(tabId, changeInfo) {
    const tab = tabs.get(tabId);
    for (const fn of [...listeners.onTabUpdated]) {
      fn(tabId, changeInfo, tab ? { ...tab } : undefined);
    }
  }

  function emitTabRemoved(tabId) {
    tabs.delete(tabId);
    docIds.delete(tabId);
    for (const fn of [...listeners.onTabRemoved]) {
      fn(tabId);
    }
  }

  return {
    api,
    tabs,
    docIds,
    windows,
    windowUpdateCalls,
    tabUpdateCalls,
    localStore,
    badges,
    removedTabs,
    consentBarCalls,
    executeScriptCalls,
    createdSockets,
    rotateDocument,
    sendRuntimeMessage,
    emitTabUpdated,
    emitTabRemoved,
  };
}

describe('Extension background.js security and concurrency regressions', () => {
  it('blocks reading and hides tabs after cross-origin navigation even without onUpdated, and guards TOCTOU origin mismatch', async () => {
    let simulateOriginMismatch = false;
    const env = createMockChromeEnvironment({
      initialTabs: [{ id: 10, url: 'https://allowed.example/article', title: 'Allowed' }],
      onExecuteScript: async () => {
        if (simulateOriginMismatch) {
          return {
            __originMismatch: true,
            actualOrigin: 'https://secret.example',
            actualUrl: 'https://secret.example/inbox',
          };
        }
        return { found: true, content: 'allowed content' };
      },
    });

    await env.api.toggleShareForTab(10);

    // 1) tabs.get 時点は許可オリジンだが、executeScript 実行時には別オリジンへ変わっていた場合（TOCTOU）
    simulateOriginMismatch = true;
    await assert.rejects(
      () => env.api.dispatchExtensionRpc('get_text', { tabId: 10 }),
      (err) => err.code === 'TAB_NOT_SHARED',
    );
    simulateOriginMismatch = false;

    // 2) onUpdated イベント無しで未許可オリジンへ遷移した場合
    env.rotateDocument(10, 'https://secret.example/private', 'Private Inbox');
    const listResp = await env.api.dispatchExtensionRpc('list_tabs', {});
    assert.equal(listResp.tabs.length, 0);

    // 再共有してから、list_tabs を通さず直接 get_text を呼んでも拒否＆スクリプト未実行
    env.rotateDocument(10, 'https://allowed.example/page2', 'Allowed 2');
    await env.api.toggleShareForTab(10);
    env.rotateDocument(10, 'https://secret.example/private2', 'Private 2');
    const beforeDirectRead = env.executeScriptCalls.length;

    await assert.rejects(
      () => env.api.dispatchExtensionRpc('get_text', { tabId: 10 }),
      (err) => err.code === 'TAB_NOT_SHARED',
    );
    assert.equal(env.executeScriptCalls.length, beforeDirectRead);
  });

  it('discards stale async tab state write-back after user unshares the tab', async () => {
    let releaseChallengeCheck;
    const challengeGate = new Promise((resolve) => {
      releaseChallengeCheck = resolve;
    });
    let enterChallengeCheck;
    const enteredChallenge = new Promise((resolve) => {
      enterChallengeCheck = resolve;
    });

    const env = createMockChromeEnvironment({
      initialTabs: [{ id: 15, url: 'https://novel.example/ep/1', title: 'Just a moment...' }],
      initialSettings: {
        autoAllowDomains: ['novel.example'],
        denyDomains: [],
        maxAiTabs: 3,
      },
      onExecuteScript: async () => {
        enterChallengeCheck();
        await challengeGate;
        return { isChallenge: false };
      },
    });

    await env.api.setTabState(15, {
      state: 'needs_human_verification',
      approvedOrigin: 'https://novel.example',
      url: 'https://novel.example/ep/1',
      origin: 'https://novel.example',
      title: 'Just a moment...',
    });

    // 人間確認通過後の再評価が途中で待機している間にユーザーが共有解除する
    const pendingEval = env.api.evaluateManagedTabState(15);
    await enteredChallenge;
    await env.sendRuntimeMessage({ type: 'unshare_tab', tabId: 15 }, {});

    releaseChallengeCheck();
    const evalResult = await pendingEval;
    assert.equal(evalResult.status, 'stale');

    const after = await env.api.readTabStates();
    assert.equal(after['15'], undefined);
  });

  it('hides awaiting tabs and masks titles when an awaiting tab navigates to another origin', async () => {
    const env = createMockChromeEnvironment({
      onExecuteScript: async () => ({ isChallenge: false }),
    });

    const opened = await env.api.dispatchExtensionRpc('open_url', {
      url: 'https://first.example/page',
      wait_ms: 500,
    });
    assert.equal(opened.status, 'awaiting_user_consent');
    assert.equal(opened.title, '');

    // 同一オリジン確認待ちの段階でもタイトルは露出しない
    const awaitingList = await env.api.dispatchExtensionRpc('list_tabs', {});
    assert.equal(awaitingList.tabs.length, 1);
    assert.equal(awaitingList.tabs[0].url, 'https://first.example/page');
    assert.equal(awaitingList.tabs[0].title, '');

    // 許可前に未許可サイトへ遷移した場合は一覧から即除外され、遷移先 URL / タイトルを返さない
    env.rotateDocument(opened.tabId, 'https://other-private.example/dashboard', 'Private Dashboard');
    const afterNavList = await env.api.dispatchExtensionRpc('list_tabs', {});
    assert.equal(afterNavList.tabs.length, 0);

    // AI が開いたタブなので、確認待ちから外れても所有記録（上限集計用）は残る
    const aiTabs = await env.api.readAiOpenedTabs();
    assert.ok(aiTabs[String(opened.tabId)]);
  });

  it('binds consent_decision to nonce, origin, and documentId and regenerates nonce on same-origin reload', async () => {
    const env = createMockChromeEnvironment({
      onExecuteScript: async () => ({ isChallenge: false }),
    });

    const opened = await env.api.dispatchExtensionRpc('open_url', {
      url: 'https://first.example/page',
      wait_ms: 500,
    });
    assert.equal(opened.status, 'awaiting_user_consent');
    assert.equal(env.consentBarCalls.length, 1);
    const firstCall = env.consentBarCalls[0];
    assert.equal(firstCall.expectedOrigin, 'https://first.example');
    assert.ok(firstCall.documentId);

    // 同一オリジン内で再読み込み（documentId が変わる）すると新しい nonce が発行される
    const reloadedDocId = env.rotateDocument(opened.tabId, 'https://first.example/page', 'Reloaded');
    env.emitTabUpdated(opened.tabId, { status: 'complete' });
    await new Promise((r) => setTimeout(r, 30));

    assert.ok(env.consentBarCalls.length >= 2);
    const reloadedCall = env.consentBarCalls[env.consentBarCalls.length - 1];
    assert.equal(reloadedCall.documentId, reloadedDocId);
    assert.notEqual(reloadedCall.nonce, firstCall.nonce);

    // 古い documentId / nonce からの許可応答は拒否される
    const staleDocResp = await env.sendRuntimeMessage(
      {
        type: 'consent_decision',
        decision: 'allow_domain',
        nonce: firstCall.nonce,
        shownOrigin: 'https://first.example',
        shownUrl: 'https://first.example/page',
      },
      { tab: { id: opened.tabId }, frameId: 0, documentId: firstCall.documentId, url: 'https://first.example/page' },
    );
    assert.equal(staleDocResp.ok, false);
    assert.equal(staleDocResp.reconfirm, true);
    assert.deepEqual([...(await env.api.readSettings()).autoAllowDomains], []);

    // 最新確認バーの documentId と nonce で許可が通る
    const latestCall = env.consentBarCalls[env.consentBarCalls.length - 1];
    const validResp = await env.sendRuntimeMessage(
      {
        type: 'consent_decision',
        decision: 'allow_domain',
        nonce: latestCall.nonce,
        shownOrigin: 'https://first.example',
        shownUrl: 'https://first.example/page',
      },
      { tab: { id: opened.tabId }, frameId: 0, documentId: latestCall.documentId, url: 'https://first.example/page' },
    );
    assert.equal(validResp.ok, true);
    assert.deepEqual([...(await env.api.readSettings()).autoAllowDomains], ['first.example']);
  });

  it('preserves openedBy=user across challenge detection and re-evaluation so AI cannot close user tabs', async () => {
    let challengeActive = true;
    const env = createMockChromeEnvironment({
      initialTabs: [{ id: 20, url: 'https://novel.example/ep/1', title: 'Just a moment...' }],
      onExecuteScript: async () => {
        if (challengeActive) {
          return {
            __challenge: { isChallenge: true, provider: 'cloudflare', reason: 'title' },
            isChallenge: true,
            provider: 'cloudflare',
            reason: 'title',
            url: 'https://novel.example/ep/1',
            title: 'Just a moment...',
          };
        }
        return { isChallenge: false, found: true, content: 'episode text' };
      },
    });

    await env.api.toggleShareForTab(20);
    const before = await env.api.readTabStates();
    assert.equal(before['20'].openedBy, 'user');

    const cf = await env.api.dispatchExtensionRpc('get_text', { tabId: 20 });
    assert.equal(cf.status, 'needs_human_verification');

    challengeActive = false;
    await env.api.evaluateManagedTabState(20);
    const after = await env.api.readTabStates();
    assert.equal(after['20'].state, 'shared');
    assert.equal(after['20'].openedBy, 'user');

    await assert.rejects(
      () => env.api.dispatchExtensionRpc('close_tab', { tabId: 20 }),
      (err) => err.code === 'CANNOT_CLOSE_USER_TAB',
    );
    assert.deepEqual(env.removedTabs, []);
  });

  it('keeps AI-opened tabs counted against maxAiTabs even after unsharing until closed', async () => {
    const env = createMockChromeEnvironment({
      initialSettings: {
        autoAllowDomains: ['limit.example'],
        denyDomains: [],
        maxAiTabs: 1,
      },
      onExecuteScript: async () => ({ isChallenge: false }),
    });

    const first = await env.api.dispatchExtensionRpc('open_url', {
      url: 'https://limit.example/1',
      wait_ms: 500,
    });
    assert.equal(first.status, 'ready');

    // 共有解除してもタブは開いたままなので上限カウントから外れない
    await env.sendRuntimeMessage({ type: 'unshare_tab', tabId: first.tabId }, {});
    assert.equal((await env.api.readTabStates())[String(first.tabId)], undefined);
    await assert.rejects(
      () => env.api.dispatchExtensionRpc('open_url', { url: 'https://limit.example/2', wait_ms: 500 }),
      (err) => err.code === 'MAX_AI_TABS_REACHED',
    );

    // 実際に閉じた後なら次のタブを開ける
    await env.api.dispatchExtensionRpc('close_tab', { tabId: first.tabId });
    const second = await env.api.dispatchExtensionRpc('open_url', {
      url: 'https://limit.example/2',
      wait_ms: 500,
    });
    assert.equal(second.status, 'ready');
  });

  it('serializes concurrent open_url tab-limit checks and prevents lost updates in setTabState', async () => {
    let createdCount = 0;
    const env = createMockChromeEnvironment({
      initialSettings: {
        autoAllowDomains: ['bulk.example'],
        denyDomains: [],
        maxAiTabs: 2,
      },
      storageWriteDelayMs: 10,
      onCreateTab: async ({ url, active, allocateId }) => {
        await new Promise((r) => setTimeout(r, 15));
        createdCount += 1;
        return { id: allocateId(), url, title: url, status: 'complete', active };
      },
      onExecuteScript: async () => ({ isChallenge: false }),
    });

    const results = await Promise.allSettled(
      [1, 2, 3, 4, 5].map((n) =>
        env.api.dispatchExtensionRpc('open_url', {
          url: `https://bulk.example/${n}`,
          wait_ms: 500,
        }),
      ),
    );
    const fulfilled = results.filter((r) => r.status === 'fulfilled');
    const rejected = results.filter((r) => r.status === 'rejected');
    assert.equal(createdCount, 2);
    assert.equal(fulfilled.length, 2);
    assert.equal(rejected.length, 3);
    for (const r of rejected) {
      assert.equal(r.reason.code, 'MAX_AI_TABS_REACHED');
    }

    await Promise.all([
      env.api.setTabState(201, { state: 'shared', url: 'https://a.example', origin: 'https://a.example', title: 'A' }),
      env.api.setTabState(202, { state: 'shared', url: 'https://b.example', origin: 'https://b.example', title: 'B' }),
      env.api.setTabState(203, { state: 'shared', url: 'https://c.example', origin: 'https://c.example', title: 'C' }),
    ]);
    const finalStates = await env.api.readTabStates();
    assert.ok(finalStates['201']);
    assert.ok(finalStates['202']);
    assert.ok(finalStates['203']);
  });

  it('discards extracted content if user unshares the tab while extraction is in progress', async () => {
    let env;
    env = createMockChromeEnvironment({
      initialTabs: [{ id: 30, url: 'https://read.example/secret', title: 'Secret' }],
      onExecuteScript: async () => {
        // 抽出実行中にユーザーが共有解除する
        await env.sendRuntimeMessage({ type: 'unshare_tab', tabId: 30 }, {});
        return { found: true, content: 'MUST_NOT_LEAK' };
      },
    });

    await env.api.toggleShareForTab(30);
    await assert.rejects(
      () => env.api.dispatchExtensionRpc('get_text', { tabId: 30 }),
      (err) => err.code === 'TAB_NOT_SHARED',
    );
  });

  it('does not leak redirected URL when tabs.onUpdated complete fires for an awaiting tab', async () => {
    const env = createMockChromeEnvironment({
      onExecuteScript: async () => ({ isChallenge: false }),
    });

    const opened = await env.api.dispatchExtensionRpc('open_url', {
      url: 'https://first.example/start',
      wait_ms: 500,
    });
    assert.equal(opened.status, 'awaiting_user_consent');

    // 確認待ち中に未許可サイトへ遷移して load complete が先に処理されても一覧へ露出しない
    env.rotateDocument(opened.tabId, 'https://redirected-private.example/account', 'Private Account');
    env.emitTabUpdated(opened.tabId, { status: 'complete' });
    await new Promise((r) => setTimeout(r, 30));

    const listResp = await env.api.dispatchExtensionRpc('list_tabs', {});
    assert.equal(listResp.tabs.length, 0);
  });

  it('does not persist autoAllowDomains when consent_decision allow_domain loses the CAS race', async () => {
    let env;
    env = createMockChromeEnvironment({
      onExecuteScript: async () => ({ isChallenge: false }),
      onGetDocumentInfo: async (tabId) => {
        // 許可確定前に状態世代が進む（共有解除など）
        await env.sendRuntimeMessage({ type: 'unshare_tab', tabId }, {});
      },
    });

    const opened = await env.api.dispatchExtensionRpc('open_url', {
      url: 'https://race.example/page',
      wait_ms: 500,
    });
    const call = env.consentBarCalls[0];
    const resp = await env.sendRuntimeMessage(
      {
        type: 'consent_decision',
        decision: 'allow_domain',
        nonce: call.nonce,
        shownOrigin: 'https://race.example',
        shownUrl: 'https://race.example/page',
      },
      { tab: { id: opened.tabId }, frameId: 0, documentId: call.documentId, url: 'https://race.example/page' },
    );
    assert.equal(resp.ok, false);
    assert.deepEqual([...(await env.api.readSettings()).autoAllowDomains], []);
  });

  it('returns awaiting_user_consent (not stale) when tabs.onUpdated complete fires concurrently during open_url', async () => {
    let env;
    env = createMockChromeEnvironment({
      onCreateTab: async ({ url, active, allocateId }) => {
        const id = allocateId();
        setTimeout(() => {
          env.emitTabUpdated(id, { status: 'complete' });
        }, 0);
        return { id, url, title: 'Concurrent Site', status: 'loading', active };
      },
      onExecuteScript: async () => ({ isChallenge: false }),
    });

    const opened = await env.api.dispatchExtensionRpc('open_url', {
      url: 'https://concurrent.example/page',
      wait_ms: 500,
    });
    assert.equal(opened.status, 'awaiting_user_consent');
  });

  it('creates only one WebSocket when connectBridge is called concurrently', async () => {
    const env = createMockChromeEnvironment({
      onFetch: async () => {
        await new Promise((r) => setTimeout(r, 25));
        return { ok: true, json: async () => ({ port: 17823, token: 'a'.repeat(64) }) };
      },
    });

    await Promise.all([
      env.api.connectBridge(),
      env.api.connectBridge(),
      env.api.connectBridge(),
    ]);
    assert.equal(env.createdSockets.length, 1);
    for (const ws of env.createdSockets) ws.close();
  });

  it('keeps tab counted against maxAiTabs if chrome.tabs.remove fails on deny', async () => {
    const env = createMockChromeEnvironment({
      initialSettings: {
        autoAllowDomains: [],
        denyDomains: [],
        maxAiTabs: 1,
      },
      onExecuteScript: async () => ({ isChallenge: false }),
      onRemoveTab: async () => {
        throw new Error('tab removal blocked');
      },
    });

    const opened = await env.api.dispatchExtensionRpc('open_url', {
      url: 'https://deny-fail.example/page',
      wait_ms: 500,
    });
    const call = env.consentBarCalls[0];
    const resp = await env.sendRuntimeMessage(
      {
        type: 'consent_decision',
        decision: 'deny',
        nonce: call.nonce,
        shownOrigin: 'https://deny-fail.example',
        shownUrl: 'https://deny-fail.example/page',
      },
      { tab: { id: opened.tabId }, frameId: 0, documentId: call.documentId, url: 'https://deny-fail.example/page' },
    );
    assert.equal(resp.ok, true);
    assert.ok((await env.api.readAiOpenedTabs())[String(opened.tabId)]);
    await assert.rejects(
      () => env.api.dispatchExtensionRpc('open_url', { url: 'https://next.example/', wait_ms: 500 }),
      (err) => err.code === 'MAX_AI_TABS_REACHED',
    );
  });

  it('connects without token in WebSocket URL and sends token in hello payload', async () => {
    const token = 'c'.repeat(64);
    const env = createMockChromeEnvironment({
      onFetch: async () => ({ ok: true, json: async () => ({ port: 17823, token }) }),
    });

    await env.api.connectBridge();
    assert.equal(env.createdSockets.length, 1);
    const ws = env.createdSockets[0];
    assert.equal(ws.url, 'ws://127.0.0.1:17823/ws');
    assert.equal(ws.url.includes('token'), false);

    ws.readyState = 1;
    ws.emit('open');
    assert.equal(ws.sentMessages.length, 1);
    const hello = JSON.parse(ws.sentMessages[0]);
    assert.equal(hello.type, 'hello');
    assert.equal(hello.token, token);
    assert.ok(hello.instanceId);
    ws.close();
  });

  it('hides cross-origin redirect URL during initial opening load in open_url and list_tabs', async () => {
    const env = createMockChromeEnvironment({
      onCreateTab: async ({ url, active, allocateId }) => {
        const id = allocateId();
        // 初回ロード中に未許可の別オリジンへリダイレクトされるケース
        return {
          id,
          url: 'https://redirected-secret.example/inbox',
          title: 'Secret Inbox',
          status: 'complete',
          active,
        };
      },
      onExecuteScript: async () => ({ isChallenge: false }),
    });

    const opened = await env.api.dispatchExtensionRpc('open_url', {
      url: 'https://first.example/start',
      wait_ms: 500,
    });
    assert.equal(opened.status, 'revoked');
    assert.equal(opened.url, 'https://first.example/start');
    assert.equal(opened.title, '');

    const listResp = await env.api.dispatchExtensionRpc('list_tabs', {});
    assert.equal(listResp.tabs.length, 0);
  });

  it('discards extracted text if domain is added to denyDomains during extraction', async () => {
    let env;
    env = createMockChromeEnvironment({
      initialTabs: [{ id: 40, url: 'https://deny-mid.example/article', title: 'Article' }],
      onExecuteScript: async () => {
        // 抽出中に拒否リストへ追加される
        env.localStore.browserReaderSettings = {
          autoAllowDomains: [],
          denyDomains: ['deny-mid.example'],
          maxAiTabs: 3,
        };
        return { found: true, url: 'https://deny-mid.example/article', content: 'MUST_NOT_RETURN' };
      },
    });

    await env.api.toggleShareForTab(40);
    await assert.rejects(
      () => env.api.dispatchExtensionRpc('get_text', { tabId: 40 }),
      (err) => err.code === 'DOMAIN_DENIED',
    );
    assert.equal((await env.api.readTabStates())['40'], undefined);
  });

  it('excludes a tab from list_tabs response if it is unshared before list_tabs returns', async () => {
    let unshared = false;
    let env;
    env = createMockChromeEnvironment({
      initialTabs: [
        { id: 41, url: 'https://a.example/page', title: 'Tab A' },
        { id: 42, url: 'https://b.example/page', title: 'Tab B' },
      ],
      onGetTab: async (tabId) => {
        if (tabId === 42 && !unshared) {
          unshared = true;
          await env.sendRuntimeMessage({ type: 'unshare_tab', tabId: 41 }, {});
        }
      },
    });

    await env.api.toggleShareForTab(41);
    await env.api.toggleShareForTab(42);
    const listResp = await env.api.dispatchExtensionRpc('list_tabs', {});
    assert.deepEqual(
      [...listResp.tabs.map((t) => t.tabId)],
      [42],
    );
  });

  it('throws CONSENT_UI_INJECTION_FAILED instead of awaiting_user_consent when consent bar fails to render', async () => {
    const env = createMockChromeEnvironment({
      onExecuteScript: async () => ({ isChallenge: false }),
      onInjectConsentBar: async () => ({ shown: false, reason: 'blocked' }),
    });

    await assert.rejects(
      () => env.api.dispatchExtensionRpc('open_url', { url: 'https://no-bar.example/page', wait_ms: 500 }),
      (err) => err.code === 'CONSENT_UI_INJECTION_FAILED',
    );
    assert.equal(Object.keys(await env.api.readTabStates()).length, 0);
  });

  it('keeps slow about:blank tab in opening state and recovers when load completes', async () => {
    const env = createMockChromeEnvironment({
      onCreateTab: async ({ url, active, allocateId }) => ({
        id: allocateId(),
        url: 'about:blank',
        pendingUrl: url,
        title: '',
        status: 'loading',
        active,
      }),
      onExecuteScript: async () => ({ isChallenge: false }),
    });

    const opened = await env.api.dispatchExtensionRpc('open_url', {
      url: 'https://slow.example/page',
      wait_ms: 40,
    });
    assert.equal(opened.status, 'loading');
    assert.equal(opened.url, 'https://slow.example/page');
    assert.equal((await env.api.readTabStates())[String(opened.tabId)].state, 'opening');

    // 後から読み込み完了した場合に管理対象へ復帰し、確認バー待ちとして一覧に出ること
    env.rotateDocument(opened.tabId, 'https://slow.example/page', 'Slow Loaded');
    env.tabs.get(opened.tabId).status = 'complete';
    env.tabs.get(opened.tabId).pendingUrl = undefined;
    env.emitTabUpdated(opened.tabId, { status: 'complete', url: 'https://slow.example/page' });
    await new Promise((r) => setTimeout(r, 40));

    const listResp = await env.api.dispatchExtensionRpc('list_tabs', {});
    assert.equal(listResp.tabs.length, 1);
    assert.equal(listResp.tabs[0].state, 'awaiting_user_consent');
    assert.equal(listResp.tabs[0].url, 'https://slow.example/page');
  });

  it('deduplicates concurrent open_url requests for the same URL into one tab and one consent bar', async () => {
    let createdCount = 0;
    const env = createMockChromeEnvironment({
      onCreateTab: async ({ url, active, allocateId }) => {
        createdCount += 1;
        await new Promise((r) => setTimeout(r, 20));
        return { id: allocateId(), url, title: 'Same Site', status: 'complete', active };
      },
      onExecuteScript: async () => ({ isChallenge: false }),
    });

    const [first, second] = await Promise.all([
      env.api.dispatchExtensionRpc('open_url', { url: 'https://same.example/page', wait_ms: 500 }),
      env.api.dispatchExtensionRpc('open_url', { url: 'https://same.example/page', wait_ms: 500 }),
    ]);
    assert.equal(createdCount, 1);
    assert.equal(env.consentBarCalls.length, 1);
    assert.equal(first.tabId, second.tabId);
    assert.equal(first.status, 'awaiting_user_consent');
    assert.equal(second.status, 'awaiting_user_consent');
  });

  it('throws INVALID_PARAMS when extractor returns a selector error', async () => {
    const env = createMockChromeEnvironment({
      initialTabs: [{ id: 50, url: 'https://sel.example/page', title: 'Sel' }],
      onExecuteScript: async () => ({ __errorCode: 'INVALID_PARAMS', error: '無効な CSS セレクタです: [' }),
    });

    await env.api.toggleShareForTab(50);
    await assert.rejects(
      () => env.api.dispatchExtensionRpc('query_elements', { tabId: 50, selector: '[' }),
      (err) => err.code === 'INVALID_PARAMS',
    );
  });

  it('does not return a unshared tab title from open_url reuse and rejects when newly denied', async () => {
    let armed = false;
    let triggered = false;
    let env;
    env = createMockChromeEnvironment({
      initialTabs: [{ id: 60, url: 'https://reuse-race.example/page', title: 'Private Reuse Title' }],
      onGetTab: async (tabId) => {
        if (armed && tabId === 60 && !triggered) {
          triggered = true;
          await env.sendRuntimeMessage({ type: 'unshare_tab', tabId: 60 }, {});
        }
      },
      onExecuteScript: async () => ({ isChallenge: false }),
    });

    await env.api.toggleShareForTab(60);
    armed = true;
    const resp = await env.api.dispatchExtensionRpc('open_url', {
      url: 'https://reuse-race.example/page',
      wait_ms: 500,
    });
    // 共有解除済みのタブ 60 は旧共有状態として再利用されず、非公開タイトルも返らないこと
    // （既存ユーザータブ自体は重複作成を避けて確認バー待ちとして再アタッチされる）
    assert.equal(resp.status, 'awaiting_user_consent');
    assert.equal(resp.reused, undefined);
    assert.equal(resp.openedBy, 'user');
    assert.equal(resp.title, '');
    assert.doesNotMatch(JSON.stringify(resp), /Private Reuse Title/);

    // 再利用確認中に拒否ドメインが追加された場合は DOMAIN_DENIED で拒否されること
    let denyArmed = false;
    let denyTriggered = false;
    let envDeny;
    envDeny = createMockChromeEnvironment({
      initialTabs: [{ id: 61, url: 'https://deny-reuse.example/page', title: 'Private Deny Title' }],
      onGetTab: async (tabId) => {
        if (denyArmed && tabId === 61 && !denyTriggered) {
          denyTriggered = true;
          envDeny.localStore.browserReaderSettings = {
            autoAllowDomains: [],
            denyDomains: ['deny-reuse.example'],
            maxAiTabs: 3,
          };
        }
      },
    });
    await envDeny.api.toggleShareForTab(61);
    denyArmed = true;
    await assert.rejects(
      () => envDeny.api.dispatchExtensionRpc('open_url', { url: 'https://deny-reuse.example/page', wait_ms: 500 }),
      (err) => err.code === 'DOMAIN_DENIED',
    );
  });

  it('serializes concurrent save_settings_delta calls from two options windows without losing denyDomains', async () => {
    const base = {
      autoAllowDomains: [],
      denyDomains: ['mail.google.com'],
      maxAiTabs: 3,
      bridgePortOverride: null,
      bridgeTokenOverride: '',
    };
    const env = createMockChromeEnvironment({
      initialSettings: base,
      storageWriteDelayMs: 25,
    });

    const [respA, respB] = await Promise.all([
      env.sendRuntimeMessage(
        {
          type: 'save_settings_delta',
          base,
          draft: { ...base, denyDomains: ['mail.google.com', 'deny-a.example'] },
          deltas: { addedAllow: [], removedAllow: [], addedDeny: ['deny-a.example'], removedDeny: [], resetDeny: false },
        },
        {},
      ),
      env.sendRuntimeMessage(
        {
          type: 'save_settings_delta',
          base,
          draft: { ...base, denyDomains: ['mail.google.com', 'deny-b.example'] },
          deltas: { addedAllow: [], removedAllow: [], addedDeny: ['deny-b.example'], removedDeny: [], resetDeny: false },
        },
        {},
      ),
    ]);

    assert.equal(respA.ok, true);
    assert.equal(respB.ok, true);
    const saved = await env.api.readSettings();
    assert.ok(saved.denyDomains.includes('deny-a.example'));
    assert.ok(saved.denyDomains.includes('deny-b.example'));
  });

  it('brings minimized browser window to foreground on awaiting_user_consent and needs_human_verification', async () => {
    const env = createMockChromeEnvironment({
      initialWindows: [{ id: 5, state: 'minimized', focused: false }],
      onCreateTab: async ({ url, active, allocateId }) => ({
        id: allocateId(),
        windowId: 5,
        url,
        title: 'Consent Site',
        status: 'complete',
        active,
      }),
      onExecuteScript: async () => ({ isChallenge: false }),
    });

    const consentResp = await env.api.dispatchExtensionRpc('open_url', {
      url: 'https://front-consent.example/',
      wait_ms: 500,
    });
    assert.equal(consentResp.status, 'awaiting_user_consent');
    assert.ok(env.tabUpdateCalls.some((c) => c.tabId === consentResp.tabId && c.patch.active === true));
    assert.ok(
      env.windowUpdateCalls.some(
        (c) => c.windowId === 5 && c.patch.state === 'normal' && c.patch.focused === true && c.patch.drawAttention === true,
      ),
    );

    const envCf = createMockChromeEnvironment({
      initialWindows: [{ id: 6, state: 'minimized', focused: false }],
      onCreateTab: async ({ url, active, allocateId }) => ({
        id: allocateId(),
        windowId: 6,
        url,
        title: 'Just a moment...',
        status: 'complete',
        active,
      }),
      onExecuteScript: async () => ({ isChallenge: true, provider: 'cloudflare', reason: 'widget' }),
    });
    const cfResp = await envCf.api.dispatchExtensionRpc('open_url', {
      url: 'https://front-cf.example/',
      wait_ms: 500,
    });
    assert.equal(cfResp.status, 'needs_human_verification');
    assert.ok(
      envCf.windowUpdateCalls.some(
        (c) => c.windowId === 6 && c.patch.state === 'normal' && c.patch.focused === true && c.patch.drawAttention === true,
      ),
    );
  });

  it('auto-continues open_url after consent approval, handles deny/timeout/close, and re-checks denyDomains', async () => {
    const env = createMockChromeEnvironment({
      initialWindows: [{ id: 9, state: 'normal', focused: false }],
      onCreateTab: async ({ url, active, allocateId }) => ({
        id: allocateId(),
        windowId: 9,
        url,
        title: 'Approved Page Title',
        status: 'complete',
        active,
      }),
      onExecuteScript: async () => ({ isChallenge: false }),
    });

    // 1) 承認されると自動的に status: 'ready' + title が返る
    const pendingApprove = env.api.dispatchExtensionRpc('open_url', {
      url: 'https://auto-approve.example/article',
      wait_ms: 500,
      consent_wait_ms: 5000,
    });
    await new Promise((r) => setTimeout(r, 25));
    const call1 = env.consentBarCalls[0];
    await env.sendRuntimeMessage(
      {
        type: 'consent_decision',
        decision: 'allow_tab',
        nonce: call1.nonce,
        shownOrigin: 'https://auto-approve.example',
        shownUrl: 'https://auto-approve.example/article',
      },
      { tab: { id: call1.tabId }, frameId: 0, documentId: call1.documentId, url: 'https://auto-approve.example/article' },
    );
    const approved = await pendingApprove;
    assert.equal(approved.status, 'ready');
    assert.equal(approved.tabId, call1.tabId);
    assert.equal(approved.title, 'Approved Page Title');

    // 2) 拒否すると USER_DENIED を返す
    const pendingDeny = env.api.dispatchExtensionRpc('open_url', {
      url: 'https://auto-deny.example/page',
      wait_ms: 500,
      consent_wait_ms: 5000,
    });
    await new Promise((r) => setTimeout(r, 25));
    const call2 = env.consentBarCalls[1];
    await env.sendRuntimeMessage(
      {
        type: 'consent_decision',
        decision: 'deny',
        nonce: call2.nonce,
        shownOrigin: 'https://auto-deny.example',
        shownUrl: 'https://auto-deny.example/page',
      },
      { tab: { id: call2.tabId }, frameId: 0, documentId: call2.documentId, url: 'https://auto-deny.example/page' },
    );
    await assert.rejects(() => pendingDeny, (err) => err.code === 'USER_DENIED');

    // 3) タイムアウト時は awaiting_user_consent（title: ''）を返す
    const timedOut = await env.api.dispatchExtensionRpc('open_url', {
      url: 'https://auto-timeout.example/page',
      wait_ms: 500,
      consent_wait_ms: 60,
    });
    assert.equal(timedOut.status, 'awaiting_user_consent');
    assert.equal(timedOut.title, '');

    // 4) 待機中にタブが閉じられたら TAB_NOT_SHARED で終了する
    const envClose = createMockChromeEnvironment({
      onExecuteScript: async () => ({ isChallenge: false }),
    });
    const pendingClose = envClose.api.dispatchExtensionRpc('open_url', {
      url: 'https://auto-close.example/page',
      wait_ms: 500,
      consent_wait_ms: 5000,
    });
    await new Promise((r) => setTimeout(r, 25));
    envClose.emitTabRemoved(envClose.consentBarCalls[0].tabId);
    await assert.rejects(() => pendingClose, (err) => err.code === 'TAB_NOT_SHARED');

    // 5) 承認直後に denyDomains へ追加されていたら DOMAIN_DENIED で拒否する
    const envPolicy = createMockChromeEnvironment({
      onExecuteScript: async () => ({ isChallenge: false }),
    });
    const pendingPolicy = envPolicy.api.dispatchExtensionRpc('open_url', {
      url: 'https://auto-policy-deny.example/page',
      wait_ms: 500,
      consent_wait_ms: 5000,
    });
    await new Promise((r) => setTimeout(r, 25));
    const callP = envPolicy.consentBarCalls[0];
    envPolicy.localStore.browserReaderSettings = {
      autoAllowDomains: [],
      denyDomains: ['auto-policy-deny.example'],
      maxAiTabs: 3,
    };
    await envPolicy.sendRuntimeMessage(
      {
        type: 'consent_decision',
        decision: 'allow_tab',
        nonce: callP.nonce,
        shownOrigin: 'https://auto-policy-deny.example',
        shownUrl: 'https://auto-policy-deny.example/page',
      },
      { tab: { id: callP.tabId }, frameId: 0, documentId: callP.documentId, url: 'https://auto-policy-deny.example/page' },
    );
    await assert.rejects(() => pendingPolicy, (err) => err.code === 'DOMAIN_DENIED');
  });

  it('reuses an existing unshared user tab without marking it AI-owned and never closes it', async () => {
    let createdCount = 0;
    const env = createMockChromeEnvironment({
      initialWindows: [{ id: 7, state: 'minimized', focused: false }],
      initialTabs: [
        { id: 70, windowId: 7, url: 'https://hameln.example/novel/32.html', title: 'Hameln Ep 32', active: true },
        { id: 71, windowId: 7, url: 'https://hameln-deny.example/page', title: 'Hameln Deny', active: false },
      ],
      onCreateTab: async ({ url, active, allocateId }) => {
        createdCount += 1;
        return { id: allocateId(), windowId: 7, url, title: url, status: 'complete', active };
      },
      onExecuteScript: async () => ({ isChallenge: false }),
    });

    const pendingUserTab = env.api.dispatchExtensionRpc('open_url', {
      url: 'https://hameln.example/novel/32.html',
      wait_ms: 500,
      consent_wait_ms: 5000,
    });
    await new Promise((r) => setTimeout(r, 25));
    assert.equal(createdCount, 0);
    assert.ok(env.windowUpdateCalls.some((c) => c.windowId === 7 && c.patch.state === 'normal' && c.patch.focused === true));

    const call70 = env.consentBarCalls.find((c) => c.tabId === 70);
    assert.ok(call70);
    await env.sendRuntimeMessage(
      {
        type: 'consent_decision',
        decision: 'allow_tab',
        nonce: call70.nonce,
        shownOrigin: 'https://hameln.example',
        shownUrl: 'https://hameln.example/novel/32.html',
      },
      { tab: { id: 70 }, frameId: 0, documentId: call70.documentId, url: 'https://hameln.example/novel/32.html' },
    );

    const attached = await pendingUserTab;
    assert.equal(attached.status, 'ready');
    assert.equal(attached.tabId, 70);
    assert.equal(attached.openedBy, 'user');
    assert.equal(attached.reused, true);
    assert.equal((await env.api.readAiOpenedTabs())['70'], undefined);

    await assert.rejects(
      () => env.api.dispatchExtensionRpc('close_tab', { tabId: 70 }),
      (err) => err.code === 'CANNOT_CLOSE_USER_TAB',
    );
    assert.ok(env.tabs.has(70));

    // 既存ユーザータブで拒否した場合もタブ自体は閉じない
    const pendingUserDeny = env.api.dispatchExtensionRpc('open_url', {
      url: 'https://hameln-deny.example/page',
      wait_ms: 500,
      consent_wait_ms: 5000,
    });
    await new Promise((r) => setTimeout(r, 25));
    const call71 = env.consentBarCalls.find((c) => c.tabId === 71);
    assert.ok(call71);
    await env.sendRuntimeMessage(
      {
        type: 'consent_decision',
        decision: 'deny',
        nonce: call71.nonce,
        shownOrigin: 'https://hameln-deny.example',
        shownUrl: 'https://hameln-deny.example/page',
      },
      { tab: { id: 71 }, frameId: 0, documentId: call71.documentId, url: 'https://hameln-deny.example/page' },
    );
    await assert.rejects(() => pendingUserDeny, (err) => err.code === 'USER_DENIED');
    assert.ok(env.tabs.has(71));
    assert.deepEqual(env.removedTabs, []);
  });
});
