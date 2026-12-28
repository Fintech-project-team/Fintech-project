import 'package:flutter_test/flutter_test.dart';
import 'package:payse/data/analysis/recurring_candidate_seen_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 2026-12-15: 기기 저장소 대신 쓰는 메모리 대역. [failing]이면 읽기·쓰기에서 예외를 던진다.
class _FakePreferences implements SharedPreferencesAsync {
  _FakePreferences({this.failing = false});

  final bool failing;
  final Map<String, List<String>> values = {};

  @override
  Future<List<String>?> getStringList(String key) async {
    if (failing) throw Exception('저장소 없음');
    return values[key];
  }

  @override
  Future<void> setStringList(String key, List<String> value) async {
    if (failing) throw Exception('저장소 없음');
    values[key] = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('기기에 저장한 확인 기록은 새 인스턴스(앱 재실행)에서도 읽힌다', () async {
    final prefs = _FakePreferences();
    expect(
      await DeviceRecurringSeenStore(preferences: prefs).save('u1', {'a'}),
      isTrue,
    );
    expect(
      await DeviceRecurringSeenStore(preferences: prefs).read('u1'),
      contains('a'),
    );
  });

  test('기기 저장에 실패해도 이번 실행의 다른 인스턴스는 사용자별 기록을 함께 본다', () async {
    final first = DeviceRecurringSeenStore(
      preferences: _FakePreferences(failing: true),
    );
    expect(await first.save('fail-user', {'g1'}), isFalse);
    final home = DeviceRecurringSeenStore(
      preferences: _FakePreferences(failing: true),
    );
    expect(await home.read('fail-user'), {'g1'});
    expect(await home.read('other-user'), isEmpty);
  });
  test('저장은 사용자별 이름의 기기 값으로 남는다', () async {
    final prefs = _FakePreferences();
    await DeviceRecurringSeenStore(preferences: prefs)
        .save('stored-user', {'b', 'a'});
    expect(prefs.values, {
      'recurring-seen.stored-user': ['a', 'b'],
    });
  });

  test('이번 실행에서 저장한 적 없는 사용자도 기기에 남은 값만으로 복원된다', () async {
    final prefs = _FakePreferences()
      ..values['recurring-seen.restored-user'] = ['h1', 'h2'];
    final store = DeviceRecurringSeenStore(preferences: prefs);
    expect(await store.read('restored-user'), {'h1', 'h2'});
    expect(await store.read('other-restored-user'), isEmpty);
  });
}
