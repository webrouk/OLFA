import { test } from 'node:test';
import assert from 'node:assert/strict';
import { escalate, triage } from '../../src/domain/triage';

test('a threat is a safety case whatever category was picked — critical, to a person within 1 h', () => {
  const r = triage({ source: 'TICKET', category: 'TECHNICAL', text: 'شخص يهددني ويطلب مني فلوس' });
  assert.equal(r.kind, 'SAFETY');
  assert.equal(r.severity, 'CRITICAL');
  assert.equal(r.route, 'HUMAN');
  assert.equal(r.slaHours, 1);
});

test('Arabic spelling variants still match (أ/ا, ة/ه)', () => {
  assert.equal(triage({ source: 'TICKET', category: 'OTHER', text: 'تعرضت لمضايقة من عضو' }).kind, 'HARASSMENT');
});

test('a simple question gets the ready answer, low severity', () => {
  const r = triage({ source: 'TICKET', category: 'ACCOUNT', text: 'لم يصل الرمز على جوالي' });
  assert.equal(r.route, 'AUTO');
  assert.equal(r.autoAnswer, 'OTP_NOT_RECEIVED');
});

test('money is never answered automatically', () => {
  const r = triage({ source: 'TICKET', category: 'PAYMENT', text: 'I was charged twice, how to cancel subscription?' });
  assert.equal(r.kind, 'PAYMENT');
  assert.equal(r.route, 'HUMAN');
  assert.equal(r.autoAnswer, null);
});

test('after an automatic answer the follow-up goes to a person', () => {
  const r = triage({ source: 'TICKET', category: 'ACCOUNT', text: 'code not received still', afterAutoAnswer: true });
  assert.equal(r.route, 'HUMAN');
  assert.ok(r.reasons.includes('auto_answer_not_enough'));
});

test('reports: underage is critical; several reporters raise a "not serious" report', () => {
  assert.equal(triage({ source: 'REPORT', category: 'UNDERAGE', text: '' }).severity, 'CRITICAL');
  assert.equal(triage({ source: 'REPORT', category: 'NOT_SERIOUS', text: '', reporters: 3 }).severity, 'HIGH');
});

test('disputes with money held are high and human', () => {
  const r = triage({ source: 'DISPUTE', text: 'session did not happen', amountMinor: 25000 });
  assert.equal(r.kind, 'CONSULTATION_DISPUTE');
  assert.equal(r.severity, 'HIGH');
  assert.equal(r.route, 'HUMAN');
});

test('repeated complaints are raised to high', () => {
  assert.equal(triage({ source: 'TICKET', category: 'OTHER', text: 'suggestion', recentCases: 4 }).severity, 'HIGH');
});

test('SLA: past due without a reply → one level up; replied → nothing', () => {
  const created = new Date('2026-12-09T00:00:00Z');
  assert.equal(escalate('MEDIUM', created, null, new Date('2026-12-10T01:00:00Z')), 'HIGH');
  assert.equal(escalate('MEDIUM', created, null, new Date('2026-12-09T20:00:00Z')), null);
  assert.equal(escalate('MEDIUM', created, new Date('2026-12-09T02:00:00Z'), new Date('2026-12-11T00:00:00Z')), null);
  assert.equal(escalate('CRITICAL', created, null, new Date('2026-12-11T00:00:00Z')), null);
});
