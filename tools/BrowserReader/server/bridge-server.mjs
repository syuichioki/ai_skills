// 127.0.0.1 HTTP + WebSocket ローカルブリッジサーバー

import crypto from 'node:crypto';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  clearBridgeState,
  ensureBridgeConfig,
  getBaseDir,
  writeBridgeState,
} from './config-store.mjs';
import {
  DEFAULT_RPC_TIMEOUT_MS,
  ERROR_CODES,
  createProtocolError,
  normalizeUrlForMatch,
} from './protocol.mjs';
import { attachWebSocketServer, safeTokenEqual } from './ws-server.mjs';

const MAX_HTTP_BODY_BYTES = 4 * 1024 * 1024;

function readJsonBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let total = 0;
    req.on('data', (chunk) => {
      total += chunk.length;
      if (total > MAX_HTTP_BODY_BYTES) {
        reject(createProtocolError(ERROR_CODES.INVALID_PARAMS, 'リクエストボディが大きすぎます。'));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => {
      const text = Buffer.concat(chunks).toString('utf8');
      if (!text.trim()) {
        resolve({});
        return;
      }
      try {
        resolve(JSON.parse(text));
      } catch {
        reject(createProtocolError(ERROR_CODES.INVALID_PARAMS, 'JSON の解析に失敗しました。'));
      }
    });
    req.on('error', reject);
  });
}

function sendJson(res, statusCode, payload) {
  const body = JSON.stringify(payload);
  res.writeHead(statusCode, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(body, 'utf8'),
    'Cache-Control': 'no-store',
  });
  res.end(body);
}

/**
 * "<clientId>:<numericTabId>" を分解する
 */
function parseScopedTabId(scopedTabId) {
  if (typeof scopedTabId !== 'string' || !scopedTabId.includes(':')) {
    return null;
  }
  const idx = scopedTabId.indexOf(':');
  const clientId = scopedTabId.slice(0, idx);
  const rawTabId = scopedTabId.slice(idx + 1);
  if (!clientId || !/^\d+$/.test(rawTabId)) {
    return null;
  }
  return { clientId, tabId: Number(rawTabId) };
}

/**
 * ブリッジサーバーインスタンスを生成する（テストでは port: 0 で利用可能）
 */
