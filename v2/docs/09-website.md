# 09 — Website (Control Academy)

- Design source: Claude Design artifact `74199b58-0bde-4abb-acff-0f5e078c7e51` (`Main.dc.html`).
- Static export: `python3 v2/tools/site/export_site.py <Main.dc.html> v2/site/index.html v2/tools/site/site.js`
  (replaces design blobs with `v2/site/img/*.webp`, expands lists, swaps the design logic for plain JS in `site.js`).
- Hosting: Cloudflare Pages, project `control-academy` → `https://control-academy.pages.dev` (free subdomain).
- Deploy: `.github/workflows/v2-site.yml` on any push that touches `v2/site/**`. Needs the GitHub secret
  `CLOUDFLARE_API_TOKEN` (Workers + Pages edit). Account ID is not secret and lives in the workflow.
- Prices: 3 months 150, 6 months 250, 1 year 350, lifetime 500 EGP. Payment by InstaPay / wallet, then WhatsApp.
- Trial code form: validates `XXXXX-XXXXX` (base32) only. Next step: a Cloudflare Worker with a separate
  trial-only signing key, max 5 days, one trial per device; the app must accept that key only for ≤5-day codes.
