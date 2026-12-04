import { useState } from 'react'

type ImageProps = {
  src: string
  alt: string
  className?: string
  srcSet?: string
  sizes?: string
  priority?: boolean
}

export function ResidentialImage({ src, alt, className = '', srcSet, sizes, priority = false }: ImageProps) {
  const [failed, setFailed] = useState(false)

  return (
    <div className={'residential-image ' + className}>
      {failed ? (
        alt && <div role="img" aria-label={alt} className="image-fallback">
          <img src="/brand/brand-icon.svg" alt="" width="52" height="52" />
        </div>
      ) : (
        <img src={src} srcSet={srcSet} sizes={sizes} alt={alt} width="1536" height="1024"
          loading={priority ? 'eager' : 'lazy'} fetchPriority={priority ? 'high' : 'auto'}
          decoding={priority ? 'auto' : 'async'} onError={() => setFailed(true)} />
      )}
    </div>
  )
}
