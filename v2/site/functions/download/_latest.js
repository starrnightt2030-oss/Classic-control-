// The current downloads, read from the app's update manifest so the site never points at
// an old build. Android: the Shorebird base APK (patches don't carry an APK).
const REPO = 'starrnightt2030-oss/Classic-control-';
const MANIFEST = `https://github.com/${REPO}/releases/download/v2-app-latest/update.json`;
export async function target(kind) {
  const r = await fetch(MANIFEST, { cf: { cacheTtl: 300, cacheEverything: true } });
  const m = await r.json();
  const a = m[kind];
  const tag = (a && a.tag) || 'v2-app-latest';
  const name = (a && a.name) || (kind === 'android' ? 'ClassicControl-Android.apk' : 'ClassicControl-Windows.zip');
  return `https://github.com/${REPO}/releases/download/${tag}/${name}`;
}
export const go = async (kind) => {
  try { return Response.redirect(await target(kind), 302); }
  catch (_) { return Response.redirect(`https://github.com/${REPO}/releases/download/v2-app-latest/` + (kind === 'android' ? 'ClassicControl-Android.apk' : 'ClassicControl-Windows.zip'), 302); }
};
