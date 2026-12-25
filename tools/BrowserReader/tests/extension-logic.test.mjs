import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { describe, it } from 'node:test';
import { ERROR_CODES, MAX_QUERY_ATTRS, normalizeUrlForMatch as protocolNormalizeUrlForMatch, validateToolArgs } from '../server/protocol.mjs';

const require = createRequire(import.meta.url);
const policy = require('../extension/policy.js');
const extractor = require('../extension/extractor.js');

function el(tag, attrs = {}, children = []) {
  const node = {
    nodeType: 1,
    tagName: tag.toUpperCase(),
    id: attrs.id || '',
    className: attrs.class || '',
    childNodes: children,
    get children() {
      return this.childNodes.filter((c) => c && c.nodeType === 1);
    },
    get textContent() {
      return this.childNodes.map((c) => (c.nodeType === 3 ? c.nodeValue : c.textContent)).join('');
    },
    get outerHTML() {
      const attrStr = Object.entries(attrs)
        .map(([k, v]) => ` ${k}="${v}"`)
        .join('');
      const inner = this.childNodes
        .map((c) => (c.nodeType === 3 ? c.nodeValue : c.outerHTML))
        .join('');
      return `<${tag}${attrStr}>${inner}</${tag}>`;
    },
    getAttribute(name) {
      return Object.hasOwn(attrs, name) ? attrs[name] : null;
    },
    closest(selector) {
      let cur = this;
      while (cur) {
        if (selector.startsWith('#') && cur.id === selector.slice(1)) return cur;
        cur = cur.parentNode || null;
      }
      return null;
    },
  };
  for (const child of children) {
    if (child && typeof child === 'object') child.parentNode = node;
  }
  return node;
}

function txt(value) {
  return { nodeType: 3, nodeValue: value, textContent: value };
}

function makeDoc({ title = 'Test Page', href = 'https://syosetu.org/novel/1/1.html', body, selectorMap = {} }) {
  return {
    title,
    location: { href },
    body,
    querySelector(sel) {
      if (Object.hasOwn(selectorMap, sel)) return selectorMap[sel];
      return null;
    },
    querySelectorAll(sel) {
      if (Object.hasOwn(selectorMap, sel)) {
        const val = selectorMap[sel];
        return Array.isArray(val) ? val : val ? [val] : [];
      }
      return [];
    },
  };
}

describe('Extension policy.js', () => {
  it('validates schemes, deny lists, wildcards, auto-allow, and cross-origin revocation', () => {
    const settings = {
      autoAllowDomains: ['syosetu.org', '*.docs.example.com'],
      denyDomains: [...policy.DEFAULT_DENY_DOMAINS],
      maxAiTabs: 3,
    };

    assert.equal(policy.classifyUrlPolicy('chrome://extensions/', settings), 'invalid_scheme');
    assert.equal(policy.classifyUrlPolicy('file:///C:/secret.txt', settings), 'invalid_scheme');
    assert.equal(policy.classifyUrlPolicy('https://mail.google.com/mail/u/0/', settings), 'denied');
    assert.equal(policy.classifyUrlPolicy('https://my.1password.com/vault', settings), 'denied');
    assert.equal(policy.classifyUrlPolicy('https://syosetu.org/novel/349137/30.html', settings), 'auto_allow');
    assert.equal(policy.classifyUrlPolicy('https://api.docs.example.com/v1', settings), 'auto_allow');
    assert.equal(policy.classifyUrlPolicy('https://new-site.example.org/', settings), 'ask');

    assert.equal(
      policy.shouldRevokeOnNavigation('https://syosetu.org', 'https://syosetu.org/novel/349137/31.html', settings),
      false,
    );
    assert.equal(
      policy.shouldRevokeOnNavigation('https://syosetu.org', 'https://api.docs.example.com/page', settings),
      false,
    );
    assert.equal(
      policy.shouldRevokeOnNavigation('https://syosetu.org', 'https://unknown.example/', settings),
      true,
    );
  });

  it('normalizes Japanese IDN domains to Punycode for deny/wildcard matching', () => {
    const idnSettings = {
      autoAllowDomains: [],
      denyDomains: ['例え.jp', '*.例え.jp'],
      maxAiTabs: 3,
    };
    assert.equal(policy.classifyUrlPolicy('https://例え.jp/secret', idnSettings), 'denied');
    assert.equal(policy.classifyUrlPolicy('https://sub.例え.jp/secret', idnSettings), 'denied');
    assert.equal(policy.classifyUrlPolicy('https://other.jp/', idnSettings), 'ask');
  });

  it('preserves SPA hash routes while stripping plain anchor fragments', () => {
    for (const fn of [policy.normalizeUrlForMatch, protocolNormalizeUrlForMatch]) {
      assert.notEqual(fn('https://spa.example/#/help'), fn('https://spa.example/#/settings'));
      assert.equal(fn('https://spa.example/#/help'), 'https://spa.example/#/help');
      assert.equal(fn('https://spa.example/#tab=1'), 'https://spa.example/#tab=1');
      assert.equal(fn('https://spa.example/page#section'), 'https://spa.example/page');
    }
  });

  it('merges settings deltas without overwriting denyDomains added in another window', () => {
    const base = {
      autoAllowDomains: ['a.example'],
      denyDomains: ['mail.google.com'],
      maxAiTabs: 3,
      bridgePortOverride: null,
      bridgeTokenOverride: '',
    };
    const latestFromOtherWindow = {
      ...base,
      denyDomains: ['mail.google.com', 'secret.example'],
    };
    const draftFromOlderWindow = {
      ...base,
      maxAiTabs: 5,
    };
    const merged = policy.mergeSettingsChanges(latestFromOtherWindow, base, draftFromOlderWindow, {
      addedAllow: [],
      removedAllow: [],
      addedDeny: [],
      removedDeny: [],
      resetDeny: false,
    });
    assert.equal(merged.maxAiTabs, 5);
    assert.deepEqual(merged.denyDomains, ['mail.google.com', 'secret.example']);
  });
});

