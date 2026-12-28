import 'package:shared_preferences/shared_preferences.dart';

/// 2026-12-15: 사용자가 목록에서 이미 확인한 반복 후보의 묶음 식별값을 보관한다. 홈 안내 띠가 같은 후보를 다시 알리지 않게 한다.
abstract interface class RecurringSeenStore {
  /// 2026-12-15: 사용자 [userId]가 확인한 식별값을 반환한다. 없거나 읽지 못하면 빈 집합이다.
  Future<Set<String>> read(String userId);

  /// 2026-12-15: 사용자 [userId]의 확인한 식별값을 [ids]로 바꾼다. 저장하지 못하면 false다.
  Future<bool> save(String userId, Set<String> ids);
}

/// 2026-12-15: 메모리 보관. 시험과 기기 저장소를 쓸 수 없는 환경에서 쓴다.
class MemoryRecurringSeenStore implements RecurringSeenStore {
  final Map<String, Set<String>> _ids = {};

  /// 2026-12-15: 메모리의 식별값을 반환한다.
  @override
  Future<Set<String>> read(String userId) async => {...?_ids[userId]};

  /// 2026-12-15: 메모리에 식별값을 둔다.
  @override
  Future<bool> save(String userId, Set<String> ids) async {
    _ids[userId] = {...ids};
    return true;
  }
}

/// 2026-12-15: 기기 저장소(shared_preferences). 앱을 다시 켜도 남는다. 후보 이름이 아닌 해시값만 담아 보안 저장소를 쓰지 않으며,
/// 앱 실행 중에는 사용자별 기록을 모든 인스턴스가 메모리로 함께 보관해, 기기 저장에 실패해도 처음 연결 화면에서 본 후보를 홈이
/// 다시 알리지 않는다. 읽거나 쓰지 못하면 그 메모리 기록만으로 동작한다.
class DeviceRecurringSeenStore implements RecurringSeenStore {
  /// 2026-12-15: 기기 저장소 [preferences]로 만든다. 없으면 처음 쓸 때 기본 저장소를 연다.
  DeviceRecurringSeenStore({SharedPreferencesAsync? preferences})
    : _opened = preferences;

  SharedPreferencesAsync? _opened;

  /// 2026-12-15: 이번 실행에서 저장한 사용자별 식별값. 기기 저장 성공 여부와 무관하게 남는다.
  static final Map<String, Set<String>> _session = {};

  static String _name(String userId) => 'recurring-seen.$userId';

  SharedPreferencesAsync? get _preferences {
    try {
      return _opened ??= SharedPreferencesAsync();
    } on StateError {
      return null;
    }
  }

  /// 2026-12-15: 기기의 식별값을 반환한다.
  @override
  Future<Set<String>> read(String userId) async {
    try {
      final list = await _preferences?.getStringList(_name(userId));
      return {...?list, ...?_session[userId]};
    } on Object {
      return {...?_session[userId]};
    }
  }

  /// 2026-12-15: 기기에 식별값을 저장한다.
  @override
  Future<bool> save(String userId, Set<String> ids) async {
    (_session[userId] ??= {}).addAll(ids);
    try {
      final preferences = _preferences;
      if (preferences == null) return false;
      await preferences.setStringList(_name(userId), ids.toList()..sort());
      return true;
    } on Object {
      return false;
    }
  }
}