export function createBridgeServer({
  baseDir,
  port,
  token,
  allowEmptyOrigin = false,
  rpcTimeoutMs = DEFAULT_RPC_TIMEOUT_MS,
  onShutdown = undefined,
} = {}) {
  const resolvedBaseDir = getBaseDir(baseDir);
  const effectiveConfig =
    port !== undefined && token !== undefined
      ? { port, token }
      : ensureBridgeConfig({ baseDir: resolvedBaseDir, port });

  const clients = new Map();
  let closePromise = null;
  let shutdownTimer = null;
  let actualPort = effectiveConfig.port;

  function getOrderedClients() {
    // 最新の接続が先頭に来るよう逆順で返す
    return [...clients.values()].sort((a, b) => b.connectedSeq - a.connectedSeq);
  }

  function listBrowsers() {
    return getOrderedClients().map((c) => ({
      id: c.id,
      browserName: c.browserName,
      extensionVersion: c.extensionVersion,
      connectedAt: c.connectedAt,
    }));
  }

  function createAbortError() {
    const err = createProtocolError(ERROR_CODES.INTERNAL_ERROR, 'リクエストがキャンセルされました。');
    err.aborted = true;
    return err;
  }

  function sendClientRpc(client, method, params = {}, timeoutMs = rpcTimeoutMs, { signal } = {}) {
    return new Promise((resolve, reject) => {
      if (signal?.aborted) {
        reject(createAbortError());
        return;
      }
      if (client.ws.closed) {
        const err = createProtocolError(ERROR_CODES.EXTENSION_NOT_CONNECTED, 'ブラウザ拡張との接続が切断されています。');
        err.beforeSend = true;
        reject(err);
        return;
      }

      const id = crypto.randomUUID();
      let settled = false;
      let onAbort = null;

      const timer = setTimeout(() => {
        if (settled) return;
        settled = true;
        client.pending.delete(id);
        cleanup();
        reject(createProtocolError(ERROR_CODES.RPC_TIMEOUT, `ブラウザ拡張への応答がタイムアウトしました (${method})。`));
      }, timeoutMs);

      const cleanup = () => {
        clearTimeout(timer);
        if (signal && onAbort) {
          signal.removeEventListener('abort', onAbort);
          onAbort = null;
        }
      };

      if (signal) {
        onAbort = () => {
          if (settled) return;
          settled = true;
          client.pending.delete(id);
          cleanup();
          // 拡張側の承認待ちタイマー等も即座に解除できるようキャンセル通知を送る
          if (!client.ws.closed) {
            try {
              client.ws.sendText(JSON.stringify({ type: 'rpc_cancel', id }));
            } catch {
              // 送信失敗時は無視してそのまま中断エラーを返す
            }
          }
          reject(createAbortError());
        };
        signal.addEventListener('abort', onAbort, { once: true });
      }

      client.pending.set(id, {
        resolve: (value) => {
          if (settled) return;
          settled = true;
          cleanup();
          resolve(value);
        },
        reject: (err) => {
          if (settled) return;
          settled = true;
          cleanup();
          reject(err);
        },
        cleanup,
      });
      const sent = client.ws.sendText(JSON.stringify({ type: 'rpc_request', id, method, params }));
      if (!sent) {
        settled = true;
        cleanup();
        client.pending.delete(id);
        const err = createProtocolError(ERROR_CODES.EXTENSION_NOT_CONNECTED, 'ブラウザ拡張へ送信できませんでした。');
        err.beforeSend = true;
        reject(err);
      }
    });
  }

  async function handleListTabs({ signal } = {}) {
    if (signal?.aborted) throw createAbortError();
    const ordered = getOrderedClients();
    if (ordered.length === 0) {
      throw createProtocolError(
        ERROR_CODES.EXTENSION_NOT_CONNECTED,
        'Chrome / Edge 拡張が未接続です。ブラウザで「AI Skills Browser Reader」拡張を有効化または再読み込みしてください。',
      );
    }

    const settled = await Promise.allSettled(
      ordered.map(async (client) => ({
        client,
        result: await sendClientRpc(client, 'list_tabs', {}, 4000, { signal }),
      })),
    );
    if (signal?.aborted) throw createAbortError();

    const tabs = [];
    const warnings = [];
    let firstError = null;
    let succeededCount = 0;

    for (let i = 0; i < settled.length; i += 1) {
      const outcome = settled[i];
      const client = ordered[i];
      if (outcome.status === 'fulfilled') {
        succeededCount += 1;
        const list = Array.isArray(outcome.value.result?.tabs) ? outcome.value.result.tabs : [];
        for (const tab of list) {
          tabs.push({
            ...tab,
            tab_id: `${client.id}:${tab.tabId}`,
            browser: client.browserName,
          });
        }
      } else {
        const err = outcome.reason;
        if (!firstError) firstError = err;
        warnings.push({
          clientId: client.id,
          browser: client.browserName,
          errorCode: err?.code ?? ERROR_CODES.INTERNAL_ERROR,
          message: err?.message ?? String(err),
        });
      }
    }

    if (succeededCount === 0 && firstError) {
      throw firstError;
    }

    return warnings.length > 0 ? { tabs, warnings } : { tabs };
  }

  async function handleStatus({ signal } = {}) {
    if (signal?.aborted) throw createAbortError();
    const browsers = listBrowsers();
    let sharedTabCount = 0;
    let awaitingTabCount = 0;
    let maxAiTabs = null;

    for (const client of getOrderedClients()) {
      if (signal?.aborted) throw createAbortError();
      try {
        const result = await sendClientRpc(client, 'list_tabs', {}, 3000, { signal });
        const tabs = Array.isArray(result?.tabs) ? result.tabs : [];
        for (const t of tabs) {
          if (t.state === 'shared') sharedTabCount += 1;
          else awaitingTabCount += 1;
        }
        if (typeof result?.maxAiTabs === 'number') {
          maxAiTabs = result.maxAiTabs;
        }
      } catch (err) {
        if (signal?.aborted || err?.aborted) throw err;
        // 個別クライアントのタイムアウトはステータス全体では致命扱いにしない
      }
    }

    return {
      bridgeRunning: true,
      pid: process.pid,
      port: actualPort,
      extensionConnected: browsers.length > 0,
      browsers,
      sharedTabCount,
      awaitingTabCount,
      maxAiTabs,
    };
  }

  async function handleOpenUrl(params, { signal } = {}) {
    if (signal?.aborted) throw createAbortError();
    const ordered = getOrderedClients();
    if (ordered.length === 0) {
      throw createProtocolError(
        ERROR_CODES.EXTENSION_NOT_CONNECTED,
        'Chrome / Edge 拡張が未接続です。ブラウザで「AI Skills Browser Reader」拡張を有効化または再読み込みしてください。',
      );
    }

    const targetMatchUrl = normalizeUrlForMatch(params?.url);
    const waitMs = typeof params?.wait_ms === 'number' ? params.wait_ms : 6000;
    const consentWaitMs = typeof params?.consent_wait_ms === 'number' ? Math.max(0, params.consent_wait_ms) : 0;
    const timeoutMs = Math.max(rpcTimeoutMs, waitMs + consentWaitMs + 8000);
    let healthyCandidates = ordered;
    let firstListError = null;

    // 既存共有タブ検索と疎通確認を並行実行し、健全な接続だけを試行候補に残す
    if (targetMatchUrl) {
      const searchResults = await Promise.allSettled(
        ordered.map(async (client) => ({
          client,
          existing: await sendClientRpc(client, 'list_tabs', {}, 4000, { signal }),
        })),
      );
      if (signal?.aborted) throw createAbortError();

      healthyCandidates = [];
      for (const outcome of searchResults) {
        if (outcome.status !== 'fulfilled') {
          if (!firstListError) firstListError = outcome.reason;
          continue;
        }
        const { client, existing } = outcome.value;
        healthyCandidates.push(client);
        const tabs = Array.isArray(existing?.tabs) ? existing.tabs : [];
        const matched = tabs.find(
          (t) =>
            (t.state === 'shared' ||
              t.state === 'awaiting_user_consent' ||
              t.state === 'needs_human_verification') &&
            normalizeUrlForMatch(t.url) === targetMatchUrl,
        );
        if (matched) {
          // 他ブラウザーの list_tabs 待機中に共有解除されていないか、再利用確定直前に対象ブラウザーへ再照会する
          let recheck;
          try {
            recheck = await sendClientRpc(client, 'list_tabs', {}, 2500, { signal });
          } catch (recheckErr) {
            if (signal?.aborted || recheckErr?.aborted) {
              throw recheckErr;
            }
            continue;
          }
          if (signal?.aborted) throw createAbortError();
          const recheckTabs = Array.isArray(recheck?.tabs) ? recheck.tabs : [];
          const fresh = recheckTabs.find(
            (t) =>
              t.tabId === matched.tabId &&
              (t.state === 'shared' ||
                t.state === 'awaiting_user_consent' ||
                t.state === 'needs_human_verification') &&
              normalizeUrlForMatch(t.url) === targetMatchUrl,
          );
          if (fresh) {
            // 確認待ちタブかつ承認待機指定がある場合は対象ブラウザへ転送して前面化・承認待機を行う
            if (fresh.state === 'awaiting_user_consent' && consentWaitMs > 0) {
              const awaited = await sendClientRpc(client, 'open_url', params, timeoutMs, { signal });
              if (awaited && typeof awaited.tabId === 'number') {
                return {
                  ...awaited,
                  tab_id: `${client.id}:${awaited.tabId}`,
                  browser: client.browserName,
                };
              }
              return awaited;
            }
            return {
              status: fresh.state === 'shared' ? 'ready' : fresh.state,
              reused: true,
              openedBy: fresh.openedBy,
              tab_id: `${client.id}:${fresh.tabId}`,
              browser: client.browserName,
              url: fresh.url,
              title: fresh.state === 'shared' ? (fresh.title ?? '') : '',
            };
          }
        }
      }

      if (healthyCandidates.length === 0) {
        throw firstListError ?? createProtocolError(
          ERROR_CODES.EXTENSION_NOT_CONNECTED,
          'Chrome / Edge 拡張へ接続できませんでした。',
        );
      }
    }

    // 共有済みタブに無い場合は健全な最新接続ブラウザから開く（送信後の成否不明時は別ブラウザで重複作成しない）
    let lastConnectionError = null;
    for (const candidate of healthyCandidates) {
      if (signal?.aborted) throw createAbortError();
      try {
        const result = await sendClientRpc(candidate, 'open_url', params, timeoutMs, { signal });
        if (result && typeof result.tabId === 'number') {
          return {
            ...result,
            tab_id: `${candidate.id}:${result.tabId}`,
            browser: candidate.browserName,
          };
        }
        return result;
      } catch (err) {
        if (signal?.aborted || err?.aborted) {
          throw err;
        }
        if (err?.beforeSend === true) {
          lastConnectionError = err;
          continue;
        }
        if (err?.code === ERROR_CODES.RPC_TIMEOUT || err?.code === ERROR_CODES.EXTENSION_NOT_CONNECTED) {
          // 送信後のタイムアウト／切断ではタブが作成済みの可能性があるため、同一ブラウザのみで照合する
          if (!candidate.ws.closed && targetMatchUrl) {
            try {
              const check = await sendClientRpc(candidate, 'list_tabs', {}, 2500, { signal });
              const tabs = Array.isArray(check?.tabs) ? check.tabs : [];
              const matched = tabs.find((t) => normalizeUrlForMatch(t.url) === targetMatchUrl);
              if (matched) {
                return {
                  status: matched.state === 'shared' ? 'ready' : matched.state,
                  reused: false,
                  tab_id: `${candidate.id}:${matched.tabId}`,
                  browser: candidate.browserName,
                  url: matched.url,
                  title: matched.state === 'shared' ? (matched.title ?? '') : '',
                };
              }
            } catch (reconcileErr) {
              if (signal?.aborted || reconcileErr?.aborted) {
                throw reconcileErr;
              }
            }
          }
          throw err;
        }
        throw err;
      }
    }
    throw lastConnectionError ?? createProtocolError(
      ERROR_CODES.EXTENSION_NOT_CONNECTED,
      'Chrome / Edge 拡張へ接続できませんでした。',
    );
  }

  async function handleScopedTabRpc(extMethod, params, { signal } = {}) {
    if (signal?.aborted) throw createAbortError();
    const parsed = parseScopedTabId(params?.tab_id);
    if (!parsed) {
      throw createProtocolError(ERROR_CODES.INVALID_PARAMS, `無効な tab_id 形式です: ${params?.tab_id}`);
    }
    const client = clients.get(parsed.clientId);
    if (!client) {
      throw createProtocolError(
        ERROR_CODES.TAB_NOT_FOUND,
        `指定された tab_id に対応するブラウザ接続が見つかりません: ${params.tab_id}`,
      );
    }
    const forwarded = { ...params, tabId: parsed.tabId };
    delete forwarded.tab_id;
    const result = await sendClientRpc(client, extMethod, forwarded, rpcTimeoutMs, { signal });
    if (result && typeof result.tabId === 'number') {
      return {
        ...result,
        tab_id: `${client.id}:${result.tabId}`,
      };
    }
    return result;
  }

  async function dispatchRpc(method, params = {}, options = {}) {
    switch (method) {
      case 'browser_status':
        return handleStatus(options);
      case 'browser_list_tabs':
        return handleListTabs(options);
      case 'browser_open_url':
        return handleOpenUrl(params, options);
      case 'browser_inspect_dom':
        return handleScopedTabRpc('inspect_dom', params, options);
      case 'browser_query_elements':
        return handleScopedTabRpc('query_elements', params, options);
      case 'browser_get_text':
        return handleScopedTabRpc('get_text', params, options);
      case 'browser_close_tab':
        return handleScopedTabRpc('close_tab', params, options);
      default:
        throw createProtocolError(ERROR_CODES.INVALID_PARAMS, `未対応の RPC メソッドです: ${method}`);
    }
  }

  const httpServer = http.createServer(async (req, res) => {
    let url;
    try {
      url = new URL(req.url ?? '/', 'http://127.0.0.1');
    } catch {
      sendJson(res, 400, { ok: false, errorCode: ERROR_CODES.INVALID_PARAMS, message: 'Invalid URL' });
      return;
    }

    const tokenHeader = String(req.headers['x-bridge-token'] ?? '');
    if (!safeTokenEqual(effectiveConfig.token, tokenHeader)) {
      sendJson(res, 401, { ok: false, errorCode: ERROR_CODES.UNAUTHORIZED, message: 'Invalid bridge token' });
      return;
    }

    if (req.method === 'GET' && url.pathname === '/health') {
      sendJson(res, 200, {
        ok: true,
        pid: process.pid,
        port: actualPort,
        extensionConnected: clients.size > 0,
        browsers: listBrowsers(),
      });
      return;
    }

    if (req.method === 'POST' && url.pathname === '/rpc') {
      const abortController = new AbortController();
      const onDisconnect = () => {
        if (!res.writableEnded && !abortController.signal.aborted) {
          abortController.abort();
        }
      };
      req.on('aborted', onDisconnect);
      res.on('close', onDisconnect);
      try {
        const body = await readJsonBody(req);
        if (abortController.signal.aborted || res.writableEnded || res.destroyed) return;
        const method = typeof body?.method === 'string' ? body.method : '';
        const params = body?.params && typeof body.params === 'object' ? body.params : {};
        const data = await dispatchRpc(method, params, { signal: abortController.signal });
        if (abortController.signal.aborted || res.writableEnded || res.destroyed) return;
        sendJson(res, 200, { ok: true, data });
      } catch (err) {
        if (abortController.signal.aborted || err?.aborted || res.writableEnded || res.destroyed) return;
        const code = err?.code ?? ERROR_CODES.INTERNAL_ERROR;
        const status =
          code === ERROR_CODES.EXTENSION_NOT_CONNECTED
            ? 503
            : code === ERROR_CODES.INVALID_PARAMS || code === ERROR_CODES.INVALID_URL_SCHEME
              ? 400
              : code === ERROR_CODES.TAB_NOT_FOUND
                ? 404
                : 500;
        sendJson(res, status, {
          ok: false,
          errorCode: code,
          message: err?.message ?? String(err),
          details: err?.details,
        });
      } finally {
        req.off('aborted', onDisconnect);
        res.off('close', onDisconnect);
      }
      return;
    }

    if (req.method === 'POST' && url.pathname === '/shutdown') {
      sendJson(res, 200, { ok: true });
      if (!shutdownTimer) {
        shutdownTimer = setTimeout(() => {
          shutdownTimer = null;
          void close().then(() => {
            if (typeof onShutdown === 'function') onShutdown();
          });
        }, 20);
        if (typeof shutdownTimer.unref === 'function') shutdownTimer.unref();
      }
      return;
    }

    sendJson(res, 404, { ok: false, errorCode: ERROR_CODES.INVALID_PARAMS, message: 'Not Found' });
  });

  let seq = 0;
  function rejectPendingRpcs(client, message = 'ブラウザ拡張との接続が切断されました。') {
    for (const [, entry] of client.pending) {
      entry.cleanup();
      entry.reject(createProtocolError(ERROR_CODES.EXTENSION_NOT_CONNECTED, message));
    }
    client.pending.clear();
  }

  const wss = attachWebSocketServer(httpServer, {
    path: '/ws',
    allowEmptyOrigin,
    verifyClient(_req, url) {
      // 接続エラーログへのトークン露出を防ぐためクエリ文字列でのトークン受け渡しを禁止する
      if (url.searchParams.has('token')) {
        return { ok: false, status: 400, message: 'Do not pass bridge token in query string' };
      }
      return { ok: true };
    },
    onConnection(ws) {
      seq += 1;
      const tempId = `tmp-${crypto.randomBytes(6).toString('hex')}`;
      const client = {
        id: tempId,
        authenticated: false,
        browserName: 'Chrome/Edge',
        extensionVersion: 'unknown',
        ws,
        connectedAt: new Date().toISOString(),
        connectedSeq: seq,
        pending: new Map(),
      };

      let authTimer = setTimeout(() => {
        if (!client.authenticated) {
          ws.close(4001, 'Auth timeout');
        }
      }, 5000);
      if (typeof authTimer.unref === 'function') authTimer.unref();

      ws.on('error', () => {
        // 個別ソケットエラーでブリッジプロセス全体を落とさない
      });

      ws.on('message', (raw) => {
        let msg;
        try {
          msg = JSON.parse(raw);
        } catch {
          return;
        }
        if (!msg || typeof msg !== 'object') return;

        if (!client.authenticated && msg.type !== 'hello') {
          ws.close(4001, 'Authentication required');
          return;
        }

        if (msg.type === 'hello') {
          if (!client.authenticated) {
            const providedToken = typeof msg.token === 'string' ? msg.token : '';
            if (!safeTokenEqual(effectiveConfig.token, providedToken)) {
              ws.sendText(
                JSON.stringify({
                  type: 'auth_error',
                  code: ERROR_CODES.UNAUTHORIZED,
                  message: 'Invalid bridge token',
                }),
              );
              ws.close(4001, 'Unauthorized');
              return;
            }
            if (authTimer) {
              clearTimeout(authTimer);
              authTimer = null;
            }
            client.authenticated = true;
          }

          if (typeof msg.browserName === 'string' && msg.browserName.trim()) {
            client.browserName = msg.browserName.trim();
          }
          if (typeof msg.extensionVersion === 'string' && msg.extensionVersion.trim()) {
            client.extensionVersion = msg.extensionVersion.trim();
          }
          // 拡張機能の永続 instanceId をキーへ昇格させ、再接続後も tab_id を維持する
          if (typeof msg.instanceId === 'string') {
            const candidateId = msg.instanceId.trim();
            if (/^[A-Za-z0-9_-]{6,64}$/.test(candidateId) && candidateId !== client.id) {
              const previous = clients.get(candidateId);
              if (previous && previous !== client) {
                clients.delete(candidateId);
                rejectPendingRpcs(previous, '同じブラウザ拡張が再接続したため旧接続を終了しました。');
                previous.ws.close(1000, 'Replaced by reconnect');
              }
              if (clients.get(client.id) === client) {
                clients.delete(client.id);
              }
              client.id = candidateId;
            }
          }
          clients.set(client.id, client);
          ws.sendText(JSON.stringify({ type: 'hello_ack', clientId: client.id }));
          return;
        }

        if (msg.type === 'ping') {
          ws.sendText(JSON.stringify({ type: 'pong', ts: Date.now() }));
          return;
        }

        if (msg.type === 'rpc_response' && typeof msg.id === 'string') {
          const entry = client.pending.get(msg.id);
          if (!entry) return;
          client.pending.delete(msg.id);
          if (msg.ok) {
            entry.resolve(msg.result);
          } else {
            entry.reject(
              createProtocolError(
                msg.error?.code ?? ERROR_CODES.INTERNAL_ERROR,
                msg.error?.message ?? 'Browser extension error',
                msg.error?.details,
              ),
            );
          }
        }
      });

      ws.on('close', () => {
        if (authTimer) {
          clearTimeout(authTimer);
          authTimer = null;
        }
        if (clients.get(client.id) === client) {
          clients.delete(client.id);
        }
        rejectPendingRpcs(client);
      });
    },
  });

  function start() {
    return new Promise((resolve, reject) => {
      httpServer.once('error', reject);
      httpServer.listen(effectiveConfig.port, '127.0.0.1', () => {
        httpServer.off('error', reject);
        const addr = httpServer.address();
        actualPort = typeof addr === 'object' && addr ? addr.port : effectiveConfig.port;
        writeBridgeState({
          baseDir: resolvedBaseDir,
          pid: process.pid,
          port: actualPort,
          scriptPath: fileURLToPath(import.meta.url),
        });
        resolve({ port: actualPort, token: effectiveConfig.token });
      });
    });
  }

  function close() {
    if (closePromise) return closePromise;
    if (shutdownTimer) {
      clearTimeout(shutdownTimer);
      shutdownTimer = null;
    }
    wss.closeAll(1001, 'Bridge shutting down');
    wss.detach();
    clearBridgeState({ baseDir: resolvedBaseDir });
    if (!httpServer.listening) {
      closePromise = Promise.resolve();
      return closePromise;
    }
    closePromise = new Promise((resolve) => {
      let settled = false;
      const guard = setTimeout(() => {
        if (settled) return;
        settled = true;
        resolve();
      }, 500);
      const done = () => {
        if (settled) return;
        settled = true;
        clearTimeout(guard);
        resolve();
      };
      httpServer.close(done);
      if (typeof httpServer.closeIdleConnections === 'function') {
        httpServer.closeIdleConnections();
      }
      if (typeof httpServer.closeAllConnections === 'function') {
        httpServer.closeAllConnections();
      }
    });
    return closePromise;
  }

  return {
    start,
    close,
    get port() {
      return actualPort;
    },
    get token() {
      return effectiveConfig.token;
    },
    clients,
  };
}

