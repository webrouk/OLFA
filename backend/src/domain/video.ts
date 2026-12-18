/**
 * Profile videos: at most 15 seconds, of the member themselves. Longer clips
 * are trimmed automatically to their first 15 seconds; everything is
 * re-encoded for every phone (H.264 High · AAC · MP4 with the index at the
 * front so it starts at once) with all metadata (location, device) removed.
 */
export const MAX_VIDEO_SECONDS = 15;
export const MIN_VIDEO_SECONDS = 2;
export const MAX_VIDEO_BYTES = 150 * 1024 * 1024; // a phone's 4K/60 clip of ~15 s
export const VIDEO_MIME = ['video/mp4', 'video/quicktime', 'video/webm', 'video/3gpp'] as const;
export type VideoMime = (typeof VIDEO_MIME)[number];

/** Rendition sizes (long side, px): HD for the profile, SD for Discover autoplay on mobile data. */
export const VIDEO_RENDITIONS = { hd: 1920, sd: 720 } as const;
export type VideoRendition = keyof typeof VIDEO_RENDITIONS;

/** Magic bytes — never the declared type. */
export function sniffVideo(buf: Buffer): VideoMime | null {
  if (buf.length < 12) return null;
  if (buf.toString('ascii', 4, 8) === 'ftyp') {
    const brand = buf.toString('ascii', 8, 12);
    if (brand === 'qt  ') return 'video/quicktime';
    if (/^3g/.test(brand)) return 'video/3gpp';
    if (/^(heic|heix|mif1|msf1|avif)/.test(brand)) return null; // still images in an ISO box
    return 'video/mp4';
  }
  if (buf[0] === 0x1a && buf[1] === 0x45 && buf[2] === 0xdf && buf[3] === 0xa3) return 'video/webm';
  return null;
}

export interface ProbeInfo {
  durationMs: number;
  width: number;
  height: number;
  rotation: number;
  hasAudio: boolean;
  codec: string;
}

/** Reads `ffprobe -show_streams -show_format -of json`. */
export function parseProbe(json: string): ProbeInfo | null {
  let j: { streams?: Record<string, unknown>[]; format?: { duration?: string } };
  try {
    j = JSON.parse(json);
  } catch {
    return null;
  }
  const v = (j.streams ?? []).find((s) => s.codec_type === 'video');
  if (!v) return null;
  const tags = (v.tags ?? {}) as Record<string, string>;
  const side = ((v.side_data_list ?? []) as { rotation?: number }[]).find((d) => typeof d.rotation === 'number');
  const rotation = Math.abs(Number(side?.rotation ?? tags.rotate ?? 0)) % 360;
  const dur = Number(j.format?.duration ?? v.duration ?? 0);
  let w = Number(v.width ?? 0);
  let h = Number(v.height ?? 0);
  if (rotation === 90 || rotation === 270) [w, h] = [h, w]; // as it is shown
  if (!w || !h || !Number.isFinite(dur)) return null;
  return { durationMs: Math.round(dur * 1000), width: w, height: h, rotation, hasAudio: (j.streams ?? []).some((s) => s.codec_type === 'audio'), codec: String(v.codec_name ?? '') };
}

/** Even output size inside `long` (never upscaled), keeping the shape. */
export function fitSize(w: number, h: number, long: number): { width: number; height: number } {
  const s = Math.min(1, long / Math.max(w, h));
  const even = (n: number) => Math.max(2, Math.round((n * s) / 2) * 2);
  return { width: even(w), height: even(h) };
}

/**
 * ffmpeg arguments for one rendition: first 15 s only, auto-rotated, scaled,
 * H.264 High (yuv420p — plays on every iPhone/Android/browser), CRF quality,
 * AAC stereo, no metadata, fast start.
 */
export function transcodeArgs(input: string, output: string, size: { width: number; height: number }, hasAudio: boolean, crf: number): string[] {
  return [
    '-y', '-hide_banner', '-loglevel', 'error',
    '-i', input,
    '-t', String(MAX_VIDEO_SECONDS),
    '-map', '0:v:0', ...(hasAudio ? ['-map', '0:a:0'] : []),
    '-vf', `scale=${size.width}:${size.height}:flags=lanczos,fps=fps=30:round=near,format=yuv420p`,
    '-c:v', 'libx264', '-profile:v', 'high', '-level:v', '4.1', '-preset', 'medium', '-crf', String(crf),
    '-maxrate', size.width * size.height > 1_000_000 ? '8M' : '2.5M', '-bufsize', size.width * size.height > 1_000_000 ? '16M' : '5M',
    ...(hasAudio ? ['-c:a', 'aac', '-b:a', '128k', '-ac', '2', '-ar', '48000'] : ['-an']),
    '-map_metadata', '-1', '-map_chapters', '-1', '-sn', '-dn',
    '-movflags', '+faststart',
    output,
  ];
}
