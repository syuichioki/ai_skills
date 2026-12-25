// Browser Reader MCP サーバーおよびローカルブリッジの共通プロトコル定義

export const DEFAULT_PORT = 17823;
export const DEFAULT_MAX_AI_TABS = 3;
export const DEFAULT_RPC_TIMEOUT_MS = 15000;
export const MAX_QUERY_ATTRS = 20;
export const PROTOCOL_VERSION = '2024-11-05';
export const SUPPORTED_PROTOCOL_VERSIONS = Object.freeze(['2024-11-05', '2025-03-26', '2025-06-18']);
export const LATEST_PROTOCOL_VERSION = '2025-06-18';
export const SERVER_INFO = Object.freeze({
  name: 'browser-reader',
  version: '0.1.0',
});

/**
 * クライアント要求の MCP プロトコルバージョンを対応範囲内で交渉する
 * @param {unknown} requested
 * @returns {string}
 */
export function negotiateProtocolVersion(requested) {
  if (typeof requested === 'string') {
    const trimmed = requested.trim();
    if (SUPPORTED_PROTOCOL_VERSIONS.includes(trimmed)) {
      return trimmed;
    }
  }
  return PROTOCOL_VERSION;
}

export const ERROR_CODES = Object.freeze({
  INVALID_PARAMS: 'INVALID_PARAMS',
  INVALID_URL_SCHEME: 'INVALID_URL_SCHEME',
  DOMAIN_DENIED: 'DOMAIN_DENIED',
  EXTENSION_NOT_CONNECTED: 'EXTENSION_NOT_CONNECTED',
  MAX_AI_TABS_REACHED: 'MAX_AI_TABS_REACHED',
  TAB_NOT_FOUND: 'TAB_NOT_FOUND',
  TAB_NOT_SHARED: 'TAB_NOT_SHARED',
  CANNOT_CLOSE_USER_TAB: 'CANNOT_CLOSE_USER_TAB',
  CONSENT_UI_INJECTION_FAILED: 'CONSENT_UI_INJECTION_FAILED',
  USER_DENIED: 'USER_DENIED',
  RPC_TIMEOUT: 'RPC_TIMEOUT',
  UNAUTHORIZED: 'UNAUTHORIZED',
  INTERNAL_ERROR: 'INTERNAL_ERROR',
});

/**
 * プロトコルエラーを生成する
 * @param {string} code
 * @param {string} message
 * @param {Record<string, unknown>} [details]
 */
export function createProtocolError(code, message, details = undefined) {
  const err = new Error(message);
  err.code = code;
  if (details !== undefined) {
    err.details = details;
  }
  return err;
}

/**
 * http: / https: スキームのみ許可して URL を正規化する
 * @param {unknown} rawUrl
 * @returns {string}
 */
export function normalizeUrl(rawUrl) {
  if (typeof rawUrl !== 'string' || rawUrl.trim() === '') {
    throw createProtocolError(ERROR_CODES.INVALID_PARAMS, 'url は空でない文字列で指定してください。');
  }
  let parsed;
  try {
    parsed = new URL(rawUrl.trim());
  } catch {
    throw createProtocolError(ERROR_CODES.INVALID_PARAMS, `無効な URL です: ${rawUrl}`);
  }
  if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
    throw createProtocolError(
      ERROR_CODES.INVALID_URL_SCHEME,
      `許可されていない URL スキームです（http / https のみ対応）: ${parsed.protocol}`,
    );
  }
  return parsed.href;
}

/**
 * 同一タブ再利用の比較用にハッシュを除いた URL を正規化する
 * @param {unknown} rawUrl
 * @returns {string | null}
 */
export function normalizeUrlForMatch(rawUrl) {
  if (typeof rawUrl !== 'string' || rawUrl.trim() === '') {
    return null;
  }
  try {
    const parsed = new URL(rawUrl.trim());
    if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
      return null;
    }
    // SPA のハッシュルーティング (#/help, #!/view, #tab=1 等) は保持し、通常のページ内アンカーのみ除去する
    const hash = parsed.hash || '';
    const isRouteHash = /^#[!/?]/.test(hash) || /[/?=]/.test(hash.slice(1));
    if (!isRouteHash) {
      parsed.hash = '';
    }
    return parsed.href;
  } catch {
    return null;
  }
}

/**
 * 数値パラメータを範囲内に検証・補正する
 */
export function clampInteger(value, { name, defaultValue, min, max }) {
  if (value === undefined || value === null) {
    return defaultValue;
  }
  if (typeof value !== 'number' || !Number.isFinite(value) || !Number.isInteger(value)) {
    throw createProtocolError(ERROR_CODES.INVALID_PARAMS, `${name} は整数で指定してください。`);
  }
  if (value < min || value > max) {
    return Math.min(max, Math.max(min, value));
  }
  return value;
}

