import { readFile, writeFile } from 'node:fs/promises'

const configuredOrigin = process.env.PLATINUM_SITE_ORIGIN?.trim()

if (configuredOrigin) {
  const homepage = new URL(configuredOrigin)
  if (homepage.protocol !== 'https:' || homepage.href !== homepage.origin + '/') {
    throw new Error('PLATINUM_SITE_ORIGIN must be an HTTPS origin without a path, credentials, query or fragment.')
  }

  const file = new URL('../dist/index.html', import.meta.url)
  const html = await readFile(file, 'utf8')
  const socialImage = new URL('/images/hero.webp', homepage)
  const withMetadata = html
    .replaceAll('content="/images/hero.webp"', 'content="' + socialImage.href + '"')
    .replace('</head>', '  <link rel="canonical" href="' + homepage.href + '" />\n    <meta property="og:url" content="' + homepage.href + '" />\n  </head>')

  await writeFile(file, withMetadata)
}
