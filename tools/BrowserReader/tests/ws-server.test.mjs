import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { EventEmitter } from 'node:events';
import http from 'node:http';
import net from 'node:net';
import { describe, it } from 'node:test';
import { WsConnection, attachWebSocketServer } from '../server/ws-server.mjs';

function makeMaskedClientFrame(opcode, payloadBuf, fin = true) {
  const len = payloadBuf.length;
  const mask = crypto.randomBytes(4);
  let header;
  if (len < 126) {
    header = Buffer.alloc(2);
    header[0] = (fin ? 0x80 : 0x00) | (opcode & 0x0f);
    header[1] = 0x80 | len;
  } else if (len < 65536) {
    header = Buffer.alloc(4);
    header[0] = (fin ? 0x80 : 0x00) | (opcode & 0x0f);
    header[1] = 0x80 | 126;
    header.writeUInt16BE(len, 2);
  } else {
    header = Buffer.alloc(10);
    header[0] = (fin ? 0x80 : 0x00) | (opcode & 0x0f);
    header[1] = 0x80 | 127;
    header.writeBigUInt64BE(BigInt(len), 2);
  }
  const masked = Buffer.allocUnsafe(len);
  for (let i = 0; i < len; i++) {
    masked[i] = payloadBuf[i] ^ mask[i & 3];
  }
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
  return {
    opcode,
    payload: buffer.subarray(offset, offset + len),
    rest: buffer.subarray(offset + len),
  };
}

function rawUpgradeRequest({ port, path = '/ws', origin, token }) {
  return new Promise((resolve, reject) => {
    const key = crypto.randomBytes(16).toString('base64');
    const query = token ? `?token=${encodeURIComponent(token)}` : '';
    const socket = net.connect(port, '127.0.0.1', () => {
      let req =
        `GET ${path}${query} HTTP/1.1\r\n` +
        `Host: 127.0.0.1:${port}\r\n` +
        'Upgrade: websocket\r\n' +
        'Connection: Upgrade\r\n' +
        `Sec-WebSocket-Key: ${key}\r\n` +
        'Sec-WebSocket-Version: 13\r\n';
      if (origin !== undefined) {
        req += `Origin: ${origin}\r\n`;
      }
      req += '\r\n';
      socket.write(req);
    });

    let raw = Buffer.alloc(0);
    const onData = (chunk) => {
      raw = Buffer.concat([raw, chunk]);
      const idx = raw.indexOf('\r\n\r\n');
      if (idx === -1) return;
      socket.off('data', onData);
      const headerText = raw.subarray(0, idx).toString('utf8');
      const remainder = raw.subarray(idx + 4);
      resolve({ socket, key, headerText, remainder });
    };
    socket.on('data', onData);
    socket.on('error', reject);
  });
}

describe('RFC 6455 WebSocket server', () => {
  it('verifies Origin and token and handles small, 16-bit, 64-bit, fragmented, and ping/pong frames', async () => {
    const token = 'a'.repeat(64);
    const received = [];
    const httpServer = http.createServer();
    const wss = attachWebSocketServer(httpServer, {
      path: '/ws',
      token,
      onConnection(ws) {
        ws.on('message', (msg) => {
          received.push(msg);
          ws.sendText(`echo:${msg.length}`);
        });
      },
    });

    await new Promise((r) => httpServer.listen(0, '127.0.0.1', r));
    const { port } = httpServer.address();

    try {
      // 不正な Web サイト Origin は 403 で拒否
      const badOrigin = await rawUpgradeRequest({ port, origin: 'https://evil.example', token });
      assert.match(badOrigin.headerText, /^HTTP\/1\.1 403 /);
      badOrigin.socket.destroy();

      // Origin なしも既定では 403 で拒否
      const missingOrigin = await rawUpgradeRequest({ port, token });
      assert.match(missingOrigin.headerText, /^HTTP\/1\.1 403 /);
      missingOrigin.socket.destroy();

      // 不正トークンは 401 で拒否
      const badToken = await rawUpgradeRequest({ port, origin: 'chrome-extension://testext', token: 'b'.repeat(64) });
      assert.match(badToken.headerText, /^HTTP\/1\.1 401 /);
      badToken.socket.destroy();

      // 正常接続
      const ok = await rawUpgradeRequest({ port, origin: 'chrome-extension://testext', token });
      assert.match(ok.headerText, /^HTTP\/1\.1 101 /);
      const expectedAccept = crypto
        .createHash('sha1')
        .update(`${ok.key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11`)
        .digest('base64');
      assert.ok(ok.headerText.includes(`Sec-WebSocket-Accept: ${expectedAccept}`));

      let buf = ok.remainder;
      const frames = [];
      ok.socket.on('data', (chunk) => {
        buf = Buffer.concat([buf, chunk]);
        while (true) {
          const parsed = parseServerFrame(buf);
          if (!parsed) break;
          frames.push(parsed);
          buf = parsed.rest;
        }
      });

      const waitForFrames = async (count) => {
        const deadline = Date.now() + 2000;
        while (frames.length < count && Date.now() < deadline) {
          await new Promise((r) => setTimeout(r, 15));
        }
        assert.ok(frames.length >= count, `expected >= ${count} frames, got ${frames.length}`);
      };

      // 小フレーム
      ok.socket.write(makeMaskedClientFrame(0x1, Buffer.from('hello', 'utf8')));
      // 16-bit 長フレーム（500 bytes）
      ok.socket.write(makeMaskedClientFrame(0x1, Buffer.from('x'.repeat(500), 'utf8')));
      // 64-bit 長フレーム（70,000 bytes）
      ok.socket.write(makeMaskedClientFrame(0x1, Buffer.from('y'.repeat(70000), 'utf8')));
      // 分割フレーム + 途中に ping
      ok.socket.write(makeMaskedClientFrame(0x1, Buffer.from('part1-', 'utf8'), false));
      ok.socket.write(makeMaskedClientFrame(0x9, Buffer.from('ping1', 'utf8'), true));
      ok.socket.write(makeMaskedClientFrame(0x0, Buffer.from('part2', 'utf8'), true));

      await waitForFrames(5);

      assert.deepEqual(
        received.map((s) => (s.length > 20 ? `len:${s.length}` : s)),
        ['hello', 'len:500', 'len:70000', 'part1-part2'],
      );
      // pong が返っていること
      assert.ok(frames.some((f) => f.opcode === 0xa && f.payload.toString('utf8') === 'ping1'));

      ok.socket.destroy();
    } finally {
      wss.closeAll();
      await new Promise((r) => httpServer.close(r));
    }
  });

  it('finalizes connection cleanly on socket error even when no error listener is registered', () => {
    const fakeSocket = new EventEmitter();
    fakeSocket.destroyed = false;
    fakeSocket.write = () => {};
    fakeSocket.end = () => {};

    const ws = new WsConnection(fakeSocket, {});
    let closeCount = 0;
    ws.on('close', () => {
      closeCount += 1;
    });

    assert.doesNotThrow(() => {
      fakeSocket.emit('error', new Error('ECONNRESET'));
    });
    assert.equal(ws.closed, true);
    assert.equal(closeCount, 1);
  });
});
