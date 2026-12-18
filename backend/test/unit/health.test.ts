import { test } from 'node:test';
import assert from 'node:assert/strict';
import { apiCheck, bucketOf, dbCheck, errorFingerprint, overall, p95, queueCheck, redisCheck, transitions, workerCheck } from '../../src/domain/health';

test('database: down when unreachable; slow or crowded is degraded', () => {
  assert.equal(dbCheck({ ok: false, latencyMs: 0, connections: 0, maxConnections: 100, error: 'ECONNREFUSED' }).status, 'down');
  assert.equal(dbCheck({ ok: true, latencyMs: 12, connections: 20, maxConnections: 100 }).status, 'ok');
  assert.equal(dbCheck({ ok: true, latencyMs: 450, connections: 20, maxConnections: 100 }).status, 'degraded');
  assert.equal(dbCheck({ ok: true, latencyMs: 10, connections: 90, maxConnections: 100 }).status, 'degraded');
});

test('redis memory only counts when a limit is set', () => {
  assert.equal(redisCheck({ ok: true, latencyMs: 2, usedMemory: 9e9, maxMemory: 0 }).status, 'ok');
  assert.equal(redisCheck({ ok: true, latencyMs: 2, usedMemory: 90, maxMemory: 100 }).status, 'degraded');
});

test('queues: backlog degrades; nothing processed for 30 min is down', () => {
  assert.equal(queueCheck('media', { waiting: 3, oldestWaitSec: 4, failed15m: 0 }).status, 'ok');
  assert.equal(queueCheck('media', { waiting: 900, oldestWaitSec: 10, failed15m: 0 }).status, 'degraded');
  assert.equal(queueCheck('media', { waiting: 5, oldestWaitSec: 2000, failed15m: 0 }).status, 'down');
});

test('worker heartbeat and API error rate', () => {
  assert.equal(workerCheck(null).status, 'down');
  assert.equal(workerCheck(30).status, 'ok');
  assert.equal(workerCheck(600).status, 'down');
  assert.equal(apiCheck({ requests: 10, errors5xx: 5, p95Ms: 100 }).status, 'ok'); // too few requests to judge
  assert.equal(apiCheck({ requests: 1000, errors5xx: 30, p95Ms: 100 }).status, 'degraded');
  assert.equal(apiCheck({ requests: 1000, errors5xx: 150, p95Ms: 100 }).status, 'down');
  assert.equal(apiCheck({ requests: 1000, errors5xx: 0, p95Ms: 2000 }).status, 'degraded');
});

test('overall is the worst; incidents open once and close when ok again', () => {
  const checks = [{ name: 'api', status: 'ok' as const, detail: '' }, { name: 'redis', status: 'degraded' as const, detail: '' }, { name: 'worker', status: 'ok' as const, detail: '' }];
  assert.equal(overall(checks), 'degraded');
  const t = transitions(new Set(['worker', 'redis']), checks);
  assert.deepEqual(t.opened.map((c) => c.name), []);
  assert.deepEqual(t.resolved, ['worker']);
  assert.deepEqual(transitions(new Set(), checks).opened.map((c) => c.name), ['redis']);
});

test('p95 from latency buckets', () => {
  assert.equal(p95({ 25: 90, 250: 5, 2000: 5 }), 250);
  assert.equal(p95({}), 0);
  assert.equal(bucketOf(30), 50);
  assert.equal(bucketOf(99999), 30000);
});

test('error fingerprints ignore ids and numbers', () => {
  assert.equal(errorFingerprint('/v1/x/:id', 'row 3f2a9c1e-1111-2222-3333-444455556666 failed after 12 ms'), errorFingerprint('/v1/x/:id', 'row 9e2a9c1e-aaaa-bbbb-cccc-ddddeeeeffff failed after 840 ms'));
  assert.notEqual(errorFingerprint('/a', 'x'), errorFingerprint('/b', 'x'));
});
