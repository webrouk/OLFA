import { test } from 'node:test';
import assert from 'node:assert/strict';
import { classify, decide, DEFAULT_NET_POLICY, impossibleTravel, ipPrefix, isPrivateIp, locationMismatch, normalizePolicy, parseCidr, parseIp, parseRangeList, pauseMinutes, RangeSet } from '../../src/domain/network';
import { cleanBeacon, parseTargets, percentile, rateVital, reportText, targetState, uptimePct } from '../../src/domain/monitoring';

const browser = { 'user-agent': 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)', 'accept-language': 'ar-AE' };

test('addresses: IPv4, IPv6, mapped, CIDR bounds, private ranges, display prefix', () => {
  assert.equal(parseIp('1.2.3.4')!.n, 0x01020304n);
  assert.equal(parseIp('::ffff:1.2.3.4')!.v, 4);
  assert.equal(parseIp('2001:db8::1')!.n, (0x20010db8n << 96n) + 1n);
  assert.equal(parseIp('2001:db8::1.2.3.4')!.n & 0xffffffffn, 0x01020304n);
  assert.equal(parseIp('999.1.1.1'), null);
  assert.equal(parseIp('hello'), null);
  const c = parseCidr('10.1.2.3/8')!;
  assert.equal(c.start, 0x0a000000n);
  assert.equal(c.end, 0x0affffffn);
  assert.ok(isPrivateIp('192.168.1.10') && isPrivateIp('::1') && isPrivateIp('100.64.3.3'));
  assert.ok(!isPrivateIp('5.31.0.1'));
  assert.equal(ipPrefix('94.200.13.77'), '94.200.13.0/24');
  assert.equal(ipPrefix('2a02:4780:a:1::5'), '2a02:4780:a::/48');
});

test('range set finds overlapping and nested ranges, most specific first', () => {
  const s = new RangeSet([
    { cidr: '45.0.0.0/8', kind: 'DATACENTER', label: 'big' },
    { cidr: '45.12.0.0/16', kind: 'VPN', label: 'vpnco' },
    { cidr: '45.12.7.9/32', kind: 'ALLOW' },
    { cidr: '2a0d:5600::/32', kind: 'VPN' },
  ]);
  assert.deepEqual(s.match('45.12.7.9').map((x) => x.kind), ['ALLOW', 'VPN', 'DATACENTER']);
  assert.deepEqual(s.match('45.200.1.1').map((x) => x.label), ['big']);
  assert.deepEqual(s.match('2a0d:5600:1::9').map((x) => x.kind), ['VPN']);
  assert.deepEqual(s.match('8.8.8.8'), []);
  assert.deepEqual(parseRangeList('# tor\n1.2.3.4\n\n5.6.0.0/16 some note\nbad\n2001:db8::/32'), ['1.2.3.4/32', '5.6.0.0/16', '2001:db8::/32']);
});

test('classification: lists, provider, device, proxy headers, scripts', () => {
  const clean = classify({ ip: '5.31.0.1', headers: browser, trustedHops: 1, ranges: [], edgeCountry: 'AE' });
  assert.deepEqual(clean.kinds, []);
  assert.equal(clean.score, 0);
  assert.equal(clean.country, 'AE');
  const tor = classify({ ip: '5.31.0.1', headers: browser, trustedHops: 1, ranges: [{ cidr: '5.31.0.1/32', kind: 'TOR' }] });
  assert.deepEqual(tor.kinds, ['TOR']);
  assert.equal(tor.score, 100);
  const dev = classify({ ip: '5.31.0.1', headers: browser, trustedHops: 1, ranges: [], deviceVpn: true });
  assert.deepEqual(dev.kinds, ['VPN']);
  const prox = classify({ ip: '5.31.0.1', headers: { ...browser, via: '1.1 squid', 'x-forwarded-for': '1.1.1.1, 2.2.2.2, 3.3.3.3' }, trustedHops: 1, ranges: [] });
  assert.deepEqual(prox.kinds, ['PROXY']);
  assert.ok(prox.signals.includes('header:forwarded-chain'));
  const bot = classify({ ip: '5.31.0.1', headers: { 'user-agent': 'python-requests/2.31' }, trustedHops: 1, ranges: [] });
  assert.ok(bot.kinds.includes('BOT'));
  // one soft sign (no language) is noted, never a kind
  const soft = classify({ ip: '5.31.0.1', headers: { 'user-agent': browser['user-agent'] }, trustedHops: 1, ranges: [] });
  assert.deepEqual(soft.kinds, []);
  assert.equal(soft.score, 30);
  const intel = classify({ ip: '5.31.0.1', headers: browser, trustedHops: 1, ranges: [], intel: { hosting: true, vpn: true, country: 'nl' } });
  assert.deepEqual(intel.kinds.sort(), ['DATACENTER', 'VPN']);
  assert.equal(intel.country, 'NL');
  assert.equal(intel.score, 95);
  const allowed = classify({ ip: '5.31.0.1', headers: browser, trustedHops: 1, ranges: [{ cidr: '5.31.0.0/16', kind: 'VPN' }, { cidr: '5.31.0.1/32', kind: 'ALLOW' }] });
  assert.equal(allowed.allowListed, true);
  assert.equal(allowed.score, 0);
});

