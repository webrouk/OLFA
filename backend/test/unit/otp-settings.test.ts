import { test, describe } from 'node:test';
import assert from 'node:assert/strict';
import { isSmsDomain, otpCombinationProblem, otpSettingProblem } from '../../src/domain/otp-settings';

describe('admin OTP settings (v0.32)', () => {
  test('numbers inside the safe ranges pass, others are refused', () => {
    assert.equal(otpSettingProblem('otp.ttlSeconds', 300), null);
    assert.match(otpSettingProblem('otp.ttlSeconds', 30) ?? '', /between 60 and 300/);
    assert.match(otpSettingProblem('otp.maxVerifyAttempts', 50) ?? '', /between 3 and 5/);
    assert.match(otpSettingProblem('otp.perPhoneMaxRequests', 2.5) ?? '', /whole number/);
    assert.match(otpSettingProblem('otp.perIpMaxRequests', '10') ?? '', /whole number/);
  });
  test('other settings are not judged here', () => {
    assert.equal(otpSettingProblem('matching.weights', { a: 1 }), null);
  });
  test('SMS autofill domain', () => {
    assert.ok(isSmsDomain('sukna.online'));
    assert.ok(isSmsDomain('app.olfa.ae'));
    assert.equal(isSmsDomain('olfa'), false);
    assert.equal(isSmsDomain('sukna.online #1'), false);
    assert.equal(isSmsDomain('https://sukna.online'), false);
    assert.match(otpSettingProblem('otp.smsDomain', 'x') ?? '', /domain/);
  });
  test('the resend wait must be shorter than the code validity', () => {
    assert.equal(otpCombinationProblem({ 'otp.ttlSeconds': 300, 'otp.resendCooldownSeconds': 45 }), null);
    assert.ok(otpCombinationProblem({ 'otp.ttlSeconds': 120, 'otp.resendCooldownSeconds': 120 }));
  });
});
