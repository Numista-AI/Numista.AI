import { initializeApp, getApps, getApp } from 'https://www.gstatic.com/firebasejs/10.14.1/firebase-app.js';
import { getRemoteConfig, fetchAndActivate, getBoolean, getString } from 'https://www.gstatic.com/firebasejs/10.14.1/firebase-remote-config.js';

const firebaseConfig = {
  apiKey: 'AIzaSyCPGC879Tl1FaGucQmlw7qKL25b8v4ACF8',
  authDomain: 'studio-9101802118-8c9a8.firebaseapp.com',
  projectId: 'studio-9101802118-8c9a8',
  storageBucket: 'studio-9101802118-8c9a8.firebasestorage.app',
  messagingSenderId: '568985927038',
  appId: '1:568985927038:web:9ea56548eed27d5a8b072f',
  measurementId: 'G-EPZEHXZR5P',
};

const W2_VO = 'SGroup LLC, the company behind Numista.Ai, is an SBA-certified Veteran-Owned Small Business.';
const W3_LABEL = "Verify on SBA's website (new tab)";
const W5 = 'This certification is for our company, SGroup LLC. It is not an endorsement of Numista.Ai by the SBA or the U.S. government.';
const W7_ALT = 'U.S. Small Business Administration icon: Veteran-Owned Certified';
const W10_ORG = 'SGroup LLC is an SBA-certified Veteran-Owned Small Business.';
const VOSB_ICON_SRC = '/sba-icons/sba_vosb_certified.png';

const DEFAULTS = {
  sba_vetcert_display_enabled: true,
  sba_vetcert_lapsed: false,
  sba_vetcert_sunset_utc: '2029-12-05T23:59:59Z',
  sba_vetcert_listing_url: 'https://search.certifications.sba.gov/profile/XTPVBN1JKY68/283S7',
  sba_vetcert_listed_name: 'SGROUP LLC',
  sba_vetcert_schema_enabled: false,
};

function validateListingUrl(raw) {
  const s = String(raw || '').trim();
  if (!s) return null;
  try {
    const u = new URL(s);
    if (u.protocol !== 'https:') return null;
    if (u.hostname.toLowerCase() === 'veterans.certify.sba.gov') return null;
    if (u.hostname.toLowerCase() !== 'search.certifications.sba.gov') return null;
    if (!u.pathname.startsWith('/profile/') || u.pathname.length <= '/profile/'.length) return null;
    if (u.search || u.hash || u.pathname.includes('/search')) return null;
    if (u.toString() !== DEFAULTS.sba_vetcert_listing_url) return null;
    return u.toString();
  } catch (_) {
    return null;
  }
}

function parseStrictUtc(raw) {
  const s = String(raw || '').trim();
  if (!s || (!s.endsWith('Z') && !s.endsWith('+00:00'))) return null;
  const ms = Date.parse(s);
  if (Number.isNaN(ms)) return null;
  return ms;
}

export function evaluateSbaVetCertGate(params, nowMs = Date.now()) {
  if (!params || params.sba_vetcert_display_enabled !== true) {
    return { isActive: false, listingUrl: '', showVerifyLink: false, showPhase2JsonLd: false };
  }
  if (params.sba_vetcert_lapsed === true) {
    return { isActive: false, listingUrl: '', showVerifyLink: false, showPhase2JsonLd: false };
  }
  const sunsetMs = parseStrictUtc(params.sba_vetcert_sunset_utc);
  if (sunsetMs === null || nowMs >= sunsetMs) {
    return { isActive: false, listingUrl: '', showVerifyLink: false, showPhase2JsonLd: false };
  }
  const listingUrl = validateListingUrl(params.sba_vetcert_listing_url);
  const showVerifyLink = Boolean(listingUrl);
  const showPhase2JsonLd = params.sba_vetcert_schema_enabled === true && showVerifyLink;
  return {
    isActive: true,
    listingUrl: listingUrl || '',
    showVerifyLink,
    showPhase2JsonLd,
  };
}

function clearAndHideFooter(slot) {
  if (!slot) return;
  while (slot.firstChild) slot.removeChild(slot.firstChild);
  slot.hidden = true;
}

function removeOrgJsonLd() {
  const existing = document.getElementById('sba-vetcert-org-ld');
  if (existing && existing.parentNode) existing.parentNode.removeChild(existing);
}

