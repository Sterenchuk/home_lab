// k6 load test for the online shop: backend API + Next.js frontend.
//
// Three scenarios run side by side:
//   shoppers       logged-in users: browse the store, fill a cart, buy (create order), look at orders
//   browsers       anonymous page views on the frontend (HTML, product pages, RSC fetches, _next/static chunks)
//   registrations  POST /auth/register at a low fixed rate (each one sends a real SMTP mail that bounces)
//
// shoppers and browsers follow the same wave, so the HPAs scale up, back down, and up again:
//   0-2   warm-up             10% of peak
//   2-7   ramp                to peak            -> first scale-up
//   7-15  hold                peak
//   15-16 drop                5%
//   16-25 idle                5%                 -> HPA waits its 5 min window, then scales down
//   25-27 sharper spike       120% of peak       -> second scale-up
//   27-33 hold                120%
//   33-34 drop                5%
//   34-44 cool-down           5%                 -> second scale-down
//   44-45 ramp to zero
// TIME_SCALE stretches or squeezes every stage (0.5 ~ 23 min, 1.33 ~ 60 min).
//
// Buying stops at "order created": /orders/:id/pay (Stripe) is never called.
// Most orders are cancelled again (CANCEL_RATE) so product stock comes back.
//
// Auth: the backend sets access_token as a Secure cookie, which k6's cookie jar
// won't send over in-cluster plain http, so the token is read from the login
// response and sent explicitly on every request.

import http from 'k6/http';
import { check, group, sleep, fail } from 'k6';
import { Counter } from 'k6/metrics';
import exec from 'k6/execution';

// ---------- config (all overridable with -e / env) ----------
const num = (v, d) => (v === undefined || v === '' || isNaN(Number(v)) ? d : Number(v));

const API = __ENV.API_URL || 'http://online-shop-backend.online-shop.svc.cluster.local:3001/api';
const WEB = __ENV.WEB_URL || 'http://online-shop-frontend.online-shop.svc.cluster.local:3000';
const PASSWORD = __ENV.LOADTEST_PASSWORD || 'LoadTest123!';
const POOL = num(__ENV.POOL_SIZE, 200); // must match the seed job
const SHOP_PEAK = num(__ENV.SHOP_PEAK_VUS, 80);
const WEB_PEAK = num(__ENV.WEB_PEAK_VUS, 50);
const TIME_SCALE = num(__ENV.TIME_SCALE, 1);
const REGISTER_PER_MIN = num(__ENV.REGISTER_PER_MIN, 1);
const CANCEL_RATE = num(__ENV.CANCEL_RATE, 0.9);

// [minutes, fraction of peak]
const WAVE = [
  [2, 0.1],
  [5, 1.0],
  [8, 1.0],
  [1, 0.05],
  [9, 0.05],
  [2, 1.2],
  [6, 1.2],
  [1, 0.05],
  [10, 0.05],
  [1, 0],
];
const TOTAL_SECONDS = WAVE.reduce((s, [m]) => s + Math.max(1, Math.round(m * 60 * TIME_SCALE)), 0);

function stagesFor(peak) {
  return WAVE.map(([m, f]) => ({
    duration: `${Math.max(1, Math.round(m * 60 * TIME_SCALE))}s`,
    target: f === 0 ? 0 : Math.max(1, Math.round(peak * f)),
  }));
}

const scenarios = {
  shoppers: {
    executor: 'ramping-vus',
    startVUs: 0,
    stages: stagesFor(SHOP_PEAK),
    gracefulRampDown: '30s',
    exec: 'shopper',
  },
  browsers: {
    executor: 'ramping-vus',
    startVUs: 0,
    stages: stagesFor(WEB_PEAK),
    gracefulRampDown: '30s',
    exec: 'browser',
  },
};
if (REGISTER_PER_MIN > 0) {
  scenarios.registrations = {
    executor: 'constant-arrival-rate',
    rate: 1,
    timeUnit: `${Math.max(1, Math.round(60 / REGISTER_PER_MIN))}s`,
    duration: `${TOTAL_SECONDS}s`,
    preAllocatedVUs: 2,
    maxVUs: 4,
    exec: 'register',
  };
}

