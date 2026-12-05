import { spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fitSize, MAX_VIDEO_SECONDS, MIN_VIDEO_SECONDS, parseProbe, ProbeInfo, transcodeArgs, VIDEO_RENDITIONS, VideoRendition } from '../../domain/video';
import { processImage, Processed } from './image-pipeline';

function run(bin: string, args: string[], timeoutMs = 180_000): Promise<string> {
  return new Promise((resolve, reject) => {
    const p = spawn(bin, args, { stdio: ['ignore', 'pipe', 'pipe'] });
    let out = '';
    let err = '';
    const t = setTimeout(() => p.kill('SIGKILL'), timeoutMs);
    p.stdout.on('data', (d) => (out += d));
    p.stderr.on('data', (d) => (err += d));
    p.on('error', reject);
    p.on('close', (code) => {
      clearTimeout(t);
      if (code === 0) resolve(out);
      else reject(new Error(`${bin} exited ${code}: ${err.slice(0, 400)}`));
    });
  });
}

export interface ProcessedVideo {
  probe: ProbeInfo;
  /** what is kept: min(original, 15 s) */
  durationMs: number;
  trimmed: boolean;
  sha256: string;
  renditions: Record<VideoRendition, Buffer>;
  /** a frame from the first second, as the usual image variants (thumb/card/full/blur) */
  poster: Processed;
  /** a few frames across the clip, for the "is it really them" face check */
  frames: Buffer[];
}

/**
 * Validates and re-encodes a profile video in a private temp dir:
 * probe → refuse if too short / unreadable → trim to 15 s → HD + SD MP4 →
 * poster + sample frames. The original never leaves private storage.
 */
export async function processVideo(original: Buffer, opts: { ffmpeg?: string; ffprobe?: string } = {}): Promise<ProcessedVideo> {
  const ffmpeg = opts.ffmpeg ?? 'ffmpeg';
  const ffprobe = opts.ffprobe ?? 'ffprobe';
  const dir = await mkdtemp(join(tmpdir(), 'olfa-video-'));
  try {
    const input = join(dir, 'in');
    await writeFile(input, original);
    const probe = parseProbe(await run(ffprobe, ['-v', 'error', '-show_streams', '-show_format', '-of', 'json', input], 30_000));
    if (!probe) throw new Error('unreadable');
    if (probe.durationMs < MIN_VIDEO_SECONDS * 1000) throw new Error('too_short');
    if (Math.min(probe.width, probe.height) < 360) throw new Error('too_small');

    const renditions = {} as Record<VideoRendition, Buffer>;
    for (const [name, long] of Object.entries(VIDEO_RENDITIONS) as [VideoRendition, number][]) {
      const out = join(dir, `${name}.mp4`);
      await run(ffmpeg, transcodeArgs(input, out, fitSize(probe.width, probe.height, long), probe.hasAudio, name === 'hd' ? 20 : 23));
      renditions[name] = await readFile(out);
    }
    const kept = Math.min(probe.durationMs, MAX_VIDEO_SECONDS * 1000);
    // poster from the HD rendition (already rotated and clean), then sample frames
    const frameAt = async (sec: number, name: string) => {
      const f = join(dir, `${name}.jpg`);
      await run(ffmpeg, ['-y', '-hide_banner', '-loglevel', 'error', '-ss', sec.toFixed(2), '-i', join(dir, 'hd.mp4'), '-frames:v', '1', '-q:v', '2', f], 30_000);
      return readFile(f);
    };
    const poster = await processImage(await frameAt(Math.min(0.5, kept / 2000), 'poster'));
    const frames: Buffer[] = [];
    for (const at of [0.2, 0.5, 0.8]) frames.push(await frameAt((kept / 1000) * at, `f${at}`));
    return { probe, durationMs: kept, trimmed: probe.durationMs > MAX_VIDEO_SECONDS * 1000 + 50, sha256: createHash('sha256').update(original).digest('hex'), renditions, poster, frames };
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}
