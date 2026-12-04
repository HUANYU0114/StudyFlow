import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../domain/academic.dart';
import '../../domain/demo_identity.dart';
import '../../domain/local_item.dart';
import '../local_database.dart';
import 'sync_model.dart';

const _itemKinds = {'schedule', 'todo', 'exam'};
const _course = 'name code teacher credits campus location color notes online';
const _academic = {
  'year': 'startYear',
  'term': 'season first last firstWeek weekCount',
  'mark': 'type name first last repeatsYearly',
  'schoolRule': 'type date target note',
  'bells': 'campus first last periods',
  'course': _course,
  'courseOverlay': 'details hidden fields basis',
  'pattern': 'date weekday weeks time campus location teacher notes',
  'adjustment':
      'type scope basis baseCourseId target weekday name campus location time',
  'preferences':
      'referenceCampus defaultCourseCampus friendshipSummer campuses',
  'gradeSheet': 'termKey termLabel',
  'officialGpa': 'value',
  'predictionPlan': 'name courses',
};
const _timing =
    'precision civilDate startsAtUtcMs endsAtUtcMs endCivilDate allDay '
    'repeat repeatAnchorDate repeatUntil repeatStartMinute repeatEndMinute repeatEndDayOffset';
const _item =
    'title source sourceRecordId completeness location notes color '
    'courseId reminderMinutes subtasks createdAtUtcMs';
const _grade =
    'key name courseId courseCode attemptId attemptType credits points '
    'score numeric adopted countsTowardGpa detail components';
const _days = <String, String>{
  'term': 'season first last firstWeek weekCount',
  'mark': 'first last',
  'bells': 'first last periods',
  'schoolRule': 'type date target',
  'pattern': 'date weekday weeks time',
  'adjustment': 'type scope basis baseCourseId target weekday time',
  'courseOverlay': 'details fields basis',
};

typedef ProjectedRow = ({String id, String key, SyncRecord record});

/// Projects only user business data. Row IDs, revisions, and write times
/// remain local, except the stable fallback ID and user-visible timestamps.
class SyncRows {
  SyncRows(this.academic, this.items)
    : _academicById = {for (final row in academic) row.id: row} {
    for (final row in academic) {
      if (isDemoRecord(row.id) || !_academic.containsKey(row.kind.name)) {
        continue;
      }
      final payload = _map(jsonDecode(row.payload));
      final key = _academicKey(row, payload);
      _addAlias(row.id, key, academicIds, academicKeys);
    }
    for (final row in items) {
      if (isDemoRecord(row.id) || isDemoRecord(row.courseId)) continue;
      final key = _itemKey(row);
      _addAlias(row.id, key, itemIds, itemKeys);
    }
  }

  final List<AcademicRow> academic;
  final List<ItemRow> items;
  final Map<String, AcademicRow> _academicById;
  final academicIds = <String, String>{};
  final academicKeys = <String, String>{};
  final itemIds = <String, String>{};
  final itemKeys = <String, String>{};

  static void _addAlias(
    String id,
    String key,
    Map<String, String> ids,
    Map<String, String> keys,
  ) {
    if (ids.containsKey(key)) {
      throw const FormatException('Ambiguous local sync identity.');
    }
    ids[key] = id;
    keys[id] = key;
  }

  Iterable<ProjectedRow> read(SyncProjection projection) sync* {
    for (final row in academic) {
      final key = academicKeys[row.id];
      if (key == null) continue;
      final kind = row.kind.name;
      final payload = _map(jsonDecode(row.payload));
      if (kind == 'adjustment' || kind == 'courseOverlay') {
        final base = _academicById[row.parentId];
        final field = payload.remove('baseRevision');
        final previous = projection.read(key)?.fields['structure'];
        payload['basis'] = base != null && base.revision == field
            ? _basis(base)
            : (previous as Map?)?['basis'];
      }
      if (kind == 'courseOverlay') {
        payload['details'] = _present(_map(payload['details']), _course);
      }
      if (kind == 'predictionPlan') {
        payload['courses'] = [
          for (final value in payload['courses'] as List)
            _map(value)..remove('countsPending'),
        ];
      }
      _translatePayload(kind, payload, _reference);
      final fields = _take(payload, _academic[kind]!);
      if (kind == 'gradeSheet') _addGrades(fields, payload['rows'] as List);
      _pack(fields, 'structure', _days[kind]);
      if (kind != 'preferences') {
        fields['relations'] = {
          'termId': _reference(row.termId),
          'parentId': _reference(row.parentId),
          'source': row.source.name,
          'sourceId':
              row.sourceId ??
              (projection.read(key)?.fields['relations'] as Map?)?['sourceId'],
        };
      }
      yield (
        id: row.id,
        key: key,
        record: (kind: kind, deleted: row.deletedAt != null, fields: fields),
      );
    }
    for (final row in items) {
      final key = itemKeys[row.id];
      if (key == null) continue;
      final raw = row.toJson();
      raw['source'] = row.source.name;
      raw['precision'] = row.precision.name;
      raw['repeat'] = row.repeat?.name;
      raw['completeness'] = row.completeness.name;
      raw['courseId'] = _reference(row.courseId);
      raw['subtasks'] = jsonDecode(row.subtasks);
      final fields = _take(raw, _item);
      fields['timing'] = _take(raw, _timing);
      for (final entry in _map(jsonDecode(row.completions)).entries) {
        fields['done/${entry.key}'] = entry.value;
      }
      yield (
        id: row.id,
        key: key,
        record: (
          kind: row.kind.name,
          deleted: row.deletedAtUtcMs != null,
          fields: fields,
        ),
      );
    }
  }

