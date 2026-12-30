// Preserve medical-history fields saved by older releases when editing
// demographics or changing reminders. The API accepts only these known fields.
const patientDefaults = <String, dynamic>{
  'name': '',
  'phone': '+91',
  'dob': '',
  'email': '',
  'address': '',
  'bloodGroup': '',
  'gender': 'Unspecified',
  'conditions': '',
  'allergies': '',
  'treatments': '',
  'archived': false,
  'whatsappConsent': false,
  'smsConsent': false,
};

Map<String, dynamic> editablePatient(Map<String, dynamic>? p) => {
  for (final f in patientDefaults.entries) f.key: p?[f.key] ?? f.value,
  if (p != null) 'updatedAt': p['updatedAt'],
};

String patientPhone(String input) {
  final value = input.replaceAll(RegExp(r'[\s()-]'), '');
  if (value.startsWith('+')) return value;
  return '+91' + value.replaceFirst(RegExp(r'^(?:91|0091|0)(?=\d{10}$)'), '');
}

bool validPatientPhone(String value) => value.startsWith('+91')
    ? RegExp(r'^\+91\d{10}$').hasMatch(value)
    : RegExp(r'^\+[1-9]\d{7,14}$').hasMatch(value);

int paise(String? amount) {
  if (amount == null || amount.isEmpty) return 0;
  final parts = amount.split('.');
  return int.parse(parts.first) * 100 +
      (parts.length > 1
          ? int.parse(parts.last.padRight(2, '0').substring(0, 2))
          : 0);
}

// Empty amountPaid means "unknown". An explicit zero means no money was
// collected and the full charge is outstanding.
({int paid, int balance}) patientPayments(
  Iterable<Map<String, dynamic>> visits,
) {
  int paid = 0, balance = 0;
  for (final v in visits) {
    if ((v['amountPaid'] ?? '') == '') continue;
    final amount = paise(v['amountPaid']);
    paid += amount;
    balance += paise(v['totalCharge']) - amount;
  }
  return (paid: paid, balance: balance);
}
