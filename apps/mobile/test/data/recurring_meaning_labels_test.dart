import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:payse/data/recurring_meaning_labels.dart';

void main() {
  test('용도 표시명 표가 공통 의미 기준표의 버전·코드·표시명과 같다', () {
    final policy = jsonDecode(
      File('../../apps/ai/contracts/meaning-policy.json').readAsStringSync(),
    ) as Map<String, Object?>;
    final expected = {
      for (final m in policy['meanings']! as List)
        (m as Map)['code'] as String: m['label'] as String,
    };

    expect(recurringMeaningPolicyVersion, policy['version']);
    expect(recurringMeaningLabels, expected);
  });

  test('표에 없는 코드·null은 표시명이 없다', () {
    expect(recurringMeaningLabel('telecom'), '통신 요금');
    expect(recurringMeaningLabel('unknown_code'), isNull);
    expect(recurringMeaningLabel(null), isNull);
  });
}
