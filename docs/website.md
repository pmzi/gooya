# Gooya website

The static Worker serves `site/` at https://pmzi.dev/gooya/. Wrangler runs
`scripts/build-site.sh` to stage the files under the URL prefix. The local
`site/download/` directory is excluded. The 0.1.0 DMG is hosted in
`pmzi/pmzi.dev` under `downloads/gooya/`. Keep it there until the download
redirect in the build script has been updated and verified.

Run `bash scripts/build-site.sh` before the first preview on a fresh checkout.
Use `npx --yes wrangler@4.172.1 dev` and open `/gooya/`.
To deploy manually, run `npx --yes wrangler@4.172.1 login` followed by
`npx --yes wrangler@4.172.1 deploy`.

For automatic deployments, configure the Gooya GitHub production environment
with CLOUDFLARE_ACCOUNT_ID and CLOUDFLARE_API_TOKEN. Scope the token to Workers
Scripts Edit for the account and Zone Read and Workers Routes Edit for pmzi.dev.
The site workflow publishes on changes to the site or deployment files on main.
Verify that `curl -sIL https://pmzi.dev/gooya` returns 200 after the redirect
and includes the `X-Gooya-Site: gooya` header.