  String? _reference(String? id) =>
      id == null ? null : academicKeys[id] ?? _key('row', id);

  String? _localReference(String? key) =>
      key == null ? null : academicIds[key] ?? _localId(key);

  AcademicRow academicRow(
    String key,
    SyncRecord record,
    int now,
    AcademicRow? old,
    Map<String, AcademicRow> currentRows,
  ) {
    final kind = AcademicKind.values.byName(record.kind);
    final payload = Map<String, Object?>.of(record.fields);
    final relations = _map(payload.remove('relations') ?? {});
    payload.addAll(_map(payload.remove('structure') ?? {}));
    if (kind == AcademicKind.preferences && old != null) {
      final previous = _map(jsonDecode(old.payload));
      payload.addAll(
        _take(
          previous,
          'browsingTermId confirmedTermId calendarView timelineDensity calendarFilters '
          'referenceTimetables defaultTimetables',
        ),
      );
    }
    if (kind == AcademicKind.gradeSheet) {
      final keys =
          payload.keys.where((key) => key.startsWith('grade/')).toList()
            ..sort();
      // Grade provenance is local metadata. Older peers validate the wire fields strictly.
      final priorSources = <String, Object?>{};
      if (old != null) {
        final previous = _map(jsonDecode(old.payload));
        for (final raw in previous['rows'] as List? ?? const []) {
          final row = _map(raw);
          if (row['source'] case final String source) {
            priorSources[syncJson(_present(row, _grade))] = source;
          }
        }
      }
      payload['rows'] = [
        for (final key in keys)
          {
            ..._map(payload[key]),
            'source': ?priorSources[syncJson(payload[key])],
          },
      ];
      for (final key in keys) {
        payload.remove(key);
      }
    }
    if (kind == AcademicKind.adjustment || kind == AcademicKind.courseOverlay) {
      final basis = payload.remove('basis');
      final base =
          currentRows[_localReference(relations['parentId'] as String?)];
      payload['baseRevision'] = base != null && basis == _basis(base)
          ? base.revision
          : 0;
    }
    _translatePayload(record.kind, payload, _localReference);
    if (old != null) {
      final oldPayload = _map(jsonDecode(old.payload));
      if (kind == AcademicKind.course) {
        payload.addAll(_take(oldPayload, 'officialInfo'));
      } else if (kind == AcademicKind.pattern) {
        payload.addAll(_take(oldPayload, 'rawCourseCode lessonCode'));
      } else if (kind == AcademicKind.adjustment) {
        payload.addAll(_take(oldPayload, 'teacher'));
      } else if (kind == AcademicKind.predictionPlan) {
        final unknown = {
          for (final value in oldPayload['courses'] as List)
            if (_map(value)['countsPending'] == true) _map(value)['id'],
        };
        payload['courses'] = [
          for (final value in payload['courses'] as List)
            {
              ..._map(value),
              if (unknown.contains(_map(value)['id']) &&
                  _map(value)['counts'] == false)
                'countsPending': true,
            },
        ];
      }
    }
    final canonical = AcademicData.fromJson(kind, payload).toJson();
    final source = ItemSource.values.byName(
      relations['source'] as String? ?? 'manual',
    );
    // An imported weak identity does not claim the device's official source
    // index. Its source evidence remains in the synchronized relations.
    final sourceId =
        source == ItemSource.official && _validateKey(key)[0] == 'row'
        ? old?.sourceId
        : relations['sourceId'] as String?;
    return AcademicRow(
      id: old?.id ?? _localId(key),
      termId: _localReference(relations['termId'] as String?),
      parentId: _localReference(relations['parentId'] as String?),
      kind: kind,
      source: source,
      sourceId: sourceId,
      payload: jsonEncode(canonical),
      createdAt: old?.createdAt ?? now,
      updatedAt: now,
      revision: (old?.revision ?? 0) + 1,
      deletedAt: record.deleted ? old?.deletedAt ?? now : null,
    );
  }