// 直接実行された場合のみ常駐ブリッジとして起動する
const isMain = process.argv[1] && path.resolve(process.argv[1]) === path.resolve(fileURLToPath(import.meta.url));
if (isMain) {
  const baseDir = getBaseDir();
  const config = ensureBridgeConfig({ baseDir });
  const server = createBridgeServer({
    baseDir,
    port: config.port,
    token: config.token,
    onShutdown: () => process.exit(0),
  });

  server.start().catch(async (err) => {
    if (err && err.code === 'EADDRINUSE') {
      // 同時起動競合時は既存ブリッジが健全に応答しているか確認し、問題なければ静かに終了する
      try {
        const resp = await fetch(`http://127.0.0.1:${config.port}/health`, {
          headers: { 'X-Bridge-Token': config.token },
          signal: AbortSignal.timeout(1500),
        });
        if (resp.ok) {
          process.exit(0);
        }
      } catch {
        // 異常なポート占有として下にフォールスルー
      }
    }
    process.stderr.write(`[browser-reader-bridge] Failed to start: ${err?.message ?? err}\n`);
    process.exit(1);
  });

  const handleExitSignal = () => {
    void server.close().then(() => process.exit(0));
  };
  process.on('SIGINT', handleExitSignal);
  process.on('SIGTERM', handleExitSignal);
}
