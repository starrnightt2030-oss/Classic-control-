# 09 — Website (Control Academy)

- Design source: Claude Design artifact `74199b58-0bde-4abb-acff-0f5e078c7e51` (`Main.dc.html`).
- Static export: `python3 v2/tools/site/export_site.py <Main.dc.html> v2/site/public/index.html v2/tools/site/site.js`
  (replaces design blobs with `v2/site/img/*.webp`, expands lists, swaps the design logic for plain JS in `site.js`).
- Hosting: Cloudflare Pages, project `control-academy` → `https://control-academy.pages.dev` (free subdomain).
- Deploy: `.github/workflows/v2-site.yml` on any push that touches `v2/site/**`. Needs the GitHub secret
  `CLOUDFLARE_API_TOKEN` (Workers + Pages edit). Account ID is not secret and lives in the workflow.
- Prices: 3 months 150, 6 months 250, 1 year 350, lifetime 500 EGP. Payment by InstaPay / wallet, then WhatsApp.
- Layout: `v2/site/public/` (static, from the export script) + `v2/site/functions/api/` (Pages Functions).
- Trial codes: `POST /api/trial {device}` → `CC1-…` trial code, 5 days, signed with a SEPARATE trial key.
  - `TRIAL_SEED` is a Cloudflare Pages secret made once by CI; it never leaves Cloudflare. `GET /api/trial-key` shows its public half.
  - Trial public key (in the app, `LICENSE_TRIAL_PUBKEY` default): `+fyNknztPbaGN6ZUgC9JllKsQ1OgtJyeQ0RKw4aBR90=`
  - The app trusts that key ONLY for trial codes of ≤ 5 days (`LicenseService.verifyWith`), so it can never make a paid licence.
  - One trial per device (KV `worker-control-academy-trials`, key `d:<device>`): asking again returns the same code until it ends.
    At most 6 new trials per IP per day. Trials given earlier on WhatsApp are not in KV.
  - The app's lock screen has a one-tap «احصل على تجربة مجانية 5 أيام الآن» button that calls the API; WhatsApp stays as a fallback.
  - CI smoke test after each deploy: asks a code for a random device and verifies its signature.
- Old installs: codes from the website work only in builds that carry the trial key (Android: the Shorebird patch on base 76;
  Windows and pre-76 Android: download the new build). Older builds still accept codes from the key generator (WhatsApp).
