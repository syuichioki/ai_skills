// MCP stdio アダプタからローカルブリッジへ接続・自動起動するクライアント

import { spawn } from 'node:child_process';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { ensureBridgeConfig, getBaseDir, readBridgeConfig } from './config-store.mjs';
import { DEFAULT_RPC_TIMEOUT_MS, ERROR_CODES, createProtocolError } from './protocol.mjs';

const THIS_DIR = path.dirname(fileURLToPath(import.meta.url));
const BRIDGE_SCRIPT_PATH = path.join(THIS_DIR, 'bridge-server.mjs');

function createRequestSignal(timeoutMs, externalSignal) {
  const timeoutSignal = AbortSignal.timeout(timeoutMs);
  if (!externalSignal) return timeoutSignal;
  if (typeof AbortSignal.any === 'function') {
    return AbortSignal.any([timeoutSignal, externalSignal]);
  }
  const controller = new AbortController();
  const forward = (src) => {
    if (!controller.signal.aborted) {
      controller.abort(src.reason);
    }
  };
  timeoutSignal.addEventListener('abort', () => forward(timeoutSignal), { once: true });
  externalSignal.addEventListener('abort', () => forward(externalSignal), { once: true });
  if (externalSignal.aborted) forward(externalSignal);
  return controller.signal;
}

/**
 * /health を照会して稼働確認する
 */
export async function checkBridgeHealth({ baseDir, timeoutMs = 1200, signal } = {}) {
  const config = readBridgeConfig({ baseDir });
  if (!config || signal?.aborted) return null;
  try {
    const resp = await fetch(`http://127.0.0.1:${config.port}/health`, {
      headers: { 'X-Bridge-Token': config.token },
      signal: createRequestSignal(timeoutMs, signal),
    });
    if (!resp.ok) return null;
    const data = await resp.json();
    return data && data.ok ? data : null;
  } catch {
    return null;
  }
}

/**
 * ブリッジが未起動であればデタッチ起動し、応答可能になるまで待機する
 */
export async function ensureBridgeRunning({ baseDir, startTimeoutMs = 4000, signal } = {}) {
  if (signal?.aborted) {
    throw createProtocolError(ERROR_CODES.INTERNAL_ERROR, 'リクエストがキャンセルされました。');
  }
  const resolvedBaseDir = getBaseDir(baseDir);
  const config = ensureBridgeConfig({ baseDir: resolvedBaseDir });

  const alive = await checkBridgeHealth({ baseDir: resolvedBaseDir, signal });
  if (alive) return alive;
  if (signal?.aborted) {
    throw createProtocolError(ERROR_CODES.INTERNAL_ERROR, 'リクエストがキャンセルされました。');
  }

  const child = spawn(process.execPath, [BRIDGE_SCRIPT_PATH], {
    detached: true,
    windowsHide: true,
    stdio: 'ignore',
    env: {
      ...process.env,
      AI_SKILLS_BROWSER_READER_DIR: resolvedBaseDir,
    },
  });
  child.unref();

  const deadline = Date.now() + startTimeoutMs;
  while (Date.now() < deadline) {
    if (signal?.aborted) {
      throw createProtocolError(ERROR_CODES.INTERNAL_ERROR, 'リクエストがキャンセルされました。');
    }
    await new Promise((r) => setTimeout(r, 120));
    const health = await checkBridgeHealth({ baseDir: resolvedBaseDir, timeoutMs: 800, signal });
    if (health) return health;
  }

  throw createProtocolError(
    ERROR_CODES.INTERNAL_ERROR,
    `ローカルブリッジ (127.0.0.1:${config.port}) を起動できませんでした。Node.js の実行環境またはポート占有を確認してください。`,
  );
}

/**
 * ブリッジへ RPC を送信する
 */
export async function callBridgeRpc({
  baseDir,
  method,
  params = {},
  timeoutMs = DEFAULT_RPC_TIMEOUT_MS + 12000,
  signal,
}) {
  if (signal?.aborted) {
    throw createProtocolError(ERROR_CODES.INTERNAL_ERROR, 'リクエストがキャンセルされました。');
  }
  const resolvedBaseDir = getBaseDir(baseDir);
  if (method === 'browser_status') {
    // 状態照会は設定ファイルを新規作成しない（アンインストール後の再生成を防止）
    const existingConfig = readBridgeConfig({ baseDir: resolvedBaseDir });
    if (!existingConfig) {
      return {
        bridgeRunning: false,
        extensionConnected: false,
        configPresent: false,
        message: 'Browser Reader の実行時設定が見つかりません（未導入またはアンインストール済み）。',
      };
    }
  }
  const config = ensureBridgeConfig({ baseDir: resolvedBaseDir });
  await ensureBridgeRunning({ baseDir: resolvedBaseDir, signal });
  if (signal?.aborted) {
    throw createProtocolError(ERROR_CODES.INTERNAL_ERROR, 'リクエストがキャンセルされました。');
  }

  const effectiveTimeoutMs =
    method === 'browser_open_url'
      ? Math.max(
          timeoutMs,
          (typeof params?.wait_ms === 'number' ? params.wait_ms : 6000) +
            (typeof params?.consent_wait_ms === 'number' ? Math.max(0, params.consent_wait_ms) : 30000) +
            15000,
        )
      : timeoutMs;

  let resp;
  try {
    resp = await fetch(`http://127.0.0.1:${config.port}/rpc`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'X-Bridge-Token': config.token,
      },
      body: JSON.stringify({ method, params }),
      signal: createRequestSignal(effectiveTimeoutMs, signal),
    });
  } catch (err) {
    throw createProtocolError(
      ERROR_CODES.INTERNAL_ERROR,
      `ローカルブリッジとの通信に失敗しました: ${err?.message ?? err}`,
    );
  }

  let payload;
  try {
    payload = await resp.json();
  } catch {
    throw createProtocolError(ERROR_CODES.INTERNAL_ERROR, `ローカルブリッジから不正な応答を受信しました (HTTP ${resp.status})。`);
  }

  if (!resp.ok || !payload?.ok) {
    throw createProtocolError(
      payload?.errorCode ?? ERROR_CODES.INTERNAL_ERROR,
      payload?.message ?? `RPC が失敗しました (HTTP ${resp.status})。`,
      payload?.details,
    );
  }
  return payload.data;
}

/**
 * 稼働中のローカルブリッジへ安全停止を要求する
 */
export async function requestBridgeShutdown({ baseDir, timeoutMs = 2000 } = {}) {
  const resolvedBaseDir = getBaseDir(baseDir);
  const config = readBridgeConfig({ baseDir: resolvedBaseDir });
  if (!config) return false;
  try {
    const resp = await fetch(`http://127.0.0.1:${config.port}/shutdown`, {
      method: 'POST',
      headers: { 'X-Bridge-Token': config.token },
      signal: AbortSignal.timeout(timeoutMs),
    });
    return resp.ok;
  } catch {
    return false;
  }
}
