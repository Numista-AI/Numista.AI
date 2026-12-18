#!/usr/bin/env node
/**
 * first_60s_audit.mjs — KMA5 Phase 1 Read-Only First-60-Seconds Preview Audit
 *
 * Governance & Hard Locks (KMA5 v1.0 / 4e1c5c66 + GEM Review Notes M1-M5):
 *   - Strictly read-only preview harness ($0 extra spend, zero new packages, zero mutations).
 *   - Fail-closed exit 2 on live hosts (numista.ai, numista-vault.web.app, bare or numeric Cloud Run)
 *     or any TEST_USER_EMAIL other than grokbot@numista.ai (zero AJ or customer account touches).
 *   - Active page.route() interceptor aborts any live-host traffic or mutating backend/Firestore writes.
 *   - If an ephemeral anonymous guest session is ever added in a future phase, auth.currentUser.delete()
 *     cleanup is mandatory before exit; default Phase 1 uses Demo Vault + read-only grokbot@numista.ai.
 *   - Measures both DOM LCP (T_dom_lcp_ms) and Flutter Web meaningful semantic-ready paint (T_lcp_ms)
 *     since CanvasKit <canvas> often omits or under-reports standard DOM LCP.
 */

import fs from 'fs';
import path from 'path';
import os from 'os';
import { fileURLToPath } from 'url';
import { createRequire } from 'module';

const require = createRequire(import.meta.url);
const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

function loadPlaywright() {
  const candidates = [
    path.resolve(__dirname, '../../node_modules/playwright'),
    'C:\\Users\\ericd\\Documents\\MyVertexProject\\node_modules\\playwright',
  ];
  for (const cand of candidates) {
    if (fs.existsSync(cand)) {
      return require(cand);
    }
  }
  return require('playwright');
}

function parseDotEnvIfUnset(envPath) {
  if (!fs.existsSync(envPath)) return;
  const lines = fs.readFileSync(envPath, 'utf8').split(/\r?\n/);
  for (const rawLine of lines) {
    const line = rawLine.trim();
    if (!line || line.startsWith('#')) continue;
    const eqIdx = line.indexOf('=');
    if (eqIdx <= 0) continue;
    const key = line.slice(0, eqIdx).trim();
    let val = line.slice(eqIdx + 1).trim();
    if ((val.startsWith('"') && val.endsWith('"')) || (val.startsWith("'") && val.endsWith("'"))) {
      val = val.slice(1, -1);
    }
    if (process.env[key] === undefined || process.env[key] === '') {
      process.env[key] = val;
    }
  }
}

function parseArgs(argv) {
  const args = {};
  for (let i = 2; i < argv.length; i++) {
    const token = argv[i];
    if (!token.startsWith('--')) continue;
    const key = token.slice(2);
    const next = argv[i + 1];
    if (next !== undefined && !next.startsWith('--')) {
      args[key] = next;
      i++;
    } else {
      args[key] = 'true';
    }
  }
  return args;
}

function validateGuards(previewUrlRaw, expectedTagRaw) {
  const previewUrl = (previewUrlRaw ?? '').trim().replace(/\/+$/, '');
  const expectedTag = (expectedTagRaw ?? 'vetcerttest').trim();

  if (!previewUrl) {
    console.error('ABORT(2): Missing required --preview-url');
    process.exit(2);
  }

  let parsedUrl;
  try {
    parsedUrl = new URL(previewUrl);
  } catch {
    console.error(`ABORT(2): Invalid --preview-url: ${previewUrl}`);
    process.exit(2);
  }

  const host = parsedUrl.hostname.toLowerCase();
  const blockedHosts = new Set([
    'numista.ai',
    'www.numista.ai',
    'numista-vault.web.app',
    'numista-backend-qntvrqvxma-uc.a.run.app',
    'numista-backend-568985927038.us-central1.run.app',
    'numista-scan-service-568985927038.us-central1.run.app',
  ]);
  if (blockedHosts.has(host) || /^\S*-\d+\.us-central1\.run\.app$/.test(host) || parsedUrl.protocol !== 'https:') {
    console.error(`ABORT(2): Live or insecure host rejected: ${host}`);
    process.exit(2);
  }

  const previewHostRegex = /^numista-vault--[a-z0-9-]+-[a-z0-9]+\.web\.app$/;
  if (!previewHostRegex.test(host)) {
    console.error(`ABORT(2): Host "${host}" does not match preview allowlist ${previewHostRegex}`);
    process.exit(2);
  }

  if (!/^[a-z0-9-]{3,32}$/.test(expectedTag)) {
    console.error(`ABORT(2): Invalid --expected-tag: ${expectedTag}`);
    process.exit(2);
  }

  const email = (process.env.TEST_USER_EMAIL ?? '').trim().toLowerCase();
  const password = (process.env.TEST_USER_PASSWORD ?? '');
  if (email !== 'grokbot@numista.ai' || !password) {
    console.error('ABORT(2): TEST_USER_EMAIL must equal "grokbot@numista.ai" and TEST_USER_PASSWORD must be set.');
    process.exit(2);
  }

  return { previewUrl, host, expectedTag, email, password };
}