test('policy: block, flag, admin and member exemptions, allow list, off', () => {
  const vpn = classify({ ip: '5.31.0.1', headers: browser, trustedHops: 1, ranges: [{ cidr: '5.31.0.0/16', kind: 'VPN' }] });
  const p = DEFAULT_NET_POLICY;
  assert.deepEqual(decide(vpn, p, { isAdmin: false }), { action: 'BLOCK', reason: 'VPN' });
  assert.deepEqual(decide(vpn, p, { isAdmin: true }), { action: 'FLAG', reason: 'VPN' });
  assert.deepEqual(decide(vpn, { ...p, allowUsers: ['u1'] }, { isAdmin: false, userId: 'u1' }), { action: 'FLAG', reason: 'VPN' });
  assert.deepEqual(decide(vpn, { ...p, mode: 'flag' }, { isAdmin: false }), { action: 'FLAG', reason: 'VPN' });
  assert.deepEqual(decide(vpn, { ...p, mode: 'off' }, { isAdmin: false }), { action: 'ALLOW', reason: null });
  assert.deepEqual(decide(vpn, { ...p, block: { ...p.block, VPN: false } }, { isAdmin: false }), { action: 'FLAG', reason: 'VPN' });
  const clean = classify({ ip: '5.31.0.1', headers: browser, trustedHops: 1, ranges: [] });
  assert.deepEqual(decide(clean, p, { isAdmin: false }), { action: 'ALLOW', reason: null });
  // TOR named first when several kinds match
  const both = classify({ ip: '5.31.0.1', headers: browser, trustedHops: 1, ranges: [{ cidr: '5.31.0.1/32', kind: 'DATACENTER' }, { cidr: '5.31.0.1/32', kind: 'TOR' }] });
  assert.equal(decide(both, p, { isAdmin: false }).reason, 'TOR');
  // bad settings fall back to safe values
  const n = normalizePolicy({ mode: 'weird', burstPerMinute: 5, block: { VPN: false }, allowUsers: ['a', 3] });
  assert.equal(n.mode, 'block');
  assert.equal(n.burstPerMinute, 60);
  assert.equal(n.block.VPN, false);
  assert.equal(n.block.TOR, true);
  assert.deepEqual(n.allowUsers, ['a']);
  assert.deepEqual([1, 2, 3, 9].map((s) => pauseMinutes(15, s)), [15, 30, 60, 1440]);
});

test('location: impossible travel and device/connection mismatch', () => {
  const dubai = { lat: 25.2, lon: 55.27 };
  const london = { lat: 51.5, lon: -0.12 };
  const t0 = new Date('2026-12-09T08:00:00Z');
  assert.ok(impossibleTravel({ ...dubai, at: t0 }, { ...london, at: new Date('2026-12-09T09:00:00Z') }));
  assert.equal(impossibleTravel({ ...dubai, at: t0 }, { ...london, at: new Date('2026-12-09T17:00:00Z') }), null); // a real flight
  assert.equal(impossibleTravel({ ...dubai, at: t0 }, { lat: 25.3, lon: 55.4, at: new Date('2026-12-09T08:05:00Z') }), null); // same city
  assert.equal(locationMismatch({ ipCountry: 'NL', deviceCountry: 'AE', deviceFresh: true }), true);
  assert.equal(locationMismatch({ ipCountry: 'NL', deviceCountry: 'AE', deviceFresh: false }), false);
  assert.equal(locationMismatch({ ipCountry: 'ae', deviceCountry: 'AE', deviceFresh: true }), false);
  assert.equal(locationMismatch({ ipCountry: null, deviceCountry: 'AE', deviceFresh: true }), false);
});

test('monitoring: targets, state after two failures, uptime, percentiles, beacons, report', () => {
  assert.deepEqual(parseTargets('site=https://sukna.online/|ميتيديا, api=https://api.sukna.online/health/ready, bad=ftp://x'), [
    { name: 'site', url: 'https://sukna.online/', expect: 'ميتيديا' },
    { name: 'api', url: 'https://api.sukna.online/health/ready' },
  ]);
  assert.equal(targetState([true, false]), 'up');
  assert.equal(targetState([false, false]), 'down');
  assert.equal(targetState([false, false, true]), 'up');
  assert.equal(targetState([]), 'unknown');
  assert.equal(uptimePct([true, true, true, false]), 75);
  assert.equal(percentile([5, 1, 4, 2, 3], 75), 4);
  assert.equal(rateVital('LCP', 2400), 'good');
  assert.equal(rateVital('CLS', 0.3), 'poor');
  assert.deepEqual(cleanBeacon({ page: '/en/?utm=x', metrics: { LCP: 1834.6, CLS: 0.04213, INP: -3, FOO: 1 } }), { page: '/en/', device: 'mobile', metrics: [['LCP', 1835], ['CLS', 0.042]] });
  assert.equal(cleanBeacon({ page: 'http://evil', metrics: { LCP: 1 } }), null);
  const r = reportText({
    period: 'day',
    uptime: [{ name: 'site', pct: 100, p95: 180, certDays: 60 }, { name: 'api', pct: 97.9, p95: 240, certDays: 9 }],
    incidents: 1,
    api: { requests: 1000, errors: 3, p95: 220 },
    serverErrors: [{ route: 'GET /v1/x', count: 3 }],
    appErrors: [],
    vitals: [{ metric: 'LCP', p75: 2100, samples: 40 }],
    network: { blocked: 12, flagged: 4, byKind: { VPN: 10, TOR: 2 } },
  });
  assert.equal(r.worst, 'bad');
  assert.match(r.text, /api 97\.9%/);
  assert.match(r.text, /api in 9 d/);
  assert.match(r.text, /12 refused/);
});