describe('Extension extractor.js', () => {
  it('detects Cloudflare challenges and avoids false positives on normal pages', () => {
    const cfDoc = makeDoc({
      title: 'Just a moment...',
      body: el('body', {}, [txt('Checking your browser')]),
    });
    const cf = extractor.detectChallengeInDocument(cfDoc);
    assert.equal(cf.isChallenge, true);
    assert.equal(cf.provider, 'cloudflare');

    const normalDoc = makeDoc({
      title: '第30話 - ハーメルン',
      body: el('body', {}, [el('p', {}, [txt('本文'.repeat(300))])]),
      selectorMap: { 'input[name="cf-turnstile-response"]': el('input') },
    });
    assert.equal(extractor.detectChallengeInDocument(normalDoc).isChallenge, false);

    // 通常記事のタイトルに Just a moment が含まれても確認要素・間質本文が無ければ誤検知しない
    const articleTitleDoc = makeDoc({
      title: 'Just a moment: thinking about design',
      body: el('body', {}, [el('p', {}, [txt('This is a regular technical article explaining UI polish and readability.')])]),
    });
    assert.equal(extractor.detectChallengeInDocument(articleTitleDoc).isChallenge, false);
  });

  it('truncates oversized attribute values in queryElementsInDocument', () => {
    const hugeSrc = `data:image/png;base64,${'A'.repeat(20000)}`;
    const img = el('img', { src: hugeSrc }, []);
    const doc = makeDoc({
      body: el('body', {}, [img]),
      selectorMap: { img: [img] },
    });
    const resDefault = extractor.queryElementsInDocument(doc, { selector: 'img', attrs: ['src'] });
    assert.equal(resDefault.elements[0].attrs.src.length, 1001);
    assert.ok(resDefault.elements[0].attrs.src.endsWith('…'));

    const resCustom = extractor.queryElementsInDocument(doc, { selector: 'img', attrs: ['src'], maxAttrChars: 200 });
    assert.equal(resCustom.elements[0].attrs.src.length, 201);
    assert.ok(resCustom.elements[0].attrs.src.endsWith('…'));
  });

  it('caps attribute count and enforces total serialized response size budget', () => {
    const manyAttrs = {};
    const attrNames = [];
    for (let i = 0; i < 30; i += 1) {
      const name = `data-a-${i}`;
      manyAttrs[name] = 'X'.repeat(300);
      attrNames.push(name);
    }
    const items = [
      el('div', manyAttrs, [txt('one')]),
      el('div', manyAttrs, [txt('two')]),
      el('div', manyAttrs, [txt('three')]),
    ];
    const doc = makeDoc({
      body: el('body', {}, items),
      selectorMap: { div: items },
    });

    const capped = extractor.queryElementsInDocument(doc, {
      selector: 'div',
      attrs: attrNames,
      maxAttrChars: 200,
      maxTotalChars: 5000,
    });
    assert.equal(Object.keys(capped.elements[0].attrs).length, MAX_QUERY_ATTRS);
    assert.equal(capped.truncated, true);
    assert.equal(capped.truncatedBySize, true);
    assert.ok(JSON.stringify(capped).length <= 5000);

    assert.throws(
      () =>
        validateToolArgs('browser_query_elements', {
          tab_id: 'c1:1',
          selector: 'div',
          attrs: attrNames,
        }),
      (err) => err.code === ERROR_CODES.INVALID_PARAMS,
    );
  });

  it('bounds full serialized response even with oversized element IDs in queryElements and inspectDom', () => {
    const hugeId = 'id-'.repeat(100000); // 300,000 chars
    const hugeNode = el('div', { id: hugeId, class: 'cls-'.repeat(5000) }, [txt('body')]);
    const doc = makeDoc({
      title: 'T'.repeat(2000),
      href: `https://example.com/${'p'.repeat(3000)}`,
      body: el('body', {}, [hugeNode]),
      selectorMap: { div: [hugeNode] },
    });

    const qDefault = extractor.queryElementsInDocument(doc, { selector: 'div' });
    assert.ok(JSON.stringify(qDefault).length <= 256 * 1024);
    assert.ok(qDefault.elements[0].id.length <= 201);

    const dDefault = extractor.inspectDomInDocument(doc, { selector: 'body' });
    assert.ok(JSON.stringify(dDefault).length <= 256 * 1024);

    // 外枠が上限に収まる文書で maxTotalChars 境界の縮小・打ち切りも検証
    const tightDoc = makeDoc({
      title: 'T',
      href: 'https://example.com/',
      body: el('body', {}, [hugeNode]),
      selectorMap: { div: [hugeNode] },
    });
    const qTightSmall = extractor.queryElementsInDocument(tightDoc, { selector: 'div', maxTotalChars: 400 });
    assert.equal(qTightSmall.truncated, true);
    assert.equal(qTightSmall.truncatedBySize, true);
    assert.ok(JSON.stringify(qTightSmall).length <= 400);

    const dTightSmall = extractor.inspectDomInDocument(tightDoc, { selector: 'body', maxTotalChars: 220 });
    assert.equal(dTightSmall.truncated, true);
    assert.equal(dTightSmall.truncatedBySize, true);
    assert.ok(JSON.stringify(dTightSmall).length <= 220);
  });

  it('inspects DOM, queries elements, extracts Markdown/text, and excludes consent bar', () => {
    const consent = el('div', { id: extractor.CONSENT_HOST_ID }, [el('button', {}, [txt('許可')])]);
    const link = el('a', { href: '/?mode=review&nid=1&volume=30' }, [txt('感想')]);
    const h1 = el('h1', {}, [txt('タイトル')]);
    const p = el('p', {}, [txt('本文テスト '), link]);
    const script = el('script', {}, [txt('secret()')]);
    const article = el('article', { id: 'main', class: 'ss' }, [h1, p, script]);
    const body = el('body', {}, [consent, article]);

    const doc = makeDoc({
      title: '作品ページ',
      href: 'https://syosetu.org/novel/1/30.html',
      body,
      selectorMap: {
        article,
        'a[href]': [link, el('a', { href: '#inside-consent' }, [txt('バー内リンク')])],
      },
    });
    // 2番目のリンクは同意バー配下として擬似的に設定
    doc.querySelectorAll('a[href]')[1].parentNode = consent;

    const inspected = extractor.inspectDomInDocument(doc, { selector: 'body', maxDepth: 4, maxNodes: 100 });
    assert.equal(inspected.found, true);
    assert.match(inspected.tree, /<article id="main" class="ss">/);
    assert.doesNotMatch(inspected.tree, /__ai_skills_browser_reader_consent__/);
    assert.doesNotMatch(inspected.tree, /<script/);

    const queried = extractor.queryElementsInDocument(doc, { selector: 'a[href]', attrs: ['href'], includeHtml: true });
    assert.equal(queried.totalMatches, 1);
    assert.equal(queried.elements[0].text, '感想');
    assert.equal(queried.elements[0].attrs.href, '/?mode=review&nid=1&volume=30');

    const md = extractor.extractTextInDocument(doc, { format: 'markdown', maxChars: 20, offset: 0 });
    assert.equal(md.found, true);
    assert.equal(md.hasMore, true);
    assert.match(md.content, /# タイトル/);

    const mdFull = extractor.extractTextInDocument(doc, { format: 'markdown', maxChars: 500, offset: 0 });
    assert.match(mdFull.content, /\[感想\]\(https:\/\/syosetu\.org\/\?mode=review&nid=1&volume=30\)/);
    assert.doesNotMatch(mdFull.content, /許可/);
  });

  it('preserves Python indentation inside pre blocks in both markdown and text formats', () => {
    const pre = el('pre', {}, [el('code', {}, [txt('def hello():\n    print("hi")\n        return 1\n')])]);
    const doc = makeDoc({
      body: el('body', {}, [el('p', {}, [txt('Sample')]), pre]),
    });

    const md = extractor.extractTextInDocument(doc, { format: 'markdown' });
    assert.match(md.content, /```\ndef hello\(\):\n {4}print\("hi"\)\n {8}return 1\n```/);

    const plain = extractor.extractTextInDocument(doc, { format: 'text' });
    assert.match(plain.content, /def hello\(\):\n {4}print\("hi"\)\n {8}return 1/);
  });

  it('returns structured INVALID_PARAMS error metadata on invalid CSS selectors', () => {
    const doc = {
      title: 'Err',
      location: { href: 'https://err.example/' },
      body: el('body', {}, []),
      querySelector() {
        throw new Error('SyntaxError');
      },
      querySelectorAll() {
        throw new Error('SyntaxError');
      },
    };
    assert.equal(extractor.inspectDomInDocument(doc, { selector: '[' }).__errorCode, 'INVALID_PARAMS');
    assert.equal(extractor.queryElementsInDocument(doc, { selector: '[' }).__errorCode, 'INVALID_PARAMS');
    assert.equal(extractor.extractTextInDocument(doc, { selector: '[' }).__errorCode, 'INVALID_PARAMS');
  });
});
