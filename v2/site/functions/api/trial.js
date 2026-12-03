// POST /api/trial {device:"XXXXX-XXXXX"} → a 5-day trial code for that device, signed with
// the TRIAL key (not the licence key). The app accepts this key only for trial codes of at
// most 5 days, so this key can never make a paid licence. One trial per device (KV).
// Code layout: see v2/packages/cc_license/lib/cc_license.dart.
const B32 = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
const EPOCH = Date.UTC(2025, 0, 1);
const DAYS = 5;
const IP_PER_DAY = 6;

export function parseDevice(s) {
  const t = String(s || '').toUpperCase().replace(/[\s\-_]/g, '');
  if (t.length !== 10) return null;
  let v = 0n;
  for (const c of t) { const i = B32.indexOf(c); if (i < 0) return null; v = (v << 5n) | BigInt(i); }
  v >>= 2n;
  const out = new Uint8Array(6);
  for (let i = 5; i >= 0; i--) { out[i] = Number(v & 255n); v >>= 8n; }
  return out;
}
export function formatDevice(b) {
  let v = 0n;
  for (const x of b) v = (v << 8n) | BigInt(x);
  v <<= 2n;
  let s = '';
  for (let i = 9; i >= 0; i--) s += B32[Number((v >> BigInt(i * 5)) & 31n)];
  return s.slice(0, 5) + '-' + s.slice(5);
}
const b64url = (u) => btoa(String.fromCharCode(...u)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const hex = (h) => Uint8Array.from(h.match(/../g).map((x) => parseInt(x, 16)));

export async function signerFromSeed(seedB64) {
  const seed = Uint8Array.from(atob(seedB64.trim()), (c) => c.charCodeAt(0));
  if (seed.length !== 32) throw new Error('bad seed');
  const pkcs8 = new Uint8Array([...hex('302e020100300506032b657004220420'), ...seed]);
  for (const alg of [{ name: 'Ed25519' }, { name: 'NODE-ED25519', namedCurve: 'NODE-ED25519' }]) {
    try {
      const key = await crypto.subtle.importKey('pkcs8', pkcs8, alg, true, ['sign']);
      return async (data) => new Uint8Array(await crypto.subtle.sign(alg, key, data));
    } catch (_) {}
  }
  throw new Error('no Ed25519');
}

export async function trialCode(sign, device, nowMs) {
  const issued = Math.floor((nowMs - EPOCH) / 60000);
  const expiry = issued + DAYS * 1440;
  const p = new Uint8Array(17);
  const dv = new DataView(p.buffer);
  p[0] = 1; p[1] = 1; p[2] = 0; // v1 · trial · plan trial
  p.set(device, 3);
  dv.setUint32(9, issued); dv.setUint32(13, expiry);
  const sig = await sign(p);
  return { code: 'CC1-' + b64url(new Uint8Array([...p, ...sig])), expiry: new Date(EPOCH + expiry * 60000).toISOString() };
}

const json = (o, status = 200) => new Response(JSON.stringify(o), { status, headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store', 'access-control-allow-origin': '*' } });

export async function onRequestOptions() {
  return new Response(null, { headers: { 'access-control-allow-origin': '*', 'access-control-allow-methods': 'POST, OPTIONS', 'access-control-allow-headers': 'content-type' } });
}

export async function onRequestPost({ request, env }) {
  let body = {};
  try { body = await request.json(); } catch (_) {}
  const dev = parseDevice(body.device);
  if (!dev) return json({ ok: false, error: 'bad_device', message: 'رقم الجهاز غير صحيح. انسخه كما يظهر في شاشة التفعيل في التطبيق.' }, 400);
  const device = formatDevice(dev);
  if (!env.TRIAL_SEED || !env.TRIALS) return json({ ok: false, error: 'not_ready', message: 'خدمة كود التجربة غير متاحة الآن. اطلب الكود عبر واتساب.' }, 503);

  const old = await env.TRIALS.get('d:' + device, 'json');
  if (old) {
    const ended = Date.parse(old.expiry) <= Date.now();
    if (ended) return json({ ok: false, error: 'used', device, message: 'انتهت الفترة التجريبية لهذا الجهاز. للاشتراك تواصل معنا عبر واتساب.' }, 409);
    return json({ ok: true, again: true, device, code: old.code, expiry: old.expiry });
  }
  const ip = request.headers.get('cf-connecting-ip') || 'x';
  const ipKey = 'ip:' + new Date().toISOString().slice(0, 10) + ':' + ip;
  const n = parseInt((await env.TRIALS.get(ipKey)) || '0', 10);
  if (n >= IP_PER_DAY) return json({ ok: false, error: 'rate', message: 'طلبات كثيرة من هذا الاتصال اليوم. حاول غدًا أو تواصل معنا عبر واتساب.' }, 429);

  const sign = await signerFromSeed(env.TRIAL_SEED);
  const t = await trialCode(sign, dev, Date.now());
  await env.TRIALS.put('d:' + device, JSON.stringify({ code: t.code, expiry: t.expiry, at: new Date().toISOString(), country: request.cf && request.cf.country }));
  await env.TRIALS.put(ipKey, String(n + 1), { expirationTtl: 172800 });
  return json({ ok: true, device, code: t.code, expiry: t.expiry });
}
