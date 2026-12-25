// Node.js 標準モジュールのみで実装した最小 RFC 6455 WebSocket サーバー

import crypto from 'node:crypto';
import { EventEmitter } from 'node:events';

const WS_GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
const MAX_PAYLOAD_BYTES = 16 * 1024 * 1024; // 16MB 安全上限

/**
 * タイミング攻撃を避けた文字列比較
 */
export function safeTokenEqual(expected, actual) {
  if (typeof expected !== 'string' || typeof actual !== 'string') {
    return false;
  }
  const a = Buffer.from(expected, 'utf8');
  const b = Buffer.from(actual, 'utf8');
  if (a.length !== b.length || a.length === 0) {
    return false;
  }
  return crypto.timingSafeEqual(a, b);
}

/**
 * サーバー→クライアント用の WebSocket フレームをエンコードする（マスク無し）
 */
function encodeFrame(opcode, payloadBuffer) {
  const payload = Buffer.isBuffer(payloadBuffer) ? payloadBuffer : Buffer.from(payloadBuffer);
  const len = payload.length;
  let header;

  if (len < 126) {
    header = Buffer.alloc(2);
    header[0] = 0x80 | (opcode & 0x0f);
    header[1] = len;
  } else if (len < 65536) {
    header = Buffer.alloc(4);
    header[0] = 0x80 | (opcode & 0x0f);
    header[1] = 126;
    header.writeUInt16BE(len, 2);
  } else {
    header = Buffer.alloc(10);
    header[0] = 0x80 | (opcode & 0x0f);
    header[1] = 127;
    header.writeBigUInt64BE(BigInt(len), 2);
  }

  return Buffer.concat([header, payload]);
}

/**
 * 1 接続を表す WebSocket ラッパー
 */
export class WsConnection extends EventEmitter {
  constructor(socket, req) {
    super();
    this.socket = socket;
    this.req = req;
    this.closed = false;
    this.buffer = Buffer.alloc(0);
    this.fragments = [];
    this.fragmentOpcode = null;
    this.fragmentBytes = 0;

    socket.on('data', (chunk) => this._onData(chunk));
    socket.on('end', () => this._finalize(1006, 'Connection ended'));
    socket.on('close', () => this._finalize(1006, 'Connection closed'));
    socket.on('error', (err) => {
      // 未購読の error イベントによる例外脱出より先に後片付けを完了させる
      this._finalize(1006, err?.message ?? 'Socket error');
      if (this.listenerCount('error') > 0) {
        this.emit('error', err);
      }
    });
  }

  sendText(text) {
    if (this.closed || this.socket.destroyed) return false;
    const frame = encodeFrame(0x1, Buffer.from(String(text), 'utf8'));
    this.socket.write(frame);
    return true;
  }

  ping(data = Buffer.alloc(0)) {
    if (this.closed || this.socket.destroyed) return false;
    const payload = Buffer.isBuffer(data) ? data : Buffer.from(data);
    this.socket.write(encodeFrame(0x9, payload.subarray(0, 125)));
    return true;
  }

  pong(data = Buffer.alloc(0)) {
    if (this.closed || this.socket.destroyed) return false;
    const payload = Buffer.isBuffer(data) ? data : Buffer.from(data);
    this.socket.write(encodeFrame(0xa, payload.subarray(0, 125)));
    return true;
  }

  close(code = 1000, reason = '') {
    if (this.closed) return;
    const reasonBuf = Buffer.from(String(reason), 'utf8').subarray(0, 120);
    const payload = Buffer.alloc(2 + reasonBuf.length);
    payload.writeUInt16BE(code, 0);
    reasonBuf.copy(payload, 2);
    if (!this.socket.destroyed) {
      try {
        this.socket.write(encodeFrame(0x8, payload));
      } catch {
        // 書き込み失敗時はそのまま切断する
      }
      this.socket.end();
    }
    this._finalize(code, reason);
  }

