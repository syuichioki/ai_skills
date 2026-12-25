// JSON-RPC 2.0 準拠の Browser Reader MCP stdio サーバー

import path from 'node:path';
import readline from 'node:readline';
import { fileURLToPath } from 'node:url';
import { callBridgeRpc, checkBridgeHealth, ensureBridgeRunning } from './bridge-client.mjs';
import { getBaseDir } from './config-store.mjs';
import {
  ERROR_CODES,
  SERVER_INFO,
  TOOLS,
  negotiateProtocolVersion,
  validateToolArgs,
} from './protocol.mjs';

function makeResult(id, result) {
  return { jsonrpc: '2.0', id, result };
}

function makeError(id, code, message, data = undefined) {
  const error = { code, message };
  if (data !== undefined) error.data = data;
  return { jsonrpc: '2.0', id, error };
}

/**
 * テストしやすい形で MCP メッセージハンドラを生成する
 */
export function createMcpHandler({
  baseDir = getBaseDir(),
  callRpc = (method, params, options) => callBridgeRpc({ baseDir, method, params, signal: options?.signal }),
  getHealth = (options) => checkBridgeHealth({ baseDir, signal: options?.signal }),
} = {}) {
  const inFlight = new Map();

  async function handleRequest(message) {
    if (!message || typeof message !== 'object' || message.jsonrpc !== '2.0') {
      return makeError(message?.id ?? null, -32600, 'Invalid JSON-RPC request');
    }

    const { id, method, params } = message;
    // 通知（id 未指定）は応答を返さない
    const isNotification = id === undefined;

    if (method === 'notifications/cancelled') {
      const cancelId = params?.requestId;
      if (cancelId !== undefined && cancelId !== null) {
        const entry = inFlight.get(String(cancelId));
        if (entry) {
          entry.cancelled = true;
          entry.controller.abort(new Error('Request cancelled'));
        }
      }
      return null;
    }

    if (method === 'notifications/initialized') {
      return null;
    }

    if (isNotification) {
      return null;
    }

    if (method === 'initialize') {
      return makeResult(id, {
        protocolVersion: negotiateProtocolVersion(params?.protocolVersion),
        capabilities: {
          tools: {},
        },
        serverInfo: SERVER_INFO,
      });
    }

    if (method === 'ping') {
      return makeResult(id, {});
    }

    if (method === 'tools/list') {
      return makeResult(id, { tools: TOOLS });
    }

    if (method === 'tools/call') {
      const toolName = params?.name;
      if (typeof toolName !== 'string' || toolName.trim() === '') {
        return makeError(id, -32602, 'tools/call requires a non-empty tool name');
      }

      const key = String(id);
      const flight = { controller: new AbortController(), cancelled: false };
      inFlight.set(key, flight);

      try {
        const validatedArgs = validateToolArgs(toolName, params?.arguments);
        let data;
        if (toolName === 'browser_status') {
          try {
            data = await callRpc(toolName, validatedArgs, { signal: flight.controller.signal });
          } catch (err) {
            if (flight.cancelled || flight.controller.signal.aborted) {
              return null;
            }
            const health = await getHealth({ signal: flight.controller.signal });
            if (flight.cancelled || flight.controller.signal.aborted) {
              return null;
            }
            data = {
              bridgeRunning: Boolean(health),
              extensionConnected: Boolean(health?.extensionConnected),
              errorCode: err?.code ?? ERROR_CODES.EXTENSION_NOT_CONNECTED,
              message: err?.message ?? String(err),
            };
          }
        } else {
          data = await callRpc(toolName, validatedArgs, { signal: flight.controller.signal });
        }

        if (flight.cancelled || flight.controller.signal.aborted) {
          return null;
        }

        return makeResult(id, {
          content: [
            {
              type: 'text',
              text: JSON.stringify(data, null, 2),
            },
          ],
          isError: false,
        });
      } catch (err) {
        if (flight.cancelled || flight.controller.signal.aborted) {
          return null;
        }
        const errorPayload = {
          error: true,
          errorCode: err?.code ?? ERROR_CODES.INTERNAL_ERROR,
          message: err?.message ?? String(err),
        };
        if (err?.details !== undefined) {
          errorPayload.details = err.details;
        }
        return makeResult(id, {
          content: [
            {
              type: 'text',
              text: JSON.stringify(errorPayload, null, 2),
            },
          ],
          isError: true,
        });
      } finally {
        if (inFlight.get(key) === flight) {
          inFlight.delete(key);
        }
      }
    }

    return makeError(id, -32601, `Method not found: ${method}`);
  }

  return { handleRequest };
}

export function startStdioServer() {
  const baseDir = getBaseDir();
  const handler = createMcpHandler({ baseDir });

  // 起動直後にバックグラウンドでブリッジを立ち上げ、拡張機能の即接続を促す（失敗しても initialize は止めない）
  void ensureBridgeRunning({ baseDir }).catch((err) => {
    process.stderr.write(`[browser-reader-mcp] bridge auto-start deferred: ${err?.message ?? err}\n`);
  });

  const rl = readline.createInterface({
    input: process.stdin,
    crlfDelay: Infinity,
  });

  // 出力順序を保証しつつ並列で安全に応答する
  let writeChain = Promise.resolve();
  function writeMessage(obj) {
    if (obj === null || obj === undefined) return;
    writeChain = writeChain.then(() => {
      process.stdout.write(`${JSON.stringify(obj)}\n`);
    });
  }

  rl.on('line', (line) => {
    const trimmed = line.trim();
    if (!trimmed) return;
    let parsed;
    try {
      parsed = JSON.parse(trimmed);
    } catch {
      writeMessage(makeError(null, -32700, 'Parse error'));
      return;
    }

    void handler.handleRequest(parsed).then(writeMessage).catch((err) => {
      writeMessage(makeError(parsed?.id ?? null, -32603, err?.message ?? String(err)));
    });
  });

  rl.on('close', () => {
    void writeChain.then(() => process.exit(0));
  });
}

const isMain = process.argv[1] && path.resolve(process.argv[1]) === path.resolve(fileURLToPath(import.meta.url));
if (isMain) {
  startStdioServer();
}