export const options = {
  scenarios,
  // Report-only: a red threshold marks the Job failed but never stops the run.
  thresholds: {
    'http_req_failed{scenario:shoppers}': ['rate<0.05'],
    'http_req_failed{scenario:browsers}': ['rate<0.05'],
    'http_req_duration{scenario:shoppers}': ['p(95)<1500'],
    'http_req_duration{scenario:browsers}': ['p(95)<1500'],
    checks: ['rate>0.95'],
  },
  summaryTrendStats: ['avg', 'med', 'p(90)', 'p(95)', 'max'],
  discardResponseBodies: false,
};

// ---------- custom metrics ----------
const logins = new Counter('shop_logins');
const ordersCreated = new Counter('shop_orders_created');
const ordersCancelled = new Counter('shop_orders_cancelled');
const outOfStock = new Counter('shop_checkout_out_of_stock');
const cartAdds = new Counter('shop_cart_items_added');
const registersOk = new Counter('shop_registers_ok');
const registersFailed = new Counter('shop_registers_failed');

// ---------- helpers ----------
const JSON_HEADERS = { 'Content-Type': 'application/json' };
const chance = (p) => Math.random() < p;
const randInt = (a, b) => a + Math.floor(Math.random() * (b - a + 1));
const pick = (arr) => arr[Math.floor(Math.random() * arr.length)];
const think = (a, b) => sleep(a + Math.random() * (b - a));
const userEmail = (n) => `loadtest-${String(n).padStart(3, '0')}@shop-loadtest.invalid`;

function safeJson(res) {
  try {
    return res.json();
  } catch (e) {
    return null;
  }
}

// Responses are { data, success }. data is an array, or an object wrapping one.
function listOf(body) {
  const d = body && body.data !== undefined ? body.data : body;
  if (Array.isArray(d)) return d;
  if (d && typeof d === 'object') {
    for (const k of ['items', 'products', 'data', 'results']) if (Array.isArray(d[k])) return d[k];
  }
  return [];
}

function login(email) {
  const res = http.post(API + '/auth/login', JSON.stringify({ email, password: PASSWORD }), {
    headers: JSON_HEADERS,
    tags: { name: 'POST /auth/login' },
  });
  logins.add(1);
  const ok = check(res, { 'login 200': (r) => r.status === 200 });
  const c = res.cookies && res.cookies.access_token;
  return ok && c && c.length ? c[0].value : null;
}

// ---------- per-VU state (module scope is per VU in k6) ----------
let session = null; // { token, at }
let cartReady = false;
let addressId = null;
const staticCache = new Set();

function ensureSession() {
  // access token lives 15 min; log in again a bit before that
  if (session && Date.now() - session.at < 12 * 60 * 1000) return true;
  const n = ((exec.vu.idInTest - 1) % POOL) + 1;
  const token = login(userEmail(n));
  if (!token) {
    session = null;
    return false;
  }
  session = { token, at: Date.now() };
  return true;
}

function api(method, path, body, name, extra) {
  const params = Object.assign(
    {
      headers: JSON_HEADERS,
      cookies: session ? { access_token: session.token } : {},
      tags: { name },
    },
    extra || {},
  );
  const payload = body === null || body === undefined ? null : JSON.stringify(body);
  let res = http.request(method, API + path, payload, params);
  if (res.status === 401 && session) {
    session = null;
    if (ensureSession()) {
      params.cookies = { access_token: session.token };
      res = http.request(method, API + path, payload, params);
    }
  }
  return res;
}

const ok2xx = () => (r) => r.status >= 200 && r.status < 300;

// ---------- setup: grab real product + category ids once ----------
export function setup() {
  const health = http.get(API + '/health', { tags: { name: 'GET /health' } });
  if (health.status !== 200) fail(`backend health check failed: ${health.status} at ${API}/health`);

  const token = login(userEmail(1));
  if (!token) fail(`cannot log in as ${userEmail(1)}; run seed-users-job.yaml first`);
  const cookies = { access_token: token };

  const products = listOf(
    safeJson(http.get(`${API}/products?limit=100`, { cookies, tags: { name: 'GET /products' } })),
  );
  const categories = listOf(
    safeJson(http.get(`${API}/categories`, { cookies, tags: { name: 'GET /categories' } })),
  );
  const productIds = products.map((p) => p.id).filter(Boolean);
  const categoryIds = categories.map((c) => c.id).filter(Boolean);
  if (productIds.length === 0) fail('no products found; run the shop seed job first');

  console.log(
    `setup: ${productIds.length} products, ${categoryIds.length} categories, ` +
      `shop peak ${SHOP_PEAK} VUs, web peak ${WEB_PEAK} VUs, ~${Math.round(TOTAL_SECONDS / 60)} min`,
  );
  return { productIds, categoryIds };
}

