import { createHash } from 'node:crypto';
import sharp from 'sharp';

export const ALLOWED_MIME = ['image/jpeg', 'image/png', 'image/webp', 'image/heic'] as const;
export type AllowedMime = (typeof ALLOWED_MIME)[number];
export const MAX_UPLOAD_BYTES = 20 * 1024 * 1024; // full-resolution phone photos (HEIC/JPEG 48 MP)

// high resolution for today's phones (3x screens): full 2048 px, card 1080 px, thumb 320 px
export const VARIANTS = { thumb: 320, card: 1080, full: 2048 } as const;
const QUALITY: Record<keyof typeof VARIANTS, number> = { thumb: 78, card: 86, full: 90 };
/** `blur` is a small, heavily blurred copy used while a member hides photos until match. */
export type VariantName = keyof typeof VARIANTS | 'blur';

export interface Processed {
  width: number;
  height: number;
  sha256: string;
  phash: string; // 64-bit difference hash, hex
  variants: Record<VariantName, Buffer>;
}

/**
 * Auto-orients, strips ALL metadata (EXIF/GPS), and produces WebP variants.
 * The original never leaves private storage.
 */
export async function processImage(original: Buffer): Promise<Processed> {
  const base = sharp(original, { failOn: 'error', limitInputPixels: 50_000_000 }).rotate();
  const meta = await base.metadata();
  if (!meta.width || !meta.height || meta.width < 300 || meta.height < 300) throw new Error('image too small');

  const variants = {} as Record<VariantName, Buffer>;
  for (const [name, size] of Object.entries(VARIANTS) as [keyof typeof VARIANTS, number][]) {
    variants[name] = await base
      .clone()
      .resize({ width: size, height: size, fit: 'inside', withoutEnlargement: true })
      .webp({ quality: QUALITY[name], smartSubsample: true, effort: 5 })
      .toBuffer(); // sharp drops metadata unless .withMetadata() is called
  }
  // Heavily blurred small copy for "blur photos until match" — the only one shown then.
  variants.blur = await base.clone().resize({ width: 96, height: 96, fit: 'inside' }).blur(12).webp({ quality: 50 }).toBuffer();
  return {
    width: meta.width,
    height: meta.height,
    sha256: createHash('sha256').update(original).digest('hex'),
    phash: await dHash(original),
    variants,
  };
}

/** dHash: 9×8 grayscale, compare adjacent pixels → 64 bits. Near-duplicates have small Hamming distance. */
export async function dHash(img: Buffer): Promise<string> {
  const px = await sharp(img).rotate().grayscale().resize(9, 8, { fit: 'fill' }).raw().toBuffer();
  let bits = 0n;
  for (let y = 0; y < 8; y++) {
    for (let x = 0; x < 8; x++) {
      bits = (bits << 1n) | (px[y * 9 + x] > px[y * 9 + x + 1] ? 1n : 0n);
    }
  }
  return bits.toString(16).padStart(16, '0');
}

export function hamming(a: string, b: string): number {
  let x = BigInt(`0x${a}`) ^ BigInt(`0x${b}`);
  let n = 0;
  while (x) {
    n += Number(x & 1n);
    x >>= 1n;
  }
  return n;
}

/** Magic-byte sniffing — never trust the declared Content-Type. */
export function sniffImage(buf: Buffer): AllowedMime | null {
  if (buf.length < 12) return null;
  if (buf[0] === 0xff && buf[1] === 0xd8 && buf[2] === 0xff) return 'image/jpeg';
  if (buf.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))) return 'image/png';
  if (buf.toString('ascii', 0, 4) === 'RIFF' && buf.toString('ascii', 8, 12) === 'WEBP') return 'image/webp';
  const brand = buf.toString('ascii', 4, 12);
  if (/^ftyp(heic|heix|mif1|msf1)/.test(brand)) return 'image/heic';
  return null;
}

/**
 * Chat photo at its original size (v0.60): the server re-encodes once, only to
 * guarantee no metadata (EXIF/GPS) survives — same pixel size, near-lossless
 * (q95, 4:4:4). Up to 100 MP; larger pictures are refused.
 */
export async function sanitizeChatImage(buf: Buffer): Promise<{ data: Buffer; width: number; height: number }> {
  const { data, info } = await sharp(buf, { failOn: 'error', limitInputPixels: 100_000_000 })
    .rotate() // apply EXIF orientation, then drop all metadata
    .jpeg({ quality: 95, mozjpeg: true, chromaSubsampling: '4:4:4' })
    .toBuffer({ resolveWithObject: true });
  return { data, width: info.width, height: info.height };
}

/** The light picture shown in the chat bubble (the original opens full screen): ≤ 1280 px, q82. */
export async function chatPreview(buf: Buffer): Promise<Buffer> {
  return sharp(buf, { failOn: 'error', limitInputPixels: 100_000_000 })
    .resize({ width: 1280, height: 1280, fit: 'inside', withoutEnlargement: true })
    .jpeg({ quality: 82, mozjpeg: true })
    .toBuffer();
}
