// 許可済みタブから読み取り専用で情報を抽出する関数群（ページ注入 / Node テスト共用）

(function (global) {
  'use strict';

  const CONSENT_HOST_ID = '__ai_skills_browser_reader_consent__';
  const SKIP_TAGS = new Set(['script', 'style', 'noscript', 'svg', 'template', 'iframe']);
  const MAX_QUERY_ATTRS = 20;
  const DEFAULT_MAX_RESPONSE_CHARS = 256 * 1024;

  function isConsentNode(el) {
    if (!el || el.nodeType !== 1) return false;
    if (el.id === CONSENT_HOST_ID) return true;
    if (typeof el.closest === 'function') {
      try {
        if (el.closest(`#${CONSENT_HOST_ID}`)) return true;
      } catch {
        // closest 非対応環境向けフォールバック
      }
    }
    return false;
  }

  function normalizeInlineText(text) {
    return String(text || '').replace(/\s+/g, ' ').trim();
  }

  function truncateText(text, maxLen) {
    const str = String(text || '');
    return str.length > maxLen ? `${str.slice(0, maxLen)}…` : str;
  }

  /**
   * Cloudflare 等のボット確認（チャレンジ）画面を検知する
   */
  function detectChallengeInDocument(doc) {
    const title = String(doc?.title || '').trim();
    const bodyText = normalizeInlineText(doc?.body?.textContent || '');
    const lowerTitle = title.toLowerCase();

    const titlePatterns = [
      /just a moment/i,
      /しばらくお待ちください/,
      /attention required.*cloudflare/i,
      /checking your browser/i,
      /verify you are human/i,
      /security verification/i,
    ];
    const bodyHintPattern =
      /cloudflare|verify you are human|checking.*browser|ray id|enable javascript|しばらくお待ち|人間であることを確認/i;

    const query = (sel) => {
      try {
        return doc.querySelector(sel);
      } catch {
        return null;
      }
    };

    if (query('#challenge-running') || query('#cf-challenge-running') || query('#challenge-stage')) {
      return {
        isChallenge: true,
        provider: 'cloudflare',
        reason: 'challenge DOM container detected',
      };
    }

    const hasChallengeScript = Boolean(query('script[src*="/cdn-cgi/challenge-platform/"]'));
    const hasChallengeIframe = Boolean(query('iframe[src*="challenges.cloudflare.com"]'));
    const hasTurnstileInput = Boolean(query('input[name="cf-turnstile-response"]'));

    if ((hasChallengeScript || hasChallengeIframe || hasTurnstileInput) && bodyText.length < 400) {
      return {
        isChallenge: true,
        provider: 'cloudflare',
        reason: 'challenge widget detected on minimal page',
      };
    }

    // タイトル単独一致は通常記事を誤検知するため、極短本文＋確認系ヒント（または空本文）を必須にする
    for (const pattern of titlePatterns) {
      if (pattern.test(title) && bodyText.length < 300 && (bodyText.length === 0 || bodyHintPattern.test(bodyText))) {
        return {
          isChallenge: true,
          provider: 'cloudflare',
          reason: `title matched on interstitial: ${title}`,
        };
      }
    }

    if (/cloudflare/i.test(lowerTitle) && bodyText.length < 300) {
      return {
        isChallenge: true,
        provider: 'cloudflare',
        reason: 'cloudflare interstitial detected',
      };
    }

    return {
      isChallenge: false,
      provider: null,
      reason: null,
    };
  }

  /**
   * タグ名・id・class・先頭テキストの軽量 DOM ツリー要約を生成する
   */
  function inspectDomInDocument(doc, options = {}) {
    const selector = options.selector || 'body';
    const maxDepth = Number.isInteger(options.maxDepth) ? options.maxDepth : 4;
    const maxNodes = Number.isInteger(options.maxNodes) ? options.maxNodes : 250;
    const textPreviewLength = Number.isInteger(options.textPreviewLength) ? options.textPreviewLength : 60;
    const maxTotalChars =
      Number.isInteger(options.maxTotalChars) && options.maxTotalChars > 0
        ? options.maxTotalChars
        : DEFAULT_MAX_RESPONSE_CHARS;

    const baseTitle = truncateText(doc?.title || '', 500);
    const baseUrl = truncateText(doc?.location?.href || '', 2048);
    const baseSelector = truncateText(selector, 500);

    let root = null;
    try {
      root = selector === 'body' ? doc.body : doc.querySelector(selector);
    } catch {
      return { __errorCode: 'INVALID_PARAMS', error: `無効な CSS セレクタです: ${baseSelector}` };
    }
    if (!root) {
      return {
        title: baseTitle,
        url: baseUrl,
        selector: baseSelector,
        found: false,
        nodeCount: 0,
        truncated: false,
        truncatedBySize: false,
        tree: '',
      };
    }

    const lines = [];
    let nodeCount = 0;
    let truncated = false;
    let truncatedBySize = false;
    let treeChars = 0;

    // フラグ変更で上限を超えないよう truncated/truncatedBySize=true 時の外枠サイズを基準にする
    const envelopeChars = JSON.stringify({
      title: baseTitle,
      url: baseUrl,
      selector: baseSelector,
      found: true,
      nodeCount: maxNodes,
      truncated: true,
      truncatedBySize: true,
      tree: '',
    }).length;
    const maxTreeChars = Math.max(0, maxTotalChars - envelopeChars);

    function appendLine(line) {
      const added = (lines.length > 0 ? 1 : 0) + line.length;
      if (treeChars + added > maxTreeChars) {
        truncated = true;
        truncatedBySize = true;
        return false;
      }
      lines.push(line);
      treeChars += added;
      return true;
    }

    function getDirectTextPreview(el) {
      if (textPreviewLength <= 0 || !el.childNodes) return '';
      const parts = [];
      for (const child of el.childNodes) {
        if (child && child.nodeType === 3) {
          const t = normalizeInlineText(child.nodeValue || child.textContent || '');
          if (t) parts.push(t);
        }
      }
      const joined = parts.join(' ');
      if (!joined) return '';
      if (joined.length <= textPreviewLength) return joined;
      return `${joined.slice(0, textPreviewLength)}…`;
    }

    function walk(el, depth) {
      if (!el || el.nodeType !== 1) return;
      if (isConsentNode(el)) return;
      const tag = String(el.tagName || '').toLowerCase();
      if (SKIP_TAGS.has(tag)) return;

      if (nodeCount >= maxNodes) {
        truncated = true;
        return;
      }

      const indent = '  '.repeat(depth);
      const idVal = el.id ? truncateText(el.id, 120) : '';
      const idPart = idVal ? ` id="${idVal}"` : '';
      const rawClass = typeof el.className === 'string' ? normalizeInlineText(el.className) : '';
      const classPart = rawClass ? ` class="${truncateText(rawClass, 80)}"` : '';
      const preview = getDirectTextPreview(el);
      const previewPart = preview ? ` ${preview}` : '';
      if (!appendLine(`${indent}<${tag}${idPart}${classPart}>${previewPart}`)) {
        return;
      }
      nodeCount += 1;

      if (depth >= maxDepth) {
        if (el.children && el.children.length > 0) {
          const childTags = [...el.children].filter((c) => !isConsentNode(c) && !SKIP_TAGS.has(String(c.tagName || '').toLowerCase()));
          if (childTags.length > 0) {
            appendLine(`${indent}  ... (${childTags.length} child element(s))`);
          }
        }
        return;
      }

      if (el.children) {
        for (const child of el.children) {
          walk(child, depth + 1);
          if (truncated) return;
        }
      }
    }

    walk(root, 0);

    const result = {
      title: baseTitle,
      url: baseUrl,
      selector: baseSelector,
      found: true,
      nodeCount,
      truncated,
      truncatedBySize,
      tree: lines.join('\n'),
    };
    while (lines.length > 0 && JSON.stringify(result).length > maxTotalChars) {
      lines.pop();
      result.truncated = true;
      result.truncatedBySize = true;
      result.tree = lines.join('\n');
    }

    return result;
  }

  /**
   * CSS セレクタに一致する要素のテキスト・属性・抜粋 HTML を抽出する
   */
  function queryElementsInDocument(doc, options = {}) {
    const selector = String(options.selector || '').trim();
    const rawAttrs = Array.isArray(options.attrs) ? options.attrs : [];
    const seenAttrs = new Set();
    const attrs = [];
    for (const name of rawAttrs) {
      if (typeof name !== 'string') continue;
      const trimmed = name.trim();
      if (!trimmed || seenAttrs.has(trimmed)) continue;
      seenAttrs.add(trimmed);
      attrs.push(trimmed);
      if (attrs.length >= MAX_QUERY_ATTRS) break;
    }
    const includeHtml = Boolean(options.includeHtml);
    const maxHtmlChars = Number.isInteger(options.maxHtmlChars) ? options.maxHtmlChars : 1000;
    const maxAttrChars =
      Number.isInteger(options.maxAttrChars) && options.maxAttrChars > 0 ? options.maxAttrChars : 1000;
    const maxTotalChars =
      Number.isInteger(options.maxTotalChars) && options.maxTotalChars > 0
        ? options.maxTotalChars
        : DEFAULT_MAX_RESPONSE_CHARS;
    const limit = Number.isInteger(options.limit) ? options.limit : 50;

    const baseTitle = truncateText(doc?.title || '', 500);
    const baseUrl = truncateText(doc?.location?.href || '', 2048);
    const baseSelector = truncateText(selector, 500);

    let matches;
    try {
      matches = [...doc.querySelectorAll(selector)].filter((el) => !isConsentNode(el));
    } catch {
      return { __errorCode: 'INVALID_PARAMS', error: `無効な CSS セレクタです: ${baseSelector}` };
    }

    const totalMatches = matches.length;
    const sliced = matches.slice(0, limit);
    const elements = [];
    let usedChars = 0;
    let truncatedBySize = false;

    const buildResponse = (elems, truncatedFlag, bySizeFlag) => ({
      title: baseTitle,
      url: baseUrl,
      selector: baseSelector,
      totalMatches,
      returnedCount: elems.length,
      truncated: truncatedFlag,
      truncatedBySize: bySizeFlag,
      elements: elems,
    });

    // truncated=true / truncatedBySize=true 時の外枠サイズを基準に上限超過を防ぐ
    const envelopeChars = JSON.stringify(buildResponse([], true, true)).length;
    const maxElementsChars = Math.max(0, maxTotalChars - envelopeChars);

    for (let index = 0; index < sliced.length; index += 1) {
      const el = sliced[index];
      const attrMap = {};
      for (const name of attrs) {
        if (typeof el.getAttribute === 'function') {
          const val = el.getAttribute(name);
          if (val !== null) {
            attrMap[name] = truncateText(val, maxAttrChars);
          }
        }
      }
      const item = {
        index,
        tag: String(el.tagName || '').toLowerCase(),
        id: truncateText(el.id || '', 200),
        className: typeof el.className === 'string' ? truncateText(normalizeInlineText(el.className), 200) : '',
        text: truncateText(normalizeInlineText(el.textContent || ''), 500),
        attrs: attrMap,
      };
      if (includeHtml) {
        item.html = truncateText(String(el.outerHTML || ''), maxHtmlChars);
      }

      const separator = elements.length > 0 ? 1 : 0;
      const itemSize = JSON.stringify(item).length + separator;
      const fitsFast = usedChars + itemSize <= maxElementsChars;
      if (!fitsFast) {
        truncatedBySize = true;
        if (elements.length > 0) {
          break;
        }
        // 1件目だけでも上限を超える場合は html -> attrs -> text -> className -> id の順で縮小する
        const fitsWithSingle = () => JSON.stringify(buildResponse([item], true, true)).length <= maxTotalChars;
        if (!fitsWithSingle() && includeHtml && item.html !== undefined) {
          delete item.html;
        }
        if (!fitsWithSingle()) {
          item.attrs = {};
        }
        if (!fitsWithSingle()) {
          item.text = '';
        }
        if (!fitsWithSingle()) {
          item.className = '';
        }
        if (!fitsWithSingle()) {
          item.id = '';
        }
        if (fitsWithSingle()) {
          elements.push(item);
        }
        break;
      }

      elements.push(item);
      usedChars += itemSize;
    }

    const result = buildResponse(elements, totalMatches > elements.length || truncatedBySize, truncatedBySize);
    while (result.elements.length > 0 && JSON.stringify(result).length > maxTotalChars) {
      result.elements.pop();
      result.returnedCount = result.elements.length;
      result.truncated = true;
      result.truncatedBySize = true;
    }
    return result;
  }

  function extractRawPreText(node) {
    if (!node) return '';
    if (node.nodeType === 3) {
      return String(node.nodeValue ?? node.textContent ?? '');
    }
    if (node.nodeType !== 1) return '';
    if (isConsentNode(node)) return '';
    const tag = String(node.tagName || '').toLowerCase();
    if (SKIP_TAGS.has(tag)) return '';
    if (tag === 'br') return '\n';
    if (node.childNodes && node.childNodes.length > 0) {
      return [...node.childNodes].map((child) => extractRawPreText(child)).join('');
    }
    return String(node.textContent || '');
  }

  function restorePreservedBlocks(text, preserved) {
    if (!preserved || preserved.blocks.length === 0) return text;
    const escapedToken = preserved.token.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    const regex = new RegExp(`${escapedToken}_(\\d+)__`, 'g');
    return text.replace(regex, (_match, rawIdx) => {
      const idx = Number(rawIdx);
      return idx >= 0 && idx < preserved.blocks.length ? preserved.blocks[idx] : '';
    });
  }

  function renderNodeToMarkdown(node, baseHref, preserved) {
    if (!node) return '';
    if (node.nodeType === 3) {
      return String(node.nodeValue || node.textContent || '').replace(/[ \t]+/g, ' ');
    }
    if (node.nodeType !== 1) return '';
    if (isConsentNode(node)) return '';

    const tag = String(node.tagName || '').toLowerCase();
    if (SKIP_TAGS.has(tag)) return '';

    const childrenMd = () => {
      if (!node.childNodes) return String(node.textContent || '');
      return [...node.childNodes].map((child) => renderNodeToMarkdown(child, baseHref, preserved)).join('');
    };

    if (tag === 'br') return '\n';
    if (tag === 'hr') return '\n\n---\n\n';
    if (/^h[1-6]$/.test(tag)) {
      const level = Number(tag[1]);
      const inner = normalizeInlineText(childrenMd());
      return inner ? `\n\n${'#'.repeat(level)} ${inner}\n\n` : '';
    }
    if (tag === 'p' || tag === 'div' || tag === 'section' || tag === 'article' || tag === 'main') {
      const inner = childrenMd().trim();
      return inner ? `\n\n${inner}\n\n` : '';
    }
    if (tag === 'li') {
      const inner = normalizeInlineText(childrenMd());
      return inner ? `- ${inner}\n` : '';
    }
    if (tag === 'ul' || tag === 'ol') {
      const inner = childrenMd().trim();
      return inner ? `\n\n${inner}\n\n` : '';
    }
    if (tag === 'blockquote') {
      const inner = childrenMd().trim();
      if (!inner) return '';
      const quoted = inner
        .split(/\r?\n/)
        .map((line) => `> ${line}`)
        .join('\n');
      return `\n\n${quoted}\n\n`;
    }
    if (tag === 'pre') {
      const code = extractRawPreText(node).replace(/\r\n/g, '\n').replace(/\r/g, '\n').replace(/\n+$/, '');
      if (!code) return '';
      const fenced = `\`\`\`\n${code}\n\`\`\``;
      if (preserved) {
        const idx = preserved.blocks.push(fenced) - 1;
        return `\n\n${preserved.token}_${idx}__\n\n`;
      }
      return `\n\n${fenced}\n\n`;
    }
    if (tag === 'code') {
      const inner = String(node.textContent || '');
      return inner ? `\`${inner}\`` : '';
    }
    if (tag === 'a') {
      const inner = normalizeInlineText(childrenMd());
      const rawHref = typeof node.getAttribute === 'function' ? node.getAttribute('href') : '';
      if (!rawHref || /^javascript:/i.test(rawHref)) return inner;
      let href = rawHref;
      try {
        href = baseHref ? new URL(rawHref, baseHref).href : rawHref;
      } catch {
        href = rawHref;
      }
      return inner ? `[${inner}](${href})` : href;
    }
    if (tag === 'strong' || tag === 'b') {
      const inner = normalizeInlineText(childrenMd());
      return inner ? `**${inner}**` : '';
    }
    if (tag === 'em' || tag === 'i') {
      const inner = normalizeInlineText(childrenMd());
      return inner ? `*${inner}*` : '';
    }

    return childrenMd();
  }

  function normalizeBlockText(text) {
    return String(text || '')
      .replace(/\r\n/g, '\n')
      .replace(/[ \t]+\n/g, '\n')
      .replace(/\n[ \t]+/g, '\n')
      .replace(/\n{3,}/g, '\n\n')
      .trim();
  }

  function renderNodeToPlainText(node, preserved) {
    if (!node) return '';
    if (node.nodeType === 3) {
      return String(node.nodeValue || node.textContent || '');
    }
    if (node.nodeType !== 1) return '';
    if (isConsentNode(node)) return '';
    const tag = String(node.tagName || '').toLowerCase();
    if (SKIP_TAGS.has(tag)) return '';
    if (tag === 'br') return '\n';
    if (tag === 'pre') {
      // 整形済みテキスト内のインデント・改行を空白正規化から保護する
      const code = extractRawPreText(node).replace(/\r\n/g, '\n').replace(/\r/g, '\n').replace(/\n+$/, '');
      if (!code) return '';
      if (preserved) {
        const idx = preserved.blocks.push(code) - 1;
        return `\n${preserved.token}_${idx}__\n`;
      }
      return `\n${code}\n`;
    }
    const block =
      tag === 'p' || tag === 'div' || tag === 'li' || /^h[1-6]$/.test(tag) || tag === 'blockquote' || tag === 'section' || tag === 'article';
    const inner = node.childNodes
      ? [...node.childNodes].map((child) => renderNodeToPlainText(child, preserved)).join('')
      : String(node.textContent || '');
    return block ? `\n${inner}\n` : inner;
  }

  /**
   * ページ本文または指定セレクタを Markdown / text 形式で抽出する
   */
  function extractTextInDocument(doc, options = {}) {
    const selector = options.selector ? String(options.selector).trim() : null;
    const format = options.format === 'text' ? 'text' : 'markdown';
    const maxChars = Number.isInteger(options.maxChars) ? options.maxChars : 20000;
    const offset = Number.isInteger(options.offset) ? Math.max(0, options.offset) : 0;

    let root = null;
    if (selector) {
      try {
        root = doc.querySelector(selector);
      } catch {
        return { __errorCode: 'INVALID_PARAMS', error: `無効な CSS セレクタです: ${selector}` };
      }
      if (!root) {
        return {
          title: String(doc?.title || ''),
          url: String(doc?.location?.href || ''),
          selector,
          found: false,
          totalChars: 0,
          offset,
          returnedChars: 0,
          hasMore: false,
          content: '',
        };
      }
    } else {
      root =
        (typeof doc.querySelector === 'function' && (doc.querySelector('article') || doc.querySelector('main'))) ||
        doc.body;
    }

    const baseHref = String(doc?.location?.href || '');
    const preserved = {
      token: `__AI_SKILLS_PRE_${Math.random().toString(36).slice(2)}`,
      blocks: [],
    };
    const rendered =
      format === 'markdown'
        ? normalizeBlockText(renderNodeToMarkdown(root, baseHref, preserved))
        : normalizeBlockText(renderNodeToPlainText(root, preserved));
    const raw = restorePreservedBlocks(rendered, preserved);

    const totalChars = raw.length;
    const content = raw.slice(offset, offset + maxChars);

    return {
      title: String(doc?.title || ''),
      url: baseHref,
      selector: selector || '(auto)',
      format,
      found: true,
      totalChars,
      offset,
      returnedChars: content.length,
      hasMore: offset + content.length < totalChars,
      content,
    };
  }

  const api = {
    CONSENT_HOST_ID,
    detectChallengeInDocument,
    inspectDomInDocument,
    queryElementsInDocument,
    extractTextInDocument,
  };

  global.BrowserReaderExtractor = api;
  if (typeof module !== 'undefined' && module.exports) {
    module.exports = api;
  }
})(typeof globalThis !== 'undefined' ? globalThis : self);
