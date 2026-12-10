# Platinum Housing Solutions

The public Vite homepage runs in demo mode by default. The R1 increment adds a configuration-gated live screening path and protected administration. See the [local Supabase setup](../docs/operations/SUPABASE-SETUP.md), [environment variables](../docs/operations/ENVIRONMENT-VARIABLES.md), and [verification tracker](../docs/releases/IMPLEMENTATION-TRACKER.md).

## Local development

Run these commands from the frontend directory.

```sh
npm ci
npm run dev
npm run lint
npm exec -- tsc -b
npm run test
npm run build
npm run preview
```

## Vercel

Import with Vite, root `frontend`, build command `npm run build`, output `dist`, and Node.js 24. The tracked Vercel rewrite supports direct `/admin/*` links. The public demo requires no environment variables. Hosted Auth and live screening require the approved settings in the [deployment guide](../docs/operations/VERCEL-DEPLOYMENT.md).

## Client launch details

- Set the approved phone, email, service area, social profiles and policy links in `src/config/site.config.ts`. Add policy links once their destinations are published.
- Replace the temporary logo family in `public/brand/` and the favicon in `public/favicon.svg` with approved artwork when available.
- Set the optional `PLATINUM_SITE_ORIGIN` deployment variable to the approved HTTPS origin. The production build then writes the canonical URL and absolute Open Graph and Twitter image URLs to the static HTML. Once public indexing is approved, update the robots directives in `index.html` and `public/robots.txt`.
- Review and confirm the service terms, including the proposed policy in the FAQ for cases where a suitable opportunity cannot be identified. A real inquiry flow will need a secure API and approved data handling before collecting applicant information.

## Residential imagery

The images in `public/images/` were made with the built-in ImageGen tool for this demo. They illustrate residential settings and housing categories. Each WebP includes a smaller responsive variant. When replacing an image, update its alternative text if the subject changes.

- `hero.webp` — Landscape 3:2 architectural editorial photograph, exterior of a contemporary upscale but believable American three-story rental apartment community at blue hour with warm amber windows, rich slate siding, limestone ground floor, warmly lit front entrance, mature shade trees and grasses. Frame the building on the right with a darker blue sky above and room for navy overlay on the left. High-end architectural magazine, natural straight verticals, realistic, no people, signage, typography, logos or border.
- `moving-day.webp` — Landscape editorial lifestyle photograph of an American Black woman in her 30s with long natural braids and cream sweater holding a cardboard moving box in a sunlit apartment doorway. Candid moment, looking into the home, warm and reassuring, architectural cream tones, natural realism, no writing or logos.
- `studio.webp` — Landscape real estate editorial photograph of a modest modern American studio apartment, wide shot with light oak flooring, oatmeal compact sofa, small breakfast table and tall sunlit windows. Neutral warmth, authentic scale, no people, no text.
- `larger-apartment.webp` — Landscape photo of a spacious two-bedroom American apartment living and dining room, sophisticated everyday family home, deep sage sofa and wide windows, dining table beyond, daylight, warm light wood. Realistic editorial interiors photography, no people, no text.
- `single-family.webp` — Landscape architectural photograph of an inviting American single-family rental home from its sidewalk, white clapboard modern craftsman bungalow with charcoal roof, covered front porch and manicured planted garden, clear blue sky, late afternoon sun, realistic, no text or signage.
- `doorway.webp` — Landscape editorial detail photograph from inside a house of a hand holding brass keys beside a partially open midnight-blue front door with brass hardware, welcoming amber sunlight and subtle green foliage visible outside, photorealistic, no typography or logos.
