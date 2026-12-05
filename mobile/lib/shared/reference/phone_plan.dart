import 'phone_plans.dart';

/// A country's mobile numbering plan (calling code, mobile lengths after it,
/// how mobiles start, example). Same table and same rules as the server
/// (backend/src/domain/phone-plan.ts), so what the app accepts is what the
/// server accepts and the SMS code goes to the right country.
class PhonePlan {
  const PhonePlan(this.dial, this.lengths, this.prefix, this.example, {this.areas = const []});
  final String dial;
  final List<int> lengths;
  final String? prefix;
  final String example;
  final List<String> areas;

  int get maxLength => lengths.reduce((a, b) => a > b ? a : b);
  int get minLength => lengths.reduce((a, b) => a < b ? a : b);
}

enum PhoneProblem { country, dial, length, prefix }

/// ok → [e164] and [national] are set; otherwise [problem] says why.
class PhoneCheck {
  const PhoneCheck.ok(this.e164, this.national) : problem = null;
  const PhoneCheck.bad(this.problem)
      : e164 = null,
        national = null;
  final String? e164;
  final String? national;
  final PhoneProblem? problem;
  bool get ok => problem == null;
}

PhonePlan? phonePlanOf(String iso) => phonePlans[iso.toUpperCase()];

/// Normalises what was typed (spaces, a leading 0, the country code pasted in
/// front) and checks it against the country's mobile plan.
PhoneCheck checkPhone(String iso, String dialCode, String typed) {
  final plan = phonePlanOf(iso);
  if (plan == null) return const PhoneCheck.bad(PhoneProblem.country);
  if (dialCode.replaceAll(RegExp(r'\D'), '') != plan.dial) return const PhoneCheck.bad(PhoneProblem.dial);
  var n = typed.replaceAll(RegExp(r'\D'), '');
  final max = plan.maxLength;
  if (n.startsWith('00${plan.dial}') && n.length > max) {
    n = n.substring(2 + plan.dial.length);
  } else if (n.startsWith(plan.dial) && n.length > max) {
    n = n.substring(plan.dial.length);
  }
  if (plan.dial.length == 4 && plan.dial.startsWith('1') && n.length == 10) {
    final area = n.substring(0, 3);
    if (area == plan.dial.substring(1)) {
      n = n.substring(3);
    } else if (plan.areas.contains(area)) {
      return PhoneCheck.ok('+1$n', n);
    }
  }
  if (!(plan.prefix?.startsWith('0') ?? false)) n = n.replaceFirst(RegExp(r'^0+'), '');
  if (!plan.lengths.contains(n.length)) return const PhoneCheck.bad(PhoneProblem.length);
  if (plan.prefix != null && !RegExp('^(?:${plan.prefix})').hasMatch(n)) return const PhoneCheck.bad(PhoneProblem.prefix);
  return PhoneCheck.ok('+${plan.dial}$n', n);
}

/// Groups a national number for reading: 50 123 4567 · 201 555 0123 · 7400 123456.
String groupNational(String digits) {
  final d = digits.replaceAll(RegExp(r'\D'), '');
  if (d.length < 7) return d;
  final head = d.length - 7;
  final parts = <String>[if (head > 0) d.substring(0, head), d.substring(head, head + 3), d.substring(head + 3)];
  return parts.join(' ');
}

/// "9" or "10–11": the digit counts a mobile number may have.
String lengthsLabel(PhonePlan p) => p.minLength == p.maxLength ? '${p.minLength}' : '${p.minLength}–${p.maxLength}';