function isBenignNoise(text) {
  const s = String(text || '');
  return (
    s.includes('firestore.googleapis.com') &&
    (s.includes('ERR_ABORTED') || s.includes('Listen/channel') || s.includes('net::ERR_ABORTED'))
  );
}

async function attachGuardsAndListeners(page, expectedTag, report) {
  await page.addInitScript(() => {
    window.__kma5DomLcpMs = 0;
    try {
      const po = new PerformanceObserver((list) => {
        const entries = list.getEntries();
        if (entries.length > 0) {
          const last = entries[entries.length - 1];
          window.__kma5DomLcpMs = Math.round(last.startTime || 0);
        }
      });
      po.observe({ type: 'largest-contentful-paint', buffered: true });
    } catch {
      // Unsupported in some environments
    }
  });

  await page.route('**/*', async (route) => {
    const req = route.request();
    const urlStr = req.url();
    const method = req.method().toUpperCase();
    let u;
    try {
      u = new URL(urlStr);
    } catch {
      return route.continue();
    }
    const h = u.hostname.toLowerCase();

    if (h === 'numista.ai' || h === 'www.numista.ai' || h === 'numista-vault.web.app') {
      report.live_backend_calls.push({ method, url: urlStr });
      return route.abort('blockedbyclient');
    }

    if (h.endsWith('.a.run.app') || h.endsWith('.run.app')) {
      if (!h.startsWith(`${expectedTag}---`)) {
        report.live_backend_calls.push({ method, url: urlStr });
        return route.abort('blockedbyclient');
      }
      if (['POST', 'PUT', 'PATCH', 'DELETE'].includes(method) && !u.pathname.includes('/api/auth')) {
        report.blocked_write_attempts.push({ method, url: urlStr });
        return route.abort('blockedbyclient');
      }
    }

    if (h === 'firestore.googleapis.com' && (urlStr.includes(':commit') || urlStr.includes(':write') || urlStr.includes(':batchWrite'))) {
      report.blocked_write_attempts.push({ method, url: urlStr });
      return route.abort('blockedbyclient');
    }

    return route.continue();
  });

  page.on('console', (msg) => {
    if (msg.type() === 'error') {
      const txt = msg.text();
      if (!isBenignNoise(txt)) {
        report.console_errors.push(txt);
      }
    }
  });
  page.on('pageerror', (err) => {
    report.page_errors.push(String(err));
  });
  page.on('response', (resp) => {
    const st = resp.status();
    const u = resp.url();
    if (st >= 400 && u.includes('.a.run.app') && !isBenignNoise(u)) {
      report.http_errors.push({ status: st, url: u });
    }
  });
}

async function activateFlutterSemantics(page) {
  const already = await page.evaluate(() => Boolean(document.querySelector('flt-semantics')));
  if (already) return;
  try {
    await page.waitForSelector('flt-semantics-placeholder', { timeout: 12000 });
    await page.evaluate(() => {
      const ph = document.querySelector('flt-semantics-placeholder');
      if (ph) ph.click();
    });
    await page.waitForTimeout(450);
  } catch {
    // Semantics may already be active
  }
}

async function readSemanticsNodes(page) {
  return page.evaluate(() => {
    const nodes = [];
    document.querySelectorAll('flt-semantics, [aria-label], button, a').forEach((el) => {
      const lbl = (el.getAttribute('aria-label') || '').trim();
      const txt = (el.innerText || el.textContent || '').trim();
      const label = lbl || txt;
      if (!label) return;
      const r = el.getBoundingClientRect();
      nodes.push({
        label,
        left: Math.round(r.left),
        top: Math.round(r.top),
        right: Math.round(r.right),
        bottom: Math.round(r.bottom),
        width: Math.round(r.width),
        height: Math.round(r.height),
      });
    });
    return nodes;
  });
}