  ItemRow itemRow(String key, SyncRecord record, int now, ItemRow? old) {
    final fields = Map<String, Object?>.of(record.fields);
    final dates = _map(fields.remove('timing'));
    final completions = <String, int>{};
    for (final name
        in fields.keys.where((name) => name.startsWith('done/')).toList()) {
      final value = fields.remove(name) as int?;
      if (value != null) completions[name.substring(5)] = value;
    }
    return ItemRow(
      id: old?.id ?? _localId(key),
      kind: ItemKind.values.byName(record.kind),
      title: fields['title'] as String,
      source: ItemSource.values.byName(fields['source'] as String),
      sourceRecordId: fields['sourceRecordId'] as String?,
      precision: TimePrecision.values.byName(dates['precision'] as String),
      civilDate: dates['civilDate'] as String?,
      startsAtUtcMs: dates['startsAtUtcMs'] as int?,
      endsAtUtcMs: dates['endsAtUtcMs'] as int?,
      completeness: DataCompleteness.values.byName(
        fields['completeness'] as String,
      ),
      updatedAtUtcMs: now,
      revision: (old?.revision ?? 0) + 1,
      deletedAtUtcMs: record.deleted ? old?.deletedAtUtcMs ?? now : null,
      createdAtUtcMs: fields['createdAtUtcMs'] as int?,
      endCivilDate: dates['endCivilDate'] as String?,
      allDay: dates['allDay'] as bool,
      location: fields['location'] as String?,
      notes: fields['notes'] as String?,
      color: fields['color'] as int?,
      courseId: _localReference(fields['courseId'] as String?),
      repeat: dates['repeat'] == null
          ? null
          : RepeatFrequency.values.byName(dates['repeat'] as String),
      repeatAnchorDate: dates['repeatAnchorDate'] as String?,
      repeatUntil: dates['repeatUntil'] as String?,
      repeatStartMinute: dates['repeatStartMinute'] as int?,
      repeatEndMinute: dates['repeatEndMinute'] as int?,
      repeatEndDayOffset: dates['repeatEndDayOffset'] as int?,
      reminderMinutes: fields['reminderMinutes'] as int?,
      subtasks: jsonEncode(fields['subtasks']),
      completions: jsonEncode(completions),
    );
  }
}

String _basis(AcademicRow row) {
  final payload = _map(jsonDecode(row.payload));
  // Retain the original v1 synchronization basis on older devices.
  if (row.kind == AcademicKind.course) payload.remove('officialInfo');
  if (row.kind == AcademicKind.pattern) {
    payload.remove('rawCourseCode');
    payload.remove('lessonCode');
  }
  return sha256.convert(utf8.encode(syncJson(payload))).toString();
}

bool isSyncItem(String kind) => _itemKinds.contains(kind);

