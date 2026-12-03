// GET /api/trial-key → the trial key's PUBLIC half (base64), which the app build carries.
export async function onRequestGet({ env }) {
  if (!env.TRIAL_SEED) return new Response('{"ok":false}', { status: 503, headers: { 'content-type': 'application/json' } });
  const seed = Uint8Array.from(atob(env.TRIAL_SEED.trim()), (c) => c.charCodeAt(0));
  const pkcs8 = new Uint8Array([0x30,0x2e,0x02,0x01,0x00,0x30,0x05,0x06,0x03,0x2b,0x65,0x70,0x04,0x22,0x04,0x20, ...seed]);
  let jwk;
  for (const alg of [{ name: 'Ed25519' }, { name: 'NODE-ED25519', namedCurve: 'NODE-ED25519' }]) {
    try { jwk = await crypto.subtle.exportKey('jwk', await crypto.subtle.importKey('pkcs8', pkcs8, alg, true, ['sign'])); break; } catch (_) {}
  }
  const pub = jwk.x.replace(/-/g, '+').replace(/_/g, '/') + '=';
  return new Response(JSON.stringify({ ok: true, publicKey: pub }), { headers: { 'content-type': 'application/json', 'cache-control': 'no-store' } });
}