// ---------- scenario: logged-in shopper ----------
const SORT_BY = ['salesCount', 'averageRating', 'createdAt'];
const SEARCH = ['pro', 'max', 'set', 'book', 'phone', 'shirt', 'lamp'];

function productQuery(data) {
  const q = [`limit=20`, `offset=${randInt(0, 3) * 20}`, `sortBy=${pick(SORT_BY)}`, `sortOrder=${pick(['asc', 'desc'])}`];
  if (chance(0.3) && data.categoryIds.length) q.push(`categoryId=${pick(data.categoryIds)}`);
  if (chance(0.2)) {
    const min = randInt(1, 50) * 100;
    q.push(`priceMin=${min}`, `priceMax=${min + randInt(10, 500) * 100}`);
  }
  if (chance(0.1)) q.push(`name=${pick(SEARCH)}`);
  return q.join('&');
}

function browseStore(data) {
  if (chance(0.5)) check(api('GET', '/auth/me', null, 'GET /auth/me'), { 'me 2xx': ok2xx() });

  if (chance(0.7)) {
    check(api('GET', '/categories', null, 'GET /categories'), { 'categories 2xx': ok2xx() });
    if (chance(0.3) && data.categoryIds.length) {
      api('GET', `/categories/${pick(data.categoryIds)}/children`, null, 'GET /categories/:id/children');
    }
  }

  const pages = randInt(1, 3);
  for (let i = 0; i < pages; i++) {
    check(api('GET', `/products?${productQuery(data)}`, null, 'GET /products'), { 'products 2xx': ok2xx() });
    think(0.5, 1.5);
  }

  if (chance(0.6)) {
    const which = pick(['best-sellers', 'top-rated', 'featured']);
    check(api('GET', `/products/${which}?limit=10`, null, `GET /products/${which}`), { 'lists 2xx': ok2xx() });
  }

  const viewed = randInt(1, 3);
  for (let i = 0; i < viewed; i++) {
    const id = pick(data.productIds);
    check(api('GET', `/products/${id}`, null, 'GET /products/:id'), { 'product 2xx': ok2xx() });
    if (chance(0.5)) api('GET', `/products/${id}/images`, null, 'GET /products/:id/images');
    if (chance(0.5)) api('GET', `/reviews/product/${id}`, null, 'GET /reviews/product/:id');
    think(0.5, 2);
  }
}

function ensureAddress() {
  if (addressId) return addressId;
  const list = listOf(safeJson(api('GET', '/shipping-addresses', null, 'GET /shipping-addresses')));
  if (list.length) {
    addressId = list[0].id;
    return addressId;
  }
  const res = api(
    'POST',
    '/shipping-addresses',
    {
      label: 'Load test',
      fullName: 'Load Test',
      address: '1 Test Street',
      city: 'Vienna',
      country: 'AT',
      postalCode: '1010',
      isDefault: true,
    },
    'POST /shipping-addresses',
  );
  const body = safeJson(res);
  addressId = body && body.data ? body.data.id : null;
  return addressId;
}

