---
name: modern-web-guidance
description: Use Google Chrome's Modern Web Guidance for decisions about HTML, CSS, browser APIs, accessibility, performance, and browser compatibility in web frontends.
---

# Modern Web Guidance

Consult the relevant guide when designing, changing, or reviewing browser-native behavior, such as dialog focus, form validation, or responsive layouts. Use Context7 for version-specific library APIs such as React or MUI when it is available.

On Windows, run the official CLI with Node.js 22 or newer. Set `DISABLE_TELEMETRY` in each shell invocation that runs the CLI.

```powershell
$env:DISABLE_TELEMETRY = '1'
npx.cmd -y modern-web-guidance@1.0.0 search 'light dismiss dialog'
```

Use a short English query for one browser feature or interaction. Choose the relevant guide ID from the results and retrieve it.

```powershell
$env:DISABLE_TELEMETRY = '1'
npx.cmd -y modern-web-guidance@1.0.0 retrieve '<guide-id>'
```

If the CLI is unavailable or the search has no relevant match, browse the [official guide index](https://developer.chrome.com/docs/modern-web-guidance/guides). Check the guide against the project's supported browsers, shared components, and conventions before adopting a pattern. Preserve required keyboard and focus behavior and use fallbacks where the supported browsers require them.
