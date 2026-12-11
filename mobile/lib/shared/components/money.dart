import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import 'labels.dart';

/// ISO-4217 exponents — the same table as backend/src/domain/payments.ts.
const kCurrencyExponent = {'AED': 2, 'SAR': 2, 'QAR': 2, 'OMR': 3, 'KWD': 3, 'BHD': 3, 'JOD': 3, 'EGP': 2, 'MAD': 2, 'USD': 2, 'EUR': 2, 'GBP': 2};

/// Integer minor units → localized amount (never floats in storage). Latin
/// digits in every language.
String money(BuildContext context, int minor, String currency) {
  final exp = kCurrencyExponent[currency] ?? 2;
  final f = NumberFormat.currency(locale: switch (langOf(context)) { 'ar' => 'ar_AE', 'fr' => 'fr', 'es' => 'es', _ => 'en' }, name: currency, symbol: '$currency ', decimalDigits: exp);
  var div = 1;
  for (var i = 0; i < exp; i++) {
    div *= 10;
  }
  return f.format(minor / div);
}