void validateSyncChange(SyncChange change) {
  final kind = change.kind;
  final item = isSyncItem(kind);
  if (!item && !_academic.containsKey(kind)) {
    throw const FormatException('Unsupported sync record kind.');
  }
  final parts = _validateKey(change.key);
  if (item && parts[0] != 'row' ||
      kind == 'preferences' && change.key != _key('preferences', 'campus') ||
      kind != 'preferences' && parts[0] == 'preferences' ||
      (kind == 'year') != (parts[0] == 'year') ||
      parts[0] == 'official' && !parts[1].startsWith('$kind/jwxt:')) {
    throw const FormatException('Sync identity does not match record kind.');
  }
  for (final entry in change.fields.entries) {
    final field = entry.key;
    final value = entry.value;
    if (item && field == 'timing') {
      _validateKeys(_map(value), _timing);
      _atoms(_map(value).values);
    } else if (item && field == 'subtasks') {
      for (final task in value as List) {
        _validateKeys(_map(task), 'title done');
        _atoms(_map(task).values);
      }
    } else if (item && (kind == 'todo' && field.startsWith('done/'))) {
      final date = field.substring(5);
      if ((date.isNotEmpty && !LocalItem.isCivilDate(date)) ||
          (value != null && value is! int)) {
        throw const FormatException('Invalid completion.');
      }
    } else if (item && _item.split(' ').contains(field)) {
      _atoms([value]);
      if (field == 'courseId' && value != null) _validateKey(value as String);
    } else if (!item && field == 'relations' && kind != 'preferences') {
      final relations = _map(value);
      _validateKeys(relations, 'termId parentId source sourceId');
      _atoms(relations.values);
      if (parts[0] == 'official' &&
          (relations['source'] != 'official' ||
              parts[1] != "$kind/${relations['sourceId']}")) {
        throw const FormatException('Official sync identity changed.');
      }
      for (final name in ['termId', 'parentId']) {
        if (relations[name] case final String key) _validateKey(key);
      }
    } else if (!item && field == 'structure' && _days.containsKey(kind)) {
      final structure = _map(value);
      _validateKeys(structure, _days[kind]!);
      _validateNested(structure);
    } else if (kind == 'gradeSheet' && field.startsWith('grade/')) {
      final row = _map(value);
      _validateKeys(row, _grade);
      _atoms(
        row.entries
            .where((entry) => entry.key != 'components')
            .map((entry) => entry.value),
      );
      if (row['name'] is! String || row['key'] is! String) {
        throw const FormatException('Invalid grade row.');
      }
      for (final component in row['components'] as List? ?? const []) {
        _validateKeys(_map(component), 'label value percent');
        _atoms(_map(component).values);
      }
      _validateGradeKey(field, row);
    } else if (kind == 'year' &&
        field == 'startYear' &&
        value.toString() != parts[1]) {
      throw const FormatException('Academic year identity changed.');
    } else if (!item &&
        _academic[kind]!.split(' ').contains(field) &&
        !(_days[kind]?.split(' ').contains(field) ?? false)) {
      _validateNested({field: value});
    } else {
      throw const FormatException('Unsupported sync field.');
    }
  }
}

void _validateNested(SyncFields fields) {
  for (final entry in fields.entries) {
    final value = entry.value;
    if (value == null) continue;
    switch (entry.key) {
      case 'details':
        _validateKeys(_map(value), _course);
        _atoms(_map(value).values);
      case 'time':
        _validateKeys(_map(value), 'kind first last');
        _atoms(_map(value).values);
      case 'scope':
        final scope = _map(value);
        _validateKeys(scope, 'kind date weeks instanceKey');
        _atoms([scope['kind'], scope['date'], ...scope['weeks'] as List]);
        if (scope['instanceKey'] != null && scope['instanceKey'] is! List) {
          throw const FormatException('Invalid lesson reference.');
        }
        if (_map(value)['instanceKey'] case final List refs) {
          if (refs.length != 3 ||
              refs[0] is! String ||
              refs[1] is! String ||
              (refs[2] != null && refs[2] is! String)) {
            throw const FormatException('Invalid lesson reference.');
          }
          _validateKey(refs[0] as String);
          if (!LocalItem.isCivilDate(refs[1] as String)) {
            throw const FormatException('Invalid lesson date.');
          }
          if (refs[2] case final String key) _validateKey(key);
        }
      case 'weeks':
        final weeks = _map(value);
        _validateKeys(weeks, 'first last include parity');
        _atoms([
          weeks['first'],
          weeks['last'],
          weeks['parity'],
          ...weeks['include'] as List,
        ]);
      case 'fields':
        _atoms(value as List);
      case 'periods':
        for (final period in _map(value).values) {
          _validateKeys(_map(period), 'kind first last');
          _atoms(_map(period).values);
        }
      case 'courses':
        for (final course in value as List) {
          _validateKeys(
            _map(course),
            'id name courseRecordId credits grade counts locked',
          );
          _atoms(_map(course).values);
          if (_map(course)['courseRecordId'] case final String key) {
            _validateKey(key);
          }
        }
      case 'campuses':
        Map<String, String>.from(value as Map);
      case 'baseCourseId':
        _validateKey(value as String);
      case 'basis':
        if (value is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(value)) {
          throw const FormatException('Invalid course baseline.');
        }
      default:
        _atoms([value]);
    }
  }
}

void _atoms(Iterable<Object?> values) {
  if (values.any(
    (value) =>
        value != null &&
        value is! String &&
        value is! bool &&
        (value is! num || !value.isFinite),
  )) {
    throw const FormatException('Unsupported sync field value.');
  }
}