async function readSemanticsText(page) {
  const nodes = await readSemanticsNodes(page);
  return nodes.map((n) => n.label).join('\n');
}

async function clickSemanticByPattern(page, pattern, maxY = 9999, maxX = 9999) {
  const box = await page.evaluate(({ src, limY, limX }) => {
    const re = new RegExp(src, 'i');
    const els = Array.from(document.querySelectorAll('flt-semantics, [role="button"], button, a, [aria-label]'));
    const matches = [];
    for (const el of els) {
      const lbl = (el.getAttribute('aria-label') || el.innerText || el.textContent || '').trim();
      if (lbl && re.test(lbl)) {
        const r = el.getBoundingClientRect();
        if (r.width > 0 && r.height > 0 && r.bottom > 10 && r.top < window.innerHeight && r.top < limY && r.left < limX) {
          matches.push({ lbl, x: r.left + r.width / 2, y: Math.min(r.top + r.height / 2, limY - 4), area: r.width * r.height });
        }
      }
    }
    if (!matches.length) return null;
    matches.sort((a, b) => a.area - b.area);
    return matches[0];
  }, { src: pattern.source, limY: maxY, limX: maxX });
  if (!box) return null;
  await page.mouse.click(box.x, box.y);
  return box.lbl;
}

async function waitForTextRegex(page, regex, timeoutMs = 20000, scrollMain = false) {
  const deadline = Date.now() + timeoutMs;
  let scrolled = 0;
  while (Date.now() < deadline) {
    await activateFlutterSemantics(page);
    const txt = await readSemanticsText(page);
    const m = txt.match(regex);
    if (m) return { match: m, text: txt };
    if (scrollMain && scrolled < 8) {
      await page.mouse.move(780, 420);
      await page.mouse.wheel(0, 420);
      scrolled++;
    }
    await page.waitForTimeout(400);
  }
  const txt = await readSemanticsText(page);
  return { match: null, text: txt };
}

async function scrollAndClickLeftSidebar(page, pattern, scrollX = 110, scrollY = 340, maxScrolls = 5) {
  await page.mouse.move(scrollX, scrollY);
  for (let w = 0; w < 4; w++) {
    await page.mouse.wheel(0, -350);
    await page.waitForTimeout(70);
  }
  await page.waitForTimeout(120);
  for (let i = 0; i <= maxScrolls; i++) {
    await activateFlutterSemantics(page);
    const clicked = await clickSemanticByPattern(page, pattern, 515, 250);
    if (clicked) return clicked;
    if (i < maxScrolls) {
      await page.mouse.move(scrollX, scrollY);
      await page.mouse.wheel(0, 220);
      await page.waitForTimeout(200);
    }
  }
  return null;
}

