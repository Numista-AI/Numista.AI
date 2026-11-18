// @ts-check
/**
 * 30-auth-storage-state-consumer.spec.js
 *
 * Consumer-side P5 proof under the `chromium` project (`storageState: 'fixtures/auth-state.json'`,
 * `dependencies: ['setup']`), included automatically in the Gate 8 `npx playwright test` run:
 *   1. Attaches an outgoing request listener before `page.goto('/')`.
 *   2. Verifies Firebase restores an authenticated user from IndexedDB storageState
 *      (`Boolean(window.firebase_auth?.getAuth()?.currentUser?.uid) === true`, boolean only).
 *   3. Verifies at least one outgoing backend API request carries the `Authorization: Bearer `
 *      header prefix (presence/prefix check only — never logs UID or token values).
 */

const { test, expect } = require('@playwright/test');

test.describe('30 - Auth StorageState Consumer Proof (P5)', () => {
  test('T01: chromium project restores IndexedDB Firebase auth and sends Bearer header to backend', async ({
    page,
  }) => {
    /** @type {Array<{ endpoint: string, method: string, hasBearerPrefix: boolean }>} */
    const authenticatedBackendRequests = [];

    page.on('request', (req) => {
      try {
        const u = new URL(req.url());
        const isBackendApiRequest = u.pathname.startsWith('/api/');
        const hasBearerPrefix = (req.headers()['authorization'] ?? '').startsWith('Bearer ');
        if (isBackendApiRequest && hasBearerPrefix) {
          authenticatedBackendRequests.push({
            endpoint: u.origin + u.pathname,
            method: req.method(),
            hasBearerPrefix: true,
          });
        }
      } catch {
        // Ignore malformed or non-HTTP URLs.
      }
    });

    await page.goto('/');

    // Wait for Firebase SDK initialization and IndexedDB session hydration on `currentUser`.
    await page.waitForFunction(
      () =>
        typeof window.firebase_core !== 'undefined' &&
        typeof window.firebase_auth !== 'undefined' &&
        (window.firebase_core.getApps?.() ?? []).length > 0 &&
        Boolean(window.firebase_auth?.getAuth()?.currentUser?.uid) === true,
      { timeout: 30000 }
    );

    const hasCurrentUserUid = await page.evaluate(() =>
      Boolean(window.firebase_auth?.getAuth()?.currentUser?.uid)
    );
    expect(hasCurrentUserUid).toBe(true);

    // Wait for Flutter's AuthGate / dashboard boot to emit at least one authenticated `/api/*` call.
    await expect
      .poll(() => authenticatedBackendRequests.length, { timeout: 30000 })
      .toBeGreaterThan(0);

    const firstMatch = authenticatedBackendRequests[0];
    expect(firstMatch.hasBearerPrefix).toBe(true);

    test.info().annotations.push({
      type: 'p5-consumer',
      description:
        `hasCurrentUserUid=${hasCurrentUserUid} ` +
        `backendAuthReqCount=${authenticatedBackendRequests.length} ` +
        `firstEndpoint=${firstMatch.endpoint} firstMethod=${firstMatch.method} ` +
        `hasBearerPrefix=${firstMatch.hasBearerPrefix}`,
    });
  });
});
