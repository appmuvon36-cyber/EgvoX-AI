import type { ImgHTMLAttributes } from 'react';

// Responsive landing illustration: serves pre-generated WebP variants (480/960/1376 px wide, see public/images) with the
// original JPEG as fallback. Intrinsic size is declared to avoid layout shift; below-the-fold images load lazily.
const WIDTHS = [480, 960, 1376] as const;

type Props = Omit<ImgHTMLAttributes<HTMLImageElement>, 'src' | 'srcSet' | 'width' | 'height'> & {
  src: string;
  sizes: string;
  priority?: boolean;
};

export function LandingImage({ src, sizes, priority = false, ...img }: Props) {
  const base = src.replace(/\.jpe?g$/i, '');
  const webp = WIDTHS.map((w) => `${base}-${w}.webp ${w}w`).join(', ');
  return (
    <picture className="contents">
      <source type="image/webp" srcSet={webp} sizes={sizes} />
      <img
        {...img}
        src={src}
        width={1376}
        height={768}
        loading={priority ? 'eager' : 'lazy'}
        decoding={priority ? 'sync' : 'async'}
        fetchPriority={priority ? 'high' : 'auto'}
      />
    </picture>
  );
}