async function main() {
  const args = parseArgs(process.argv);
  const envCandidates = args.env
    ? [path.resolve(args.env)]
    : [
        path.resolve(__dirname, '../.env'),
        'C:\\Users\\ericd\\Documents\\MyVertexProject\\numista_tests\\.env',
      ];
  const envFile = envCandidates.find((p) => fs.existsSync(p));
  if (envFile) parseDotEnvIfUnset(envFile);

  const cfg = validateGuards(args['preview-url'], args['expected-tag']);
  const outDir = path.resolve(args['out-dir'] || path.join(os.tmpdir(), 'kma5_first_60s_audit'));
  fs.mkdirSync(outDir, { recursive: true });

  const report = {
    started_utc: new Date().toISOString(),
    preview_url: cfg.previewUrl,
    expected_tag: cfg.expectedTag,
    phase: 'Phase 1 Automated Preview Audit (Read-Only)',
    T_lcp_ms: null,
    T_lcp_mobile_ms: null,
    T_lcp_desktop_ms: null,
    T_dom_lcp_ms: null,
    T_demo_ready_ms: null,
    viewport_fold_checks: {},
    zoom200_terms_check: {},
    grokbot_start_count: null,
    grokbot_end_count: null,
    grokbot_home_truncations: [],
    grokbot_collection_truncations: [],
    live_backend_calls: [],
    blocked_write_attempts: [],
    console_errors: [],
    page_errors: [],
    http_errors: [],
    passed: false,
  };

  const { chromium } = loadPlaywright();
  const browser = await chromium.launch({ headless: true });

  try {
    // 1. Cold Landing Timing at 390x844 Mobile
    {
      const ctxMob = await browser.newContext({ viewport: { width: 390, height: 844 } });
      const page = await ctxMob.newPage();
      await attachGuardsAndListeners(page, cfg.expectedTag, report);
      const t0 = Date.now();
      await page.goto(`${cfg.previewUrl}/`, { waitUntil: 'domcontentloaded', timeout: 30000 });
      const readyMob = await waitForTextRegex(page, /Continue with Google/i, 25000, false);
      report.T_lcp_mobile_ms = readyMob.match ? Date.now() - t0 : null;
      report.T_dom_lcp_ms = await page.evaluate(() => window.__kma5DomLcpMs || 0);
      await page.screenshot({ path: path.join(outDir, 'kma5_landing_390.png') });
      await ctxMob.close();
    }

    // 2. Cold Landing Timing at 1280x720 Desktop + 1024x700 / 1440x800 Fold Sanity
    {
      const ctxDesk = await browser.newContext({ viewport: { width: 1280, height: 720 } });
      const page = await ctxDesk.newPage();
      await attachGuardsAndListeners(page, cfg.expectedTag, report);
      const t0 = Date.now();
      await page.goto(`${cfg.previewUrl}/`, { waitUntil: 'domcontentloaded', timeout: 30000 });
      const readyDesk = await waitForTextRegex(page, /Continue with Google/i, 25000, false);
      report.T_lcp_desktop_ms = readyDesk.match ? Date.now() - t0 : null;
      report.T_lcp_ms = report.T_lcp_desktop_ms ?? report.T_lcp_mobile_ms;
      const domLcpDesk = await page.evaluate(() => window.__kma5DomLcpMs || 0);
      if (!report.T_dom_lcp_ms && domLcpDesk) report.T_dom_lcp_ms = domLcpDesk;

      await page.screenshot({ path: path.join(outDir, 'kma5_landing_1280.png') });

      for (const [name, w, h] of [['1280x720', 1280, 720], ['1024x700', 1024, 700], ['1440x800', 1440, 800]]) {
        await page.setViewportSize({ width: w, height: h });
        await page.waitForTimeout(350);
        await activateFlutterSemantics(page);
        const nodes = await readSemanticsNodes(page);
        const ctas = nodes.filter((n) => /Continue with Google|Explore Demo Vault|Create My Account/i.test(n.label) && n.width > 40);
        const maxBottom = ctas.reduce((acc, n) => Math.max(acc, n.bottom), 0);
        const overflow = await page.evaluate(() => document.documentElement.scrollWidth > window.innerWidth + 1);
        report.viewport_fold_checks[name] = {
          cta_count: ctas.length,
          max_cta_bottom: maxBottom,
          above_fold_700: maxBottom > 0 && maxBottom <= 700,
          horizontal_overflow: overflow,
        };
      }
      await ctxDesk.close();
    }

    // 3. Effective 200% Zoom Terms Agreement Line Check (640x360 @ deviceScaleFactor 2)
    {
      const ctxZoom = await browser.newContext({ viewport: { width: 640, height: 360 }, deviceScaleFactor: 2 });
      const page = await ctxZoom.newPage();
      await attachGuardsAndListeners(page, cfg.expectedTag, report);
      await page.goto(`${cfg.previewUrl}/`, { waitUntil: 'domcontentloaded', timeout: 30000 });
      await waitForTextRegex(page, /Continue with Google|Explore Demo Vault/i, 25000, false);

      // Scroll down inside the Flutter scroll view until the Terms line is in the visible 360px viewport
      let termsNodes = [];
      for (let s = 0; s < 16; s++) {
        await activateFlutterSemantics(page);
        const nodes = await readSemanticsNodes(page);
        termsNodes = nodes.filter((n) => /I agree to the Numista|Terms of Use|Privacy Policy/i.test(n.label));
        const inView = termsNodes.some((n) => n.top >= 10 && n.top < 320 && n.height > 0);
        if (inView) break;
        await page.mouse.move(320, 220);
        await page.mouse.wheel(0, 180);
        await page.waitForTimeout(180);
      }

      const distinctTerms = termsNodes.filter((n) => n.width > 10 && n.height > 0 && n.height < 140);
      let overlap = false;
      for (let i = 0; i < distinctTerms.length; i++) {
        for (let j = i + 1; j < distinctTerms.length; j++) {
          const a = distinctTerms[i];
          const b = distinctTerms[j];
          const aContainsB = a.left <= b.left && a.top <= b.top && a.right >= b.right && a.bottom >= b.bottom;
          const bContainsA = b.left <= a.left && b.top <= a.top && b.right >= a.right && b.bottom >= a.bottom;
          if (aContainsB || bContainsA) continue;
          const xOv = a.left < b.right && a.right > b.left;
          const yOv = a.top < b.bottom && a.bottom > b.top;
          if (xOv && yOv && a.label !== b.label) {
            overlap = true;
          }
        }
      }
      report.zoom200_terms_check = {
        matched_nodes: distinctTerms.map((n) => ({ label: n.label, left: n.left, top: n.top, right: n.right, bottom: n.bottom, height: n.height })),
        semantic_overlap_detected: overlap,
        screenshot: 'kma5_zoom200_terms.png',
      };
      await page.screenshot({ path: path.join(outDir, 'kma5_zoom200_terms.png') });
      await ctxZoom.close();
    }

    // 4. Zero-Signup Explore Demo Vault Flow Timing (1280x720)
    {
      const ctxDemo = await browser.newContext({ viewport: { width: 1280, height: 720 } });
      const page = await ctxDemo.newPage();
      await attachGuardsAndListeners(page, cfg.expectedTag, report);
      await page.goto(`${cfg.previewUrl}/`, { waitUntil: 'domcontentloaded', timeout: 30000 });
      await waitForTextRegex(page, /Explore Demo Vault/i, 25000, false);
      await page.waitForTimeout(400);
      const tDemo0 = Date.now();
      let clickedDemo = await clickSemanticByPattern(page, /Explore Demo Vault/i);
      if (!clickedDemo) throw new Error('Explore Demo Vault CTA could not be clicked');
      await page.waitForTimeout(1200);
      const midText = await readSemanticsText(page);
      if (/Explore Demo Vault/i.test(midText)) {
        // Fallback: dispatch DOM click directly on the matching role=button semantics node
        await page.evaluate(() => {
          const btn = Array.from(document.querySelectorAll('flt-semantics[role="button"], [role="button"], button'))
            .find((el) => /Explore Demo Vault/i.test(el.getAttribute('aria-label') || el.innerText || ''));
          if (btn) btn.click();
        });
      }
      const demoReady = await waitForTextRegex(
        page,
        /What should I call you|Browse my collection|Add to collection|My Collection|Collection value|Sign Out|Demo Mode|Exit Demo|\(\s*\d+\s+of\s+\d+\s*\)/i,
        30000,
        false,
      );
      if (!demoReady.match) {
        console.error('DEMO_DEBUG clicked=' + JSON.stringify(clickedDemo) + ' text=' + JSON.stringify(demoReady.text.slice(0, 600)));
      }
      if (/What should I call you/i.test(demoReady.text)) {
        const skipped = await clickSemanticByPattern(page, /^Skip$/i);
        if (!skipped) await page.keyboard.press('Escape');
        await waitForTextRegex(page, /Browse my collection|My Collection|Add to collection/i, 12000, false);
      }
      if (/Browse my collection/i.test(await readSemanticsText(page))) {
        await clickSemanticByPattern(page, /Browse my collection/i);
        await waitForTextRegex(page, /My Collection|Add to collection|\(\s*\d+\s+of\s+\d+\s*\)/i, 15000, false);
      }
      report.T_demo_ready_ms = demoReady.match ? Date.now() - tDemo0 : null;
      await page.screenshot({ path: path.join(outDir, 'kma5_demo_vault_1280.png') });
      await ctxDemo.close();
    }

    // 5. Read-Only Signed-In grokbot@numista.ai Home & My Collection Truncation Audit
    {
      const ctxAuth = await browser.newContext({ viewport: { width: 1280, height: 720 } });
      const page = await ctxAuth.newPage();
      await attachGuardsAndListeners(page, cfg.expectedTag, report);
      await page.goto(`${cfg.previewUrl}/`, { waitUntil: 'domcontentloaded', timeout: 30000 });
      await page.waitForFunction(
        () =>
          typeof window.firebase_auth !== 'undefined' &&
          (window.firebase_core?.getApps?.() ?? []).length > 0,
        { timeout: 25000 },
      );

      await page.evaluate(
        async ({ em, pw }) => {
          const auth = window.firebase_auth.getAuth();
          await window.firebase_auth.signInWithEmailAndPassword(auth, em, pw);
        },
        { em: cfg.email, pw: cfg.password },
      );

      const intro = await waitForTextRegex(page, /What should I call you|Browse my collection|My Collection|ESTIMATED PORTFOLIO/i, 20000, false);
      if (/What should I call you/i.test(intro.text)) {
        const skipped = await clickSemanticByPattern(page, /^Skip$/i);
        if (!skipped) await page.keyboard.press('Escape');
        await waitForTextRegex(page, /Browse my collection|My Collection|ESTIMATED PORTFOLIO/i, 12000, false);
      }
      if (/Browse my collection/i.test(await readSemanticsText(page))) {
        await clickSemanticByPattern(page, /^Browse my collection/i);
        await page.waitForTimeout(800);
        if (/What should I call you/i.test(await readSemanticsText(page))) {
          const skipped2 = await clickSemanticByPattern(page, /^Skip$/i);
          if (!skipped2) await page.keyboard.press('Escape');
          await page.waitForTimeout(600);
        }
      }

      // Check My Collection start count and ellipsis truncations
      const colStart = await waitForTextRegex(page, /\(\s*\d+\s+of\s+(\d+)\s*\)/i, 20000, true);
      report.grokbot_start_count = colStart.match ? parseInt(colStart.match[1], 10) : null;
      await page.screenshot({ path: path.join(outDir, 'kma5_grokbot_collection.png') });
      const colNodes = await readSemanticsNodes(page);
      report.grokbot_collection_truncations = colNodes
        .map((n) => n.label)
        .filter((lbl) => /…|\.\.\./.test(lbl) && !/^Type or say/i.test(lbl))
        .slice(0, 20);

      // Navigate to Home Dashboard via left sidebar to inspect summary cards
      const clickedHome = await scrollAndClickLeftSidebar(page, /^Home$/i);
      if (clickedHome) {
        await waitForTextRegex(page, /ESTIMATED POR|COIN COLLECT|View all|Vault Overview/i, 15000, false);
      }
      const homeNodes = await readSemanticsNodes(page);
      report.grokbot_home_truncations = homeNodes
        .map((n) => n.label)
        .filter((lbl) => /…|\.\.\.|View all|ESTIMATED POR|COIN COLLECT|PAPER BANKNO|U\.S\. CURRENCY/i.test(lbl))
        .slice(0, 25);
      await page.screenshot({ path: path.join(outDir, 'kma5_grokbot_home.png') });

      // Navigate back to My Collection to verify zero mutations (end count == start count)
      await scrollAndClickLeftSidebar(page, /^My Collection$/i);
      const colEnd = await waitForTextRegex(page, /\(\s*\d+\s+of\s+(\d+)\s*\)/i, 18000, false);
      report.grokbot_end_count = colEnd.match ? parseInt(colEnd.match[1], 10) : null;

      await ctxAuth.close();
    }

    report.passed =
      typeof report.T_lcp_ms === 'number' &&
      report.T_lcp_ms > 0 &&
      typeof report.T_demo_ready_ms === 'number' &&
      report.T_demo_ready_ms > 0 &&
      report.live_backend_calls.length === 0 &&
      report.blocked_write_attempts.length === 0 &&
      report.console_errors.length === 0 &&
      report.page_errors.length === 0 &&
      report.http_errors.length === 0 &&
      report.grokbot_start_count !== null &&
      report.grokbot_start_count === report.grokbot_end_count;
  } finally {
    await browser.close();
  }

  const reportPath = path.join(outDir, 'first_60s_audit_report.json');
  fs.writeFileSync(reportPath, JSON.stringify(report, null, 2));
  console.log(JSON.stringify({
    passed: report.passed,
    T_lcp_ms: report.T_lcp_ms,
    T_lcp_mobile_ms: report.T_lcp_mobile_ms,
    T_lcp_desktop_ms: report.T_lcp_desktop_ms,
    T_dom_lcp_ms: report.T_dom_lcp_ms,
    T_demo_ready_ms: report.T_demo_ready_ms,
    grokbot_start_count: report.grokbot_start_count,
    grokbot_end_count: report.grokbot_end_count,
    live_backend_calls: report.live_backend_calls.length,
    blocked_write_attempts: report.blocked_write_attempts.length,
    console_errors: report.console_errors.length,
    report_path: reportPath,
  }, null, 2));
  process.exit(report.passed ? 0 : 1);
}

main().catch((err) => {
  console.error('KMA5_AUDIT_FATAL:', err);
  process.exit(1);
});