// MCP tools/list で公開する読み取り専用・ライフサイクル専用ツール（操作系は一切含めない）
export const TOOLS = Object.freeze([
  {
    name: 'browser_status',
    description: 'Check local Browser Reader bridge status, connected Chrome/Edge extensions, shared tab count, and AI tab limit.',
    inputSchema: {
      type: 'object',
      properties: {},
      additionalProperties: false,
    },
  },
  {
    name: 'browser_list_tabs',
    description: 'List only explicitly shared tabs and AI-opened tabs awaiting human verification or consent. Never exposes unshared personal tabs.',
    inputSchema: {
      type: 'object',
      properties: {},
      additionalProperties: false,
    },
  },
  {
    name: 'browser_open_url',
    description:
      "Open a specific URL in the user's real browser for read-only inspection (e.g., Cloudflare-gated or live-DOM pages). For a small number of specific pages only (typically 1-3); NEVER use for bulk crawling or exhaustive data collection. Reuses an already-open tab with the same URL (keeping openedBy=\"user\" for user tabs so they are never closed by AI). When consent is needed, brings the browser to the foreground and waits up to consent_wait_ms so reading can continue automatically after approval.",
    inputSchema: {
      type: 'object',
      properties: {
        url: {
          type: 'string',
          description: 'Target http:// or https:// URL to open.',
        },
        wait_ms: {
          type: 'integer',
          description: 'Milliseconds to wait for initial page load (default 6000, range 500-10000).',
          minimum: 500,
          maximum: 10000,
          default: 6000,
        },
        consent_wait_ms: {
          type: 'integer',
          description: 'Milliseconds to wait for user consent approval on first-time domains so reading can continue automatically (default 30000, range 0-60000).',
          minimum: 0,
          maximum: 60000,
          default: 30000,
        },
      },
      required: ['url'],
      additionalProperties: false,
    },
  },
  {
    name: 'browser_inspect_dom',
    description: 'Return a lightweight DOM structure summary (tag, id, class, text preview) of a shared tab. Read-only; excludes consent UI and script/style elements.',
    inputSchema: {
      type: 'object',
      properties: {
        tab_id: {
          type: 'string',
          description: 'Tab ID returned by browser_list_tabs or browser_open_url.',
        },
        selector: {
          type: 'string',
          description: 'Root CSS selector to inspect (default "body").',
          default: 'body',
        },
        max_depth: {
          type: 'integer',
          description: 'Maximum DOM traversal depth (default 4, range 1-8).',
          minimum: 1,
          maximum: 8,
          default: 4,
        },
        max_nodes: {
          type: 'integer',
          description: 'Maximum number of nodes to return (default 250, range 10-600).',
          minimum: 10,
          maximum: 600,
          default: 250,
        },
        text_preview_length: {
          type: 'integer',
          description: 'Maximum direct text preview length per node (default 60, range 0-200).',
          minimum: 0,
          maximum: 200,
          default: 60,
        },
      },
      required: ['tab_id'],
      additionalProperties: false,
    },
  },
  {
    name: 'browser_query_elements',
    description: 'Query elements by CSS selector in a shared tab and return their text, requested attributes, and optional truncated outerHTML. Read-only.',
    inputSchema: {
      type: 'object',
      properties: {
        tab_id: {
          type: 'string',
          description: 'Tab ID returned by browser_list_tabs or browser_open_url.',
        },
        selector: {
          type: 'string',
          description: 'CSS selector to match elements.',
        },
        attrs: {
          type: 'array',
          items: { type: 'string' },
          maxItems: MAX_QUERY_ATTRS,
          description: `Optional attribute names to extract from each matched element (max ${MAX_QUERY_ATTRS}).`,
        },
        include_html: {
          type: 'boolean',
          description: 'Whether to include truncated outerHTML for each match (default false).',
          default: false,
        },
        max_html_chars: {
          type: 'integer',
          description: 'Maximum outerHTML characters per element when include_html is true (default 1000, range 100-8000).',
          minimum: 100,
          maximum: 8000,
          default: 1000,
        },
        max_attr_chars: {
          type: 'integer',
          description: 'Maximum character length per returned attribute value (default 1000, range 100-4000).',
          minimum: 100,
          maximum: 4000,
          default: 1000,
        },
        limit: {
          type: 'integer',
          description: 'Maximum matched elements to return (default 50, range 1-200).',
          minimum: 1,
          maximum: 200,
          default: 50,
        },
      },
      required: ['tab_id', 'selector'],
      additionalProperties: false,
    },
  },
  {
    name: 'browser_get_text',
    description: 'Extract readable page content (or a CSS-selected subtree) as Markdown or plain text from a shared tab. Supports offset/max_chars chunking. Read-only.',
    inputSchema: {
      type: 'object',
      properties: {
        tab_id: {
          type: 'string',
          description: 'Tab ID returned by browser_list_tabs or browser_open_url.',
        },
        selector: {
          type: 'string',
          description: 'Optional CSS selector to extract from instead of automatic article/main/body detection.',
        },
        format: {
          type: 'string',
          enum: ['markdown', 'text'],
          description: 'Output format (default "markdown").',
          default: 'markdown',
        },
        max_chars: {
          type: 'integer',
          description: 'Maximum characters returned per call (default 20000, range 500-80000).',
          minimum: 500,
          maximum: 80000,
          default: 20000,
        },
        offset: {
          type: 'integer',
          description: 'Character offset to start reading from (default 0).',
          minimum: 0,
          default: 0,
        },
      },
      required: ['tab_id'],
      additionalProperties: false,
    },
  },
  {
    name: 'browser_close_tab',
    description: 'Close a tab that was opened by the AI via browser_open_url. User-opened tabs cannot be closed by this tool.',
    inputSchema: {
      type: 'object',
      properties: {
        tab_id: {
          type: 'string',
          description: 'Tab ID of an AI-opened tab.',
        },
      },
      required: ['tab_id'],
      additionalProperties: false,
    },
  },
]);

