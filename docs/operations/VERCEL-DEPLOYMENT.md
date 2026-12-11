# Vercel deployment

| Environment | Frontend | Backend |
| --- | --- | --- |
| Development | Vite local on approved loopback origin | Local Supabase with synthetic fixtures after M02 |
| Preview | Protected Vercel preview, no indexing and explicit Auth callback domain | Isolated hosted preview with synthetic records, separate provider sandbox |
| Production | Vercel production deployment and approved canonical domain in R2 | Supabase `pidxyvgyetusvseioupp`, with seven migration versions verified |

Import the Git repository into Vercel with Root Directory `frontend`, framework Vite, Install Command `npm ci`, Build Command `npm run build`, Output Directory `dist`, and Node.js 24 as validated locally. `frontend/vercel.json` rewrites `/admin/*` and `/portal/*` to the SPA, with no-store, noindex and referrer protection. Verify direct navigation to login, protected pages and each reset callback in preview. Deploy the compatible backend before enabling the customer portal for a hosted audience.

Deploy schema and compatible APIs to a verified preview target first, then deploy frontend preview through Git. Test from preview using isolated Supabase data, Auth redirects, keys and provider sandbox. Review logs and customer isolation. Promote approved backend changes before switching frontend to compatible production code. Keep public SEO off until domain and indexing approval. The production backend baseline and anonymous catalog were verified independently of Vercel deployment. Keep `VITE_SCREENING_LIVE=false` until the hosted screening launch checks pass. [Environment configuration](ENVIRONMENT-VARIABLES.md) · [Release checklist](../releases/RELEASE-CHECKLIST.md) · [Vite on Vercel](https://vercel.com/docs/frameworks/frontend/vite)

Set the existing production `VITE_SUPABASE_URL` and its `VITE_SUPABASE_PUBLISHABLE_KEY` only in the intended production build. Keep `VITE_SCREENING_LIVE=false`. Configure `VITE_CAPTCHA_SITE_KEY`, `VITE_SCREENING_NOTICE_VERSION` and `VITE_SCREENING_PRIVACY_URL` from the approved hosted settings. Preview builds need separate approved credentials and synthetic data. Validate direct navigation, headers and the exact recovery and invitation paths on the deployed origin before sign-off.

The `/privacy-policy` rewrite serves notice version `1.0.0` and sends `X-Robots-Tag: noindex, nofollow` while the draft awaits approval. Confirm the direct URL, reload and footer navigation after the Git production deployment. When the approved notice and hosted security checks pass, set the Production notice version and URL to match the approved page, open the backend, and redeploy with `VITE_SCREENING_LIVE=true`. [Hosted screening setup](SUPABASE-SETUP.md#hosted-screening-configuration)

## Screening relay

`/api/submit-screening` runs on the existing Vercel project. It uses the platform's `x-vercel-forwarded-for` header and rejects missing or invalid addresses. It sends a keyed fingerprint, a timestamp and a signature bound to the payload, origin and idempotency key to the project's Supabase function. The function accepts signatures within 30 seconds and continues to enforce the existing rate, CAPTCHA, notice and persistence checks. The application sends fingerprints to Supabase and omits raw visitor IP addresses from its own logs and records. Hosting providers may still process connection metadata. [Vercel request headers](https://vercel.com/docs/headers/request-headers)

Store the same 64-character random hexadecimal `PHS_SCREENING_RELAY_KEY` as a sensitive Production runtime variable in Vercel and as a Supabase Edge secret. Use a different key for each isolated environment. With intake closed, a same-origin JSON request using a valid idempotency key should reach the Edge Function and return HTTP 503 with its correlation ID. Check that receipt path without sending applicant fields. Redeploy Vercel after setting the runtime key. Keep intake closed until approved hosted acceptance.

Run this from Git Bash with Vercel CLI authenticated and `frontend` linked to the existing Vercel project. Confirm the linked project serves `platinum-housing-solutions.vercel.app` before continuing. The command creates the initial key and keeps Supabase intake closed.

```bash
(
  set +x
  umask 077
  phs_secret_env=$(mktemp) || exit 1
  trap 'rm -f -- "$phs_secret_env"' EXIT
  phs_relay_key=$(openssl rand -hex 32) || exit 1
  printf '%s' "$phs_relay_key" | vercel env add PHS_SCREENING_RELAY_KEY production --sensitive --cwd frontend || exit 1
  printf 'PHS_SCREENING_RELAY_KEY=%s\nPHS_SCREENING_ACCEPTING=false\n' "$phs_relay_key" > "$phs_secret_env"
  npm run supabase -- secrets set --env-file "$phs_secret_env" --remote=pidxyvgyetusvseioupp --yes
)
```

Staff Management lives at `/admin/users`, and staff activation uses `/admin/activate` through the existing SPA rewrite. Keep production-only `VITE_STAFF_MANAGEMENT=false` (or unset) until the staff migration, production Auth configuration, approved test delivery and activation pass. Confirm current Vercel screening settings before redeploying. Preview deployments must never use the production staff Auth or database for synthetic invitations. [Staff setup](SUPABASE-SETUP.md#production-staff-invitation-rollout)
