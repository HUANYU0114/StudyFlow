import 'dart:convert';

typedef SyncFields = Map<String, Object?>;

const syncModelVersion = 1;

class SyncChange {
  SyncChange(this.key, this.kind, this.deleted, SyncFields fields)
    : fields = Map.unmodifiable(
        fields.map((key, value) => MapEntry(key, _freeze(value))),
      );

  final String key;
  final String kind;
  final bool deleted;
  final SyncFields fields;

  Map<String, Object?> toJson() => {
    'key': key,
    'kind': kind,
    'deleted': deleted,
    'fields': fields,
  };

  factory SyncChange.fromJson(Map<String, Object?> json) => SyncChange(
    json['key'] as String,
    json['kind'] as String,
    json['deleted'] as bool,
    Map<String, Object?>.from(json['fields'] as Map),
  );
}

class SyncBatch {
  SyncBatch({
    required this.device,
    required this.sequence,
    required Map<String, int> observed,
    required Iterable<SyncChange> changes,
    this.version = syncModelVersion,
  }) : observed = Map.unmodifiable(observed),
       changes = List.unmodifiable(changes);

  final int version;
  final String device;
  final int sequence;
  final Map<String, int> observed;
  final List<SyncChange> changes;

  bool sees(SyncBatch other) => (observed[other.device] ?? 0) >= other.sequence;

  Map<String, Object?> toJson() => {
    'version': version,
    'device': device,
    'sequence': sequence,
    'observed': observed,
    'changes': changes.map((change) => change.toJson()).toList(),
  };

  factory SyncBatch.fromJson(Map<String, Object?> json) {
    if (json['version'] != syncModelVersion) {
      throw const FormatException('Unsupported sync model version.');
    }
    return SyncBatch(
      device: json['device'] as String,
      sequence: json['sequence'] as int,
      observed: Map<String, int>.from(json['observed'] as Map),
      changes: (json['changes'] as List).map(
        (value) => SyncChange.fromJson(Map<String, Object?>.from(value as Map)),
      ),
    );
  }
}

class SyncConflict {
  const SyncConflict(this.key, this.field, this.winner, this.alternatives);
  final String key;
  final String field;
  final SyncVersion winner;
  final List<SyncVersion> alternatives;
}

typedef SyncVersion = ({String device, int sequence, Object? value});
typedef SyncRecord = ({String kind, bool deleted, SyncFields fields});

/// Computes causally maximal versions per field. Retaining the full frontier
/// makes the outcome independent of delivery order, including three-way edits.
class SyncProjection {
  SyncProjection(Iterable<SyncBatch> batches, this.primaryDevice) {
    for (final batch in batches) {
      for (final change in batch.changes) {
        final record = _records.putIfAbsent(
          change.key,
          () => (kind: change.kind, fields: {}),
        );
        if (change.kind != record.kind) {
          throw const FormatException('Sync record kind changed.');
        }
        _add(record.fields, 'deleted', batch, change.deleted);
        for (final entry in change.fields.entries) {
          _add(record.fields, entry.key, batch, entry.value);
        }
      }
    }
  }
  final String primaryDevice;
  final _records =
      <String, ({String kind, Map<String, List<_Candidate>> fields})>{};

  SyncRecord? read(String key) {
    final record = _records[key];
    if (record == null) return null;
    return (
      kind: record.kind,
      deleted: _winner('deleted', record.fields['deleted']!).value == true,
      fields: {
        for (final entry in record.fields.entries)
          if (entry.key != 'deleted')
            entry.key: _winner(entry.key, entry.value).value,
      },
    );
  }

  List<SyncConflict> get conflicts => [
    for (final entry in _records.entries)
      for (final field in entry.value.fields.entries)
        if (field.value.map((value) => syncJson(value.value)).toSet().length >
            1)
          _conflict(entry.key, field.key, field.value),
  ];

  SyncConflict _conflict(String key, String field, List<_Candidate> versions) {
    final winner = _winner(field, versions);
    return SyncConflict(
      key,
      field,
      winner.version,
      List.unmodifiable(
        versions
            .where((candidate) => candidate != winner)
            .map((value) => value.version),
      ),
    );
  }

  _Candidate _winner(String field, List<_Candidate> candidates) {
    final sorted = [...candidates]
      ..sort((a, b) {
        if (field == 'deleted' && a.value != b.value) {
          return a.value == true ? -1 : 1;
        }
        final phone =
            (b.batch.device == primaryDevice ? 1 : 0) -
            (a.batch.device == primaryDevice ? 1 : 0);
        return phone != 0 ? phone : a.batch.device.compareTo(b.batch.device);
      });
    return sorted.first;
  }

  void _add(
    Map<String, List<_Candidate>> fields,
    String field,
    SyncBatch batch,
    Object? value,
  ) {
    final versions = fields.putIfAbsent(field, () => []);
    if (versions.any((current) => current.batch.sees(batch))) return;
    versions.removeWhere((current) => batch.sees(current.batch));
    versions.add(_Candidate(batch, value));
  }
}

class _Candidate {
  const _Candidate(this.batch, this.value);
  final SyncBatch batch;
  final Object? value;
  SyncVersion get version =>
      (device: batch.device, sequence: batch.sequence, value: value);
}

/// Adapter receives and retains original batches, including unresolved gaps.
/// A future network adapter exchanges batches only after client-side encryption
/// and authenticates the device/profile before passing decoded input to the core.
abstract interface class SyncTransport {
  Future<void> publish(Iterable<SyncBatch> batches);
  Future<List<SyncBatch>> readAfter(Map<String, int> checkpoint);
}

Object? _freeze(Object? value) => switch (value) {
  Map value => Map<String, Object?>.unmodifiable(
    value.map((key, value) => MapEntry(key as String, _freeze(value))),
  ),
  List value => List<Object?>.unmodifiable(value.map(_freeze)),
  _ => value,
};

String syncJson(Object? value) => jsonEncode(_sortJson(value));

Object? _sortJson(Object? value) => switch (value) {
  Map value => {
    for (final key in value.keys.cast<String>().toList()..sort())
      key: _sortJson(value[key]),
  },
  List value => value.map(_sortJson).toList(),
  _ => value,
};