export const TOOL_NAMES = Object.freeze(new Set(TOOLS.map((t) => t.name)));

/**
 * MCP ツール引数を検証・正規化する
 * @param {string} toolName
 * @param {unknown} rawArgs
 */
export function validateToolArgs(toolName, rawArgs) {
  const args = rawArgs && typeof rawArgs === 'object' && !Array.isArray(rawArgs) ? rawArgs : {};

  switch (toolName) {
    case 'browser_status':
    case 'browser_list_tabs':
      return {};

    case 'browser_open_url':
      return {
        url: normalizeUrl(args.url),
        wait_ms: clampInteger(args.wait_ms, {
          name: 'wait_ms',
          defaultValue: 6000,
          min: 500,
          max: 10000,
        }),
        consent_wait_ms: clampInteger(args.consent_wait_ms, {
          name: 'consent_wait_ms',
          defaultValue: 30000,
          min: 0,
          max: 60000,
        }),
      };

    case 'browser_inspect_dom': {
      const tabId = requireNonEmptyString(args.tab_id, 'tab_id');
      const selector =
        args.selector === undefined || args.selector === null || String(args.selector).trim() === ''
          ? 'body'
          : String(args.selector);
      return {
        tab_id: tabId,
        selector,
        max_depth: clampInteger(args.max_depth, { name: 'max_depth', defaultValue: 4, min: 1, max: 8 }),
        max_nodes: clampInteger(args.max_nodes, { name: 'max_nodes', defaultValue: 250, min: 10, max: 600 }),
        text_preview_length: clampInteger(args.text_preview_length, {
          name: 'text_preview_length',
          defaultValue: 60,
          min: 0,
          max: 200,
        }),
      };
    }

    case 'browser_query_elements': {
      const tabId = requireNonEmptyString(args.tab_id, 'tab_id');
      const selector = requireNonEmptyString(args.selector, 'selector');
      let attrs = [];
      if (args.attrs !== undefined) {
        if (!Array.isArray(args.attrs) || args.attrs.some((a) => typeof a !== 'string')) {
          throw createProtocolError(ERROR_CODES.INVALID_PARAMS, 'attrs は文字列配列で指定してください。');
        }
        attrs = [...new Set(args.attrs.filter((a) => a.trim() !== '').map((a) => a.trim()))];
        if (attrs.length > MAX_QUERY_ATTRS) {
          throw createProtocolError(
            ERROR_CODES.INVALID_PARAMS,
            `attrs は最大 ${MAX_QUERY_ATTRS} 件まで指定できます。`,
          );
        }
      }
      return {
        tab_id: tabId,
        selector,
        attrs,
        include_html: Boolean(args.include_html),
        max_html_chars: clampInteger(args.max_html_chars, {
          name: 'max_html_chars',
          defaultValue: 1000,
          min: 100,
          max: 8000,
        }),
        max_attr_chars: clampInteger(args.max_attr_chars, {
          name: 'max_attr_chars',
          defaultValue: 1000,
          min: 100,
          max: 4000,
        }),
        limit: clampInteger(args.limit, { name: 'limit', defaultValue: 50, min: 1, max: 200 }),
      };
    }

    case 'browser_get_text': {
      const tabId = requireNonEmptyString(args.tab_id, 'tab_id');
      const selector =
        args.selector === undefined || args.selector === null || String(args.selector).trim() === ''
          ? null
          : String(args.selector);
      const format = args.format === undefined || args.format === null ? 'markdown' : String(args.format);
      if (format !== 'markdown' && format !== 'text') {
        throw createProtocolError(ERROR_CODES.INVALID_PARAMS, 'format は "markdown" または "text" を指定してください。');
      }
      return {
        tab_id: tabId,
        selector,
        format,
        max_chars: clampInteger(args.max_chars, { name: 'max_chars', defaultValue: 20000, min: 500, max: 80000 }),
        offset: clampInteger(args.offset, { name: 'offset', defaultValue: 0, min: 0, max: 10000000 }),
      };
    }

    case 'browser_close_tab':
      return {
        tab_id: requireNonEmptyString(args.tab_id, 'tab_id'),
      };

    default:
      throw createProtocolError(ERROR_CODES.INVALID_PARAMS, `未知のツールです: ${toolName}`);
  }
}

function requireNonEmptyString(value, name) {
  if (typeof value !== 'string' || value.trim() === '') {
    throw createProtocolError(ERROR_CODES.INVALID_PARAMS, `${name} は空でない文字列で指定してください。`);
  }
  return value.trim();
}
