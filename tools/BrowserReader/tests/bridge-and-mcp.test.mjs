import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { describe, it } from 'node:test';
import { fileURLToPath } from 'node:url';
import { ensureBridgeConfig } from '../server/config-store.mjs';
import { createBridgeServer } from '../server/bridge-server.mjs';
import { callBridgeRpc, checkBridgeHealth } from '../server/bridge-client.mjs';
import { createMcpHandler } from '../server/mcp-stdio.mjs';
import { validateToolArgs } from '../server/protocol.mjs';

const THIS_DIR = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(THIS_DIR, '..', '..', '..');
const SERVER_DIR = path.resolve(THIS_DIR, '..', 'server');
const MCP_SCRIPT = path.resolve(SERVER_DIR, 'mcp-stdio.mjs');

function makeMaskedTextFrame(text) {
  const payload = Buffer.from(text, 'utf8');
  const len = payload.length;
  const mask = crypto.randomBytes(4);
  let header;
  if (len < 126) {
    header = Buffer.alloc(2);
    header[0] = 0x81;
    header[1] = 0x80 | len;
  } else if (len < 65536) {
    header = Buffer.alloc(4);
    header[0] = 0x81;
    header[1] = 0x80 | 126;
    header.writeUInt16BE(len, 2);
  } else {
    header = Buffer.alloc(10);
    header[0] = 0x81;
    header[1] = 0x80 | 127;
    header.writeBigUInt64BE(BigInt(len), 2);
  }
  const masked = Buffer.allocUnsafe(len);
  for (let i = 0; i < len; i++) masked[i] = payload[i] ^ mask[i & 3];
  return Buffer.concat([header, mask, masked]);
}

function parseServerFrame(buffer) {
  if (buffer.length < 2) return null;
  const opcode = buffer[0] & 0x0f;
  let len = buffer[1] & 0x7f;
  let offset = 2;
  if (len === 126) {
    if (buffer.length < 4) return null;
    len = buffer.readUInt16BE(2);
    offset = 4;
  } else if (len === 127) {
    if (buffer.length < 10) return null;
    len = Number(buffer.readBigUInt64BE(2));
    offset = 10;
  }
  if (buffer.length < offset + len) return null;
  return { opcode, payload: buffer.subarray(offset, offset + len), rest: buffer.subarray(offset + len) };
}

function connectMockExtension({ port, token, instanceId, browserName = 'Chrome', onRpc, onMessage = undefined }) {
  return new Promise((resolve, reject) => {
    const key = crypto.randomBytes(16).toString('base64');
    const socket = net.connect(port, '127.0.0.1', () => {
      socket.write(
        'GET /ws HTTP/1.1\r\n' +
          `Host: 127.0.0.1:${port}\r\n` +
          'Upgrade: websocket\r\n' +
          'Connection: Upgrade\r\n' +
          'Origin: chrome-extension://mock-ext-id\r\n' +
          `Sec-WebSocket-Key: ${key}\r\n` +
          'Sec-WebSocket-Version: 13\r\n\r\n',
      );
    });

    let headerDone = false;
    let settled = false;
    let buf = Buffer.alloc(0);
    socket.on('data', (chunk) => {
      buf = Buffer.concat([buf, chunk]);
      if (!headerDone) {
        const idx = buf.indexOf('\r\n\r\n');
        if (idx === -1) return;
        const header = buf.subarray(0, idx).toString('utf8');
        if (!header.startsWith('HTTP/1.1 101')) {
          settled = true;
          reject(new Error(`Unexpected upgrade response: ${header}`));
          return;
        }
        buf = buf.subarray(idx + 4);
        headerDone = true;
        const hello = { type: 'hello', token, browserName, extensionVersion: '0.1.0' };
        if (instanceId) hello.instanceId = instanceId;
        socket.write(makeMaskedTextFrame(JSON.stringify(hello)));
      }
      while (headerDone) {
        const parsed = parseServerFrame(buf);
        if (!parsed) break;
        buf = parsed.rest;
        if (parsed.opcode === 0x1) {
          const msg = JSON.parse(parsed.payload.toString('utf8'));
          if (msg.type === 'hello_ack' && !settled) {
            settled = true;
            resolve({
              clientId: msg.clientId,
              close: () => socket.destroy(),
            });
            continue;
          }
          if (msg.type === 'auth_error' && !settled) {
            settled = true;
            socket.destroy();
            reject(new Error(`AUTH_ERROR: ${msg.message}`));
            continue;
          }
          if (msg.type === 'rpc_cancel' && typeof onMessage === 'function') {
            onMessage(msg);
            continue;
          }
          if (msg.type === 'rpc_request') {
            Promise.resolve()
              .then(() => onRpc(msg.method, msg.params, socket))
              .then((result) => {
                if (result === '__NO_RESPONSE__' || socket.destroyed) return;
                socket.write(makeMaskedTextFrame(JSON.stringify({ type: 'rpc_response', id: msg.id, ok: true, result })));
              })
              .catch((err) => {
                if (socket.destroyed) return;
                socket.write(
                  makeMaskedTextFrame(
                    JSON.stringify({
                      type: 'rpc_response',
                      id: msg.id,
                      ok: false,
                      error: { code: err.code || 'INTERNAL_ERROR', message: err.message },
                    }),
                  ),
                );
              });
          }
        }
      }
    });
    socket.on('close', () => {
      if (!settled) {
        settled = true;
        reject(new Error('WebSocket closed before handshake/auth completed'));
      }
    });
    socket.on('error', (err) => {
      if (!settled) {
        settled = true;
        reject(err);
      }
    });
  });
}

