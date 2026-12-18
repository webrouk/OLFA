import { test } from 'node:test';
import assert from 'node:assert/strict';
import { fitSize, parseProbe, sniffVideo, transcodeArgs } from '../../src/domain/video';

test('sniff: mp4 / mov / webm by magic bytes; still images are not videos', () => {
  const box = (brand: string) => Buffer.concat([Buffer.from([0, 0, 0, 0x20]), Buffer.from('ftyp' + brand)]);
  assert.equal(sniffVideo(box('isom')), 'video/mp4');
  assert.equal(sniffVideo(box('qt  ')), 'video/quicktime');
  assert.equal(sniffVideo(box('heic')), null);
  assert.equal(sniffVideo(Buffer.from([0x1a, 0x45, 0xdf, 0xa3, 0, 0, 0, 0, 0, 0, 0, 0])), 'video/webm');
  assert.equal(sniffVideo(Buffer.from('not a video at all')), null);
});

test('probe: rotation swaps the shown size; audio detected', () => {
  const p = parseProbe(JSON.stringify({ streams: [{ codec_type: 'video', codec_name: 'hevc', width: 1920, height: 1080, side_data_list: [{ rotation: -90 }] }, { codec_type: 'audio' }], format: { duration: '21.4' } }));
  assert.deepEqual(p, { durationMs: 21400, width: 1080, height: 1920, rotation: 90, hasAudio: true, codec: 'hevc' });
  assert.equal(parseProbe('{"streams":[{"codec_type":"audio"}]}'), null);
});

test('sizes are even, keep the shape and never upscale', () => {
  assert.deepEqual(fitSize(2160, 3840, 1920), { width: 1080, height: 1920 });
  assert.deepEqual(fitSize(720, 1280, 1920), { width: 720, height: 1280 });
  assert.deepEqual(fitSize(1081, 1921, 720), { width: 406, height: 720 });
});

test('transcode: 15 s cap, H.264 High yuv420p, AAC, no metadata, fast start', () => {
  const a = transcodeArgs('in', 'out.mp4', { width: 1080, height: 1920 }, true, 20).join(' ');
  for (const part of ['-t 15', '-c:v libx264', '-profile:v high', 'format=yuv420p', '-c:a aac', '-map_metadata -1', '-movflags +faststart']) assert.ok(a.includes(part), part);
  assert.ok(transcodeArgs('in', 'o', { width: 720, height: 1280 }, false, 23).includes('-an'));
});
