# Environment variables

Use the placeholder-only [frontend template](../../frontend/.env.example) and [Edge template](../../supabase/functions/.env.example). Bundled `VITE_` values are public. Store privileged values in deployment secrets or an ignored local environment file.

| Name or setting | Visibility / storage | Environment and stage |
| --- | --- | --- |
| `PLATINUM_SITE_ORIGIN` | Vercel build-time setting, public in HTML result | Existing optional HTTPS origin, use approved domain for production SEO, omit for isolated preview |
| `VITE_SUPABASE_URL`, `VITE_SUPABASE_PUBLISHABLE_KEY` | Public browser build config only | Planned M02, use corresponding local/preview/production project. Publishable key does not confer user permission. |
| `VITE_SCREENING_LIVE`, `VITE_CAPTCHA_SITE_KEY`, `VITE_SCREENING_NOTICE_VERSION`, `VITE_SCREENING_PRIVACY_URL` | Public client | Set the flag to `true` only after hosted acceptance with the approved Turnstile site key, matching notice version, and published privacy URL. Otherwise screening displays an availability message. |
| `VITE_RENTAL_APPLICATIONS` | Public client | Defaults to false. Only expose application routes after the approved additive migration, an active versioned application policy and acceptance of the restricted-data workflow. The backend independently enforces policy, tenant scope and eligibility. |
| `VITE_RELEASE_2_OPERATIONS` | Public client | Defaults to false. Enables report routes and the portal email preference after their migrations and applicable acceptance. |
| `VITE_CUSTOMER_INVITATIONS` | Public client | Defaults to false. Switches the admin profile from legacy provisioning to automatic invitations after migration, sender and hosted acceptance. |
| `PHS_CUSTOMER_INVITATIONS_ENABLED`, `PHS_INVITATION_SITE_ORIGIN` | Invitation Edge runtime | Keep false until rollout. The production origin selects exact CORS and Auth redirects. The function uses Supabase-managed runtime credentials. |
| `VITE_STAFF_MANAGEMENT` | Public client | Defaults to false. Enables sending, resending and staff activation after Auth acceptance. The directory and account controls use the existing staff.manage permission and staff migration independently. |
| `PHS_STAFF_INVITATIONS_ENABLED` | Staff invitation Edge runtime | Defaults to false. Requires Supabase-managed runtime credentials and the existing exact `PHS_INVITATION_SITE_ORIGIN`. Configure Gmail SMTP in Supabase Auth. |
| `VITE_SERVICE_OFFERS` | Public client | Defaults to false. Requires the service offer migrations, owner-approved policy and target acceptance. |
| `VITE_STRIPE_SANDBOX` | Public client | Defaults to false. Set only on the isolated sandbox frontend after testing its backend configuration. |
| `PHS_STRIPE_SANDBOX_ENABLED`, `PHS_STRIPE_ACCOUNT`, `PHS_STRIPE_SITE_ORIGIN` | Stripe Edge runtime | Defaults to disabled. Set the sandbox account ID and exact isolated HTTPS origin. Live keys and the production project or origin are rejected. |
| `PHS_STRIPE_SANDBOX_KEY`, `PHS_STRIPE_SANDBOX_WEBHOOK_SECRET` | Supabase Edge secrets | Use independent sandbox-only credentials and the signing secret for the isolated webhook endpoint. |
| `PHS_OFFER_JOBS_ENABLED`, `PHS_OFFER_JOB_SECRET` | Supabase Edge runtime | Defaults to disabled. Use an independent random secret of at least 32 characters. A reviewed Cron invocation must POST with the matching bearer token via protected secret storage. No production schedule is installed. |
| `PHS_EMAIL_DELIVERY_ENABLED`, `PHS_EMAIL_WORKER_SECRET`, `PHS_EMAIL_RESEND_API_KEY`, `PHS_EMAIL_FROM`, `PHS_EMAIL_SITE_ORIGIN` | Email Edge runtime; secret and provider key server-only | Delivery defaults off both in the database and the worker. Approve and verify the sender and provider, use a dedicated random worker secret, and schedule an authenticated POST only after isolated acceptance. [Resend send API](https://resend.com/docs/api-reference/emails/send-email) |
| `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEYS` | Supabase runtime settings | Hosted Edge defaults where applicable |
| `SUPABASE_SECRET_KEYS`, legacy `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_DB_URL` | Privileged runtime or controlled operator use only | Hosted Edge defaults where applicable. Keep elevated client usage narrow. |
| `SUPABASE_ACCESS_TOKEN`, `SUPABASE_DB_PASSWORD` | Operator or protected CI environment | Release operator only when needed; use least privilege and approved secret handling. |
| `PHS_ALLOWED_ORIGINS`, `PHS_CAPTCHA_HOSTNAMES`, `PHS_PRIVACY_NOTICE_VERSION`, `PHS_RATE_HMAC_KEY`, `PHS_CAPTCHA_SECRET` | Edge runtime configuration, HMAC and CAPTCHA secret server-only | Match frontend origins, action `screening`, widget hostname and notice version. Use an independent random HMAC key of at least 32 characters. |
| `PHS_SCREENING_RELAY_KEY` | Vercel and Edge runtimes, server-only | Share a random 32-byte key encoded as 64 lowercase hex characters between exactly one pair of deployment environments. Keep preview keys and Supabase projects separate from production. |
| `PHS_CLIENT_IP_HEADER` | Local Edge runtime | For an optional direct loopback gateway integration. Hosted intake requires the authenticated relay. |
| `PHS_SCREENING_ACCEPTING` | Edge runtime configuration | Keep `false` during deployment and acceptance. Only explicit `true` opens the backend for submissions. |
| Auth SMTP credentials and callback URLs | Supabase Auth settings | Planned M03. Verified sender, approved redirects and recovery experience in each environment. |
| `PHS_EMAIL_API_KEY`, `PHS_PAYMENT_API_KEY`, `PHS_PAYMENT_WEBHOOK_SECRET`, `PHS_VERIFICATION_API_KEY`, `PHS_VERIFICATION_WEBHOOK_SECRET`, `PHS_SCAN_API_KEY` | Proposed server-only Edge secrets | R2 only for approved providers. Names may be finalized with provider selection and documented before implementation. |
| `PHS_PREVIEW_PROJECT_REF`, `PHS_PRODUCTION_PROJECT_REF` | Non-secret operator identifiers, not browser variables by default | Target selection in reviewed commands, never hardcoded example refs. |

Set public values in Vercel per deployment environment, and Edge secrets in the matching Supabase project. Use separate provider credentials for sandbox and production. During rotation deploy/test new keys, retire old keys, confirm telemetry redaction and remove old build artifacts with leaked material if applicable. Treat any `VITE_` variable as public. Scan the built browser bundle for stray privileged credentials. [Supabase Edge secrets](https://supabase.com/docs/guides/functions/secrets) · [Vercel environment variables](https://vercel.com/docs/environment-variables)

The draft screening notice uses version `1.0.0`. The frontend template points to `/privacy-policy`; the proposed production URL is `https://platinum-housing-solutions.vercel.app/privacy-policy`. Verify the deployed URL and set the same approved version in Vercel and Supabase before activating intake. [Privacy approval](../security/PRIVACY-AND-RETENTION.md)