function createMcpClient(baseDir) {
  const child = spawn(process.execPath, [MCP_SCRIPT], {
    stdio: ['pipe', 'pipe', 'pipe'],
    env: { ...process.env, AI_SKILLS_BROWSER_READER_DIR: baseDir },
  });

  let stdoutBuf = '';
  let exited = false;
  const pending = new Map();
  let nextId = 1;

  child.stderr.setEncoding('utf8');
  child.stderr.on('data', () => {});

  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (chunk) => {
    stdoutBuf += chunk;
    let idx;
    while ((idx = stdoutBuf.indexOf('\n')) !== -1) {
      const line = stdoutBuf.slice(0, idx).trim();
      stdoutBuf = stdoutBuf.slice(idx + 1);
      if (!line) continue;
      const msg = JSON.parse(line);
      if (msg.id !== undefined && pending.has(msg.id)) {
        const { resolve } = pending.get(msg.id);
        pending.delete(msg.id);
        resolve(msg);
      }
    }
  });

  child.once('exit', (code) => {
    exited = true;
    for (const [, { reject }] of pending) {
      reject(new Error(`MCP server exited prematurely with code ${code}`));
    }
    pending.clear();
  });

  return {
    send(method, params) {
      const id = nextId++;
      return new Promise((resolve, reject) => {
        if (exited) {
          reject(new Error(`Cannot send ${method}: MCP server already exited`));
          return;
        }
        pending.set(id, { resolve, reject });
        child.stdin.write(`${JSON.stringify({ jsonrpc: '2.0', id, method, params })}\n`);
      });
    },
    close() {
      if (exited || child.exitCode !== null) {
        return Promise.resolve();
      }
      child.stdin.end();
      return new Promise((resolve) => {
        child.once('exit', resolve);
      });
    },
  };
}

