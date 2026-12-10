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
