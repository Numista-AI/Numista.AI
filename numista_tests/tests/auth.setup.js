// auth.setup.js — Gate 8 Auth Storage-State Setup (IndexedDB-enabled)
//
// Signs into Firebase using dedicated test credentials from numista_tests/.env
// and persists the full Playwright browser context state (cookies, localStorage,
// and IndexedDB `firebaseLocalStorageDb` via `indexedDB: true`) directly to the
// canonical `fixtures/auth-state.json` consumed by the `chromium` project.
//
// Security & Freshness Invariants:
//   1. Pre-deletes `fixtures/auth-state.json` before sign-in and verifies fresh `mtimeMs`.
//   2. Enforces setup-side P5 exact-request/response assertions on `accounts:signInWithPassword`.
//   3. Never logs email, UID, API keys, passwords, tokens, request bodies, or storage-state contents.

const { test: setup, expect } = require('@playwright/test');
const path = require('path');
const fs = require('fs');
require('dotenv').config({ path: path.join(__dirname, '../.env') });

const STATE_FILE = path.join(__dirname, '../fixtures/auth-state.json');
const EXPECTED_SIGNIN_ENDPOINT =
  'https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword';

setup('authenticate', async ({ page }) => {
  const email = process.env.TEST_USER_EMAIL;
  const password = process.env.TEST_USER_PASSWORD;

  if (!email || !password) {
    throw new Error(
      'TEST_USER_EMAIL or TEST_USER_PASSWORD missing from numista_tests/.env'
    );
  }

  const fixturesDir = path.dirname(STATE_FILE);
  if (!fs.existsSync(fixturesDir)) {
    fs.mkdirSync(fixturesDir, { recursive: true });
  }

  // D3: Remove any pre-existing state file before sign-in so stale state can never mask failure.
  fs.rmSync(STATE_FILE, { force: true });
  const runStartMs = Date.now();

  await page.goto('/');

  // Wait for Firebase modular SDK initialization on window.
  await page.waitForFunction(
    () =>
      typeof window.firebase_core !== 'undefined' &&
      typeof window.firebase_auth !== 'undefined' &&
      (window.firebase_core.getApps?.() ?? []).length > 0,
    { timeout: 30000 }
  );

  // §4.1 Setup-Side P5: Capture exact signInWithPassword request & response (never log query/body/token).
  const signInReqPromise = page.waitForRequest(
    (req) => {
      try {
        const u = new URL(req.url());
        return u.origin + u.pathname === EXPECTED_SIGNIN_ENDPOINT;
      } catch {
        return false;
      }
    },
    { timeout: 30000 }
  );

  const signInResPromise = page.waitForResponse(
    (res) => {
      try {
        const u = new URL(res.url());
        return u.origin + u.pathname === EXPECTED_SIGNIN_ENDPOINT;
      } catch {
        return false;
      }
    },
    { timeout: 30000 }
  );

  const authData = await page.evaluate(
    async ({ em, pw }) => {
      const auth = window.firebase_auth.getAuth();
      const cred = await window.firebase_auth.signInWithEmailAndPassword(auth, em, pw);
      const user = cred.user;

      // Confirm Firebase persisted the auth record into IndexedDB before storageState snapshot.
      const dbEntryCount = await new Promise((resolve) => {
        const req = indexedDB.open('firebaseLocalStorageDb');
        req.onsuccess = (e) => {
          const db = e.target.result;
          try {
            const tx = db.transaction('firebaseLocalStorage', 'readonly');
            const store = tx.objectStore('firebaseLocalStorage');
            const countReq = store.count();
            countReq.onsuccess = () => {
              db.close();
              resolve(countReq.result || 0);
            };
            countReq.onerror = () => {
              db.close();
              resolve(0);
            };
          } catch {
            db.close();
            resolve(0);
          }
        };
        req.onerror = () => resolve(0);
      });

      return {
        hasUid: typeof user?.uid === 'string' && user.uid.length > 0,
        hasIndexedDbAuth: dbEntryCount > 0,
      };
    },
    { em: email, pw: password }
  );

  const [signInReq, signInRes] = await Promise.all([
    signInReqPromise,
    signInResPromise,
  ]);

  const parsedUrl = new URL(signInReq.url());
  const signInEndpoint = parsedUrl.origin + parsedUrl.pathname;
  expect(signInEndpoint).toBe(EXPECTED_SIGNIN_ENDPOINT);
  expect(signInReq.method()).toBe('POST');

  const contentType = signInReq.headers()['content-type'] ?? '';
  const hasJsonContentType = contentType.toLowerCase().includes('application/json');
  expect(hasJsonContentType).toBe(true);

  expect(signInRes.status()).toBe(200);
  const resBody = await signInRes.json();
  const hasIdToken =
    typeof resBody?.idToken === 'string' && resBody.idToken.length > 0;
  expect(hasIdToken).toBe(true);

  if (!authData.hasUid || !authData.hasIndexedDbAuth) {
    throw new Error(
      'Sign-in succeeded but Firebase UID or IndexedDB persistence check failed.'
    );
  }

  setup.info().annotations.push({
    type: 'p5-setup',
    description:
      `endpoint=${signInEndpoint} method=${signInReq.method()} ` +
      `contentTypeJson=${hasJsonContentType} status=${signInRes.status()} hasIdToken=${hasIdToken}`,
  });

  // D1: Persist cookies, localStorage, and IndexedDB (`firebaseLocalStorageDb`) to canonical STATE_FILE.
  await page.context().storageState({ path: STATE_FILE, indexedDB: true });

  // D3: Assert fresh file existence, post-start mtimeMs, and non-zero byte size; log byte count only.
  expect(fs.existsSync(STATE_FILE)).toBe(true);
  const stat = fs.statSync(STATE_FILE);
  expect(stat.mtimeMs).toBeGreaterThanOrEqual(runStartMs);
  expect(stat.size).toBeGreaterThan(0);

  console.log(`Auth storageState saved to fixtures/auth-state.json (${stat.size} bytes)`);
});