function cartAndBuy(data) {
  if (!cartReady) {
    api('POST', '/cart', null, 'POST /cart');
    cartReady = true;
  }

  // keep carts from growing forever across iterations
  let items = listOf(safeJson(api('GET', '/cart/items', null, 'GET /cart/items')));
  if (items.length >= 5) api('DELETE', '/cart', null, 'DELETE /cart');

  const adds = randInt(1, 3);
  for (let i = 0; i < adds; i++) {
    const res = api('POST', '/cart/items', { productId: pick(data.productIds), quantity: 1 }, 'POST /cart/items');
    if (check(res, { 'add to cart 2xx': ok2xx() })) cartAdds.add(1);
    think(0.3, 1);
  }
  check(api('GET', '/cart', null, 'GET /cart'), { 'cart 2xx': ok2xx() });

  // sometimes change one line
  if (chance(0.2)) {
    items = listOf(safeJson(api('GET', '/cart/items', null, 'GET /cart/items')));
    if (items.length) {
      const item = pick(items);
      if (chance(0.5)) api('PUT', `/cart/items/${item.id}`, { quantityChange: 1 }, 'PUT /cart/items/:id');
      else api('DELETE', `/cart/items/${item.id}`, null, 'DELETE /cart/items/:id');
    }
  }

  // half the carts are abandoned
  if (chance(0.5)) return;

  const addr = ensureAddress();
  if (!addr) return;
  think(1, 3);

  // 400 is a legit answer here (out of stock / empty cart), don't count it as a failure
  const res = api('POST', '/orders', { shippingAddressId: addr }, 'POST /orders', {
    responseCallback: http.expectedStatuses({ min: 200, max: 299 }, 400),
  });
  if (res.status === 400) {
    if (String(res.body).toLowerCase().includes('stock')) outOfStock.add(1);
    api('DELETE', '/cart', null, 'DELETE /cart');
    return;
  }
  if (!check(res, { 'order created 2xx': ok2xx() })) return;
  ordersCreated.add(1);

  const body = safeJson(res);
  const orderId = body && body.data ? body.data.id : null;
  if (orderId && chance(CANCEL_RATE)) {
    think(0.5, 2);
    const c = api('PUT', `/orders/${orderId}/cancel`, null, 'PUT /orders/:id/cancel');
    if (check(c, { 'cancel 2xx': ok2xx() })) ordersCancelled.add(1);
  }
}

function orderHistory() {
  const list = listOf(safeJson(api('GET', '/orders', null, 'GET /orders')));
  if (list.length && chance(0.5)) {
    api('GET', `/orders/${pick(list).id}`, null, 'GET /orders/:id');
  }
}

export function shopper(data) {
  if (!ensureSession()) {
    sleep(5);
    return;
  }
  group('browse store', () => browseStore(data));
  think(1, 3);
  if (chance(0.35)) group('cart and buy', () => cartAndBuy(data));
  if (chance(0.25)) group('order history', () => orderHistory());
  if (chance(0.1)) api('GET', '/shipping-addresses', null, 'GET /shipping-addresses');
  think(1, 4);
}

// ---------- scenario: anonymous frontend visitor ----------
const PAGES = ['/', '/shop', '/auth/login', '/auth/register', '/shop/cart', '/shop/orders', '/shop/settings'];
const ASSET_RE = /\/_next\/static\/[^"'\s)\\]+?\.(?:js|css)/g;

function loadAssets(res) {
  if (typeof res.body !== 'string') return;
  const found = new Set();
  let m;
  while ((m = ASSET_RE.exec(res.body)) !== null) {
    if (!staticCache.has(m[0])) found.add(m[0]);
  }
  const urls = Array.from(found).slice(0, 20);
  if (!urls.length) return;
  http.batch(urls.map((u) => ['GET', WEB + u, null, { tags: { name: 'GET /_next/static/*' } }]));
  urls.forEach((u) => staticCache.add(u));
}

export function browser(data) {
  if (chance(0.2)) staticCache.clear(); // a "new visitor" with an empty browser cache

  const visits = randInt(2, 5);
  for (let i = 0; i < visits; i++) {
    const product = chance(0.4) && data.productIds.length;
    const path = product ? `/shop/products/${pick(data.productIds)}` : pick(PAGES);
    const name = product ? 'GET /shop/products/:id' : `GET ${path}`;

    const res = http.get(WEB + path, { tags: { name } });
    check(res, { 'page 200': (r) => r.status === 200 });
    loadAssets(res);

    // client-side navigation in the app router fetches the RSC payload
    if (chance(0.3)) {
      http.get(WEB + path, { headers: { RSC: '1' }, tags: { name: 'GET RSC payload' } });
    }
    think(1, 4);
  }
}

// ---------- scenario: registrations (low rate, real SMTP) ----------
export function register() {
  const email = `k6reg-${Date.now()}-${exec.vu.idInTest}-${randInt(1000, 9999)}@shop-loadtest.invalid`;
  const res = http.post(
    API + '/auth/register',
    JSON.stringify({ email, password: PASSWORD, name: 'k6 Register', role: 'USER' }),
    { headers: JSON_HEADERS, tags: { name: 'POST /auth/register' } },
  );
  if (check(res, { 'register 2xx': ok2xx() })) registersOk.add(1);
  else registersFailed.add(1);
}
