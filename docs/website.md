# Gooya website

The static Worker serves `site/` at https://pmzi.dev/gooya/. Wrangler runs
`scripts/build-site.sh` to stage the files under the URL prefix. The local
`site/download/` directory is excluded. The build splits the installer in `releases/` into
two assets under Cloudflare's 25 MiB limit. The download handler streams
them as one attachment. When updating it, change the filename in the build
script, download handler, Wrangler configuration and site link together.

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