function renderFooterSlot(slot, state) {
  if (!slot) return;
  if (!state.isActive) {
    clearAndHideFooter(slot);
    return;
  }
  while (slot.firstChild) slot.removeChild(slot.firstChild);
  slot.style.cssText = 'max-width:780px;min-height:164px;margin:24px auto;padding:16px;background:#fff;border:1.5px solid #1E3A8A;display:flex;flex-wrap:wrap;align-items:flex-start;gap:16px;font-family:Inter,system-ui,sans-serif;color:#0F172A;';

  const img = document.createElement('img');
  img.src = VOSB_ICON_SRC;
  img.width = 80;
  img.height = 100;
  img.alt = W7_ALT;
  img.style.cssText = 'margin:16px;display:block;flex-shrink:0;';
  slot.appendChild(img);

  const textCol = document.createElement('div');
  textCol.style.cssText = 'flex:1;min-width:220px;';

  const p1 = document.createElement('p');
  p1.textContent = W2_VO;
  p1.style.cssText = 'margin:0 0 8px 0;font-size:18px;font-weight:600;line-height:1.45;color:#0F172A;';
  textCol.appendChild(p1);

  const p2 = document.createElement('p');
  p2.textContent = W5;
  p2.style.cssText = 'margin:0 0 10px 0;font-size:18px;line-height:1.45;color:#1E293B;';
  textCol.appendChild(p2);

  if (state.showVerifyLink && state.listingUrl) {
    const a = document.createElement('a');
    a.href = state.listingUrl;
    a.target = '_blank';
    a.rel = 'noopener noreferrer';
    a.textContent = W3_LABEL;
    a.style.cssText = 'display:inline-flex;align-items:center;min-height:48px;font-size:18px;font-weight:700;color:#1D4F91;text-decoration:underline;';
    textCol.appendChild(a);
  }

  slot.appendChild(textCol);
  slot.hidden = false;
}

function renderPhase2JsonLd(state) {
  removeOrgJsonLd();
  if (!state.isActive || !state.showPhase2JsonLd) return;
  const s = document.createElement('script');
  s.id = 'sba-vetcert-org-ld';
  s.type = 'application/ld+json';
  s.textContent = JSON.stringify({
    '@context': 'https://schema.org',
    '@type': 'Organization',
    name: 'SGroup LLC',
    url: 'https://numista.ai',
    description: W10_ORG,
  });
  document.head.appendChild(s);
}

function statesEqual(a, b) {
  return (
    a.isActive === b.isActive &&
    a.listingUrl === b.listingUrl &&
    a.showVerifyLink === b.showVerifyLink &&
    a.showPhase2JsonLd === b.showPhase2JsonLd
  );
}

async function initSbaVetCertGate() {
  const slot = document.getElementById('sba-vetcert-footer-slot');
  removeOrgJsonLd();

  // S5: Evaluate build defaults synchronously on DOMContentLoaded so the footer
  // paints on first render with min-height reserved (0.000 CLS) instead of
  // popping in after an async Remote Config fetch.
  const initialState = evaluateSbaVetCertGate(DEFAULTS, Date.now());
  renderFooterSlot(slot, initialState);
  renderPhase2JsonLd(initialState);

  try {
    const app = getApps().length ? getApp() : initializeApp(firebaseConfig);
    const rc = getRemoteConfig(app);
    rc.settings = { minimumFetchIntervalMillis: 60000, fetchTimeoutMillis: 8000 };
    rc.defaultConfig = DEFAULTS;
    try {
      await fetchAndActivate(rc);
    } catch (_) {
      // Fall back safely on network/adblocker errors; evaluate defaultConfig/cached params.
    }
    const params = {
      sba_vetcert_display_enabled: getBoolean(rc, 'sba_vetcert_display_enabled'),
      sba_vetcert_lapsed: getBoolean(rc, 'sba_vetcert_lapsed'),
      sba_vetcert_sunset_utc: getString(rc, 'sba_vetcert_sunset_utc'),
      sba_vetcert_listing_url: getString(rc, 'sba_vetcert_listing_url'),
      sba_vetcert_listed_name: getString(rc, 'sba_vetcert_listed_name'),
      sba_vetcert_schema_enabled: getBoolean(rc, 'sba_vetcert_schema_enabled'),
    };
    const liveState = evaluateSbaVetCertGate(params, Date.now());
    if (!statesEqual(initialState, liveState)) {
      renderFooterSlot(slot, liveState);
      renderPhase2JsonLd(liveState);
    }
  } catch (_) {
    // Strictly fail closed on any unexpected error.
    clearAndHideFooter(slot);
    removeOrgJsonLd();
  }
}

if (typeof document !== 'undefined') {
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', initSbaVetCertGate);
  } else {
    initSbaVetCertGate();
  }
}