  _finalize(code, reason) {
    if (this.closed) return;
    this.closed = true;
    this.buffer = Buffer.alloc(0);
    this.fragments = [];
    this.emit('close', { code, reason });
  }

  _onData(chunk) {
    if (this.closed) return;
    this.buffer = this.buffer.length === 0 ? chunk : Buffer.concat([this.buffer, chunk]);

    while (this.buffer.length >= 2) {
      const first = this.buffer[0];
      const second = this.buffer[1];
      const fin = (first & 0x80) !== 0;
      const opcode = first & 0x0f;
      const masked = (second & 0x80) !== 0;
      let payloadLen = second & 0x7f;
      let offset = 2;

      // RFC 6455: クライアント→サーバーのフレームはマスク必須
      if (!masked) {
        this.close(1002, 'Client frames must be masked');
        return;
      }

      if (payloadLen === 126) {
        if (this.buffer.length < 4) return;
        payloadLen = this.buffer.readUInt16BE(2);
        offset = 4;
      } else if (payloadLen === 127) {
        if (this.buffer.length < 10) return;
        const bigLen = this.buffer.readBigUInt64BE(2);
        if (bigLen > BigInt(MAX_PAYLOAD_BYTES)) {
          this.close(1009, 'Message too large');
          return;
        }
        payloadLen = Number(bigLen);
        offset = 10;
      }

      if (payloadLen > MAX_PAYLOAD_BYTES) {
        this.close(1009, 'Message too large');
        return;
      }

      const maskStart = offset;
      const dataStart = maskStart + 4;
      const frameEnd = dataStart + payloadLen;
      if (this.buffer.length < frameEnd) return;

      const mask = this.buffer.subarray(maskStart, dataStart);
      const payload = Buffer.allocUnsafe(payloadLen);
      for (let i = 0; i < payloadLen; i++) {
        payload[i] = this.buffer[dataStart + i] ^ mask[i & 3];
      }

      this.buffer = this.buffer.subarray(frameEnd);
      this._handleFrame(fin, opcode, payload);
      if (this.closed) return;
    }
  }

  _handleFrame(fin, opcode, payload) {
    // コントロールフレーム（ping/pong/close）は分割中フレームの間にも挿入されうる
    if (opcode >= 0x8) {
      if (opcode === 0x8) {
        const code = payload.length >= 2 ? payload.readUInt16BE(0) : 1000;
        const reason = payload.length > 2 ? payload.subarray(2).toString('utf8') : '';
        this.close(code, reason);
      } else if (opcode === 0x9) {
        this.pong(payload);
      } else if (opcode === 0xa) {
        this.emit('pong', payload);
      }
      return;
    }

    if (opcode === 0x0) {
      if (this.fragmentOpcode === null) {
        this.close(1002, 'Unexpected continuation frame');
        return;
      }
      this.fragmentBytes += payload.length;
      if (this.fragmentBytes > MAX_PAYLOAD_BYTES) {
        this.close(1009, 'Message too large');
        return;
      }
      this.fragments.push(payload);
      if (fin) {
        const combined = Buffer.concat(this.fragments);
        const messageOpcode = this.fragmentOpcode;
        this.fragments = [];
        this.fragmentOpcode = null;
        this.fragmentBytes = 0;
        this._emitMessage(messageOpcode, combined);
      }
      return;
    }

    if (!fin) {
      if (this.fragmentOpcode !== null) {
        this.close(1002, 'Fragmented message already in progress');
        return;
      }
      this.fragmentOpcode = opcode;
      this.fragments = [payload];
      this.fragmentBytes = payload.length;
      return;
    }

    this._emitMessage(opcode, payload);
  }

  _emitMessage(opcode, payload) {
    if (opcode === 0x1) {
      this.emit('message', payload.toString('utf8'));
    } else if (opcode === 0x2) {
      this.emit('binary', payload);
    } else {
      this.close(1003, `Unsupported opcode: ${opcode}`);
    }
  }
}

