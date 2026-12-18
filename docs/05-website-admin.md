# Website and admin dashboard (meetedia.com)

- Source: `web/` (see `web/README.md`). Hosting: Hostinger Business, order 61000645, account u185135406, website `sukna.online` (static) for now — moves to `meetedia.com` once the domain is bought (see `docs/DOMAIN.md`).
- Deploy (current method): the branch `site/sukna-online` holds only the built `web/dist`. Hostinger clones it into `public_html` (`hosting_git_deploy-website-repository`, public HTTPS URL).
  To update the site:
  1. `SITE_ORIGIN=https://sukna.online npm run build` in `web/` (until the move; after it, plain `npm run build` — the default is `https://meetedia.com`).
  2. Replace the branch contents with `dist/`, then commit and push.
  3. Call the same operation again; it pulls the branch.
  The root `.htaccess` blocks `.git` and `DEPLOY.md`.
- Alternative: upload a zip of `dist/` with `hosting_files_generate-upload-url` (TUS), then run `hosting_websites_deploy-static-site-archive`. This replaces the whole site.
- Admin API added for the dashboard (all under `/v1/admin`, admin JWT):

| Method | Path | Permission | Notes |
| --- | --- | --- | --- |
| POST | `auth/login` | public | `{email,password,totp?}` → `{accessToken, mfa, totpSetupRequired}`. Enrolled admins without `totp` get 401 with `details.totpRequired`. A code is accepted once (`totp_last_step`) |
| GET | `me` | any (allowed before 2FA set-up) | profile, `totpEnrolled`, permissions |
| POST | `auth/totp/setup` | any (before 2FA) | `{secret, otpauthUrl}`; secret stored sealed with `ADMIN_TOTP_KEY` |
| POST | `auth/totp/confirm` | any (before 2FA) | `{code}` → new token with `mfa: true` |
| GET | `stats` | any | member counters and queue sizes |
| GET | `users?q&status&accountType&page` | users.read | 25 per page; phone masked |
| GET | `users/:id` | users.read | detail + last 20 audit entries |
| GET | `reports?status` | reports.manage | default: OPEN + IN_REVIEW |
| POST | `reports/:id/resolve` | reports.manage | `{status: ACTION_TAKEN|DISMISSED, resolution}` |
| GET | `support/faq` | support.manage | all entries, all languages |

- With `ADMIN_REQUIRE_TOTP=true` (default), a token without `mfa` gets 403 `details.totpSetupRequired` everywhere except the three set-up routes.
- `CORS_ORIGINS` on the API must include `https://meetedia.com` (and `https://sukna.online` while the site is still served there).
- The admin CLI: `npm run admin:create -- --email … --name … --role super_admin` (password read from the terminal, argon2id).
