#!/usr/bin/env node
/**
 * pre_ft_preview_smoke.mjs — KMA2 Mandatory ~60s Read-Only Signed-In Preview Smoke
 *
 * Governance & Hard Locks (KMA2 v1.0 / 188d75f6 + GEM Review Notes M1-M5):
 *   - Preview-only & strictly read-only ($0 extra spend, zero writes to grokbot@numista.ai).
 *   - Never targets live production (numista.ai, numista-vault.web.app, bare Cloud Run hosts,
 *     or numeric Cloud Run hosts numista-backend-568985927038 / numista-scan-service-568985927038).
 *   - Enforces TEST_USER_EMAIL === 'grokbot@numista.ai' (zero AJ or customer account touches).
 *   - Never writes auth tokens inside the repo tree (keeps Firebase auth strictly in memory).
 *   - Standing holds (41b8bd5f, 1799 $5, 19-20 Nov, DEC-025 e4deffb0), SSL intact, and sole live
 *     deployer Deployment Agent Handover (bfb52576) respected. Cloud Run scaling flags N/A (local tool).
 *   - Never replaces Field Tester (824651c6) independent P28 verification.
 */

import fs from 'fs';
import path from 'path';
import os from 'os';
import crypto from 'crypto';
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

function validateSafetyGuards(previewUrlRaw, expectedTagRaw, expectedShaRaw) {
  const previewUrl = (previewUrlRaw ?? '').trim().replace(/\/+$/, '');
  const expectedTag = (expectedTagRaw ?? '').trim();
  const expectedSha = (expectedShaRaw ?? '').trim().toLowerCase();

  if (!previewUrl || !expectedTag || !expectedSha) {
    console.error('ABORT(2): Required flags: --preview-url, --expected-sha, --expected-tag');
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
  const blockedLiveHosts = new Set([
    'numista.ai',
    'www.numista.ai',
    'numista-vault.web.app',
    'numista-backend-qntvrqvxma-uc.a.run.app',
    'numista-backend-568985927038.us-central1.run.app',
    'numista-scan-service-568985927038.us-central1.run.app',
  ]);
  if (blockedLiveHosts.has(host) || parsedUrl.protocol !== 'https:') {
    console.error(`ABORT(2): Blocked live or insecure URL host: ${host}`);
    process.exit(2);
  }

  const previewHostRegex = /^numista-vault--[a-z0-9-]+-[a-z0-9]+\.web\.app$/;
  if (!previewHostRegex.test(host)) {
    console.error(`ABORT(2): Host "${host}" does not match Firebase preview channel regex ${previewHostRegex}`);
    process.exit(2);
  }

  if (!/^[a-z0-9-]{3,32}$/.test(expectedTag)) {
    console.error(`ABORT(2): Invalid --expected-tag: ${expectedTag}`);
    process.exit(2);
  }

  const email = (process.env.TEST_USER_EMAIL ?? '').trim().toLowerCase();
  const password = (process.env.TEST_USER_PASSWORD ?? '');
  if (email !== 'grokbot@numista.ai' || !password) {
    console.error('ABORT(2): TEST_USER_EMAIL must equal "grokbot@numista.ai" and TEST_USER_PASSWORD must be non-empty.');
    process.exit(2);
  }

  return { previewUrl, host, expectedTag, expectedSha, email, password };
}

function isBenignConsoleOrNetworkNoise(text) {
  const s = String(text || '');
  return (
    s.includes('firestore.googleapis.com') &&
    (s.includes('ERR_ABORTED') || s.includes('Listen/channel') || s.includes('net::ERR_ABORTED'))
  );
}

async function activateFlutterSemantics(page) {
  try {
    await page.waitForSelector('flt-semantics-placeholder', { timeout: 10000 });
    await page.evaluate(() => {
      const ph = document.querySelector('flt-semantics-placeholder');
      if (ph) ph.click();
    });
    await page.waitForTimeout(800);
  } catch {
    // Semantics may already be active or still rendering.
  }
}

async function readSemanticsText(page) {
  return page.evaluate(() => {
    const out = [];
    document.querySelectorAll('flt-semantics, [aria-label], button, a').forEach((el) => {
      const lbl = el.getAttribute('aria-label');
      const txt = (el.innerText || el.textContent || '').trim();
      const val = el.value !== undefined ? String(el.value).trim() : '';
      if (lbl) out.push(lbl);
      if (txt) out.push(txt);
      if (val) out.push(val);
    });
    return out.join('\n');
  });
}

async function clickSemanticByPattern(page, pattern) {
  const clicked = await page.evaluate((src) => {
    const re = new RegExp(src, 'i');
    const els = Array.from(document.querySelectorAll('flt-semantics, [role="button"], button, a, [aria-label]'));
    for (const el of els) {
      const lbl = (el.getAttribute('aria-label') || el.innerText || el.textContent || '').trim();
      if (lbl && re.test(lbl)) {
        el.click();
        return lbl;
      }
    }
    return null;
  }, pattern.source);
  return clicked;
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
  const requireFold = args['require-fold'] === 'true';

  const cfg = validateSafetyGuards(args['preview-url'], args['expected-tag'], args['expected-sha']);
  const outDir = path.resolve(
    args['out-dir'] || path.join(os.tmpdir(), `kma2_smoke_${cfg.expectedSha.slice(0, 8)}`),
  );
  fs.mkdirSync(outDir, { recursive: true });

  const startedAt = Date.now();
  const report = {
    started_utc: new Date().toISOString(),
    preview_url: cfg.previewUrl,
    expected_tag: cfg.expectedTag,
    expected_sha: cfg.expectedSha,
    checks: {},
    counts: {},
    live_backend_calls: [],
    blocked_write_attempts: [],
    console_errors: [],
    page_errors: [],
    http_errors: [],
    passed: false,
  };

  // Check 1: /api/version & main.dart.js SHA-256 + backend tag pinning
  const backendVersionUrl = `https://${cfg.expectedTag}---numista-backend-qntvrqvxma-uc.a.run.app/api/version`;
  const verResp = await fetch(backendVersionUrl);
  if (!verResp.ok) {
    throw new Error(`Check 1 failed: GET ${backendVersionUrl} returned HTTP ${verResp.status}`);
  }
  const verJson = await verResp.json();
  const actualSha = (verJson.git_sha || '').trim().toLowerCase();
  const shaOk =
    cfg.expectedSha.length >= 8 &&
    (actualSha === cfg.expectedSha || actualSha.startsWith(cfg.expectedSha));
  report.checks.backend_version = {
    url: backendVersionUrl,
    http_status: verResp.status,
    actual_sha: actualSha,
    passed: shaOk,
  };
  if (!shaOk) {
    report.passed = false;
    fs.writeFileSync(path.join(outDir, 'pre_ft_smoke_summary.json'), JSON.stringify(report, null, 2));
    console.error(`FAIL(1): /api/version="${actualSha}" does not match --expected-sha="${cfg.expectedSha}"`);
    process.exit(1);
  }

  const bundleResp = await fetch(`${cfg.previewUrl}/main.dart.js`);
  if (!bundleResp.ok) {
    throw new Error(`Check 1 failed: GET ${cfg.previewUrl}/main.dart.js returned HTTP ${bundleResp.status}`);
  }
  const bundleBuf = Buffer.from(await bundleResp.arrayBuffer());
  const bundleSha256 = crypto.createHash('sha256').update(bundleBuf).digest('hex');
  const bundleText = bundleBuf.toString('utf8');
  const expectedTagNeedle = `${cfg.expectedTag}---numista-backend-qntvrqvxma-uc.a.run.app`;
  const tagHits = bundleText.split(expectedTagNeedle).length - 1;
  const bareLiveHits =
    (bundleText.split('https://numista-backend-qntvrqvxma-uc.a.run.app').length - 1) +
    (bundleText.split('numista-backend-568985927038.us-central1.run.app').length - 1);

  report.checks.bundle_pinning = {
    main_dart_js_sha256: bundleSha256,
    bytes: bundleBuf.length,
    expected_tag_hits: tagHits,
    bare_live_hits: bareLiveHits,
    passed: tagHits > 0 && bareLiveHits === 0,
  };

  const { chromium } = loadPlaywright();
  const browser = await chromium.launch({ headless: true });

  try {
    const context = await browser.newContext({ viewport: { width: 1280, height: 720 } });
    const page = await context.newPage();

    // Fail-closed route interceptor: block live Run hosts and any non-auth backend/Firestore mutation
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

      if (h.endsWith('.a.run.app')) {
        if (!h.startsWith(`${cfg.expectedTag}---`)) {
          report.live_backend_calls.push({ method, url: urlStr });
          return route.abort('blockedbyclient');
        }
        if (['POST', 'PUT', 'PATCH', 'DELETE'].includes(method) && !u.pathname.includes('/api/auth')) {
          report.blocked_write_attempts.push({ method, url: urlStr });
          return route.abort('blockedbyclient');
        }
      }

      if (h === 'firestore.googleapis.com' && (urlStr.includes(':commit') || urlStr.includes(':write'))) {
        report.blocked_write_attempts.push({ method, url: urlStr });
        return route.abort('blockedbyclient');
      }

      return route.continue();
    });

    page.on('console', (msg) => {
      if (msg.type() === 'error') {
        const txt = msg.text();
        if (!isBenignConsoleOrNetworkNoise(txt)) {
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
      if (st >= 400 && u.includes('.a.run.app') && !isBenignConsoleOrNetworkNoise(u)) {
        report.http_errors.push({ status: st, url: u });
      }
    });

    // Check 2: Signed-out multi-viewport fold & button label check
    const viewportFailures = [];
    for (const [vpName, width, height] of [
      ['390x844', 390, 844],
      ['1024x700', 1024, 700],
      ['1280x720', 1280, 720],
      ['1440x800', 1440, 800],
    ]) {
      await page.setViewportSize({ width, height });
      await page.goto(`${cfg.previewUrl}/`, { waitUntil: 'networkidle', timeout: 45000 });
      await page.waitForTimeout(1500);
      await activateFlutterSemantics(page);

      const overflow = await page.evaluate(() => document.documentElement.scrollWidth > window.innerWidth + 1);
      const semText = await readSemanticsText(page);
      const hasGoogle = /Continue with Google/i.test(semText);
      const hasDemo = /Explore Demo Vault/i.test(semText);

      const btnBoxes = await page.evaluate(() => {
        const targets = [];
        document.querySelectorAll('flt-semantics, [role="button"], button').forEach((el) => {
          const lbl = (el.getAttribute('aria-label') || el.innerText || '').trim();
          if (/Continue with Google|Explore Demo Vault|Create My Account|Sign In/i.test(lbl)) {
            const r = el.getBoundingClientRect();
            targets.push({ lbl, top: r.top, bottom: r.bottom, width: r.width, height: r.height });
          }
        });
        return targets;
      });

      for (const b of btnBoxes) {
        if (b.height > 0 && b.height < 48) {
          viewportFailures.push(`${vpName} button height ${b.height} < 48 for "${b.lbl}"`);
        }
        if (requireFold && width >= 1024 && b.bottom > 700) {
          viewportFailures.push(`${vpName} desktop button bottom ${b.bottom} > 700 for "${b.lbl}"`);
        }
      }
      if (overflow) viewportFailures.push(`${vpName} horizontal overflow`);
      if (!hasGoogle || !hasDemo) {
        viewportFailures.push(`${vpName} missing expected CTA semantics (google=${hasGoogle}, demo=${hasDemo})`);
      }

      if (vpName === '390x844' || vpName === '1280x720') {
        await page.screenshot({ path: path.join(outDir, `signed_out_${vpName}.png`) });
      }
    }
    report.checks.signed_out_viewports = {
      passed: viewportFailures.length === 0,
      failures: viewportFailures,
    };

    // Check 3: Signed-in 5-screen count parity as grokbot@numista.ai (in-memory only, zero auth file)
    await page.setViewportSize({ width: 1280, height: 720 });
    await page.goto(`${cfg.previewUrl}/`, { waitUntil: 'networkidle', timeout: 45000 });
    await page.waitForFunction(
      () =>
        typeof window.firebase_auth !== 'undefined' &&
        (window.firebase_core?.getApps?.() ?? []).length > 0,
      { timeout: 25000 },
    );

    const signedInUid = await page.evaluate(
      async ({ em, pw }) => {
        const auth = window.firebase_auth.getAuth();
        const cred = await window.firebase_auth.signInWithEmailAndPassword(auth, em, pw);
        return cred.user.uid;
      },
      { em: cfg.email, pw: cfg.password },
    );

    // Dismiss Morgan Greeter if shown, then inspect screens
    await page.waitForTimeout(3000);
    await activateFlutterSemantics(page);
    await clickSemanticByPattern(page, /Open my vault|Go to Home|Enter App|Explore My Collection|Skip|Dismiss/i);
    await page.waitForTimeout(1500);

    async function extractAfterNav(navLabelRegex, targetUrlRoute, textRegex) {
      let clicked = await clickSemanticByPattern(page, navLabelRegex);
      if (!clicked && targetUrlRoute) {
        await page.goto(`${cfg.previewUrl}/#/?route=${encodeURIComponent(targetUrlRoute)}`, {
          waitUntil: 'networkidle',
          timeout: 35000,
        });
      }
      await page.waitForTimeout(2800);
      await activateFlutterSemantics(page);
      const txt = await readSemanticsText(page);
      const m = txt.match(textRegex);
      return { count: m ? parseInt(m[1], 10) : null, rawMatch: m ? m[0] : null, fullSample: txt.slice(0, 600) };
    }

    // 3.1 My Collection
    const colRes = await extractAfterNav(/^My Collection$|^Collection$/i, 'My Collection', /\(\s*\d+\s+of\s+(\d+)\s*\)/i);
    report.counts.my_collection = colRes.count;
    await page.screenshot({ path: path.join(outDir, 'signed_in_my_collection.png') });

    // 3.2 Physical Inventory
    const invRes = await extractAfterNav(/^Inventory$|^Physical Inventory$/i, 'Inventory', /Inventoried:\s*\d+\s*\/\s*(\d+)|Select All Matching\s*\((\d+)\)/i);
    const invCountMatch = invRes.rawMatch ? invRes.rawMatch.match(/(\d+)\s*(?:\)|$)/) : null;
    report.counts.inventory = invCountMatch ? parseInt(invCountMatch[1], 10) : invRes.count;

    // 3.3 Estate Planning -> Generate Report tab
    await clickSemanticByPattern(page, /^Estate$|^Estate Planning$/i);
    await page.waitForTimeout(2000);
    await activateFlutterSemantics(page);
    await clickSemanticByPattern(page, /^Generate Report$/i);
    await page.waitForTimeout(2200);
    await activateFlutterSemantics(page);
    const estText = await readSemanticsText(page);
    const estM = estText.match(/(\d+)\s+coins?\s+in\s+collection/i);
    report.counts.estate = estM ? parseInt(estM[1], 10) : null;

    // 3.4 Analytics (items + Option A pieces)
    const anaRes = await extractAfterNav(/^Analytics$/i, 'Analytics', /\d+\s*\/\s*(\d+)\s+items?\s+priced/i);
    report.counts.analytics = anaRes.count;
    const anaText = await readSemanticsText(page);
    const piecesM = anaText.match(/(\d+)\s+pieces/i);
    report.counts.analytics_pieces = piecesM ? parseInt(piecesM[1], 10) : null;
    await page.screenshot({ path: path.join(outDir, 'signed_in_analytics.png') });

    // 3.5 Settings Danger Zone (READ-ONLY — NEVER click Clear / Delete!)
    const setRes = await extractAfterNav(/^Settings$/i, 'Settings', /Permanently delete\s+(\d+)\s+(?:items|coins)/i);
    report.counts.settings = setRes.count;

    // Check 5: Zero-mutation post-check on My Collection
    const endRes = await extractAfterNav(/^My Collection$|^Collection$/i, 'My Collection', /\(\s*\d+\s+of\s+(\d+)\s*\)/i);
    report.counts.my_collection_end = endRes.count;

    const fiveCounts = [
      report.counts.my_collection,
      report.counts.inventory,
      report.counts.estate,
      report.counts.analytics,
      report.counts.settings,
    ];
    const allPresent = fiveCounts.every((n) => typeof n === 'number' && n > 0);
    const allEqual = allPresent && new Set(fiveCounts).size === 1;
    const zeroMutation = report.counts.my_collection !== null && report.counts.my_collection === report.counts.my_collection_end;

    report.checks.five_screen_parity = {
      uid_checked: Boolean(signedInUid),
      counts: fiveCounts,
      analytics_pieces: report.counts.analytics_pieces,
      all_present: allPresent,
      all_equal: allEqual,
      passed: allEqual,
    };
    report.checks.zero_mutation = {
      start_count: report.counts.my_collection,
      end_count: report.counts.my_collection_end,
      passed: zeroMutation,
    };
    report.checks.clean_runtime = {
      console_errors: report.console_errors.length,
      page_errors: report.page_errors.length,
      http_errors: report.http_errors.length,
      live_backend_calls: report.live_backend_calls.length,
      passed:
        report.console_errors.length === 0 &&
        report.page_errors.length === 0 &&
        report.http_errors.length === 0 &&
        report.live_backend_calls.length === 0,
    };

    report.passed =
      report.checks.backend_version.passed &&
      report.checks.bundle_pinning.passed &&
      report.checks.signed_out_viewports.passed &&
      report.checks.five_screen_parity.passed &&
      report.checks.zero_mutation.passed &&
      report.checks.clean_runtime.passed;
  } finally {
    await browser.close();
  }

  report.elapsed_ms = Date.now() - startedAt;
  const outJson = path.join(outDir, 'pre_ft_smoke_summary.json');
  fs.writeFileSync(outJson, JSON.stringify(report, null, 2));
  console.log(JSON.stringify({
    passed: report.passed,
    elapsed_ms: report.elapsed_ms,
    counts: report.counts,
    checks: Object.fromEntries(Object.entries(report.checks).map(([k, v]) => [k, v.passed])),
    summary_file: outJson,
  }, null, 2));
  process.exit(report.passed ? 0 : 1);
}

main().catch((err) => {
  console.error('SMOKE_FATAL:', err);
  process.exit(1);
});