function rejectUpgrade(socket, statusCode, message) {
  const body = String(message);
  const statusText = statusCode === 401 ? 'Unauthorized' : statusCode === 403 ? 'Forbidden' : 'Bad Request';
  socket.write(
    `HTTP/1.1 ${statusCode} ${statusText}\r\n` +
      `Content-Type: text/plain; charset=utf-8\r\n` +
      `Content-Length: ${Buffer.byteLength(body, 'utf8')}\r\n` +
      `Connection: close\r\n\r\n${body}`,
  );
  socket.destroy();
}

/**
 * 既存の http.Server に WebSocket upgrade ハンドラをアタッチする
 * @param {import('node:http').Server} httpServer
 * @param {{
 *   path?: string,
 *   token?: string,
 *   allowEmptyOrigin?: boolean,
 *   verifyClient?: (req: import('node:http').IncomingMessage, url: URL) => { ok: boolean, status?: number, message?: string },
 *   onConnection: (ws: WsConnection, req: import('node:http').IncomingMessage, url: URL) => void,
 * }} options
 */
export function attachWebSocketServer(httpServer, options) {
  const targetPath = options.path ?? '/ws';
  const allowEmptyOrigin = Boolean(options.allowEmptyOrigin);
  const connections = new Set();

  const onUpgrade = (req, socket) => {
    let url;
    try {
      url = new URL(req.url ?? '/', 'http://127.0.0.1');
    } catch {
      rejectUpgrade(socket, 400, 'Invalid request URL');
      return;
    }

    if (url.pathname !== targetPath) {
      rejectUpgrade(socket, 404, 'Not Found');
      return;
    }

    const upgradeHeader = String(req.headers.upgrade ?? '').toLowerCase();
    const key = req.headers['sec-websocket-key'];
    if (upgradeHeader !== 'websocket' || typeof key !== 'string' || key.trim() === '') {
      rejectUpgrade(socket, 400, 'Invalid WebSocket upgrade headers');
      return;
    }

    // Origin 検証（CSWSH 対策: 一般 Web サイトからの接続を必ず拒否する）
    const origin = req.headers.origin;
    if (origin === undefined || origin === '') {
      if (!allowEmptyOrigin) {
        rejectUpgrade(socket, 403, 'Origin header is required');
        return;
      }
    } else if (!/^chrome-extension:\/\/|^extension:\/\//i.test(String(origin))) {
      rejectUpgrade(socket, 403, 'Disallowed WebSocket origin');
      return;
    }

    // トークン検証
    if (options.token) {
      const provided = url.searchParams.get('token') ?? req.headers['x-bridge-token'] ?? '';
      if (!safeTokenEqual(options.token, String(provided))) {
        rejectUpgrade(socket, 401, 'Invalid bridge token');
        return;
      }
    }

    if (typeof options.verifyClient === 'function') {
      const verdict = options.verifyClient(req, url);
      if (!verdict || !verdict.ok) {
        rejectUpgrade(socket, verdict?.status ?? 403, verdict?.message ?? 'Rejected');
        return;
      }
    }

    const accept = crypto.createHash('sha1').update(`${key.trim()}${WS_GUID}`).digest('base64');
    socket.write(
      'HTTP/1.1 101 Switching Protocols\r\n' +
        'Upgrade: websocket\r\n' +
        'Connection: Upgrade\r\n' +
        `Sec-WebSocket-Accept: ${accept}\r\n\r\n`,
    );

    const ws = new WsConnection(socket, req);
    connections.add(ws);
    ws.on('close', () => connections.delete(ws));
    options.onConnection(ws, req, url);
  };

  httpServer.on('upgrade', onUpgrade);

  return {
    connections,
    closeAll(code = 1001, reason = 'Server shutting down') {
      for (const ws of [...connections]) {
        ws.close(code, reason);
      }
      connections.clear();
    },
    detach() {
      httpServer.off('upgrade', onUpgrade);
    },
  };
}
