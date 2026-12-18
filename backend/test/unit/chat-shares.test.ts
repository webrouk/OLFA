import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { normalizeShare, ShareError } from '../../src/domain/chat-shares';

describe('chat shares (v0.66)', () => {
  it('normalises a location (rounded, optional label)', () => {
    const r = normalizeShare({ kind: 'location', lat: 25.2048493, lng: '55.2707828', label: '  Dubai   Mall ' });
    assert.equal(r.type, 'LOCATION');
    assert.deepEqual(JSON.parse(r.body), { v: 1, lat: 25.20485, lng: 55.27078, label: 'Dubai Mall' });
  });
  it('rejects coordinates out of range', () => {
    assert.throws(() => normalizeShare({ kind: 'LOCATION', lat: 91, lng: 0 }), ShareError);
    assert.throws(() => normalizeShare({ kind: 'LOCATION', lat: 'x', lng: 0 }), ShareError);
  });
  it('keeps a contact phone as digits with an optional +', () => {
    const r = normalizeShare({ kind: 'CONTACT', name: 'Sara', phone: '+971 (50) 123-4567' });
    assert.deepEqual(JSON.parse(r.body), { v: 1, name: 'Sara', phone: '+971501234567' });
    assert.throws(() => normalizeShare({ kind: 'CONTACT', name: 'Sara', phone: 'call me' }), ShareError);
    assert.throws(() => normalizeShare({ kind: 'CONTACT', name: '', phone: '0501234567' }), ShareError);
  });
  it('checks bank details (account / IBAN, optional SWIFT)', () => {
    const r = normalizeShare({ kind: 'BANK', holder: 'Ahmed Ali', bank: 'Emirates NBD', account: 'ae07 0331 2345 6789 0123 456', swift: 'ebiladxx' });
    assert.equal(r.type, 'BANK');
    assert.deepEqual(JSON.parse(r.body), { v: 1, holder: 'Ahmed Ali', bank: 'Emirates NBD', account: 'AE070331234567890123456', swift: 'EBILADXX' });
    assert.throws(() => normalizeShare({ kind: 'BANK', holder: 'A', bank: 'X bank', account: '1234' }), ShareError);
    assert.throws(() => normalizeShare({ kind: 'BANK', holder: 'Ahmed', bank: 'X bank', account: '12' }), ShareError);
    assert.throws(() => normalizeShare({ kind: 'BANK', holder: 'Ahmed', bank: 'X bank', account: '123456', swift: 'BAD' }), ShareError);
  });
  it('rejects unknown kinds and strips control characters', () => {
    assert.throws(() => normalizeShare({ kind: 'CARD' }), ShareError);
    assert.throws(() => normalizeShare(null), ShareError);
    const r = normalizeShare({ kind: 'CONTACT', name: 'Sa\u0000ra\n', phone: '0501234567' });
    assert.equal(JSON.parse(r.body).name, 'Sa ra');
  });
});