void _validateKeys(SyncFields fields, String allowed) {
  if (!allowed.split(' ').toSet().containsAll(fields.keys)) {
    throw const FormatException('Unsupported nested sync field.');
  }
}

void _pack(SyncFields fields, String name, String? keys) {
  if (keys == null) return;
  fields[name] = {for (final key in keys.split(' ')) key: fields.remove(key)};
}

SyncFields _take(SyncFields source, String allowed) => {
  for (final key in allowed.split(' ')) key: source[key],
};

SyncFields _present(SyncFields source, String allowed) => {
  for (final key in allowed.split(' '))
    if (source.containsKey(key)) key: source[key],
};

SyncFields _map(Object? value) => Map<String, Object?>.from(value as Map);

String _key(String scope, String id) => jsonEncode([scope, id]);
List<String> _validateKey(String key) {
  final parts = (jsonDecode(key) as List).cast<String>();
  if (syncJson(parts) != key ||
      parts.length != 2 ||
      parts[1].isEmpty ||
      isDemoRecord(parts[1]) ||
      !const {'row', 'year', 'preferences', 'official'}.contains(parts[0])) {
    throw const FormatException('Invalid sync record key.');
  }
  return parts;
}

String _localId(String key) {
  final parts = _validateKey(key);
  return parts[0] == 'row'
      ? parts[1]
      : 'sf-sync:${base64Url.encode(utf8.encode(key))}';
}

String _academicKey(AcademicRow row, SyncFields payload) {
  if (row.kind == AcademicKind.preferences) {
    return _key('preferences', 'campus');
  }
  if (row.kind == AcademicKind.year) {
    return _key('year', '${payload['startYear']}');
  }
  final sourceId = row.sourceId;
  if (row.source == ItemSource.official &&
      sourceId != null &&
      sourceId.startsWith('jwxt:') &&
      !sourceId.contains(':n:') &&
      !sourceId.contains(':term-unknown:')) {
    return _key('official', '${row.kind.name}/$sourceId');
  }
  return _key('row', row.id);
}

String _itemKey(ItemRow row) {
  // Phase 3 exam fingerprints contain mutable date/time information. Preserve
  // the original row identity instead of treating a reschedule as a new item.
  return _key('row', row.id);
}

void _translatePayload(
  String kind,
  SyncFields payload,
  String? Function(String? value) reference,
) {
  if (kind == 'adjustment') {
    payload['baseCourseId'] = reference(payload['baseCourseId'] as String?);
    final scope = _map(payload['scope']);
    final instance = scope['instanceKey'];
    if (instance is String) {
      final match = RegExp(
        r'^(.+?)/(\d{4}-\d{2}-\d{2})(?:/(.+))?$',
      ).firstMatch(instance);
      if (match == null) throw const FormatException('Unknown lesson key.');
      scope['instanceKey'] = [
        reference(match[1]),
        match[2],
        reference(match[3]),
      ];
    } else if (instance is List) {
      final pattern = reference(instance[0] as String);
      final extra = reference(instance[2] as String?);
      scope['instanceKey'] =
          '$pattern/${instance[1]}${extra == null ? '' : '/$extra'}';
    }
    payload['scope'] = scope;
  }
  if (kind == 'predictionPlan') {
    payload['courses'] = [
      for (final value in payload['courses'] as List)
        _map(value)..update(
          'courseRecordId',
          (value) => reference(value as String?),
          ifAbsent: () => null,
        ),
    ];
  }
}

void _addGrades(SyncFields fields, List rows) {
  final counts = <String, int>{};
  for (final raw in rows) {
    final row = _present(_map(raw), _grade);
    if (row['components'] case final List components) {
      row['components'] = [
        for (final value in components)
          _present(_map(value), 'label value percent'),
      ];
    }
    final key = _gradeIdentity(row);
    final index = counts.update(key, (count) => count + 1, ifAbsent: () => 1);
    fields['grade/$key/$index'] = row;
  }
}

String _gradeIdentity(SyncFields row) {
  final id = row['attemptId'];
  return id is String && RegExp(r'^grade:.+$').hasMatch(id)
      ? syncJson(['attempt', id])
      : 'exact:${sha256.convert(utf8.encode(syncJson(row)))}';
}

void _validateGradeKey(String field, SyncFields row) {
  final prefix = 'grade/${_gradeIdentity(row)}/';
  if (!field.startsWith(prefix) ||
      (int.tryParse(field.substring(prefix.length)) ?? 0) < 1) {
    throw const FormatException('Invalid grade attempt key.');
  }
}
