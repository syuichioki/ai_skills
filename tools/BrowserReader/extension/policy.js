// 拡張機能の URL・ドメイン許可ポリシーおよび正規化ロジック（純粋関数・テスト可能）

(function (global) {
  'use strict';

  const DEFAULT_DENY_DOMAINS = Object.freeze([
    'mail.google.com',
    'accounts.google.com',
    'myaccount.google.com',
    'outlook.live.com',
    'outlook.office.com',
    'login.microsoftonline.com',
    '*.1password.com',
    'vault.bitwarden.com',
  ]);

  const DEFAULT_SETTINGS = Object.freeze({
    autoAllowDomains: [],
    denyDomains: [...DEFAULT_DENY_DOMAINS],
    maxAiTabs: 3,
    bridgePortOverride: null,
    bridgeTokenOverride: '',
  });

  function normalizeDomainPattern(rawPattern) {
    if (typeof rawPattern !== 'string') return '';
    let value = rawPattern.trim().toLowerCase();
    if (!value) return '';
    // URL が貼られた場合でもホスト名だけ取り出す（日本語/IDN ドメインは ASCII Punycode へ正規化）
    if (/^https?:\/\//i.test(value)) {
      try {
        return new URL(value).hostname.toLowerCase().replace(/\.+$/, '');
      } catch {
        return '';
      }
    }
    value = value.replace(/\/.*$/, '').replace(/:\d+$/, '').replace(/\.+$/, '');
    if (!value) return '';
    const isWildcard = value.startsWith('*.');
    const hostPart = isWildcard ? value.slice(2) : value;
    if (!hostPart || hostPart.includes('*')) return '';
    try {
      const normalizedHost = new URL(`http://${hostPart}`).hostname.toLowerCase().replace(/\.+$/, '');
      if (!normalizedHost) return '';
      return isWildcard ? `*.${normalizedHost}` : normalizedHost;
    } catch {
      return '';
    }
  }

  function matchesDomain(hostname, rawPattern) {
    const rawHost = String(hostname || '').trim().toLowerCase().replace(/\.+$/, '');
    const pattern = normalizeDomainPattern(rawPattern);
    if (!rawHost || !pattern) return false;
    let host = rawHost;
    try {
      host = new URL(`http://${rawHost}`).hostname.toLowerCase().replace(/\.+$/, '');
    } catch {
      return false;
    }
    if (pattern.startsWith('*.')) {
      const suffix = pattern.slice(2);
      if (!suffix) return false;
      return host === suffix || host.endsWith(`.${suffix}`);
    }
    return host === pattern;
  }

  function isSupportedHttpUrl(rawUrl) {
    if (typeof rawUrl !== 'string' || !rawUrl.trim()) return false;
    try {
      const parsed = new URL(rawUrl.trim());
      return parsed.protocol === 'http:' || parsed.protocol === 'https:';
    } catch {
      return false;
    }
  }

  function normalizeUrlForMatch(rawUrl) {
    if (!isSupportedHttpUrl(rawUrl)) return null;
    try {
      const parsed = new URL(rawUrl.trim());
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

  function getOriginSafe(rawUrl) {
    try {
      const parsed = new URL(rawUrl);
      if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') return null;
      return parsed.origin;
    } catch {
      return null;
    }
  }

  function normalizeSettings(raw) {
    const source = raw && typeof raw === 'object' ? raw : {};
    const sanitizeList = (list, fallback) => {
      if (!Array.isArray(list)) return [...fallback];
      const unique = [];
      const seen = new Set();
      for (const item of list) {
        const normalized = normalizeDomainPattern(item);
        if (normalized && !seen.has(normalized)) {
          seen.add(normalized);
          unique.push(normalized);
        }
      }
      return unique;
    };

    let maxAiTabs = Number(source.maxAiTabs);
    if (!Number.isInteger(maxAiTabs) || maxAiTabs < 1 || maxAiTabs > 10) {
      maxAiTabs = DEFAULT_SETTINGS.maxAiTabs;
    }

    let bridgePortOverride = null;
    if (source.bridgePortOverride !== null && source.bridgePortOverride !== undefined && source.bridgePortOverride !== '') {
      const p = Number(source.bridgePortOverride);
      if (Number.isInteger(p) && p >= 1 && p <= 65535) {
        bridgePortOverride = p;
      }
    }

    const bridgeTokenOverride =
      typeof source.bridgeTokenOverride === 'string' ? source.bridgeTokenOverride.trim() : '';

    return {
      autoAllowDomains: sanitizeList(source.autoAllowDomains, []),
      denyDomains: sanitizeList(source.denyDomains, DEFAULT_DENY_DOMAINS),
      maxAiTabs,
      bridgePortOverride,
      bridgeTokenOverride,
    };
  }

  /**
   * URL の許可ポリシーを判定する
   * @returns {'invalid_scheme' | 'denied' | 'auto_allow' | 'ask'}
   */
  function classifyUrlPolicy(rawUrl, settings) {
    if (!isSupportedHttpUrl(rawUrl)) {
      return 'invalid_scheme';
    }
    const parsed = new URL(rawUrl.trim());
    const hostname = parsed.hostname.toLowerCase();
    const effective = normalizeSettings(settings);

    if (effective.denyDomains.some((pattern) => matchesDomain(hostname, pattern))) {
      return 'denied';
    }
    if (effective.autoAllowDomains.some((pattern) => matchesDomain(hostname, pattern))) {
      return 'auto_allow';
    }
    return 'ask';
  }

  /**
   * 共有済みタブが遷移した際に共有を自動解除すべきか判定する
   */
  function shouldRevokeOnNavigation(previousOrigin, nextUrl, settings) {
    if (!previousOrigin) return false;
    const nextOrigin = getOriginSafe(nextUrl);
    if (!nextOrigin) return true;
    if (nextOrigin === previousOrigin) return false;
    return classifyUrlPolicy(nextUrl, settings) !== 'auto_allow';
  }

  /**
   * 複数ウィンドウで設定を編集した際に別画面の追加・削除を巻き戻さないよう差分マージする
   */
  function mergeSettingsChanges(latestRaw, baseRaw, draftRaw, deltas = {}) {
    const latest = normalizeSettings(latestRaw);
    const base = normalizeSettings(baseRaw);
    const draft = normalizeSettings(draftRaw);

    const applyListDelta = (initial, added = [], removed = []) => {
      const removedSet = new Set(removed.map((d) => normalizeDomainPattern(d)).filter(Boolean));
      const out = [];
      const seen = new Set();
      for (const item of initial) {
        const norm = normalizeDomainPattern(item);
        if (norm && !removedSet.has(norm) && !seen.has(norm)) {
          seen.add(norm);
          out.push(norm);
        }
      }
      for (const item of added) {
        const norm = normalizeDomainPattern(item);
        if (norm && !removedSet.has(norm) && !seen.has(norm)) {
          seen.add(norm);
          out.push(norm);
        }
      }
      return out;
    };

    const autoAllowDomains = applyListDelta(
      latest.autoAllowDomains,
      Array.isArray(deltas.addedAllow) ? deltas.addedAllow : [],
      Array.isArray(deltas.removedAllow) ? deltas.removedAllow : [],
    );
    const denyDomains = applyListDelta(
      deltas.resetDeny ? [...DEFAULT_DENY_DOMAINS] : latest.denyDomains,
      Array.isArray(deltas.addedDeny) ? deltas.addedDeny : [],
      Array.isArray(deltas.removedDeny) ? deltas.removedDeny : [],
    );

    return normalizeSettings({
      autoAllowDomains,
      denyDomains,
      maxAiTabs: draft.maxAiTabs !== base.maxAiTabs ? draft.maxAiTabs : latest.maxAiTabs,
      bridgePortOverride:
        draft.bridgePortOverride !== base.bridgePortOverride ? draft.bridgePortOverride : latest.bridgePortOverride,
      bridgeTokenOverride:
        draft.bridgeTokenOverride !== base.bridgeTokenOverride ? draft.bridgeTokenOverride : latest.bridgeTokenOverride,
    });
  }

  const api = {
    DEFAULT_DENY_DOMAINS,
    DEFAULT_SETTINGS,
    normalizeDomainPattern,
    matchesDomain,
    isSupportedHttpUrl,
    normalizeUrlForMatch,
    getOriginSafe,
    normalizeSettings,
    mergeSettingsChanges,
    classifyUrlPolicy,
    shouldRevokeOnNavigation,
  };

  global.BrowserReaderPolicy = api;
  if (typeof module !== 'undefined' && module.exports) {
    module.exports = api;
  }
})(typeof globalThis !== 'undefined' ? globalThis : self);