describe('Bridge server + MCP stdio integration', () => {
  it('handles full MCP lifecycle, all 7 tools, human verification, consent, limits, and shutdown', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'br-mcp-test-'));
    const config = ensureBridgeConfig({ baseDir: tmpDir, port: 0 });
    const bridge = createBridgeServer({ baseDir: tmpDir, port: 0, token: config.token });
    const started = await bridge.start();
    // mcp-stdio が参照する bridge-config.json を実バインドポートで更新
    fs.writeFileSync(
      path.join(tmpDir, 'runtime', 'bridge-config.json'),
      JSON.stringify({ port: started.port, token: started.token, createdAt: new Date().toISOString() }, null, 2),
      'utf8',
    );

    const mcp = createMcpClient(tmpDir);
    let mockExt = null;

    try {
      const init = await mcp.send('initialize', { protocolVersion: '2024-11-05', capabilities: {}, clientInfo: { name: 'test', version: '1.0' } });
      assert.equal(init.result.serverInfo.name, 'browser-reader');

      const toolsResp = await mcp.send('tools/list', {});
      const toolNames = toolsResp.result.tools.map((t) => t.name);
      assert.deepEqual(toolNames, [
        'browser_status',
        'browser_list_tabs',
        'browser_open_url',
        'browser_inspect_dom',
        'browser_query_elements',
        'browser_get_text',
        'browser_close_tab',
      ]);
      const openTool = toolsResp.result.tools.find((t) => t.name === 'browser_open_url');
      assert.match(openTool.description, /NEVER use for bulk crawling or exhaustive data collection/i);

      // 拡張未接続時のエラー応答
      const disconnected = await mcp.send('tools/call', { name: 'browser_list_tabs', arguments: {} });
      assert.equal(disconnected.result.isError, true);
      assert.match(disconnected.result.content[0].text, /EXTENSION_NOT_CONNECTED/);

      // 模擬拡張を接続
      const tabs = [
        { tabId: 10, url: 'https://shared.example/page', title: 'Shared Page', state: 'shared', openedBy: 'user' },
      ];
      let aiTabCounter = 100;
      const maxAiTabs = 3;

      mockExt = await connectMockExtension({
        port: started.port,
        token: started.token,
        onRpc(method, params) {
          if (method === 'list_tabs') {
            return { tabs, maxAiTabs };
          }
          if (method === 'open_url') {
            if (params.url.includes('cf.example')) {
              const t = { tabId: ++aiTabCounter, url: params.url, title: 'Just a moment...', state: 'needs_human_verification', openedBy: 'ai' };
              tabs.push(t);
              return { status: 'needs_human_verification', tabId: t.tabId, url: t.url, title: t.title };
            }
            if (params.url.includes('consent.example')) {
              const t = { tabId: ++aiTabCounter, url: params.url, title: 'New Site', state: 'awaiting_user_consent', openedBy: 'ai' };
              tabs.push(t);
              return { status: 'awaiting_user_consent', tabId: t.tabId, url: t.url, title: t.title };
            }
            const aiCount = tabs.filter((x) => x.openedBy === 'ai').length;
            if (aiCount >= maxAiTabs) {
              const err = new Error('limit reached');
              err.code = 'MAX_AI_TABS_REACHED';
              throw err;
            }
            const t = { tabId: ++aiTabCounter, url: params.url, title: 'Opened Page', state: 'shared', openedBy: 'ai' };
            tabs.push(t);
            return { status: 'ready', reused: false, tabId: t.tabId, url: t.url, title: t.title };
          }
          if (method === 'inspect_dom') {
            return { found: true, nodeCount: 2, tree: '<div id="main">\n  <p>Hello</p>' };
          }
          if (method === 'query_elements') {
            return { totalMatches: 1, returnedCount: 1, elements: [{ tag: 'a', text: '感想', attrs: { href: 'https://syosetu.org/?mode=review' } }] };
          }
          if (method === 'get_text') {
            return { format: params.format, totalChars: 11, offset: 0, returnedChars: 11, hasMore: false, content: '# Hello\n\nok' };
          }
          if (method === 'close_tab') {
            const idx = tabs.findIndex((x) => x.tabId === params.tabId);
            if (idx === -1) throw Object.assign(new Error('not found'), { code: 'TAB_NOT_FOUND' });
            if (tabs[idx].openedBy !== 'ai') throw Object.assign(new Error('user tab'), { code: 'CANNOT_CLOSE_USER_TAB' });
            tabs.splice(idx, 1);
            return { closed: true, tabId: params.tabId };
          }
          throw new Error(`Unknown method: ${method}`);
        },
      });

      const status = JSON.parse((await mcp.send('tools/call', { name: 'browser_status', arguments: {} })).result.content[0].text);
      assert.equal(status.extensionConnected, true);
      assert.equal(status.sharedTabCount, 1);

      // 共有済み URL の再利用
      const reused = JSON.parse(
        (await mcp.send('tools/call', { name: 'browser_open_url', arguments: { url: 'https://shared.example/page#section' } })).result.content[0].text,
      );
      assert.equal(reused.reused, true);
      assert.equal(reused.status, 'ready');

      // DOM / query / text
      const dom = JSON.parse((await mcp.send('tools/call', { name: 'browser_inspect_dom', arguments: { tab_id: reused.tab_id } })).result.content[0].text);
      assert.equal(dom.found, true);

      const queried = JSON.parse(
        (await mcp.send('tools/call', { name: 'browser_query_elements', arguments: { tab_id: reused.tab_id, selector: 'a', attrs: ['href'] } })).result.content[0].text,
      );
      assert.equal(queried.elements[0].attrs.href, 'https://syosetu.org/?mode=review');

      const textResp = JSON.parse((await mcp.send('tools/call', { name: 'browser_get_text', arguments: { tab_id: reused.tab_id } })).result.content[0].text);
      assert.equal(textResp.content, '# Hello\n\nok');

      // ユーザーが開いたタブは閉じられない
      const closeUser = await mcp.send('tools/call', { name: 'browser_close_tab', arguments: { tab_id: reused.tab_id } });
      assert.equal(closeUser.result.isError, true);
      assert.match(closeUser.result.content[0].text, /CANNOT_CLOSE_USER_TAB/);

      // Cloudflare 検知 / 初回同意待ち / AI タブ上限
      const cf = JSON.parse((await mcp.send('tools/call', { name: 'browser_open_url', arguments: { url: 'https://cf.example/' } })).result.content[0].text);
      assert.equal(cf.status, 'needs_human_verification');

      const consent = JSON.parse((await mcp.send('tools/call', { name: 'browser_open_url', arguments: { url: 'https://consent.example/' } })).result.content[0].text);
      assert.equal(consent.status, 'awaiting_user_consent');

      const third = JSON.parse((await mcp.send('tools/call', { name: 'browser_open_url', arguments: { url: 'https://ok.example/3' } })).result.content[0].text);
      assert.equal(third.status, 'ready');

      const fourth = await mcp.send('tools/call', { name: 'browser_open_url', arguments: { url: 'https://ok.example/4' } });
      assert.equal(fourth.result.isError, true);
      assert.match(fourth.result.content[0].text, /MAX_AI_TABS_REACHED/);

      // AI タブを閉じれば正常完了
      const closed = JSON.parse((await mcp.send('tools/call', { name: 'browser_close_tab', arguments: { tab_id: third.tab_id } })).result.content[0].text);
      assert.equal(closed.closed, true);

      // 不正スキームはプロトコル検証で拒否
      const badScheme = await mcp.send('tools/call', { name: 'browser_open_url', arguments: { url: 'chrome://extensions/' } });
      assert.equal(badScheme.result.isError, true);
      assert.match(badScheme.result.content[0].text, /INVALID_URL_SCHEME/);

      // /shutdown で正常停止
      const shutdownResp = await fetch(`http://127.0.0.1:${started.port}/shutdown`, {
        method: 'POST',
        headers: { 'X-Bridge-Token': started.token },
      });
      assert.equal(shutdownResp.status, 200);
      await shutdownResp.text();
    } finally {
      if (mockExt) mockExt.close();
      await mcp.close();
      await bridge.close();
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('starts stdio server and answers initialize using all 3 distributed MCP configs', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'br-dist-cfg-'));
    const copiedServerDir = path.join(tmpDir, 'server');
    fs.cpSync(SERVER_DIR, copiedServerDir, { recursive: true });
    const config = ensureBridgeConfig({ baseDir: tmpDir, port: 0 });
    const bridge = createBridgeServer({ baseDir: tmpDir, port: 0, token: config.token });
    const started = await bridge.start();
    fs.writeFileSync(
      path.join(tmpDir, 'runtime', 'bridge-config.json'),
      JSON.stringify({ port: started.port, token: started.token, createdAt: new Date().toISOString() }, null, 2),
      'utf8',
    );

    const codexToml = fs.readFileSync(path.join(REPO_ROOT, 'config', 'mcp', 'browser-reader.codex.toml'), 'utf8');
    const codexCmdMatch = codexToml.match(/^command\s*=\s*"([^"]+)"/m);
    const codexArgsMatch = codexToml.match(/^args\s*=\s*(\[.+\])$/m);
    assert.ok(codexCmdMatch && codexArgsMatch, 'codex toml command/args must parse');
    const cursorCfg = JSON.parse(fs.readFileSync(path.join(REPO_ROOT, 'config', 'mcp', 'browser-reader.cursor.mcp.json'), 'utf8'));
    const agCfg = JSON.parse(fs.readFileSync(path.join(REPO_ROOT, 'config', 'mcp', 'browser-reader.antigravity.mcp.json'), 'utf8'));

    const targets = [
      { name: 'codex', command: codexCmdMatch[1], args: JSON.parse(codexArgsMatch[1]) },
      { name: 'cursor', command: cursorCfg.mcpServers['browser-reader'].command, args: cursorCfg.mcpServers['browser-reader'].args },
      { name: 'antigravity', command: agCfg.mcpServers['browser-reader'].command, args: agCfg.mcpServers['browser-reader'].args },
    ];

    try {
      for (const target of targets) {
        const resp = await new Promise((resolve, reject) => {
          const child = spawn(target.command, target.args, {
            stdio: ['pipe', 'pipe', 'pipe'],
            env: { ...process.env, AI_SKILLS_BROWSER_READER_DIR: tmpDir },
          });
          let out = '';
          let done = false;
          const timer = setTimeout(() => {
            if (!done) {
              done = true;
              child.kill();
              reject(new Error(`${target.name} config timed out waiting for initialize response`));
            }
          }, 5000);
          child.stdout.setEncoding('utf8');
          child.stdout.on('data', (chunk) => {
            out += chunk;
            const nl = out.indexOf('\n');
            if (nl !== -1 && !done) {
              done = true;
              clearTimeout(timer);
              const msg = JSON.parse(out.slice(0, nl));
              child.stdin.end();
              child.once('exit', () => resolve(msg));
            }
          });
          child.once('exit', (code) => {
            if (!done) {
              done = true;
              clearTimeout(timer);
              reject(new Error(`${target.name} config exited with code ${code} before responding`));
            }
          });
          child.stdin.write(
            `${JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'initialize', params: { protocolVersion: '2024-11-05' } })}\n`,
          );
        });
        assert.equal(resp.result.serverInfo.name, 'browser-reader', `${target.name} serverInfo`);
      }
    } finally {
      await bridge.close();
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('preserves tab_id across extension reconnects using persistent instanceId', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'br-reconnect-'));
    const config = ensureBridgeConfig({ baseDir: tmpDir, port: 0 });
    const bridge = createBridgeServer({ baseDir: tmpDir, port: 0, token: config.token });
    const started = await bridge.start();
    const rpc = (method, params = {}) =>
      fetch(`http://127.0.0.1:${started.port}/rpc`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'X-Bridge-Token': started.token },
        body: JSON.stringify({ method, params }),
      }).then((r) => r.json());

    const instanceId = 'br-persist-01234567';
    let ext1 = null;
    let ext2 = null;
    try {
      ext1 = await connectMockExtension({
        port: started.port,
        token: started.token,
        instanceId,
        onRpc(method) {
          if (method === 'list_tabs') {
            return { tabs: [{ tabId: 42, url: 'https://persist.example/', title: 'Persist', state: 'shared', openedBy: 'user' }] };
          }
          return { content: 'old' };
        },
      });
      await new Promise((r) => setTimeout(r, 40));
      const list1 = await rpc('browser_list_tabs');
      assert.equal(list1.ok, true);
      const tabId = list1.data.tabs[0].tab_id;
      assert.equal(tabId, `${instanceId}:42`);

      ext1.close();
      ext1 = null;
      await new Promise((r) => setTimeout(r, 40));

      ext2 = await connectMockExtension({
        port: started.port,
        token: started.token,
        instanceId,
        onRpc(method) {
          if (method === 'get_text') {
            return { content: 'after-reconnect' };
          }
          return { tabs: [] };
        },
      });
      await new Promise((r) => setTimeout(r, 40));
      const textResp = await rpc('browser_get_text', { tab_id: tabId });
      assert.equal(textResp.ok, true);
      assert.equal(textResp.data.content, 'after-reconnect');
    } finally {
      if (ext1) ext1.close();
      if (ext2) ext2.close();
      await bridge.close();
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('isolates an unresponsive browser in browser_list_tabs and falls back in browser_open_url', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'br-isolate-'));
    const config = ensureBridgeConfig({ baseDir: tmpDir, port: 0 });
    const bridge = createBridgeServer({ baseDir: tmpDir, port: 0, token: config.token, rpcTimeoutMs: 1000 });
    const started = await bridge.start();
    const rpc = (method, params = {}) =>
      fetch(`http://127.0.0.1:${started.port}/rpc`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'X-Bridge-Token': started.token },
        body: JSON.stringify({ method, params }),
      }).then((r) => r.json());

    let healthyExt = null;
    let badExt = null;
    try {
      healthyExt = await connectMockExtension({
        port: started.port,
        token: started.token,
        instanceId: 'br-healthy-0001',
        browserName: 'Chrome',
        onRpc(method, params) {
          if (method === 'list_tabs') {
            return { tabs: [{ tabId: 7, url: 'https://healthy.example/', title: 'Healthy', state: 'shared', openedBy: 'user' }] };
          }
          if (method === 'open_url') {
            return { status: 'ready', tabId: 99, url: params.url, title: 'Opened via Healthy' };
          }
          throw new Error(`unexpected ${method}`);
        },
      });
      // より新しい接続として応答停止ブラウザーを追加
      badExt = await connectMockExtension({
        port: started.port,
        token: started.token,
        instanceId: 'br-hanging-0002',
        browserName: 'Edge',
        onRpc(method, _params, socket) {
          if (method === 'list_tabs') {
            return '__NO_RESPONSE__';
          }
          if (method === 'open_url') {
            socket.destroy();
            return '__NO_RESPONSE__';
          }
          return '__NO_RESPONSE__';
        },
      });
      await new Promise((r) => setTimeout(r, 40));

      const listed = await rpc('browser_list_tabs');
      assert.equal(listed.ok, true);
      assert.equal(listed.data.tabs.length, 1);
      assert.equal(listed.data.tabs[0].browser, 'Chrome');
      assert.equal(listed.data.warnings.length, 1);

      const opened = await rpc('browser_open_url', { url: 'https://fallback.example/', wait_ms: 500 });
      assert.equal(opened.ok, true);
      assert.equal(opened.data.browser, 'Chrome');
      assert.equal(opened.data.tab_id, 'br-healthy-0001:99');
    } finally {
      if (badExt) badExt.close();
      if (healthyExt) healthyExt.close();
      await bridge.close();
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('negotiates supported protocolVersion and suppresses responses after notifications/cancelled', async () => {
    let releaseCall;
    let observedSignal = null;
    const gate = new Promise((resolve) => {
      releaseCall = resolve;
    });
    const handler = createMcpHandler({
      callRpc: async (_method, _params, options) => {
        observedSignal = options?.signal ?? null;
        await gate;
        return { content: 'late-result' };
      },
    });

    const unsupported = await handler.handleRequest({
      jsonrpc: '2.0',
      id: 1,
      method: 'initialize',
      params: { protocolVersion: '9999-01-01' },
    });
    assert.equal(unsupported.result.protocolVersion, '2024-11-05');

    const supported = await handler.handleRequest({
      jsonrpc: '2.0',
      id: 2,
      method: 'initialize',
      params: { protocolVersion: '2025-06-18' },
    });
    assert.equal(supported.result.protocolVersion, '2025-06-18');

    const pendingCall = handler.handleRequest({
      jsonrpc: '2.0',
      id: 3,
      method: 'tools/call',
      params: { name: 'browser_list_tabs', arguments: {} },
    });
    const cancelResp = await handler.handleRequest({
      jsonrpc: '2.0',
      method: 'notifications/cancelled',
      params: { requestId: 3 },
    });
    assert.equal(cancelResp, null);
    assert.ok(observedSignal?.aborted);
    releaseCall();
    assert.equal(await pendingCall, null);
  });

  it('rejects ?token= in WS query string and authenticates via hello message', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'br-hello-auth-'));
    const config = ensureBridgeConfig({ baseDir: tmpDir, port: 0 });
    const bridge = createBridgeServer({ baseDir: tmpDir, port: 0, token: config.token });
    const started = await bridge.start();
    let okExt = null;

    try {
      // 1) クエリ文字列 ?token= は 400 で拒否されること
      const queryRejectHeader = await new Promise((resolve, reject) => {
        const key = crypto.randomBytes(16).toString('base64');
        const socket = net.connect(started.port, '127.0.0.1', () => {
          socket.write(
            `GET /ws?token=${encodeURIComponent(started.token)} HTTP/1.1\r\n` +
              `Host: 127.0.0.1:${started.port}\r\n` +
              'Upgrade: websocket\r\n' +
              'Connection: Upgrade\r\n' +
              'Origin: chrome-extension://mock-ext-id\r\n' +
              `Sec-WebSocket-Key: ${key}\r\n` +
              'Sec-WebSocket-Version: 13\r\n\r\n',
          );
        });
        let raw = '';
        socket.on('data', (chunk) => {
          raw += chunk.toString('utf8');
          if (raw.includes('\r\n\r\n')) {
            socket.destroy();
            resolve(raw);
          }
        });
        socket.on('error', reject);
      });
      assert.match(queryRejectHeader, /^HTTP\/1\.1 400 /);

      // 2) hello のトークンが誤っている場合は auth_error で切断され、clients へ登録されないこと
      await assert.rejects(
        () =>
          connectMockExtension({
            port: started.port,
            token: 'f'.repeat(64),
            instanceId: 'br-bad-token-001',
            onRpc: () => ({}),
          }),
        /AUTH_ERROR/,
      );
      assert.equal(bridge.clients.size, 0);

      // 3) 正しい hello.token なら登録・認証完了すること
      okExt = await connectMockExtension({
        port: started.port,
        token: started.token,
        instanceId: 'br-good-token-001',
        onRpc: () => ({ tabs: [] }),
      });
      assert.equal(bridge.clients.size, 1);
      assert.equal(okExt.clientId, 'br-good-token-001');
    } finally {
      if (okExt) okExt.close();
      await bridge.close();
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('stops browser_open_url before sending open_url when HTTP /rpc request is aborted', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'br-http-abort-'));
    const config = ensureBridgeConfig({ baseDir: tmpDir, port: 0 });
    const bridge = createBridgeServer({ baseDir: tmpDir, port: 0, token: config.token });
    const started = await bridge.start();
    let openCalls = 0;
    let enteredListTabs;
    const listTabsEntered = new Promise((resolve) => {
      enteredListTabs = resolve;
    });
    let ext = null;

    try {
      ext = await connectMockExtension({
        port: started.port,
        token: started.token,
        instanceId: 'br-abort-test-01',
        onRpc(method) {
          if (method === 'list_tabs') {
            enteredListTabs();
            return new Promise((resolve) => {
              setTimeout(() => resolve({ tabs: [] }), 150);
            });
          }
          if (method === 'open_url') {
            openCalls += 1;
            return { status: 'ready', tabId: 1, url: 'https://abort.example/' };
          }
          return {};
        },
      });

      const controller = new AbortController();
      const pendingFetch = fetch(`http://127.0.0.1:${started.port}/rpc`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'X-Bridge-Token': started.token,
        },
        body: JSON.stringify({
          method: 'browser_open_url',
          params: { url: 'https://abort.example/', wait_ms: 500 },
        }),
        signal: controller.signal,
      }).catch(() => null);

      await listTabsEntered;
      controller.abort();
      await pendingFetch;
      await new Promise((r) => setTimeout(r, 250));
      assert.equal(openCalls, 0);
    } finally {
      if (ext) ext.close();
      await bridge.close();
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('does not open duplicate tabs on a second browser after an ambiguous open_url timeout and reconciles created tabs', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'br-no-dup-open-'));
    const config = ensureBridgeConfig({ baseDir: tmpDir, port: 0 });
    const bridge = createBridgeServer({ baseDir: tmpDir, port: 0, token: config.token, rpcTimeoutMs: 500 });
    const started = await bridge.start();
    const rpc = (method, params = {}) =>
      fetch(`http://127.0.0.1:${started.port}/rpc`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'X-Bridge-Token': started.token },
        body: JSON.stringify({ method, params }),
      }).then((r) => r.json());

    let primaryOpenCalls = 0;
    let secondaryOpenCalls = 0;
    const primaryTabs = [];
    let primaryExt = null;
    let secondaryExt = null;

    try {
      secondaryExt = await connectMockExtension({
        port: started.port,
        token: started.token,
        instanceId: 'br-secondary-001',
        browserName: 'Edge',
        onRpc(method) {
          if (method === 'list_tabs') return { tabs: [] };
          if (method === 'open_url') {
            secondaryOpenCalls += 1;
            return { status: 'ready', tabId: 2, url: 'https://dup.example/' };
          }
          return {};
        },
      });
      primaryExt = await connectMockExtension({
        port: started.port,
        token: started.token,
        instanceId: 'br-primary-002',
        browserName: 'Chrome',
        onRpc(method, params) {
          if (method === 'list_tabs') return { tabs: [...primaryTabs] };
          if (method === 'open_url') {
            primaryOpenCalls += 1;
            // 1回目の要求は作成後に応答消失（再照合で発見）、2回目は応答消失のみ（未作成）
            if (params.url.includes('reconcile')) {
              primaryTabs.push({
                tabId: 55,
                url: params.url,
                title: 'Hidden Title',
                state: 'awaiting_user_consent',
                openedBy: 'ai',
              });
            }
            return '__NO_RESPONSE__';
          }
          return {};
        },
      });

      // Case 1: タブが実際には作成され、応答だけがタイムアウトした場合 -> 同一ブラウザで照合し、2つ目へ送らない
      const reconciled = await rpc('browser_open_url', {
        url: 'https://reconcile.example/page',
        wait_ms: 500,
      });
      assert.equal(reconciled.ok, true);
      assert.equal(reconciled.data.tab_id, 'br-primary-002:55');
      assert.equal(reconciled.data.title, '');
      assert.equal(primaryOpenCalls, 1);
      assert.equal(secondaryOpenCalls, 0);

      // Case 2: 応答タイムアウトかつ照合でも見つからない場合 -> エラーを返し、2つ目へ送らない
      const failed = await rpc('browser_open_url', {
        url: 'https://unknown.example/page',
        wait_ms: 500,
      });
      assert.equal(failed.ok, false);
      assert.equal(failed.errorCode, 'RPC_TIMEOUT');
      assert.equal(primaryOpenCalls, 2);
      assert.equal(secondaryOpenCalls, 0);
    } finally {
      if (primaryExt) primaryExt.close();
      if (secondaryExt) secondaryExt.close();
      await bridge.close();
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('distinguishes SPA hash routes on reuse and surfaces INVALID_PARAMS as isError=true', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'br-spa-err-'));
    const config = ensureBridgeConfig({ baseDir: tmpDir, port: 0 });
    const bridge = createBridgeServer({ baseDir: tmpDir, port: 0, token: config.token });
    const started = await bridge.start();
    let ext = null;
    const openedUrls = [];

    try {
      ext = await connectMockExtension({
        port: started.port,
        token: started.token,
        instanceId: 'br-spa-test-001',
        onRpc(method, params) {
          if (method === 'list_tabs') {
            return {
              tabs: [
                {
                  tabId: 11,
                  url: 'https://spa.example/#/help',
                  title: 'Help',
                  state: 'shared',
                  openedBy: 'user',
                },
              ],
            };
          }
          if (method === 'open_url') {
            openedUrls.push(params.url);
            return { status: 'ready', tabId: 12, url: params.url, title: 'Settings' };
          }
          if (method === 'query_elements') {
            const err = new Error('無効な CSS セレクタです: [');
            err.code = 'INVALID_PARAMS';
            throw err;
          }
          return {};
        },
      });

      const spaResp = await fetch(`http://127.0.0.1:${started.port}/rpc`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'X-Bridge-Token': started.token },
        body: JSON.stringify({
          method: 'browser_open_url',
          params: { url: 'https://spa.example/#/settings', wait_ms: 500 },
        }),
      }).then((r) => r.json());
      assert.equal(spaResp.ok, true);
      assert.deepEqual(openedUrls, ['https://spa.example/#/settings']);
      assert.equal(spaResp.data.tab_id, 'br-spa-test-001:12');

      const handler = createMcpHandler({
        callRpc: async (method, params) => {
          const r = await fetch(`http://127.0.0.1:${started.port}/rpc`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json', 'X-Bridge-Token': started.token },
            body: JSON.stringify({ method, params }),
          }).then((x) => x.json());
          if (!r.ok) {
            const e = new Error(r.message);
            e.code = r.errorCode;
            throw e;
          }
          return r.data;
        },
      });
      const errCall = await handler.handleRequest({
        jsonrpc: '2.0',
        id: 1,
        method: 'tools/call',
        params: { name: 'browser_query_elements', arguments: { tab_id: 'br-spa-test-001:11', selector: '[' } },
      });
      assert.equal(errCall.result.isError, true);
      assert.match(errCall.result.content[0].text, /INVALID_PARAMS/);
    } finally {
      if (ext) ext.close();
      await bridge.close();
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('does not recreate bridge-config.json on browser_status or health check after uninstall', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'br-no-recreate-'));
    try {
      const cfgPath = path.join(tmpDir, 'runtime', 'bridge-config.json');
      assert.equal(await checkBridgeHealth({ baseDir: tmpDir }), null);
      assert.equal(fs.existsSync(cfgPath), false);

      const status = await callBridgeRpc({ baseDir: tmpDir, method: 'browser_status', params: {} });
      assert.equal(status.bridgeRunning, false);
      assert.equal(status.configPresent, false);
      assert.equal(fs.existsSync(cfgPath), false);
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('re-checks matched tab before reusing across multiple browsers so unshared URL/title is never returned', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'br-multi-unshare-'));
    const config = ensureBridgeConfig({ baseDir: tmpDir, port: 0 });
    const bridge = createBridgeServer({ baseDir: tmpDir, port: 0, token: config.token });
    const started = await bridge.start();

    let chromeExt = null;
    let edgeExt = null;
    let chromeShared = true;
    let releaseEdge;
    const edgeGate = new Promise((resolve) => {
      releaseEdge = resolve;
    });
    let chromeListed;
    const chromeFirstListDone = new Promise((resolve) => {
      chromeListed = resolve;
    });
    let edgeEntered;
    const edgeListEntered = new Promise((resolve) => {
      edgeEntered = resolve;
    });

    try {
      chromeExt = await connectMockExtension({
        port: started.port,
        token: started.token,
        instanceId: 'br-chrome-unshare-1',
        browserName: 'Chrome',
        onRpc(method, params) {
          if (method === 'list_tabs') {
            const tabs = chromeShared
              ? [
                  {
                    tabId: 10,
                    url: 'https://multi-unshare.example/page',
                    title: 'Secret Chrome Title',
                    state: 'shared',
                    openedBy: 'user',
                  },
                ]
              : [];
            chromeListed();
            return { tabs };
          }
          if (method === 'open_url') {
            return {
              status: 'awaiting_user_consent',
              tabId: 20,
              url: params.url,
              title: '',
            };
          }
          return {};
        },
      });
      edgeExt = await connectMockExtension({
        port: started.port,
        token: started.token,
        instanceId: 'br-edge-unshare-2',
        browserName: 'Edge',
        async onRpc(method, params) {
          if (method === 'list_tabs') {
            edgeEntered();
            await edgeGate;
            return { tabs: [] };
          }
          if (method === 'open_url') {
            return {
              status: 'awaiting_user_consent',
              tabId: 21,
              url: params.url,
              title: '',
            };
          }
          return {};
        },
      });

      const handler = createMcpHandler({
        callRpc: async (method, params) => {
          const r = await fetch(`http://127.0.0.1:${started.port}/rpc`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json', 'X-Bridge-Token': started.token },
            body: JSON.stringify({ method, params }),
          }).then((x) => x.json());
          if (!r.ok) {
            const e = new Error(r.message);
            e.code = r.errorCode;
            throw e;
          }
          return r.data;
        },
      });

      const pendingOpen = handler.handleRequest({
        jsonrpc: '2.0',
        id: 1,
        method: 'tools/call',
        params: {
          name: 'browser_open_url',
          arguments: { url: 'https://multi-unshare.example/page', wait_ms: 500 },
        },
      });

      // Chrome の一覧応答が返ったあと、Edge の一覧応答を待っている間に Chrome 側で共有を解除する
      await Promise.all([chromeFirstListDone, edgeListEntered]);
      chromeShared = false;
      releaseEdge();

      const resp = await pendingOpen;
      assert.equal(resp.result.isError, false);
      const payload = JSON.parse(resp.result.content[0].text);
      assert.notEqual(payload.tab_id, 'br-chrome-unshare-1:10');
      assert.equal(payload.reused, undefined);
      assert.equal(payload.status, 'awaiting_user_consent');
      assert.equal(payload.title, '');
      assert.doesNotMatch(resp.result.content[0].text, /Secret Chrome Title/);
    } finally {
      if (edgeExt) edgeExt.close();
      if (chromeExt) chromeExt.close();
      await bridge.close();
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('defaults consent_wait_ms to 30000 and forwards rpc_cancel over WS when open_url HTTP /rpc aborts', async () => {
    const validated = validateToolArgs('browser_open_url', { url: 'https://consent.example/' });
    assert.equal(validated.consent_wait_ms, 30000);

    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'br-rpc-cancel-'));
    const config = ensureBridgeConfig({ baseDir: tmpDir, port: 0 });
    const bridge = createBridgeServer({ baseDir: tmpDir, port: 0, token: config.token });
    const started = await bridge.start();
    const receivedCancels = [];
    let enteredOpen;
    const openEntered = new Promise((resolve) => {
      enteredOpen = resolve;
    });
    let ext = null;

    try {
      ext = await connectMockExtension({
        port: started.port,
        token: started.token,
        instanceId: 'br-cancel-ws-001',
        onMessage(msg) {
          if (msg.type === 'rpc_cancel') receivedCancels.push(msg.id);
        },
        onRpc(method) {
          if (method === 'list_tabs') return { tabs: [] };
          if (method === 'open_url') {
            enteredOpen();
            return '__NO_RESPONSE__';
          }
          return {};
        },
      });

      const controller = new AbortController();
      const pending = fetch(`http://127.0.0.1:${started.port}/rpc`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'X-Bridge-Token': started.token },
        body: JSON.stringify({
          method: 'browser_open_url',
          params: { url: 'https://consent.example/', wait_ms: 500, consent_wait_ms: 5000 },
        }),
        signal: controller.signal,
      }).catch(() => null);

      await openEntered;
      controller.abort();
      await pending;
      await new Promise((r) => setTimeout(r, 80));
      assert.equal(receivedCancels.length, 1);
    } finally {
      if (ext) ext.close();
      await bridge.close();
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });
});
