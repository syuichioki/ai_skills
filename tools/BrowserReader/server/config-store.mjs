// ローカルブリッジ設定・状態ファイルの管理モジュール

import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { DEFAULT_PORT } from './protocol.mjs';

/**
 * Browser Reader のベースディレクトリを返す
 */
export function getBaseDir(overrideDir = undefined) {
  if (overrideDir && String(overrideDir).trim() !== '') {
    return path.resolve(String(overrideDir));
  }
  if (process.env.AI_SKILLS_BROWSER_READER_DIR && process.env.AI_SKILLS_BROWSER_READER_DIR.trim() !== '') {
    return path.resolve(process.env.AI_SKILLS_BROWSER_READER_DIR.trim());
  }
  return path.join(os.homedir(), '.ai-skills', 'browser-reader');
}

export function getRuntimeDir(baseDir = undefined) {
  return path.join(getBaseDir(baseDir), 'runtime');
}

export function getConfigPath(baseDir = undefined) {
  return path.join(getRuntimeDir(baseDir), 'bridge-config.json');
}

export function getStatePath(baseDir = undefined) {
  return path.join(getRuntimeDir(baseDir), 'bridge-state.json');
}

export function getExtensionLocalConfigPath(baseDir = undefined) {
  return path.join(getBaseDir(baseDir), 'extension', 'config.local.json');
}

function readJsonFileSafe(filePath) {
  try {
    if (!fs.existsSync(filePath)) return null;
    const raw = fs.readFileSync(filePath, 'utf8');
    if (!raw.trim()) return null;
    return JSON.parse(raw);
  } catch {
    return null;
  }
}

function writeJsonFileAtomic(filePath, data) {
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  const tempPath = `${filePath}.${process.pid}.${crypto.randomBytes(4).toString('hex')}.tmp`;
  fs.writeFileSync(tempPath, `${JSON.stringify(data, null, 2)}\n`, 'utf8');
  fs.renameSync(tempPath, filePath);
}

/**
 * 有効なトークン文字列か検証する（32文字以上のhex）
 */
export function isValidToken(token) {
  return typeof token === 'string' && /^[0-9a-f]{32,}$/i.test(token);
}

/**
 * 有効なポート番号か検証する
 */
export function isValidPort(port) {
  return typeof port === 'number' && Number.isInteger(port) && port >= 1 && port <= 65535;
}

/**
 * 既存の bridge-config.json を読み取り専用で読み込む（未作成・破損時もファイルを作成しない）
 * @param {{ baseDir?: string }} [options]
 */
export function readBridgeConfig(options = {}) {
  const baseDir = getBaseDir(options.baseDir);
  const configPath = getConfigPath(baseDir);
  const existing = readJsonFileSafe(configPath);
  if (existing && isValidPort(existing.port) && isValidToken(existing.token)) {
    return existing;
  }
  return null;
}

/**
 * bridge-config.json を読み込み、未作成・破損時は新規生成して保存する
 * @param {{ baseDir?: string, port?: number }} [options]
 */
export function ensureBridgeConfig(options = {}) {
  const baseDir = getBaseDir(options.baseDir);
  const existing = readBridgeConfig({ baseDir });
  if (existing) {
    return existing;
  }

  const configPath = getConfigPath(baseDir);
  const port = isValidPort(options.port) ? options.port : DEFAULT_PORT;
  const config = {
    port,
    token: crypto.randomBytes(32).toString('hex'),
    createdAt: new Date().toISOString(),
  };
  writeJsonFileAtomic(configPath, config);
  return config;
}

/**
 * 稼働中のブリッジ状態（PID・ポート・配置元）を保存する
 */
export function writeBridgeState({
  baseDir,
  pid,
  port,
  scriptPath = undefined,
  startedAt = new Date().toISOString(),
}) {
  const resolvedBaseDir = path.resolve(getBaseDir(baseDir));
  const statePath = getStatePath(resolvedBaseDir);
  const state = {
    pid,
    port,
    baseDir: resolvedBaseDir,
    startedAt,
  };
  if (typeof scriptPath === 'string' && scriptPath.trim() !== '') {
    state.scriptPath = path.resolve(scriptPath.trim());
  }
  writeJsonFileAtomic(statePath, state);
  return state;
}

/**
 * ブリッジ状態を読み込む
 */
export function readBridgeState({ baseDir } = {}) {
  return readJsonFileSafe(getStatePath(baseDir));
}

/**
 * ブリッジ状態ファイルを削除する
 */
export function clearBridgeState({ baseDir } = {}) {
  const statePath = getStatePath(baseDir);
  try {
    if (fs.existsSync(statePath)) {
      fs.unlinkSync(statePath);
    }
  } catch {
    // 削除失敗時は次回起動で上書きされるため無視する
  }
}
