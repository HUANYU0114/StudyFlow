// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'local_database.dart';

// ignore_for_file: type=lint
class $LocalItemsTable extends LocalItems
    with TableInfo<$LocalItemsTable, ItemRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $LocalItemsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  late final GeneratedColumnWithTypeConverter<ItemKind, String> kind =
      GeneratedColumn<String>(
        'kind',
        aliasedName,
        false,
        type: DriftSqlType.string,
        requiredDuringInsert: true,
      ).withConverter<ItemKind>($LocalItemsTable.$converterkind);
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  late final GeneratedColumnWithTypeConverter<ItemSource, String> source =
      GeneratedColumn<String>(
        'source',
        aliasedName,
        false,
        type: DriftSqlType.string,
        requiredDuringInsert: true,
      ).withConverter<ItemSource>($LocalItemsTable.$convertersource);
  static const VerificationMeta _sourceRecordIdMeta = const VerificationMeta(
    'sourceRecordId',
  );
  @override
  late final GeneratedColumn<String> sourceRecordId = GeneratedColumn<String>(
    'source_record_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  late final GeneratedColumnWithTypeConverter<TimePrecision, String> precision =
      GeneratedColumn<String>(
        'precision',
        aliasedName,
        false,
        type: DriftSqlType.string,
        requiredDuringInsert: true,
      ).withConverter<TimePrecision>($LocalItemsTable.$converterprecision);
  static const VerificationMeta _civilDateMeta = const VerificationMeta(
    'civilDate',
  );
  @override
  late final GeneratedColumn<String> civilDate = GeneratedColumn<String>(
    'civil_date',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _startsAtUtcMsMeta = const VerificationMeta(
    'startsAtUtcMs',
  );
  @override
  late final GeneratedColumn<int> startsAtUtcMs = GeneratedColumn<int>(
    'starts_at_utc_ms',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _endsAtUtcMsMeta = const VerificationMeta(
    'endsAtUtcMs',
  );
  @override
  late final GeneratedColumn<int> endsAtUtcMs = GeneratedColumn<int>(
    'ends_at_utc_ms',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  late final GeneratedColumnWithTypeConverter<DataCompleteness, String>
  completeness = GeneratedColumn<String>(
    'completeness',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  ).withConverter<DataCompleteness>($LocalItemsTable.$convertercompleteness);
  static const VerificationMeta _updatedAtUtcMsMeta = const VerificationMeta(
    'updatedAtUtcMs',
  );
  @override
  late final GeneratedColumn<int> updatedAtUtcMs = GeneratedColumn<int>(
    'updated_at_utc_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _revisionMeta = const VerificationMeta(
    'revision',
  );
  @override
  late final GeneratedColumn<int> revision = GeneratedColumn<int>(
    'revision',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  static const VerificationMeta _deletedAtUtcMsMeta = const VerificationMeta(
    'deletedAtUtcMs',
  );
  @override
  late final GeneratedColumn<int> deletedAtUtcMs = GeneratedColumn<int>(
    'deleted_at_utc_ms',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtUtcMsMeta = const VerificationMeta(
    'createdAtUtcMs',
  );
  @override
  late final GeneratedColumn<int> createdAtUtcMs = GeneratedColumn<int>(
    'created_at_utc_ms',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _endCivilDateMeta = const VerificationMeta(
    'endCivilDate',
  );
  @override
  late final GeneratedColumn<String> endCivilDate = GeneratedColumn<String>(
    'end_civil_date',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _allDayMeta = const VerificationMeta('allDay');
  @override
  late final GeneratedColumn<bool> allDay = GeneratedColumn<bool>(
    'all_day',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("all_day" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _locationMeta = const VerificationMeta(
    'location',
  );
  @override
  late final GeneratedColumn<String> location = GeneratedColumn<String>(
    'location',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _notesMeta = const VerificationMeta('notes');
  @override
  late final GeneratedColumn<String> notes = GeneratedColumn<String>(
    'notes',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _colorMeta = const VerificationMeta('color');
  @override
  late final GeneratedColumn<int> color = GeneratedColumn<int>(
    'color',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _courseIdMeta = const VerificationMeta(
    'courseId',
  );
  @override
  late final GeneratedColumn<String> courseId = GeneratedColumn<String>(
    'course_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  late final GeneratedColumnWithTypeConverter<RepeatFrequency?, String> repeat =
      GeneratedColumn<String>(
        'repeat',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      ).withConverter<RepeatFrequency?>($LocalItemsTable.$converterrepeatn);
  static const VerificationMeta _repeatAnchorDateMeta = const VerificationMeta(
    'repeatAnchorDate',
  );
  @override
  late final GeneratedColumn<String> repeatAnchorDate = GeneratedColumn<String>(
    'repeat_anchor_date',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _repeatUntilMeta = const VerificationMeta(
    'repeatUntil',
  );
  @override
  late final GeneratedColumn<String> repeatUntil = GeneratedColumn<String>(
    'repeat_until',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _repeatStartMinuteMeta = const VerificationMeta(
    'repeatStartMinute',
  );
  @override
  late final GeneratedColumn<int> repeatStartMinute = GeneratedColumn<int>(
    'repeat_start_minute',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _repeatEndMinuteMeta = const VerificationMeta(
    'repeatEndMinute',
  );
  @override
  late final GeneratedColumn<int> repeatEndMinute = GeneratedColumn<int>(
    'repeat_end_minute',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _repeatEndDayOffsetMeta =
      const VerificationMeta('repeatEndDayOffset');
  @override
  late final GeneratedColumn<int> repeatEndDayOffset = GeneratedColumn<int>(
    'repeat_end_day_offset',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _reminderMinutesMeta = const VerificationMeta(
    'reminderMinutes',
  );
  @override
  late final GeneratedColumn<int> reminderMinutes = GeneratedColumn<int>(
    'reminder_minutes',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _subtasksMeta = const VerificationMeta(
    'subtasks',
  );
  @override
  late final GeneratedColumn<String> subtasks = GeneratedColumn<String>(
    'subtasks',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  static const VerificationMeta _completionsMeta = const VerificationMeta(
    'completions',
  );
  @override
  late final GeneratedColumn<String> completions = GeneratedColumn<String>(
    'completions',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    kind,
    title,
    source,
    sourceRecordId,
    precision,
    civilDate,
    startsAtUtcMs,
    endsAtUtcMs,
    completeness,
    updatedAtUtcMs,
    revision,
    deletedAtUtcMs,
    createdAtUtcMs,
    endCivilDate,
    allDay,
    location,
    notes,
    color,
    courseId,
    repeat,
    repeatAnchorDate,
    repeatUntil,
    repeatStartMinute,
    repeatEndMinute,
    repeatEndDayOffset,
    reminderMinutes,
    subtasks,
    completions,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'local_items';
  @override
  VerificationContext validateIntegrity(
    Insertable<ItemRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('source_record_id')) {
      context.handle(
        _sourceRecordIdMeta,
        sourceRecordId.isAcceptableOrUnknown(
          data['source_record_id']!,
          _sourceRecordIdMeta,
        ),
      );
    }
    if (data.containsKey('civil_date')) {
      context.handle(
        _civilDateMeta,
        civilDate.isAcceptableOrUnknown(data['civil_date']!, _civilDateMeta),
      );
    }
    if (data.containsKey('starts_at_utc_ms')) {
      context.handle(
        _startsAtUtcMsMeta,
        startsAtUtcMs.isAcceptableOrUnknown(
          data['starts_at_utc_ms']!,
          _startsAtUtcMsMeta,
        ),
      );
    }
    if (data.containsKey('ends_at_utc_ms')) {
      context.handle(
        _endsAtUtcMsMeta,
        endsAtUtcMs.isAcceptableOrUnknown(
          data['ends_at_utc_ms']!,
          _endsAtUtcMsMeta,
        ),
      );
    }
    if (data.containsKey('updated_at_utc_ms')) {
      context.handle(
        _updatedAtUtcMsMeta,
        updatedAtUtcMs.isAcceptableOrUnknown(
          data['updated_at_utc_ms']!,
          _updatedAtUtcMsMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_updatedAtUtcMsMeta);
    }
    if (data.containsKey('revision')) {
      context.handle(
        _revisionMeta,
        revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta),
      );
    }
    if (data.containsKey('deleted_at_utc_ms')) {
      context.handle(
        _deletedAtUtcMsMeta,
        deletedAtUtcMs.isAcceptableOrUnknown(
          data['deleted_at_utc_ms']!,
          _deletedAtUtcMsMeta,
        ),
      );
    }
    if (data.containsKey('created_at_utc_ms')) {
      context.handle(
        _createdAtUtcMsMeta,
        createdAtUtcMs.isAcceptableOrUnknown(
          data['created_at_utc_ms']!,
          _createdAtUtcMsMeta,
        ),
      );
    }
    if (data.containsKey('end_civil_date')) {
      context.handle(
        _endCivilDateMeta,
        endCivilDate.isAcceptableOrUnknown(
          data['end_civil_date']!,
          _endCivilDateMeta,
        ),
      );
    }
    if (data.containsKey('all_day')) {
      context.handle(
        _allDayMeta,
        allDay.isAcceptableOrUnknown(data['all_day']!, _allDayMeta),
      );
    }
    if (data.containsKey('location')) {
      context.handle(
        _locationMeta,
        location.isAcceptableOrUnknown(data['location']!, _locationMeta),
      );
    }
    if (data.containsKey('notes')) {
      context.handle(
        _notesMeta,
        notes.isAcceptableOrUnknown(data['notes']!, _notesMeta),
      );
    }
    if (data.containsKey('color')) {
      context.handle(
        _colorMeta,
        color.isAcceptableOrUnknown(data['color']!, _colorMeta),
      );
    }
    if (data.containsKey('course_id')) {
      context.handle(
        _courseIdMeta,
        courseId.isAcceptableOrUnknown(data['course_id']!, _courseIdMeta),
      );
    }
    if (data.containsKey('repeat_anchor_date')) {
      context.handle(
        _repeatAnchorDateMeta,
        repeatAnchorDate.isAcceptableOrUnknown(
          data['repeat_anchor_date']!,
          _repeatAnchorDateMeta,
        ),
      );
    }
    if (data.containsKey('repeat_until')) {
      context.handle(
        _repeatUntilMeta,
        repeatUntil.isAcceptableOrUnknown(
          data['repeat_until']!,
          _repeatUntilMeta,
        ),
      );
    }
    if (data.containsKey('repeat_start_minute')) {
      context.handle(
        _repeatStartMinuteMeta,
        repeatStartMinute.isAcceptableOrUnknown(
          data['repeat_start_minute']!,
          _repeatStartMinuteMeta,
        ),
      );
    }
    if (data.containsKey('repeat_end_minute')) {
      context.handle(
        _repeatEndMinuteMeta,
        repeatEndMinute.isAcceptableOrUnknown(
          data['repeat_end_minute']!,
          _repeatEndMinuteMeta,
        ),
      );
    }
    if (data.containsKey('repeat_end_day_offset')) {
      context.handle(
        _repeatEndDayOffsetMeta,
        repeatEndDayOffset.isAcceptableOrUnknown(
          data['repeat_end_day_offset']!,
          _repeatEndDayOffsetMeta,
        ),
      );
    }
    if (data.containsKey('reminder_minutes')) {
      context.handle(
        _reminderMinutesMeta,
        reminderMinutes.isAcceptableOrUnknown(
          data['reminder_minutes']!,
          _reminderMinutesMeta,
        ),
      );
    }
    if (data.containsKey('subtasks')) {
      context.handle(
        _subtasksMeta,
        subtasks.isAcceptableOrUnknown(data['subtasks']!, _subtasksMeta),
      );
    }
    if (data.containsKey('completions')) {
      context.handle(
        _completionsMeta,
        completions.isAcceptableOrUnknown(
          data['completions']!,
          _completionsMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ItemRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ItemRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      kind: $LocalItemsTable.$converterkind.fromSql(
        attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}kind'],
        )!,
      ),
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      source: $LocalItemsTable.$convertersource.fromSql(
        attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}source'],
        )!,
      ),
      sourceRecordId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_record_id'],
      ),
      precision: $LocalItemsTable.$converterprecision.fromSql(
        attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}precision'],
        )!,
      ),
      civilDate: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}civil_date'],
      ),
      startsAtUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}starts_at_utc_ms'],
      ),
      endsAtUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}ends_at_utc_ms'],
      ),
      completeness: $LocalItemsTable.$convertercompleteness.fromSql(
        attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}completeness'],
        )!,
      ),
      updatedAtUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at_utc_ms'],
      )!,
      revision: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}revision'],
      )!,
      deletedAtUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}deleted_at_utc_ms'],
      ),
      createdAtUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at_utc_ms'],
      ),
      endCivilDate: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}end_civil_date'],
      ),
      allDay: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}all_day'],
      )!,
      location: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}location'],
      ),
      notes: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}notes'],
      ),
      color: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}color'],
      ),
      courseId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}course_id'],
      ),
      repeat: $LocalItemsTable.$converterrepeatn.fromSql(
        attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}repeat'],
        ),
      ),
      repeatAnchorDate: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}repeat_anchor_date'],
      ),
      repeatUntil: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}repeat_until'],
      ),
      repeatStartMinute: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}repeat_start_minute'],
      ),
      repeatEndMinute: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}repeat_end_minute'],
      ),
      repeatEndDayOffset: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}repeat_end_day_offset'],
      ),
      reminderMinutes: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}reminder_minutes'],
      ),
      subtasks: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}subtasks'],
      )!,
      completions: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}completions'],
      )!,
    );
  }

  @override
  $LocalItemsTable createAlias(String alias) {
    return $LocalItemsTable(attachedDatabase, alias);
  }

  static JsonTypeConverter2<ItemKind, String, String> $converterkind =
      const EnumNameConverter<ItemKind>(ItemKind.values);
  static JsonTypeConverter2<ItemSource, String, String> $convertersource =
      const EnumNameConverter<ItemSource>(ItemSource.values);
  static JsonTypeConverter2<TimePrecision, String, String> $converterprecision =
      const EnumNameConverter<TimePrecision>(TimePrecision.values);
  static JsonTypeConverter2<DataCompleteness, String, String>
  $convertercompleteness = const EnumNameConverter<DataCompleteness>(
    DataCompleteness.values,
  );
  static JsonTypeConverter2<RepeatFrequency, String, String> $converterrepeat =
      const EnumNameConverter<RepeatFrequency>(RepeatFrequency.values);
  static JsonTypeConverter2<RepeatFrequency?, String?, String?>
  $converterrepeatn = JsonTypeConverter2.asNullable($converterrepeat);
}

class ItemRow extends DataClass implements Insertable<ItemRow> {
  final String id;
  final ItemKind kind;
  final String title;
  final ItemSource source;
  final String? sourceRecordId;
  final TimePrecision precision;
  final String? civilDate;
  final int? startsAtUtcMs;
  final int? endsAtUtcMs;
  final DataCompleteness completeness;
  final int updatedAtUtcMs;
  final int revision;
  final int? deletedAtUtcMs;
  final int? createdAtUtcMs;
  final String? endCivilDate;
  final bool allDay;
  final String? location;
  final String? notes;
  final int? color;
  final String? courseId;
  final RepeatFrequency? repeat;
  final String? repeatAnchorDate;
  final String? repeatUntil;
  final int? repeatStartMinute;
  final int? repeatEndMinute;
  final int? repeatEndDayOffset;
  final int? reminderMinutes;
  final String subtasks;
  final String completions;
  const ItemRow({
    required this.id,
    required this.kind,
    required this.title,
    required this.source,
    this.sourceRecordId,
    required this.precision,
    this.civilDate,
    this.startsAtUtcMs,
    this.endsAtUtcMs,
    required this.completeness,
    required this.updatedAtUtcMs,
    required this.revision,
    this.deletedAtUtcMs,
    this.createdAtUtcMs,
    this.endCivilDate,
    required this.allDay,
    this.location,
    this.notes,
    this.color,
    this.courseId,
    this.repeat,
    this.repeatAnchorDate,
    this.repeatUntil,
    this.repeatStartMinute,
    this.repeatEndMinute,
    this.repeatEndDayOffset,
    this.reminderMinutes,
    required this.subtasks,
    required this.completions,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    {
      map['kind'] = Variable<String>(
        $LocalItemsTable.$converterkind.toSql(kind),
      );
    }
    map['title'] = Variable<String>(title);
    {
      map['source'] = Variable<String>(
        $LocalItemsTable.$convertersource.toSql(source),
      );
    }
    if (!nullToAbsent || sourceRecordId != null) {
      map['source_record_id'] = Variable<String>(sourceRecordId);
    }
    {
      map['precision'] = Variable<String>(
        $LocalItemsTable.$converterprecision.toSql(precision),
      );
    }
    if (!nullToAbsent || civilDate != null) {
      map['civil_date'] = Variable<String>(civilDate);
    }
    if (!nullToAbsent || startsAtUtcMs != null) {
      map['starts_at_utc_ms'] = Variable<int>(startsAtUtcMs);
    }
    if (!nullToAbsent || endsAtUtcMs != null) {
      map['ends_at_utc_ms'] = Variable<int>(endsAtUtcMs);
    }
    {
      map['completeness'] = Variable<String>(
        $LocalItemsTable.$convertercompleteness.toSql(completeness),
      );
    }
    map['updated_at_utc_ms'] = Variable<int>(updatedAtUtcMs);
    map['revision'] = Variable<int>(revision);
    if (!nullToAbsent || deletedAtUtcMs != null) {
      map['deleted_at_utc_ms'] = Variable<int>(deletedAtUtcMs);
    }
    if (!nullToAbsent || createdAtUtcMs != null) {
      map['created_at_utc_ms'] = Variable<int>(createdAtUtcMs);
    }
    if (!nullToAbsent || endCivilDate != null) {
      map['end_civil_date'] = Variable<String>(endCivilDate);
    }
    map['all_day'] = Variable<bool>(allDay);
    if (!nullToAbsent || location != null) {
      map['location'] = Variable<String>(location);
    }
    if (!nullToAbsent || notes != null) {
      map['notes'] = Variable<String>(notes);
    }
    if (!nullToAbsent || color != null) {
      map['color'] = Variable<int>(color);
    }
    if (!nullToAbsent || courseId != null) {
      map['course_id'] = Variable<String>(courseId);
    }
    if (!nullToAbsent || repeat != null) {
      map['repeat'] = Variable<String>(
        $LocalItemsTable.$converterrepeatn.toSql(repeat),
      );
    }
    if (!nullToAbsent || repeatAnchorDate != null) {
      map['repeat_anchor_date'] = Variable<String>(repeatAnchorDate);
    }
    if (!nullToAbsent || repeatUntil != null) {
      map['repeat_until'] = Variable<String>(repeatUntil);
    }
    if (!nullToAbsent || repeatStartMinute != null) {
      map['repeat_start_minute'] = Variable<int>(repeatStartMinute);
    }
    if (!nullToAbsent || repeatEndMinute != null) {
      map['repeat_end_minute'] = Variable<int>(repeatEndMinute);
    }
    if (!nullToAbsent || repeatEndDayOffset != null) {
      map['repeat_end_day_offset'] = Variable<int>(repeatEndDayOffset);
    }
    if (!nullToAbsent || reminderMinutes != null) {
      map['reminder_minutes'] = Variable<int>(reminderMinutes);
    }
    map['subtasks'] = Variable<String>(subtasks);
    map['completions'] = Variable<String>(completions);
    return map;
  }

  LocalItemsCompanion toCompanion(bool nullToAbsent) {
    return LocalItemsCompanion(
      id: Value(id),
      kind: Value(kind),
      title: Value(title),
      source: Value(source),
      sourceRecordId: sourceRecordId == null && nullToAbsent
          ? const Value.absent()
          : Value(sourceRecordId),
      precision: Value(precision),
      civilDate: civilDate == null && nullToAbsent
          ? const Value.absent()
          : Value(civilDate),
      startsAtUtcMs: startsAtUtcMs == null && nullToAbsent
          ? const Value.absent()
          : Value(startsAtUtcMs),
      endsAtUtcMs: endsAtUtcMs == null && nullToAbsent
          ? const Value.absent()
          : Value(endsAtUtcMs),
      completeness: Value(completeness),
      updatedAtUtcMs: Value(updatedAtUtcMs),
      revision: Value(revision),
      deletedAtUtcMs: deletedAtUtcMs == null && nullToAbsent
          ? const Value.absent()
          : Value(deletedAtUtcMs),
      createdAtUtcMs: createdAtUtcMs == null && nullToAbsent
          ? const Value.absent()
          : Value(createdAtUtcMs),
      endCivilDate: endCivilDate == null && nullToAbsent
          ? const Value.absent()
          : Value(endCivilDate),
      allDay: Value(allDay),
      location: location == null && nullToAbsent
          ? const Value.absent()
          : Value(location),
      notes: notes == null && nullToAbsent
          ? const Value.absent()
          : Value(notes),
      color: color == null && nullToAbsent
          ? const Value.absent()
          : Value(color),
      courseId: courseId == null && nullToAbsent
          ? const Value.absent()
          : Value(courseId),
      repeat: repeat == null && nullToAbsent
          ? const Value.absent()
          : Value(repeat),
      repeatAnchorDate: repeatAnchorDate == null && nullToAbsent
          ? const Value.absent()
          : Value(repeatAnchorDate),
      repeatUntil: repeatUntil == null && nullToAbsent
          ? const Value.absent()
          : Value(repeatUntil),
      repeatStartMinute: repeatStartMinute == null && nullToAbsent
          ? const Value.absent()
          : Value(repeatStartMinute),
      repeatEndMinute: repeatEndMinute == null && nullToAbsent
          ? const Value.absent()
          : Value(repeatEndMinute),
      repeatEndDayOffset: repeatEndDayOffset == null && nullToAbsent
          ? const Value.absent()
          : Value(repeatEndDayOffset),
      reminderMinutes: reminderMinutes == null && nullToAbsent
          ? const Value.absent()
          : Value(reminderMinutes),
      subtasks: Value(subtasks),
      completions: Value(completions),
    );
  }

  factory ItemRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ItemRow(
      id: serializer.fromJson<String>(json['id']),
      kind: $LocalItemsTable.$converterkind.fromJson(
        serializer.fromJson<String>(json['kind']),
      ),
      title: serializer.fromJson<String>(json['title']),
      source: $LocalItemsTable.$convertersource.fromJson(
        serializer.fromJson<String>(json['source']),
      ),
      sourceRecordId: serializer.fromJson<String?>(json['sourceRecordId']),
      precision: $LocalItemsTable.$converterprecision.fromJson(
        serializer.fromJson<String>(json['precision']),
      ),
      civilDate: serializer.fromJson<String?>(json['civilDate']),
      startsAtUtcMs: serializer.fromJson<int?>(json['startsAtUtcMs']),
      endsAtUtcMs: serializer.fromJson<int?>(json['endsAtUtcMs']),
      completeness: $LocalItemsTable.$convertercompleteness.fromJson(
        serializer.fromJson<String>(json['completeness']),
      ),
      updatedAtUtcMs: serializer.fromJson<int>(json['updatedAtUtcMs']),
      revision: serializer.fromJson<int>(json['revision']),
      deletedAtUtcMs: serializer.fromJson<int?>(json['deletedAtUtcMs']),
      createdAtUtcMs: serializer.fromJson<int?>(json['createdAtUtcMs']),
      endCivilDate: serializer.fromJson<String?>(json['endCivilDate']),
      allDay: serializer.fromJson<bool>(json['allDay']),
      location: serializer.fromJson<String?>(json['location']),
      notes: serializer.fromJson<String?>(json['notes']),
      color: serializer.fromJson<int?>(json['color']),
      courseId: serializer.fromJson<String?>(json['courseId']),
      repeat: $LocalItemsTable.$converterrepeatn.fromJson(
        serializer.fromJson<String?>(json['repeat']),
      ),
      repeatAnchorDate: serializer.fromJson<String?>(json['repeatAnchorDate']),
      repeatUntil: serializer.fromJson<String?>(json['repeatUntil']),
      repeatStartMinute: serializer.fromJson<int?>(json['repeatStartMinute']),
      repeatEndMinute: serializer.fromJson<int?>(json['repeatEndMinute']),
      repeatEndDayOffset: serializer.fromJson<int?>(json['repeatEndDayOffset']),
      reminderMinutes: serializer.fromJson<int?>(json['reminderMinutes']),
      subtasks: serializer.fromJson<String>(json['subtasks']),
      completions: serializer.fromJson<String>(json['completions']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'kind': serializer.toJson<String>(
        $LocalItemsTable.$converterkind.toJson(kind),
      ),
      'title': serializer.toJson<String>(title),
      'source': serializer.toJson<String>(
        $LocalItemsTable.$convertersource.toJson(source),
      ),
      'sourceRecordId': serializer.toJson<String?>(sourceRecordId),
      'precision': serializer.toJson<String>(
        $LocalItemsTable.$converterprecision.toJson(precision),
      ),
      'civilDate': serializer.toJson<String?>(civilDate),
      'startsAtUtcMs': serializer.toJson<int?>(startsAtUtcMs),
      'endsAtUtcMs': serializer.toJson<int?>(endsAtUtcMs),
      'completeness': serializer.toJson<String>(
        $LocalItemsTable.$convertercompleteness.toJson(completeness),
      ),
      'updatedAtUtcMs': serializer.toJson<int>(updatedAtUtcMs),
      'revision': serializer.toJson<int>(revision),
      'deletedAtUtcMs': serializer.toJson<int?>(deletedAtUtcMs),
      'createdAtUtcMs': serializer.toJson<int?>(createdAtUtcMs),
      'endCivilDate': serializer.toJson<String?>(endCivilDate),
      'allDay': serializer.toJson<bool>(allDay),
      'location': serializer.toJson<String?>(location),
      'notes': serializer.toJson<String?>(notes),
      'color': serializer.toJson<int?>(color),
      'courseId': serializer.toJson<String?>(courseId),
      'repeat': serializer.toJson<String?>(
        $LocalItemsTable.$converterrepeatn.toJson(repeat),
      ),
      'repeatAnchorDate': serializer.toJson<String?>(repeatAnchorDate),
      'repeatUntil': serializer.toJson<String?>(repeatUntil),
      'repeatStartMinute': serializer.toJson<int?>(repeatStartMinute),
      'repeatEndMinute': serializer.toJson<int?>(repeatEndMinute),
      'repeatEndDayOffset': serializer.toJson<int?>(repeatEndDayOffset),
      'reminderMinutes': serializer.toJson<int?>(reminderMinutes),
      'subtasks': serializer.toJson<String>(subtasks),
      'completions': serializer.toJson<String>(completions),
    };
  }

  ItemRow copyWith({
    String? id,
    ItemKind? kind,
    String? title,
    ItemSource? source,
    Value<String?> sourceRecordId = const Value.absent(),
    TimePrecision? precision,
    Value<String?> civilDate = const Value.absent(),
    Value<int?> startsAtUtcMs = const Value.absent(),
    Value<int?> endsAtUtcMs = const Value.absent(),
    DataCompleteness? completeness,
    int? updatedAtUtcMs,
    int? revision,
    Value<int?> deletedAtUtcMs = const Value.absent(),
    Value<int?> createdAtUtcMs = const Value.absent(),
    Value<String?> endCivilDate = const Value.absent(),
    bool? allDay,
    Value<String?> location = const Value.absent(),
    Value<String?> notes = const Value.absent(),
    Value<int?> color = const Value.absent(),
    Value<String?> courseId = const Value.absent(),
    Value<RepeatFrequency?> repeat = const Value.absent(),
    Value<String?> repeatAnchorDate = const Value.absent(),
    Value<String?> repeatUntil = const Value.absent(),
    Value<int?> repeatStartMinute = const Value.absent(),
    Value<int?> repeatEndMinute = const Value.absent(),
    Value<int?> repeatEndDayOffset = const Value.absent(),
    Value<int?> reminderMinutes = const Value.absent(),
    String? subtasks,
    String? completions,
  }) => ItemRow(
    id: id ?? this.id,
    kind: kind ?? this.kind,
    title: title ?? this.title,
    source: source ?? this.source,
    sourceRecordId: sourceRecordId.present
        ? sourceRecordId.value
        : this.sourceRecordId,
    precision: precision ?? this.precision,
    civilDate: civilDate.present ? civilDate.value : this.civilDate,
    startsAtUtcMs: startsAtUtcMs.present
        ? startsAtUtcMs.value
        : this.startsAtUtcMs,
    endsAtUtcMs: endsAtUtcMs.present ? endsAtUtcMs.value : this.endsAtUtcMs,
    completeness: completeness ?? this.completeness,
    updatedAtUtcMs: updatedAtUtcMs ?? this.updatedAtUtcMs,
    revision: revision ?? this.revision,
    deletedAtUtcMs: deletedAtUtcMs.present
        ? deletedAtUtcMs.value
        : this.deletedAtUtcMs,
    createdAtUtcMs: createdAtUtcMs.present
        ? createdAtUtcMs.value
        : this.createdAtUtcMs,
    endCivilDate: endCivilDate.present ? endCivilDate.value : this.endCivilDate,
    allDay: allDay ?? this.allDay,
    location: location.present ? location.value : this.location,
    notes: notes.present ? notes.value : this.notes,
    color: color.present ? color.value : this.color,
    courseId: courseId.present ? courseId.value : this.courseId,
    repeat: repeat.present ? repeat.value : this.repeat,
    repeatAnchorDate: repeatAnchorDate.present
        ? repeatAnchorDate.value
        : this.repeatAnchorDate,
    repeatUntil: repeatUntil.present ? repeatUntil.value : this.repeatUntil,
    repeatStartMinute: repeatStartMinute.present
        ? repeatStartMinute.value
        : this.repeatStartMinute,
    repeatEndMinute: repeatEndMinute.present
        ? repeatEndMinute.value
        : this.repeatEndMinute,
    repeatEndDayOffset: repeatEndDayOffset.present
        ? repeatEndDayOffset.value
        : this.repeatEndDayOffset,
    reminderMinutes: reminderMinutes.present
        ? reminderMinutes.value
        : this.reminderMinutes,
    subtasks: subtasks ?? this.subtasks,
    completions: completions ?? this.completions,
  );
  ItemRow copyWithCompanion(LocalItemsCompanion data) {
    return ItemRow(
      id: data.id.present ? data.id.value : this.id,
      kind: data.kind.present ? data.kind.value : this.kind,
      title: data.title.present ? data.title.value : this.title,
      source: data.source.present ? data.source.value : this.source,
      sourceRecordId: data.sourceRecordId.present
          ? data.sourceRecordId.value
          : this.sourceRecordId,
      precision: data.precision.present ? data.precision.value : this.precision,
      civilDate: data.civilDate.present ? data.civilDate.value : this.civilDate,
      startsAtUtcMs: data.startsAtUtcMs.present
          ? data.startsAtUtcMs.value
          : this.startsAtUtcMs,
      endsAtUtcMs: data.endsAtUtcMs.present
          ? data.endsAtUtcMs.value
          : this.endsAtUtcMs,
      completeness: data.completeness.present
          ? data.completeness.value
          : this.completeness,
      updatedAtUtcMs: data.updatedAtUtcMs.present
          ? data.updatedAtUtcMs.value
          : this.updatedAtUtcMs,
      revision: data.revision.present ? data.revision.value : this.revision,
      deletedAtUtcMs: data.deletedAtUtcMs.present
          ? data.deletedAtUtcMs.value
          : this.deletedAtUtcMs,
      createdAtUtcMs: data.createdAtUtcMs.present
          ? data.createdAtUtcMs.value
          : this.createdAtUtcMs,
      endCivilDate: data.endCivilDate.present
          ? data.endCivilDate.value
          : this.endCivilDate,
      allDay: data.allDay.present ? data.allDay.value : this.allDay,
      location: data.location.present ? data.location.value : this.location,
      notes: data.notes.present ? data.notes.value : this.notes,
      color: data.color.present ? data.color.value : this.color,
      courseId: data.courseId.present ? data.courseId.value : this.courseId,
      repeat: data.repeat.present ? data.repeat.value : this.repeat,
      repeatAnchorDate: data.repeatAnchorDate.present
          ? data.repeatAnchorDate.value
          : this.repeatAnchorDate,
      repeatUntil: data.repeatUntil.present
          ? data.repeatUntil.value
          : this.repeatUntil,
      repeatStartMinute: data.repeatStartMinute.present
          ? data.repeatStartMinute.value
          : this.repeatStartMinute,
      repeatEndMinute: data.repeatEndMinute.present
          ? data.repeatEndMinute.value
          : this.repeatEndMinute,
      repeatEndDayOffset: data.repeatEndDayOffset.present
          ? data.repeatEndDayOffset.value
          : this.repeatEndDayOffset,
      reminderMinutes: data.reminderMinutes.present
          ? data.reminderMinutes.value
          : this.reminderMinutes,
      subtasks: data.subtasks.present ? data.subtasks.value : this.subtasks,
      completions: data.completions.present
          ? data.completions.value
          : this.completions,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ItemRow(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('title: $title, ')
          ..write('source: $source, ')
          ..write('sourceRecordId: $sourceRecordId, ')
          ..write('precision: $precision, ')
          ..write('civilDate: $civilDate, ')
          ..write('startsAtUtcMs: $startsAtUtcMs, ')
          ..write('endsAtUtcMs: $endsAtUtcMs, ')
          ..write('completeness: $completeness, ')
          ..write('updatedAtUtcMs: $updatedAtUtcMs, ')
          ..write('revision: $revision, ')
          ..write('deletedAtUtcMs: $deletedAtUtcMs, ')
          ..write('createdAtUtcMs: $createdAtUtcMs, ')
          ..write('endCivilDate: $endCivilDate, ')
          ..write('allDay: $allDay, ')
          ..write('location: $location, ')
          ..write('notes: $notes, ')
          ..write('color: $color, ')
          ..write('courseId: $courseId, ')
          ..write('repeat: $repeat, ')
          ..write('repeatAnchorDate: $repeatAnchorDate, ')
          ..write('repeatUntil: $repeatUntil, ')
          ..write('repeatStartMinute: $repeatStartMinute, ')
          ..write('repeatEndMinute: $repeatEndMinute, ')
          ..write('repeatEndDayOffset: $repeatEndDayOffset, ')
          ..write('reminderMinutes: $reminderMinutes, ')
          ..write('subtasks: $subtasks, ')
          ..write('completions: $completions')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
    id,
    kind,
    title,
    source,
    sourceRecordId,
    precision,
    civilDate,
    startsAtUtcMs,
    endsAtUtcMs,
    completeness,
    updatedAtUtcMs,
    revision,
    deletedAtUtcMs,
    createdAtUtcMs,
    endCivilDate,
    allDay,
    location,
    notes,
    color,
    courseId,
    repeat,
    repeatAnchorDate,
    repeatUntil,
    repeatStartMinute,
    repeatEndMinute,
    repeatEndDayOffset,
    reminderMinutes,
    subtasks,
    completions,
  ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ItemRow &&
          other.id == this.id &&
          other.kind == this.kind &&
          other.title == this.title &&
          other.source == this.source &&
          other.sourceRecordId == this.sourceRecordId &&
          other.precision == this.precision &&
          other.civilDate == this.civilDate &&
          other.startsAtUtcMs == this.startsAtUtcMs &&
          other.endsAtUtcMs == this.endsAtUtcMs &&
          other.completeness == this.completeness &&
          other.updatedAtUtcMs == this.updatedAtUtcMs &&
          other.revision == this.revision &&
          other.deletedAtUtcMs == this.deletedAtUtcMs &&
          other.createdAtUtcMs == this.createdAtUtcMs &&
          other.endCivilDate == this.endCivilDate &&
          other.allDay == this.allDay &&
          other.location == this.location &&
          other.notes == this.notes &&
          other.color == this.color &&
          other.courseId == this.courseId &&
          other.repeat == this.repeat &&
          other.repeatAnchorDate == this.repeatAnchorDate &&
          other.repeatUntil == this.repeatUntil &&
          other.repeatStartMinute == this.repeatStartMinute &&
          other.repeatEndMinute == this.repeatEndMinute &&
          other.repeatEndDayOffset == this.repeatEndDayOffset &&
          other.reminderMinutes == this.reminderMinutes &&
          other.subtasks == this.subtasks &&
          other.completions == this.completions);
}

class LocalItemsCompanion extends UpdateCompanion<ItemRow> {
  final Value<String> id;
  final Value<ItemKind> kind;
  final Value<String> title;
  final Value<ItemSource> source;
  final Value<String?> sourceRecordId;
  final Value<TimePrecision> precision;
  final Value<String?> civilDate;
  final Value<int?> startsAtUtcMs;
  final Value<int?> endsAtUtcMs;
  final Value<DataCompleteness> completeness;
  final Value<int> updatedAtUtcMs;
  final Value<int> revision;
  final Value<int?> deletedAtUtcMs;
  final Value<int?> createdAtUtcMs;
  final Value<String?> endCivilDate;
  final Value<bool> allDay;
  final Value<String?> location;
  final Value<String?> notes;
  final Value<int?> color;
  final Value<String?> courseId;
  final Value<RepeatFrequency?> repeat;
  final Value<String?> repeatAnchorDate;
  final Value<String?> repeatUntil;
  final Value<int?> repeatStartMinute;
  final Value<int?> repeatEndMinute;
  final Value<int?> repeatEndDayOffset;
  final Value<int?> reminderMinutes;
  final Value<String> subtasks;
  final Value<String> completions;
  final Value<int> rowid;
  const LocalItemsCompanion({
    this.id = const Value.absent(),
    this.kind = const Value.absent(),
    this.title = const Value.absent(),
    this.source = const Value.absent(),
    this.sourceRecordId = const Value.absent(),
    this.precision = const Value.absent(),
    this.civilDate = const Value.absent(),
    this.startsAtUtcMs = const Value.absent(),
    this.endsAtUtcMs = const Value.absent(),
    this.completeness = const Value.absent(),
    this.updatedAtUtcMs = const Value.absent(),
    this.revision = const Value.absent(),
    this.deletedAtUtcMs = const Value.absent(),
    this.createdAtUtcMs = const Value.absent(),
    this.endCivilDate = const Value.absent(),
    this.allDay = const Value.absent(),
    this.location = const Value.absent(),
    this.notes = const Value.absent(),
    this.color = const Value.absent(),
    this.courseId = const Value.absent(),
    this.repeat = const Value.absent(),
    this.repeatAnchorDate = const Value.absent(),
    this.repeatUntil = const Value.absent(),
    this.repeatStartMinute = const Value.absent(),
    this.repeatEndMinute = const Value.absent(),
    this.repeatEndDayOffset = const Value.absent(),
    this.reminderMinutes = const Value.absent(),
    this.subtasks = const Value.absent(),
    this.completions = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LocalItemsCompanion.insert({
    required String id,
    required ItemKind kind,
    required String title,
    required ItemSource source,
    this.sourceRecordId = const Value.absent(),
    required TimePrecision precision,
    this.civilDate = const Value.absent(),
    this.startsAtUtcMs = const Value.absent(),
    this.endsAtUtcMs = const Value.absent(),
    required DataCompleteness completeness,
    required int updatedAtUtcMs,
    this.revision = const Value.absent(),
    this.deletedAtUtcMs = const Value.absent(),
    this.createdAtUtcMs = const Value.absent(),
    this.endCivilDate = const Value.absent(),
    this.allDay = const Value.absent(),
    this.location = const Value.absent(),
    this.notes = const Value.absent(),
    this.color = const Value.absent(),
    this.courseId = const Value.absent(),
    this.repeat = const Value.absent(),
    this.repeatAnchorDate = const Value.absent(),
    this.repeatUntil = const Value.absent(),
    this.repeatStartMinute = const Value.absent(),
    this.repeatEndMinute = const Value.absent(),
    this.repeatEndDayOffset = const Value.absent(),
    this.reminderMinutes = const Value.absent(),
    this.subtasks = const Value.absent(),
    this.completions = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       kind = Value(kind),
       title = Value(title),
       source = Value(source),
       precision = Value(precision),
       completeness = Value(completeness),
       updatedAtUtcMs = Value(updatedAtUtcMs);
  static Insertable<ItemRow> custom({
    Expression<String>? id,
    Expression<String>? kind,
    Expression<String>? title,
    Expression<String>? source,
    Expression<String>? sourceRecordId,
    Expression<String>? precision,
    Expression<String>? civilDate,
    Expression<int>? startsAtUtcMs,
    Expression<int>? endsAtUtcMs,
    Expression<String>? completeness,
    Expression<int>? updatedAtUtcMs,
    Expression<int>? revision,
    Expression<int>? deletedAtUtcMs,
    Expression<int>? createdAtUtcMs,
    Expression<String>? endCivilDate,
    Expression<bool>? allDay,
    Expression<String>? location,
    Expression<String>? notes,
    Expression<int>? color,
    Expression<String>? courseId,
    Expression<String>? repeat,
    Expression<String>? repeatAnchorDate,
    Expression<String>? repeatUntil,
    Expression<int>? repeatStartMinute,
    Expression<int>? repeatEndMinute,
    Expression<int>? repeatEndDayOffset,
    Expression<int>? reminderMinutes,
    Expression<String>? subtasks,
    Expression<String>? completions,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (kind != null) 'kind': kind,
      if (title != null) 'title': title,
      if (source != null) 'source': source,
      if (sourceRecordId != null) 'source_record_id': sourceRecordId,
      if (precision != null) 'precision': precision,
      if (civilDate != null) 'civil_date': civilDate,
      if (startsAtUtcMs != null) 'starts_at_utc_ms': startsAtUtcMs,
      if (endsAtUtcMs != null) 'ends_at_utc_ms': endsAtUtcMs,
      if (completeness != null) 'completeness': completeness,
      if (updatedAtUtcMs != null) 'updated_at_utc_ms': updatedAtUtcMs,
      if (revision != null) 'revision': revision,
      if (deletedAtUtcMs != null) 'deleted_at_utc_ms': deletedAtUtcMs,
      if (createdAtUtcMs != null) 'created_at_utc_ms': createdAtUtcMs,
      if (endCivilDate != null) 'end_civil_date': endCivilDate,
      if (allDay != null) 'all_day': allDay,
      if (location != null) 'location': location,
      if (notes != null) 'notes': notes,
      if (color != null) 'color': color,
      if (courseId != null) 'course_id': courseId,
      if (repeat != null) 'repeat': repeat,
      if (repeatAnchorDate != null) 'repeat_anchor_date': repeatAnchorDate,
      if (repeatUntil != null) 'repeat_until': repeatUntil,
      if (repeatStartMinute != null) 'repeat_start_minute': repeatStartMinute,
      if (repeatEndMinute != null) 'repeat_end_minute': repeatEndMinute,
      if (repeatEndDayOffset != null)
        'repeat_end_day_offset': repeatEndDayOffset,
      if (reminderMinutes != null) 'reminder_minutes': reminderMinutes,
      if (subtasks != null) 'subtasks': subtasks,
      if (completions != null) 'completions': completions,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LocalItemsCompanion copyWith({
    Value<String>? id,
    Value<ItemKind>? kind,
    Value<String>? title,
    Value<ItemSource>? source,
    Value<String?>? sourceRecordId,
    Value<TimePrecision>? precision,
    Value<String?>? civilDate,
    Value<int?>? startsAtUtcMs,
    Value<int?>? endsAtUtcMs,
    Value<DataCompleteness>? completeness,
    Value<int>? updatedAtUtcMs,
    Value<int>? revision,
    Value<int?>? deletedAtUtcMs,
    Value<int?>? createdAtUtcMs,
    Value<String?>? endCivilDate,
    Value<bool>? allDay,
    Value<String?>? location,
    Value<String?>? notes,
    Value<int?>? color,
    Value<String?>? courseId,
    Value<RepeatFrequency?>? repeat,
    Value<String?>? repeatAnchorDate,
    Value<String?>? repeatUntil,
    Value<int?>? repeatStartMinute,
    Value<int?>? repeatEndMinute,
    Value<int?>? repeatEndDayOffset,
    Value<int?>? reminderMinutes,
    Value<String>? subtasks,
    Value<String>? completions,
    Value<int>? rowid,
  }) {
    return LocalItemsCompanion(
      id: id ?? this.id,
      kind: kind ?? this.kind,
      title: title ?? this.title,
      source: source ?? this.source,
      sourceRecordId: sourceRecordId ?? this.sourceRecordId,
      precision: precision ?? this.precision,
      civilDate: civilDate ?? this.civilDate,
      startsAtUtcMs: startsAtUtcMs ?? this.startsAtUtcMs,
      endsAtUtcMs: endsAtUtcMs ?? this.endsAtUtcMs,
      completeness: completeness ?? this.completeness,
      updatedAtUtcMs: updatedAtUtcMs ?? this.updatedAtUtcMs,
      revision: revision ?? this.revision,
      deletedAtUtcMs: deletedAtUtcMs ?? this.deletedAtUtcMs,
      createdAtUtcMs: createdAtUtcMs ?? this.createdAtUtcMs,
      endCivilDate: endCivilDate ?? this.endCivilDate,
      allDay: allDay ?? this.allDay,
      location: location ?? this.location,
      notes: notes ?? this.notes,
      color: color ?? this.color,
      courseId: courseId ?? this.courseId,
      repeat: repeat ?? this.repeat,
      repeatAnchorDate: repeatAnchorDate ?? this.repeatAnchorDate,
      repeatUntil: repeatUntil ?? this.repeatUntil,
      repeatStartMinute: repeatStartMinute ?? this.repeatStartMinute,
      repeatEndMinute: repeatEndMinute ?? this.repeatEndMinute,
      repeatEndDayOffset: repeatEndDayOffset ?? this.repeatEndDayOffset,
      reminderMinutes: reminderMinutes ?? this.reminderMinutes,
      subtasks: subtasks ?? this.subtasks,
      completions: completions ?? this.completions,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(
        $LocalItemsTable.$converterkind.toSql(kind.value),
      );
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (source.present) {
      map['source'] = Variable<String>(
        $LocalItemsTable.$convertersource.toSql(source.value),
      );
    }
    if (sourceRecordId.present) {
      map['source_record_id'] = Variable<String>(sourceRecordId.value);
    }
    if (precision.present) {
      map['precision'] = Variable<String>(
        $LocalItemsTable.$converterprecision.toSql(precision.value),
      );
    }
    if (civilDate.present) {
      map['civil_date'] = Variable<String>(civilDate.value);
    }
    if (startsAtUtcMs.present) {
      map['starts_at_utc_ms'] = Variable<int>(startsAtUtcMs.value);
    }
    if (endsAtUtcMs.present) {
      map['ends_at_utc_ms'] = Variable<int>(endsAtUtcMs.value);
    }
    if (completeness.present) {
      map['completeness'] = Variable<String>(
        $LocalItemsTable.$convertercompleteness.toSql(completeness.value),
      );
    }
    if (updatedAtUtcMs.present) {
      map['updated_at_utc_ms'] = Variable<int>(updatedAtUtcMs.value);
    }
    if (revision.present) {
      map['revision'] = Variable<int>(revision.value);
    }
    if (deletedAtUtcMs.present) {
      map['deleted_at_utc_ms'] = Variable<int>(deletedAtUtcMs.value);
    }
    if (createdAtUtcMs.present) {
      map['created_at_utc_ms'] = Variable<int>(createdAtUtcMs.value);
    }
    if (endCivilDate.present) {
      map['end_civil_date'] = Variable<String>(endCivilDate.value);
    }
    if (allDay.present) {
      map['all_day'] = Variable<bool>(allDay.value);
    }
    if (location.present) {
      map['location'] = Variable<String>(location.value);
    }
    if (notes.present) {
      map['notes'] = Variable<String>(notes.value);
    }
    if (color.present) {
      map['color'] = Variable<int>(color.value);
    }
    if (courseId.present) {
      map['course_id'] = Variable<String>(courseId.value);
    }
    if (repeat.present) {
      map['repeat'] = Variable<String>(
        $LocalItemsTable.$converterrepeatn.toSql(repeat.value),
      );
    }
    if (repeatAnchorDate.present) {
      map['repeat_anchor_date'] = Variable<String>(repeatAnchorDate.value);
    }
    if (repeatUntil.present) {
      map['repeat_until'] = Variable<String>(repeatUntil.value);
    }
    if (repeatStartMinute.present) {
      map['repeat_start_minute'] = Variable<int>(repeatStartMinute.value);
    }
    if (repeatEndMinute.present) {
      map['repeat_end_minute'] = Variable<int>(repeatEndMinute.value);
    }
    if (repeatEndDayOffset.present) {
      map['repeat_end_day_offset'] = Variable<int>(repeatEndDayOffset.value);
    }
    if (reminderMinutes.present) {
      map['reminder_minutes'] = Variable<int>(reminderMinutes.value);
    }
    if (subtasks.present) {
      map['subtasks'] = Variable<String>(subtasks.value);
    }
    if (completions.present) {
      map['completions'] = Variable<String>(completions.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LocalItemsCompanion(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('title: $title, ')
          ..write('source: $source, ')
          ..write('sourceRecordId: $sourceRecordId, ')
          ..write('precision: $precision, ')
          ..write('civilDate: $civilDate, ')
          ..write('startsAtUtcMs: $startsAtUtcMs, ')
          ..write('endsAtUtcMs: $endsAtUtcMs, ')
          ..write('completeness: $completeness, ')
          ..write('updatedAtUtcMs: $updatedAtUtcMs, ')
          ..write('revision: $revision, ')
          ..write('deletedAtUtcMs: $deletedAtUtcMs, ')
          ..write('createdAtUtcMs: $createdAtUtcMs, ')
          ..write('endCivilDate: $endCivilDate, ')
          ..write('allDay: $allDay, ')
          ..write('location: $location, ')
          ..write('notes: $notes, ')
          ..write('color: $color, ')
          ..write('courseId: $courseId, ')
          ..write('repeat: $repeat, ')
          ..write('repeatAnchorDate: $repeatAnchorDate, ')
          ..write('repeatUntil: $repeatUntil, ')
          ..write('repeatStartMinute: $repeatStartMinute, ')
          ..write('repeatEndMinute: $repeatEndMinute, ')
          ..write('repeatEndDayOffset: $repeatEndDayOffset, ')
          ..write('reminderMinutes: $reminderMinutes, ')
          ..write('subtasks: $subtasks, ')
          ..write('completions: $completions, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AppearanceSettingsTable extends AppearanceSettings
    with TableInfo<$AppearanceSettingsTable, AppearanceRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AppearanceSettingsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _modeMeta = const VerificationMeta('mode');
  @override
  late final GeneratedColumn<String> mode = GeneratedColumn<String>(
    'mode',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _glassMeta = const VerificationMeta('glass');
  @override
  late final GeneratedColumn<bool> glass = GeneratedColumn<bool>(
    'glass',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("glass" IN (0, 1))',
    ),
  );
  static const VerificationMeta _motionMeta = const VerificationMeta('motion');
  @override
  late final GeneratedColumn<bool> motion = GeneratedColumn<bool>(
    'motion',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("motion" IN (0, 1))',
    ),
  );
  static const VerificationMeta _accentMeta = const VerificationMeta('accent');
  @override
  late final GeneratedColumn<int> accent = GeneratedColumn<int>(
    'accent',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [id, mode, glass, motion, accent];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'appearance_settings';
  @override
  VerificationContext validateIntegrity(
    Insertable<AppearanceRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('mode')) {
      context.handle(
        _modeMeta,
        mode.isAcceptableOrUnknown(data['mode']!, _modeMeta),
      );
    } else if (isInserting) {
      context.missing(_modeMeta);
    }
    if (data.containsKey('glass')) {
      context.handle(
        _glassMeta,
        glass.isAcceptableOrUnknown(data['glass']!, _glassMeta),
      );
    } else if (isInserting) {
      context.missing(_glassMeta);
    }
    if (data.containsKey('motion')) {
      context.handle(
        _motionMeta,
        motion.isAcceptableOrUnknown(data['motion']!, _motionMeta),
      );
    } else if (isInserting) {
      context.missing(_motionMeta);
    }
    if (data.containsKey('accent')) {
      context.handle(
        _accentMeta,
        accent.isAcceptableOrUnknown(data['accent']!, _accentMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AppearanceRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AppearanceRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      mode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}mode'],
      )!,
      glass: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}glass'],
      )!,
      motion: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}motion'],
      )!,
      accent: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}accent'],
      ),
    );
  }

  @override
  $AppearanceSettingsTable createAlias(String alias) {
    return $AppearanceSettingsTable(attachedDatabase, alias);
  }
}

class AppearanceRow extends DataClass implements Insertable<AppearanceRow> {
  final int id;
  final String mode;
  final bool glass;
  final bool motion;
  final int? accent;
  const AppearanceRow({
    required this.id,
    required this.mode,
    required this.glass,
    required this.motion,
    this.accent,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['mode'] = Variable<String>(mode);
    map['glass'] = Variable<bool>(glass);
    map['motion'] = Variable<bool>(motion);
    if (!nullToAbsent || accent != null) {
      map['accent'] = Variable<int>(accent);
    }
    return map;
  }

  AppearanceSettingsCompanion toCompanion(bool nullToAbsent) {
    return AppearanceSettingsCompanion(
      id: Value(id),
      mode: Value(mode),
      glass: Value(glass),
      motion: Value(motion),
      accent: accent == null && nullToAbsent
          ? const Value.absent()
          : Value(accent),
    );
  }

  factory AppearanceRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AppearanceRow(
      id: serializer.fromJson<int>(json['id']),
      mode: serializer.fromJson<String>(json['mode']),
      glass: serializer.fromJson<bool>(json['glass']),
      motion: serializer.fromJson<bool>(json['motion']),
      accent: serializer.fromJson<int?>(json['accent']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'mode': serializer.toJson<String>(mode),
      'glass': serializer.toJson<bool>(glass),
      'motion': serializer.toJson<bool>(motion),
      'accent': serializer.toJson<int?>(accent),
    };
  }

  AppearanceRow copyWith({
    int? id,
    String? mode,
    bool? glass,
    bool? motion,
    Value<int?> accent = const Value.absent(),
  }) => AppearanceRow(
    id: id ?? this.id,
    mode: mode ?? this.mode,
    glass: glass ?? this.glass,
    motion: motion ?? this.motion,
    accent: accent.present ? accent.value : this.accent,
  );
  AppearanceRow copyWithCompanion(AppearanceSettingsCompanion data) {
    return AppearanceRow(
      id: data.id.present ? data.id.value : this.id,
      mode: data.mode.present ? data.mode.value : this.mode,
      glass: data.glass.present ? data.glass.value : this.glass,
      motion: data.motion.present ? data.motion.value : this.motion,
      accent: data.accent.present ? data.accent.value : this.accent,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AppearanceRow(')
          ..write('id: $id, ')
          ..write('mode: $mode, ')
          ..write('glass: $glass, ')
          ..write('motion: $motion, ')
          ..write('accent: $accent')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, mode, glass, motion, accent);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AppearanceRow &&
          other.id == this.id &&
          other.mode == this.mode &&
          other.glass == this.glass &&
          other.motion == this.motion &&
          other.accent == this.accent);
}

class AppearanceSettingsCompanion extends UpdateCompanion<AppearanceRow> {
  final Value<int> id;
  final Value<String> mode;
  final Value<bool> glass;
  final Value<bool> motion;
  final Value<int?> accent;
  const AppearanceSettingsCompanion({
    this.id = const Value.absent(),
    this.mode = const Value.absent(),
    this.glass = const Value.absent(),
    this.motion = const Value.absent(),
    this.accent = const Value.absent(),
  });
  AppearanceSettingsCompanion.insert({
    this.id = const Value.absent(),
    required String mode,
    required bool glass,
    required bool motion,
    this.accent = const Value.absent(),
  }) : mode = Value(mode),
       glass = Value(glass),
       motion = Value(motion);
  static Insertable<AppearanceRow> custom({
    Expression<int>? id,
    Expression<String>? mode,
    Expression<bool>? glass,
    Expression<bool>? motion,
    Expression<int>? accent,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (mode != null) 'mode': mode,
      if (glass != null) 'glass': glass,
      if (motion != null) 'motion': motion,
      if (accent != null) 'accent': accent,
    });
  }

  AppearanceSettingsCompanion copyWith({
    Value<int>? id,
    Value<String>? mode,
    Value<bool>? glass,
    Value<bool>? motion,
    Value<int?>? accent,
  }) {
    return AppearanceSettingsCompanion(
      id: id ?? this.id,
      mode: mode ?? this.mode,
      glass: glass ?? this.glass,
      motion: motion ?? this.motion,
      accent: accent ?? this.accent,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (mode.present) {
      map['mode'] = Variable<String>(mode.value);
    }
    if (glass.present) {
      map['glass'] = Variable<bool>(glass.value);
    }
    if (motion.present) {
      map['motion'] = Variable<bool>(motion.value);
    }
    if (accent.present) {
      map['accent'] = Variable<int>(accent.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AppearanceSettingsCompanion(')
          ..write('id: $id, ')
          ..write('mode: $mode, ')
          ..write('glass: $glass, ')
          ..write('motion: $motion, ')
          ..write('accent: $accent')
          ..write(')'))
        .toString();
  }
}

class $AcademicRecordsTable extends AcademicRecords
    with TableInfo<$AcademicRecordsTable, AcademicRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AcademicRecordsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _termIdMeta = const VerificationMeta('termId');
  @override
  late final GeneratedColumn<String> termId = GeneratedColumn<String>(
    'term_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _parentIdMeta = const VerificationMeta(
    'parentId',
  );
  @override
  late final GeneratedColumn<String> parentId = GeneratedColumn<String>(
    'parent_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  late final GeneratedColumnWithTypeConverter<AcademicKind, String> kind =
      GeneratedColumn<String>(
        'kind',
        aliasedName,
        false,
        type: DriftSqlType.string,
        requiredDuringInsert: true,
      ).withConverter<AcademicKind>($AcademicRecordsTable.$converterkind);
  @override
  late final GeneratedColumnWithTypeConverter<ItemSource, String> source =
      GeneratedColumn<String>(
        'source',
        aliasedName,
        false,
        type: DriftSqlType.string,
        requiredDuringInsert: true,
      ).withConverter<ItemSource>($AcademicRecordsTable.$convertersource);
  static const VerificationMeta _sourceIdMeta = const VerificationMeta(
    'sourceId',
  );
  @override
  late final GeneratedColumn<String> sourceId = GeneratedColumn<String>(
    'source_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _payloadMeta = const VerificationMeta(
    'payload',
  );
  @override
  late final GeneratedColumn<String> payload = GeneratedColumn<String>(
    'payload',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _revisionMeta = const VerificationMeta(
    'revision',
  );
  @override
  late final GeneratedColumn<int> revision = GeneratedColumn<int>(
    'revision',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deletedAtMeta = const VerificationMeta(
    'deletedAt',
  );
  @override
  late final GeneratedColumn<int> deletedAt = GeneratedColumn<int>(
    'deleted_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    termId,
    parentId,
    kind,
    source,
    sourceId,
    payload,
    createdAt,
    updatedAt,
    revision,
    deletedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'academic_records';
  @override
  VerificationContext validateIntegrity(
    Insertable<AcademicRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('term_id')) {
      context.handle(
        _termIdMeta,
        termId.isAcceptableOrUnknown(data['term_id']!, _termIdMeta),
      );
    }
    if (data.containsKey('parent_id')) {
      context.handle(
        _parentIdMeta,
        parentId.isAcceptableOrUnknown(data['parent_id']!, _parentIdMeta),
      );
    }
    if (data.containsKey('source_id')) {
      context.handle(
        _sourceIdMeta,
        sourceId.isAcceptableOrUnknown(data['source_id']!, _sourceIdMeta),
      );
    }
    if (data.containsKey('payload')) {
      context.handle(
        _payloadMeta,
        payload.isAcceptableOrUnknown(data['payload']!, _payloadMeta),
      );
    } else if (isInserting) {
      context.missing(_payloadMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('revision')) {
      context.handle(
        _revisionMeta,
        revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta),
      );
    } else if (isInserting) {
      context.missing(_revisionMeta);
    }
    if (data.containsKey('deleted_at')) {
      context.handle(
        _deletedAtMeta,
        deletedAt.isAcceptableOrUnknown(data['deleted_at']!, _deletedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AcademicRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AcademicRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      termId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}term_id'],
      ),
      parentId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}parent_id'],
      ),
      kind: $AcademicRecordsTable.$converterkind.fromSql(
        attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}kind'],
        )!,
      ),
      source: $AcademicRecordsTable.$convertersource.fromSql(
        attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}source'],
        )!,
      ),
      sourceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_id'],
      ),
      payload: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
      revision: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}revision'],
      )!,
      deletedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}deleted_at'],
      ),
    );
  }

  @override
  $AcademicRecordsTable createAlias(String alias) {
    return $AcademicRecordsTable(attachedDatabase, alias);
  }

  static JsonTypeConverter2<AcademicKind, String, String> $converterkind =
      const EnumNameConverter<AcademicKind>(AcademicKind.values);
  static JsonTypeConverter2<ItemSource, String, String> $convertersource =
      const EnumNameConverter<ItemSource>(ItemSource.values);
}

class AcademicRow extends DataClass implements Insertable<AcademicRow> {
  final String id;
  final String? termId;
  final String? parentId;
  final AcademicKind kind;
  final ItemSource source;
  final String? sourceId;
  final String payload;
  final int createdAt;
  final int updatedAt;
  final int revision;
  final int? deletedAt;
  const AcademicRow({
    required this.id,
    this.termId,
    this.parentId,
    required this.kind,
    required this.source,
    this.sourceId,
    required this.payload,
    required this.createdAt,
    required this.updatedAt,
    required this.revision,
    this.deletedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    if (!nullToAbsent || termId != null) {
      map['term_id'] = Variable<String>(termId);
    }
    if (!nullToAbsent || parentId != null) {
      map['parent_id'] = Variable<String>(parentId);
    }
    {
      map['kind'] = Variable<String>(
        $AcademicRecordsTable.$converterkind.toSql(kind),
      );
    }
    {
      map['source'] = Variable<String>(
        $AcademicRecordsTable.$convertersource.toSql(source),
      );
    }
    if (!nullToAbsent || sourceId != null) {
      map['source_id'] = Variable<String>(sourceId);
    }
    map['payload'] = Variable<String>(payload);
    map['created_at'] = Variable<int>(createdAt);
    map['updated_at'] = Variable<int>(updatedAt);
    map['revision'] = Variable<int>(revision);
    if (!nullToAbsent || deletedAt != null) {
      map['deleted_at'] = Variable<int>(deletedAt);
    }
    return map;
  }

  AcademicRecordsCompanion toCompanion(bool nullToAbsent) {
    return AcademicRecordsCompanion(
      id: Value(id),
      termId: termId == null && nullToAbsent
          ? const Value.absent()
          : Value(termId),
      parentId: parentId == null && nullToAbsent
          ? const Value.absent()
          : Value(parentId),
      kind: Value(kind),
      source: Value(source),
      sourceId: sourceId == null && nullToAbsent
          ? const Value.absent()
          : Value(sourceId),
      payload: Value(payload),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
      revision: Value(revision),
      deletedAt: deletedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(deletedAt),
    );
  }

  factory AcademicRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AcademicRow(
      id: serializer.fromJson<String>(json['id']),
      termId: serializer.fromJson<String?>(json['termId']),
      parentId: serializer.fromJson<String?>(json['parentId']),
      kind: $AcademicRecordsTable.$converterkind.fromJson(
        serializer.fromJson<String>(json['kind']),
      ),
      source: $AcademicRecordsTable.$convertersource.fromJson(
        serializer.fromJson<String>(json['source']),
      ),
      sourceId: serializer.fromJson<String?>(json['sourceId']),
      payload: serializer.fromJson<String>(json['payload']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
      revision: serializer.fromJson<int>(json['revision']),
      deletedAt: serializer.fromJson<int?>(json['deletedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'termId': serializer.toJson<String?>(termId),
      'parentId': serializer.toJson<String?>(parentId),
      'kind': serializer.toJson<String>(
        $AcademicRecordsTable.$converterkind.toJson(kind),
      ),
      'source': serializer.toJson<String>(
        $AcademicRecordsTable.$convertersource.toJson(source),
      ),
      'sourceId': serializer.toJson<String?>(sourceId),
      'payload': serializer.toJson<String>(payload),
      'createdAt': serializer.toJson<int>(createdAt),
      'updatedAt': serializer.toJson<int>(updatedAt),
      'revision': serializer.toJson<int>(revision),
      'deletedAt': serializer.toJson<int?>(deletedAt),
    };
  }

  AcademicRow copyWith({
    String? id,
    Value<String?> termId = const Value.absent(),
    Value<String?> parentId = const Value.absent(),
    AcademicKind? kind,
    ItemSource? source,
    Value<String?> sourceId = const Value.absent(),
    String? payload,
    int? createdAt,
    int? updatedAt,
    int? revision,
    Value<int?> deletedAt = const Value.absent(),
  }) => AcademicRow(
    id: id ?? this.id,
    termId: termId.present ? termId.value : this.termId,
    parentId: parentId.present ? parentId.value : this.parentId,
    kind: kind ?? this.kind,
    source: source ?? this.source,
    sourceId: sourceId.present ? sourceId.value : this.sourceId,
    payload: payload ?? this.payload,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    revision: revision ?? this.revision,
    deletedAt: deletedAt.present ? deletedAt.value : this.deletedAt,
  );
  AcademicRow copyWithCompanion(AcademicRecordsCompanion data) {
    return AcademicRow(
      id: data.id.present ? data.id.value : this.id,
      termId: data.termId.present ? data.termId.value : this.termId,
      parentId: data.parentId.present ? data.parentId.value : this.parentId,
      kind: data.kind.present ? data.kind.value : this.kind,
      source: data.source.present ? data.source.value : this.source,
      sourceId: data.sourceId.present ? data.sourceId.value : this.sourceId,
      payload: data.payload.present ? data.payload.value : this.payload,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      revision: data.revision.present ? data.revision.value : this.revision,
      deletedAt: data.deletedAt.present ? data.deletedAt.value : this.deletedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AcademicRow(')
          ..write('id: $id, ')
          ..write('termId: $termId, ')
          ..write('parentId: $parentId, ')
          ..write('kind: $kind, ')
          ..write('source: $source, ')
          ..write('sourceId: $sourceId, ')
          ..write('payload: $payload, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('revision: $revision, ')
          ..write('deletedAt: $deletedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    termId,
    parentId,
    kind,
    source,
    sourceId,
    payload,
    createdAt,
    updatedAt,
    revision,
    deletedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AcademicRow &&
          other.id == this.id &&
          other.termId == this.termId &&
          other.parentId == this.parentId &&
          other.kind == this.kind &&
          other.source == this.source &&
          other.sourceId == this.sourceId &&
          other.payload == this.payload &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt &&
          other.revision == this.revision &&
          other.deletedAt == this.deletedAt);
}

class AcademicRecordsCompanion extends UpdateCompanion<AcademicRow> {
  final Value<String> id;
  final Value<String?> termId;
  final Value<String?> parentId;
  final Value<AcademicKind> kind;
  final Value<ItemSource> source;
  final Value<String?> sourceId;
  final Value<String> payload;
  final Value<int> createdAt;
  final Value<int> updatedAt;
  final Value<int> revision;
  final Value<int?> deletedAt;
  final Value<int> rowid;
  const AcademicRecordsCompanion({
    this.id = const Value.absent(),
    this.termId = const Value.absent(),
    this.parentId = const Value.absent(),
    this.kind = const Value.absent(),
    this.source = const Value.absent(),
    this.sourceId = const Value.absent(),
    this.payload = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.revision = const Value.absent(),
    this.deletedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AcademicRecordsCompanion.insert({
    required String id,
    this.termId = const Value.absent(),
    this.parentId = const Value.absent(),
    required AcademicKind kind,
    required ItemSource source,
    this.sourceId = const Value.absent(),
    required String payload,
    required int createdAt,
    required int updatedAt,
    required int revision,
    this.deletedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       kind = Value(kind),
       source = Value(source),
       payload = Value(payload),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt),
       revision = Value(revision);
  static Insertable<AcademicRow> custom({
    Expression<String>? id,
    Expression<String>? termId,
    Expression<String>? parentId,
    Expression<String>? kind,
    Expression<String>? source,
    Expression<String>? sourceId,
    Expression<String>? payload,
    Expression<int>? createdAt,
    Expression<int>? updatedAt,
    Expression<int>? revision,
    Expression<int>? deletedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (termId != null) 'term_id': termId,
      if (parentId != null) 'parent_id': parentId,
      if (kind != null) 'kind': kind,
      if (source != null) 'source': source,
      if (sourceId != null) 'source_id': sourceId,
      if (payload != null) 'payload': payload,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (revision != null) 'revision': revision,
      if (deletedAt != null) 'deleted_at': deletedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AcademicRecordsCompanion copyWith({
    Value<String>? id,
    Value<String?>? termId,
    Value<String?>? parentId,
    Value<AcademicKind>? kind,
    Value<ItemSource>? source,
    Value<String?>? sourceId,
    Value<String>? payload,
    Value<int>? createdAt,
    Value<int>? updatedAt,
    Value<int>? revision,
    Value<int?>? deletedAt,
    Value<int>? rowid,
  }) {
    return AcademicRecordsCompanion(
      id: id ?? this.id,
      termId: termId ?? this.termId,
      parentId: parentId ?? this.parentId,
      kind: kind ?? this.kind,
      source: source ?? this.source,
      sourceId: sourceId ?? this.sourceId,
      payload: payload ?? this.payload,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      revision: revision ?? this.revision,
      deletedAt: deletedAt ?? this.deletedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (termId.present) {
      map['term_id'] = Variable<String>(termId.value);
    }
    if (parentId.present) {
      map['parent_id'] = Variable<String>(parentId.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(
        $AcademicRecordsTable.$converterkind.toSql(kind.value),
      );
    }
    if (source.present) {
      map['source'] = Variable<String>(
        $AcademicRecordsTable.$convertersource.toSql(source.value),
      );
    }
    if (sourceId.present) {
      map['source_id'] = Variable<String>(sourceId.value);
    }
    if (payload.present) {
      map['payload'] = Variable<String>(payload.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (revision.present) {
      map['revision'] = Variable<int>(revision.value);
    }
    if (deletedAt.present) {
      map['deleted_at'] = Variable<int>(deletedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AcademicRecordsCompanion(')
          ..write('id: $id, ')
          ..write('termId: $termId, ')
          ..write('parentId: $parentId, ')
          ..write('kind: $kind, ')
          ..write('source: $source, ')
          ..write('sourceId: $sourceId, ')
          ..write('payload: $payload, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('revision: $revision, ')
          ..write('deletedAt: $deletedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $BusinessNoticesTable extends BusinessNotices
    with TableInfo<$BusinessNoticesTable, NoticeRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $BusinessNoticesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _observedAtMeta = const VerificationMeta(
    'observedAt',
  );
  @override
  late final GeneratedColumn<int> observedAt = GeneratedColumn<int>(
    'observed_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _dayMeta = const VerificationMeta('day');
  @override
  late final GeneratedColumn<String> day = GeneratedColumn<String>(
    'day',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _itemMeta = const VerificationMeta('item');
  @override
  late final GeneratedColumn<String> item = GeneratedColumn<String>(
    'item',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _readMeta = const VerificationMeta('read');
  @override
  late final GeneratedColumn<bool> read = GeneratedColumn<bool>(
    'read',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("read" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    kind,
    title,
    observedAt,
    day,
    item,
    read,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'business_notices';
  @override
  VerificationContext validateIntegrity(
    Insertable<NoticeRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('observed_at')) {
      context.handle(
        _observedAtMeta,
        observedAt.isAcceptableOrUnknown(data['observed_at']!, _observedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_observedAtMeta);
    }
    if (data.containsKey('day')) {
      context.handle(
        _dayMeta,
        day.isAcceptableOrUnknown(data['day']!, _dayMeta),
      );
    }
    if (data.containsKey('item')) {
      context.handle(
        _itemMeta,
        item.isAcceptableOrUnknown(data['item']!, _itemMeta),
      );
    }
    if (data.containsKey('read')) {
      context.handle(
        _readMeta,
        read.isAcceptableOrUnknown(data['read']!, _readMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  NoticeRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return NoticeRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      kind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      observedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}observed_at'],
      )!,
      day: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}day'],
      ),
      item: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}item'],
      ),
      read: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}read'],
      )!,
    );
  }

  @override
  $BusinessNoticesTable createAlias(String alias) {
    return $BusinessNoticesTable(attachedDatabase, alias);
  }
}

class NoticeRow extends DataClass implements Insertable<NoticeRow> {
  final String id;
  final String kind;
  final String title;
  final int observedAt;
  final String? day;
  final String? item;
  final bool read;
  const NoticeRow({
    required this.id,
    required this.kind,
    required this.title,
    required this.observedAt,
    this.day,
    this.item,
    required this.read,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['kind'] = Variable<String>(kind);
    map['title'] = Variable<String>(title);
    map['observed_at'] = Variable<int>(observedAt);
    if (!nullToAbsent || day != null) {
      map['day'] = Variable<String>(day);
    }
    if (!nullToAbsent || item != null) {
      map['item'] = Variable<String>(item);
    }
    map['read'] = Variable<bool>(read);
    return map;
  }

  BusinessNoticesCompanion toCompanion(bool nullToAbsent) {
    return BusinessNoticesCompanion(
      id: Value(id),
      kind: Value(kind),
      title: Value(title),
      observedAt: Value(observedAt),
      day: day == null && nullToAbsent ? const Value.absent() : Value(day),
      item: item == null && nullToAbsent ? const Value.absent() : Value(item),
      read: Value(read),
    );
  }

  factory NoticeRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return NoticeRow(
      id: serializer.fromJson<String>(json['id']),
      kind: serializer.fromJson<String>(json['kind']),
      title: serializer.fromJson<String>(json['title']),
      observedAt: serializer.fromJson<int>(json['observedAt']),
      day: serializer.fromJson<String?>(json['day']),
      item: serializer.fromJson<String?>(json['item']),
      read: serializer.fromJson<bool>(json['read']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'kind': serializer.toJson<String>(kind),
      'title': serializer.toJson<String>(title),
      'observedAt': serializer.toJson<int>(observedAt),
      'day': serializer.toJson<String?>(day),
      'item': serializer.toJson<String?>(item),
      'read': serializer.toJson<bool>(read),
    };
  }

  NoticeRow copyWith({
    String? id,
    String? kind,
    String? title,
    int? observedAt,
    Value<String?> day = const Value.absent(),
    Value<String?> item = const Value.absent(),
    bool? read,
  }) => NoticeRow(
    id: id ?? this.id,
    kind: kind ?? this.kind,
    title: title ?? this.title,
    observedAt: observedAt ?? this.observedAt,
    day: day.present ? day.value : this.day,
    item: item.present ? item.value : this.item,
    read: read ?? this.read,
  );
  NoticeRow copyWithCompanion(BusinessNoticesCompanion data) {
    return NoticeRow(
      id: data.id.present ? data.id.value : this.id,
      kind: data.kind.present ? data.kind.value : this.kind,
      title: data.title.present ? data.title.value : this.title,
      observedAt: data.observedAt.present
          ? data.observedAt.value
          : this.observedAt,
      day: data.day.present ? data.day.value : this.day,
      item: data.item.present ? data.item.value : this.item,
      read: data.read.present ? data.read.value : this.read,
    );
  }

  @override
  String toString() {
    return (StringBuffer('NoticeRow(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('title: $title, ')
          ..write('observedAt: $observedAt, ')
          ..write('day: $day, ')
          ..write('item: $item, ')
          ..write('read: $read')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, kind, title, observedAt, day, item, read);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is NoticeRow &&
          other.id == this.id &&
          other.kind == this.kind &&
          other.title == this.title &&
          other.observedAt == this.observedAt &&
          other.day == this.day &&
          other.item == this.item &&
          other.read == this.read);
}

class BusinessNoticesCompanion extends UpdateCompanion<NoticeRow> {
  final Value<String> id;
  final Value<String> kind;
  final Value<String> title;
  final Value<int> observedAt;
  final Value<String?> day;
  final Value<String?> item;
  final Value<bool> read;
  final Value<int> rowid;
  const BusinessNoticesCompanion({
    this.id = const Value.absent(),
    this.kind = const Value.absent(),
    this.title = const Value.absent(),
    this.observedAt = const Value.absent(),
    this.day = const Value.absent(),
    this.item = const Value.absent(),
    this.read = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  BusinessNoticesCompanion.insert({
    required String id,
    required String kind,
    required String title,
    required int observedAt,
    this.day = const Value.absent(),
    this.item = const Value.absent(),
    this.read = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       kind = Value(kind),
       title = Value(title),
       observedAt = Value(observedAt);
  static Insertable<NoticeRow> custom({
    Expression<String>? id,
    Expression<String>? kind,
    Expression<String>? title,
    Expression<int>? observedAt,
    Expression<String>? day,
    Expression<String>? item,
    Expression<bool>? read,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (kind != null) 'kind': kind,
      if (title != null) 'title': title,
      if (observedAt != null) 'observed_at': observedAt,
      if (day != null) 'day': day,
      if (item != null) 'item': item,
      if (read != null) 'read': read,
      if (rowid != null) 'rowid': rowid,
    });
  }

  BusinessNoticesCompanion copyWith({
    Value<String>? id,
    Value<String>? kind,
    Value<String>? title,
    Value<int>? observedAt,
    Value<String?>? day,
    Value<String?>? item,
    Value<bool>? read,
    Value<int>? rowid,
  }) {
    return BusinessNoticesCompanion(
      id: id ?? this.id,
      kind: kind ?? this.kind,
      title: title ?? this.title,
      observedAt: observedAt ?? this.observedAt,
      day: day ?? this.day,
      item: item ?? this.item,
      read: read ?? this.read,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (observedAt.present) {
      map['observed_at'] = Variable<int>(observedAt.value);
    }
    if (day.present) {
      map['day'] = Variable<String>(day.value);
    }
    if (item.present) {
      map['item'] = Variable<String>(item.value);
    }
    if (read.present) {
      map['read'] = Variable<bool>(read.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('BusinessNoticesCompanion(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('title: $title, ')
          ..write('observedAt: $observedAt, ')
          ..write('day: $day, ')
          ..write('item: $item, ')
          ..write('read: $read, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$StudyFlowDatabase extends GeneratedDatabase {
  _$StudyFlowDatabase(QueryExecutor e) : super(e);
  $StudyFlowDatabaseManager get managers => $StudyFlowDatabaseManager(this);
  late final $LocalItemsTable localItems = $LocalItemsTable(this);
  late final $AppearanceSettingsTable appearanceSettings =
      $AppearanceSettingsTable(this);
  late final $AcademicRecordsTable academicRecords = $AcademicRecordsTable(
    this,
  );
  late final $BusinessNoticesTable businessNotices = $BusinessNoticesTable(
    this,
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    localItems,
    appearanceSettings,
    academicRecords,
    businessNotices,
  ];
}

typedef $$LocalItemsTableCreateCompanionBuilder =
    LocalItemsCompanion Function({
      required String id,
      required ItemKind kind,
      required String title,
      required ItemSource source,
      Value<String?> sourceRecordId,
      required TimePrecision precision,
      Value<String?> civilDate,
      Value<int?> startsAtUtcMs,
      Value<int?> endsAtUtcMs,
      required DataCompleteness completeness,
      required int updatedAtUtcMs,
      Value<int> revision,
      Value<int?> deletedAtUtcMs,
      Value<int?> createdAtUtcMs,
      Value<String?> endCivilDate,
      Value<bool> allDay,
      Value<String?> location,
      Value<String?> notes,
      Value<int?> color,
      Value<String?> courseId,
      Value<RepeatFrequency?> repeat,
      Value<String?> repeatAnchorDate,
      Value<String?> repeatUntil,
      Value<int?> repeatStartMinute,
      Value<int?> repeatEndMinute,
      Value<int?> repeatEndDayOffset,
      Value<int?> reminderMinutes,
      Value<String> subtasks,
      Value<String> completions,
      Value<int> rowid,
    });
typedef $$LocalItemsTableUpdateCompanionBuilder =
    LocalItemsCompanion Function({
      Value<String> id,
      Value<ItemKind> kind,
      Value<String> title,
      Value<ItemSource> source,
      Value<String?> sourceRecordId,
      Value<TimePrecision> precision,
      Value<String?> civilDate,
      Value<int?> startsAtUtcMs,
      Value<int?> endsAtUtcMs,
      Value<DataCompleteness> completeness,
      Value<int> updatedAtUtcMs,
      Value<int> revision,
      Value<int?> deletedAtUtcMs,
      Value<int?> createdAtUtcMs,
      Value<String?> endCivilDate,
      Value<bool> allDay,
      Value<String?> location,
      Value<String?> notes,
      Value<int?> color,
      Value<String?> courseId,
      Value<RepeatFrequency?> repeat,
      Value<String?> repeatAnchorDate,
      Value<String?> repeatUntil,
      Value<int?> repeatStartMinute,
      Value<int?> repeatEndMinute,
      Value<int?> repeatEndDayOffset,
      Value<int?> reminderMinutes,
      Value<String> subtasks,
      Value<String> completions,
      Value<int> rowid,
    });

class $$LocalItemsTableFilterComposer
    extends Composer<_$StudyFlowDatabase, $LocalItemsTable> {
  $$LocalItemsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnWithTypeConverterFilters<ItemKind, ItemKind, String> get kind =>
      $composableBuilder(
        column: $table.kind,
        builder: (column) => ColumnWithTypeConverterFilters(column),
      );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnWithTypeConverterFilters<ItemSource, ItemSource, String> get source =>
      $composableBuilder(
        column: $table.source,
        builder: (column) => ColumnWithTypeConverterFilters(column),
      );

  ColumnFilters<String> get sourceRecordId => $composableBuilder(
    column: $table.sourceRecordId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnWithTypeConverterFilters<TimePrecision, TimePrecision, String>
  get precision => $composableBuilder(
    column: $table.precision,
    builder: (column) => ColumnWithTypeConverterFilters(column),
  );

  ColumnFilters<String> get civilDate => $composableBuilder(
    column: $table.civilDate,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get startsAtUtcMs => $composableBuilder(
    column: $table.startsAtUtcMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get endsAtUtcMs => $composableBuilder(
    column: $table.endsAtUtcMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnWithTypeConverterFilters<DataCompleteness, DataCompleteness, String>
  get completeness => $composableBuilder(
    column: $table.completeness,
    builder: (column) => ColumnWithTypeConverterFilters(column),
  );

  ColumnFilters<int> get updatedAtUtcMs => $composableBuilder(
    column: $table.updatedAtUtcMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get deletedAtUtcMs => $composableBuilder(
    column: $table.deletedAtUtcMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get createdAtUtcMs => $composableBuilder(
    column: $table.createdAtUtcMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get endCivilDate => $composableBuilder(
    column: $table.endCivilDate,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get allDay => $composableBuilder(
    column: $table.allDay,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get location => $composableBuilder(
    column: $table.location,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get notes => $composableBuilder(
    column: $table.notes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get color => $composableBuilder(
    column: $table.color,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get courseId => $composableBuilder(
    column: $table.courseId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnWithTypeConverterFilters<RepeatFrequency?, RepeatFrequency, String>
  get repeat => $composableBuilder(
    column: $table.repeat,
    builder: (column) => ColumnWithTypeConverterFilters(column),
  );

  ColumnFilters<String> get repeatAnchorDate => $composableBuilder(
    column: $table.repeatAnchorDate,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get repeatUntil => $composableBuilder(
    column: $table.repeatUntil,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get repeatStartMinute => $composableBuilder(
    column: $table.repeatStartMinute,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get repeatEndMinute => $composableBuilder(
    column: $table.repeatEndMinute,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get repeatEndDayOffset => $composableBuilder(
    column: $table.repeatEndDayOffset,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get reminderMinutes => $composableBuilder(
    column: $table.reminderMinutes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get subtasks => $composableBuilder(
    column: $table.subtasks,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get completions => $composableBuilder(
    column: $table.completions,
    builder: (column) => ColumnFilters(column),
  );
}

class $$LocalItemsTableOrderingComposer
    extends Composer<_$StudyFlowDatabase, $LocalItemsTable> {
  $$LocalItemsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sourceRecordId => $composableBuilder(
    column: $table.sourceRecordId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get precision => $composableBuilder(
    column: $table.precision,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get civilDate => $composableBuilder(
    column: $table.civilDate,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get startsAtUtcMs => $composableBuilder(
    column: $table.startsAtUtcMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get endsAtUtcMs => $composableBuilder(
    column: $table.endsAtUtcMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get completeness => $composableBuilder(
    column: $table.completeness,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAtUtcMs => $composableBuilder(
    column: $table.updatedAtUtcMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get deletedAtUtcMs => $composableBuilder(
    column: $table.deletedAtUtcMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get createdAtUtcMs => $composableBuilder(
    column: $table.createdAtUtcMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get endCivilDate => $composableBuilder(
    column: $table.endCivilDate,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get allDay => $composableBuilder(
    column: $table.allDay,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get location => $composableBuilder(
    column: $table.location,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get notes => $composableBuilder(
    column: $table.notes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get color => $composableBuilder(
    column: $table.color,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get courseId => $composableBuilder(
    column: $table.courseId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get repeat => $composableBuilder(
    column: $table.repeat,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get repeatAnchorDate => $composableBuilder(
    column: $table.repeatAnchorDate,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get repeatUntil => $composableBuilder(
    column: $table.repeatUntil,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get repeatStartMinute => $composableBuilder(
    column: $table.repeatStartMinute,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get repeatEndMinute => $composableBuilder(
    column: $table.repeatEndMinute,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get repeatEndDayOffset => $composableBuilder(
    column: $table.repeatEndDayOffset,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get reminderMinutes => $composableBuilder(
    column: $table.reminderMinutes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get subtasks => $composableBuilder(
    column: $table.subtasks,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get completions => $composableBuilder(
    column: $table.completions,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$LocalItemsTableAnnotationComposer
    extends Composer<_$StudyFlowDatabase, $LocalItemsTable> {
  $$LocalItemsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumnWithTypeConverter<ItemKind, String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumnWithTypeConverter<ItemSource, String> get source =>
      $composableBuilder(column: $table.source, builder: (column) => column);

  GeneratedColumn<String> get sourceRecordId => $composableBuilder(
    column: $table.sourceRecordId,
    builder: (column) => column,
  );

  GeneratedColumnWithTypeConverter<TimePrecision, String> get precision =>
      $composableBuilder(column: $table.precision, builder: (column) => column);

  GeneratedColumn<String> get civilDate =>
      $composableBuilder(column: $table.civilDate, builder: (column) => column);

  GeneratedColumn<int> get startsAtUtcMs => $composableBuilder(
    column: $table.startsAtUtcMs,
    builder: (column) => column,
  );

  GeneratedColumn<int> get endsAtUtcMs => $composableBuilder(
    column: $table.endsAtUtcMs,
    builder: (column) => column,
  );

  GeneratedColumnWithTypeConverter<DataCompleteness, String> get completeness =>
      $composableBuilder(
        column: $table.completeness,
        builder: (column) => column,
      );

  GeneratedColumn<int> get updatedAtUtcMs => $composableBuilder(
    column: $table.updatedAtUtcMs,
    builder: (column) => column,
  );

  GeneratedColumn<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => column);

  GeneratedColumn<int> get deletedAtUtcMs => $composableBuilder(
    column: $table.deletedAtUtcMs,
    builder: (column) => column,
  );

  GeneratedColumn<int> get createdAtUtcMs => $composableBuilder(
    column: $table.createdAtUtcMs,
    builder: (column) => column,
  );

  GeneratedColumn<String> get endCivilDate => $composableBuilder(
    column: $table.endCivilDate,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get allDay =>
      $composableBuilder(column: $table.allDay, builder: (column) => column);

  GeneratedColumn<String> get location =>
      $composableBuilder(column: $table.location, builder: (column) => column);

  GeneratedColumn<String> get notes =>
      $composableBuilder(column: $table.notes, builder: (column) => column);

  GeneratedColumn<int> get color =>
      $composableBuilder(column: $table.color, builder: (column) => column);

  GeneratedColumn<String> get courseId =>
      $composableBuilder(column: $table.courseId, builder: (column) => column);

  GeneratedColumnWithTypeConverter<RepeatFrequency?, String> get repeat =>
      $composableBuilder(column: $table.repeat, builder: (column) => column);

  GeneratedColumn<String> get repeatAnchorDate => $composableBuilder(
    column: $table.repeatAnchorDate,
    builder: (column) => column,
  );

  GeneratedColumn<String> get repeatUntil => $composableBuilder(
    column: $table.repeatUntil,
    builder: (column) => column,
  );

  GeneratedColumn<int> get repeatStartMinute => $composableBuilder(
    column: $table.repeatStartMinute,
    builder: (column) => column,
  );

  GeneratedColumn<int> get repeatEndMinute => $composableBuilder(
    column: $table.repeatEndMinute,
    builder: (column) => column,
  );

  GeneratedColumn<int> get repeatEndDayOffset => $composableBuilder(
    column: $table.repeatEndDayOffset,
    builder: (column) => column,
  );

  GeneratedColumn<int> get reminderMinutes => $composableBuilder(
    column: $table.reminderMinutes,
    builder: (column) => column,
  );

  GeneratedColumn<String> get subtasks =>
      $composableBuilder(column: $table.subtasks, builder: (column) => column);

  GeneratedColumn<String> get completions => $composableBuilder(
    column: $table.completions,
    builder: (column) => column,
  );
}

class $$LocalItemsTableTableManager
    extends
        RootTableManager<
          _$StudyFlowDatabase,
          $LocalItemsTable,
          ItemRow,
          $$LocalItemsTableFilterComposer,
          $$LocalItemsTableOrderingComposer,
          $$LocalItemsTableAnnotationComposer,
          $$LocalItemsTableCreateCompanionBuilder,
          $$LocalItemsTableUpdateCompanionBuilder,
          (
            ItemRow,
            BaseReferences<_$StudyFlowDatabase, $LocalItemsTable, ItemRow>,
          ),
          ItemRow,
          PrefetchHooks Function()
        > {
  $$LocalItemsTableTableManager(_$StudyFlowDatabase db, $LocalItemsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$LocalItemsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$LocalItemsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$LocalItemsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<ItemKind> kind = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<ItemSource> source = const Value.absent(),
                Value<String?> sourceRecordId = const Value.absent(),
                Value<TimePrecision> precision = const Value.absent(),
                Value<String?> civilDate = const Value.absent(),
                Value<int?> startsAtUtcMs = const Value.absent(),
                Value<int?> endsAtUtcMs = const Value.absent(),
                Value<DataCompleteness> completeness = const Value.absent(),
                Value<int> updatedAtUtcMs = const Value.absent(),
                Value<int> revision = const Value.absent(),
                Value<int?> deletedAtUtcMs = const Value.absent(),
                Value<int?> createdAtUtcMs = const Value.absent(),
                Value<String?> endCivilDate = const Value.absent(),
                Value<bool> allDay = const Value.absent(),
                Value<String?> location = const Value.absent(),
                Value<String?> notes = const Value.absent(),
                Value<int?> color = const Value.absent(),
                Value<String?> courseId = const Value.absent(),
                Value<RepeatFrequency?> repeat = const Value.absent(),
                Value<String?> repeatAnchorDate = const Value.absent(),
                Value<String?> repeatUntil = const Value.absent(),
                Value<int?> repeatStartMinute = const Value.absent(),
                Value<int?> repeatEndMinute = const Value.absent(),
                Value<int?> repeatEndDayOffset = const Value.absent(),
                Value<int?> reminderMinutes = const Value.absent(),
                Value<String> subtasks = const Value.absent(),
                Value<String> completions = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LocalItemsCompanion(
                id: id,
                kind: kind,
                title: title,
                source: source,
                sourceRecordId: sourceRecordId,
                precision: precision,
                civilDate: civilDate,
                startsAtUtcMs: startsAtUtcMs,
                endsAtUtcMs: endsAtUtcMs,
                completeness: completeness,
                updatedAtUtcMs: updatedAtUtcMs,
                revision: revision,
                deletedAtUtcMs: deletedAtUtcMs,
                createdAtUtcMs: createdAtUtcMs,
                endCivilDate: endCivilDate,
                allDay: allDay,
                location: location,
                notes: notes,
                color: color,
                courseId: courseId,
                repeat: repeat,
                repeatAnchorDate: repeatAnchorDate,
                repeatUntil: repeatUntil,
                repeatStartMinute: repeatStartMinute,
                repeatEndMinute: repeatEndMinute,
                repeatEndDayOffset: repeatEndDayOffset,
                reminderMinutes: reminderMinutes,
                subtasks: subtasks,
                completions: completions,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required ItemKind kind,
                required String title,
                required ItemSource source,
                Value<String?> sourceRecordId = const Value.absent(),
                required TimePrecision precision,
                Value<String?> civilDate = const Value.absent(),
                Value<int?> startsAtUtcMs = const Value.absent(),
                Value<int?> endsAtUtcMs = const Value.absent(),
                required DataCompleteness completeness,
                required int updatedAtUtcMs,
                Value<int> revision = const Value.absent(),
                Value<int?> deletedAtUtcMs = const Value.absent(),
                Value<int?> createdAtUtcMs = const Value.absent(),
                Value<String?> endCivilDate = const Value.absent(),
                Value<bool> allDay = const Value.absent(),
                Value<String?> location = const Value.absent(),
                Value<String?> notes = const Value.absent(),
                Value<int?> color = const Value.absent(),
                Value<String?> courseId = const Value.absent(),
                Value<RepeatFrequency?> repeat = const Value.absent(),
                Value<String?> repeatAnchorDate = const Value.absent(),
                Value<String?> repeatUntil = const Value.absent(),
                Value<int?> repeatStartMinute = const Value.absent(),
                Value<int?> repeatEndMinute = const Value.absent(),
                Value<int?> repeatEndDayOffset = const Value.absent(),
                Value<int?> reminderMinutes = const Value.absent(),
                Value<String> subtasks = const Value.absent(),
                Value<String> completions = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LocalItemsCompanion.insert(
                id: id,
                kind: kind,
                title: title,
                source: source,
                sourceRecordId: sourceRecordId,
                precision: precision,
                civilDate: civilDate,
                startsAtUtcMs: startsAtUtcMs,
                endsAtUtcMs: endsAtUtcMs,
                completeness: completeness,
                updatedAtUtcMs: updatedAtUtcMs,
                revision: revision,
                deletedAtUtcMs: deletedAtUtcMs,
                createdAtUtcMs: createdAtUtcMs,
                endCivilDate: endCivilDate,
                allDay: allDay,
                location: location,
                notes: notes,
                color: color,
                courseId: courseId,
                repeat: repeat,
                repeatAnchorDate: repeatAnchorDate,
                repeatUntil: repeatUntil,
                repeatStartMinute: repeatStartMinute,
                repeatEndMinute: repeatEndMinute,
                repeatEndDayOffset: repeatEndDayOffset,
                reminderMinutes: reminderMinutes,
                subtasks: subtasks,
                completions: completions,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$LocalItemsTableProcessedTableManager =
    ProcessedTableManager<
      _$StudyFlowDatabase,
      $LocalItemsTable,
      ItemRow,
      $$LocalItemsTableFilterComposer,
      $$LocalItemsTableOrderingComposer,
      $$LocalItemsTableAnnotationComposer,
      $$LocalItemsTableCreateCompanionBuilder,
      $$LocalItemsTableUpdateCompanionBuilder,
      (ItemRow, BaseReferences<_$StudyFlowDatabase, $LocalItemsTable, ItemRow>),
      ItemRow,
      PrefetchHooks Function()
    >;
typedef $$AppearanceSettingsTableCreateCompanionBuilder =
    AppearanceSettingsCompanion Function({
      Value<int> id,
      required String mode,
      required bool glass,
      required bool motion,
      Value<int?> accent,
    });
typedef $$AppearanceSettingsTableUpdateCompanionBuilder =
    AppearanceSettingsCompanion Function({
      Value<int> id,
      Value<String> mode,
      Value<bool> glass,
      Value<bool> motion,
      Value<int?> accent,
    });

class $$AppearanceSettingsTableFilterComposer
    extends Composer<_$StudyFlowDatabase, $AppearanceSettingsTable> {
  $$AppearanceSettingsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get mode => $composableBuilder(
    column: $table.mode,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get glass => $composableBuilder(
    column: $table.glass,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get motion => $composableBuilder(
    column: $table.motion,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get accent => $composableBuilder(
    column: $table.accent,
    builder: (column) => ColumnFilters(column),
  );
}

class $$AppearanceSettingsTableOrderingComposer
    extends Composer<_$StudyFlowDatabase, $AppearanceSettingsTable> {
  $$AppearanceSettingsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get mode => $composableBuilder(
    column: $table.mode,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get glass => $composableBuilder(
    column: $table.glass,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get motion => $composableBuilder(
    column: $table.motion,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get accent => $composableBuilder(
    column: $table.accent,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$AppearanceSettingsTableAnnotationComposer
    extends Composer<_$StudyFlowDatabase, $AppearanceSettingsTable> {
  $$AppearanceSettingsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get mode =>
      $composableBuilder(column: $table.mode, builder: (column) => column);

  GeneratedColumn<bool> get glass =>
      $composableBuilder(column: $table.glass, builder: (column) => column);

  GeneratedColumn<bool> get motion =>
      $composableBuilder(column: $table.motion, builder: (column) => column);

  GeneratedColumn<int> get accent =>
      $composableBuilder(column: $table.accent, builder: (column) => column);
}

class $$AppearanceSettingsTableTableManager
    extends
        RootTableManager<
          _$StudyFlowDatabase,
          $AppearanceSettingsTable,
          AppearanceRow,
          $$AppearanceSettingsTableFilterComposer,
          $$AppearanceSettingsTableOrderingComposer,
          $$AppearanceSettingsTableAnnotationComposer,
          $$AppearanceSettingsTableCreateCompanionBuilder,
          $$AppearanceSettingsTableUpdateCompanionBuilder,
          (
            AppearanceRow,
            BaseReferences<
              _$StudyFlowDatabase,
              $AppearanceSettingsTable,
              AppearanceRow
            >,
          ),
          AppearanceRow,
          PrefetchHooks Function()
        > {
  $$AppearanceSettingsTableTableManager(
    _$StudyFlowDatabase db,
    $AppearanceSettingsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$AppearanceSettingsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$AppearanceSettingsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$AppearanceSettingsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> mode = const Value.absent(),
                Value<bool> glass = const Value.absent(),
                Value<bool> motion = const Value.absent(),
                Value<int?> accent = const Value.absent(),
              }) => AppearanceSettingsCompanion(
                id: id,
                mode: mode,
                glass: glass,
                motion: motion,
                accent: accent,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String mode,
                required bool glass,
                required bool motion,
                Value<int?> accent = const Value.absent(),
              }) => AppearanceSettingsCompanion.insert(
                id: id,
                mode: mode,
                glass: glass,
                motion: motion,
                accent: accent,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$AppearanceSettingsTableProcessedTableManager =
    ProcessedTableManager<
      _$StudyFlowDatabase,
      $AppearanceSettingsTable,
      AppearanceRow,
      $$AppearanceSettingsTableFilterComposer,
      $$AppearanceSettingsTableOrderingComposer,
      $$AppearanceSettingsTableAnnotationComposer,
      $$AppearanceSettingsTableCreateCompanionBuilder,
      $$AppearanceSettingsTableUpdateCompanionBuilder,
      (
        AppearanceRow,
        BaseReferences<
          _$StudyFlowDatabase,
          $AppearanceSettingsTable,
          AppearanceRow
        >,
      ),
      AppearanceRow,
      PrefetchHooks Function()
    >;
typedef $$AcademicRecordsTableCreateCompanionBuilder =
    AcademicRecordsCompanion Function({
      required String id,
      Value<String?> termId,
      Value<String?> parentId,
      required AcademicKind kind,
      required ItemSource source,
      Value<String?> sourceId,
      required String payload,
      required int createdAt,
      required int updatedAt,
      required int revision,
      Value<int?> deletedAt,
      Value<int> rowid,
    });
typedef $$AcademicRecordsTableUpdateCompanionBuilder =
    AcademicRecordsCompanion Function({
      Value<String> id,
      Value<String?> termId,
      Value<String?> parentId,
      Value<AcademicKind> kind,
      Value<ItemSource> source,
      Value<String?> sourceId,
      Value<String> payload,
      Value<int> createdAt,
      Value<int> updatedAt,
      Value<int> revision,
      Value<int?> deletedAt,
      Value<int> rowid,
    });

class $$AcademicRecordsTableFilterComposer
    extends Composer<_$StudyFlowDatabase, $AcademicRecordsTable> {
  $$AcademicRecordsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get termId => $composableBuilder(
    column: $table.termId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get parentId => $composableBuilder(
    column: $table.parentId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnWithTypeConverterFilters<AcademicKind, AcademicKind, String> get kind =>
      $composableBuilder(
        column: $table.kind,
        builder: (column) => ColumnWithTypeConverterFilters(column),
      );

  ColumnWithTypeConverterFilters<ItemSource, ItemSource, String> get source =>
      $composableBuilder(
        column: $table.source,
        builder: (column) => ColumnWithTypeConverterFilters(column),
      );

  ColumnFilters<String> get sourceId => $composableBuilder(
    column: $table.sourceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get deletedAt => $composableBuilder(
    column: $table.deletedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$AcademicRecordsTableOrderingComposer
    extends Composer<_$StudyFlowDatabase, $AcademicRecordsTable> {
  $$AcademicRecordsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get termId => $composableBuilder(
    column: $table.termId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get parentId => $composableBuilder(
    column: $table.parentId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sourceId => $composableBuilder(
    column: $table.sourceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get deletedAt => $composableBuilder(
    column: $table.deletedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$AcademicRecordsTableAnnotationComposer
    extends Composer<_$StudyFlowDatabase, $AcademicRecordsTable> {
  $$AcademicRecordsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get termId =>
      $composableBuilder(column: $table.termId, builder: (column) => column);

  GeneratedColumn<String> get parentId =>
      $composableBuilder(column: $table.parentId, builder: (column) => column);

  GeneratedColumnWithTypeConverter<AcademicKind, String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumnWithTypeConverter<ItemSource, String> get source =>
      $composableBuilder(column: $table.source, builder: (column) => column);

  GeneratedColumn<String> get sourceId =>
      $composableBuilder(column: $table.sourceId, builder: (column) => column);

  GeneratedColumn<String> get payload =>
      $composableBuilder(column: $table.payload, builder: (column) => column);

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => column);

  GeneratedColumn<int> get deletedAt =>
      $composableBuilder(column: $table.deletedAt, builder: (column) => column);
}

class $$AcademicRecordsTableTableManager
    extends
        RootTableManager<
          _$StudyFlowDatabase,
          $AcademicRecordsTable,
          AcademicRow,
          $$AcademicRecordsTableFilterComposer,
          $$AcademicRecordsTableOrderingComposer,
          $$AcademicRecordsTableAnnotationComposer,
          $$AcademicRecordsTableCreateCompanionBuilder,
          $$AcademicRecordsTableUpdateCompanionBuilder,
          (
            AcademicRow,
            BaseReferences<
              _$StudyFlowDatabase,
              $AcademicRecordsTable,
              AcademicRow
            >,
          ),
          AcademicRow,
          PrefetchHooks Function()
        > {
  $$AcademicRecordsTableTableManager(
    _$StudyFlowDatabase db,
    $AcademicRecordsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$AcademicRecordsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$AcademicRecordsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$AcademicRecordsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String?> termId = const Value.absent(),
                Value<String?> parentId = const Value.absent(),
                Value<AcademicKind> kind = const Value.absent(),
                Value<ItemSource> source = const Value.absent(),
                Value<String?> sourceId = const Value.absent(),
                Value<String> payload = const Value.absent(),
                Value<int> createdAt = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<int> revision = const Value.absent(),
                Value<int?> deletedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AcademicRecordsCompanion(
                id: id,
                termId: termId,
                parentId: parentId,
                kind: kind,
                source: source,
                sourceId: sourceId,
                payload: payload,
                createdAt: createdAt,
                updatedAt: updatedAt,
                revision: revision,
                deletedAt: deletedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                Value<String?> termId = const Value.absent(),
                Value<String?> parentId = const Value.absent(),
                required AcademicKind kind,
                required ItemSource source,
                Value<String?> sourceId = const Value.absent(),
                required String payload,
                required int createdAt,
                required int updatedAt,
                required int revision,
                Value<int?> deletedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AcademicRecordsCompanion.insert(
                id: id,
                termId: termId,
                parentId: parentId,
                kind: kind,
                source: source,
                sourceId: sourceId,
                payload: payload,
                createdAt: createdAt,
                updatedAt: updatedAt,
                revision: revision,
                deletedAt: deletedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$AcademicRecordsTableProcessedTableManager =
    ProcessedTableManager<
      _$StudyFlowDatabase,
      $AcademicRecordsTable,
      AcademicRow,
      $$AcademicRecordsTableFilterComposer,
      $$AcademicRecordsTableOrderingComposer,
      $$AcademicRecordsTableAnnotationComposer,
      $$AcademicRecordsTableCreateCompanionBuilder,
      $$AcademicRecordsTableUpdateCompanionBuilder,
      (
        AcademicRow,
        BaseReferences<_$StudyFlowDatabase, $AcademicRecordsTable, AcademicRow>,
      ),
      AcademicRow,
      PrefetchHooks Function()
    >;
typedef $$BusinessNoticesTableCreateCompanionBuilder =
    BusinessNoticesCompanion Function({
      required String id,
      required String kind,
      required String title,
      required int observedAt,
      Value<String?> day,
      Value<String?> item,
      Value<bool> read,
      Value<int> rowid,
    });
typedef $$BusinessNoticesTableUpdateCompanionBuilder =
    BusinessNoticesCompanion Function({
      Value<String> id,
      Value<String> kind,
      Value<String> title,
      Value<int> observedAt,
      Value<String?> day,
      Value<String?> item,
      Value<bool> read,
      Value<int> rowid,
    });

class $$BusinessNoticesTableFilterComposer
    extends Composer<_$StudyFlowDatabase, $BusinessNoticesTable> {
  $$BusinessNoticesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get observedAt => $composableBuilder(
    column: $table.observedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get day => $composableBuilder(
    column: $table.day,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get item => $composableBuilder(
    column: $table.item,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get read => $composableBuilder(
    column: $table.read,
    builder: (column) => ColumnFilters(column),
  );
}

class $$BusinessNoticesTableOrderingComposer
    extends Composer<_$StudyFlowDatabase, $BusinessNoticesTable> {
  $$BusinessNoticesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get observedAt => $composableBuilder(
    column: $table.observedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get day => $composableBuilder(
    column: $table.day,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get item => $composableBuilder(
    column: $table.item,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get read => $composableBuilder(
    column: $table.read,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$BusinessNoticesTableAnnotationComposer
    extends Composer<_$StudyFlowDatabase, $BusinessNoticesTable> {
  $$BusinessNoticesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<int> get observedAt => $composableBuilder(
    column: $table.observedAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get day =>
      $composableBuilder(column: $table.day, builder: (column) => column);

  GeneratedColumn<String> get item =>
      $composableBuilder(column: $table.item, builder: (column) => column);

  GeneratedColumn<bool> get read =>
      $composableBuilder(column: $table.read, builder: (column) => column);
}

class $$BusinessNoticesTableTableManager
    extends
        RootTableManager<
          _$StudyFlowDatabase,
          $BusinessNoticesTable,
          NoticeRow,
          $$BusinessNoticesTableFilterComposer,
          $$BusinessNoticesTableOrderingComposer,
          $$BusinessNoticesTableAnnotationComposer,
          $$BusinessNoticesTableCreateCompanionBuilder,
          $$BusinessNoticesTableUpdateCompanionBuilder,
          (
            NoticeRow,
            BaseReferences<
              _$StudyFlowDatabase,
              $BusinessNoticesTable,
              NoticeRow
            >,
          ),
          NoticeRow,
          PrefetchHooks Function()
        > {
  $$BusinessNoticesTableTableManager(
    _$StudyFlowDatabase db,
    $BusinessNoticesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$BusinessNoticesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$BusinessNoticesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$BusinessNoticesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> kind = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<int> observedAt = const Value.absent(),
                Value<String?> day = const Value.absent(),
                Value<String?> item = const Value.absent(),
                Value<bool> read = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => BusinessNoticesCompanion(
                id: id,
                kind: kind,
                title: title,
                observedAt: observedAt,
                day: day,
                item: item,
                read: read,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String kind,
                required String title,
                required int observedAt,
                Value<String?> day = const Value.absent(),
                Value<String?> item = const Value.absent(),
                Value<bool> read = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => BusinessNoticesCompanion.insert(
                id: id,
                kind: kind,
                title: title,
                observedAt: observedAt,
                day: day,
                item: item,
                read: read,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$BusinessNoticesTableProcessedTableManager =
    ProcessedTableManager<
      _$StudyFlowDatabase,
      $BusinessNoticesTable,
      NoticeRow,
      $$BusinessNoticesTableFilterComposer,
      $$BusinessNoticesTableOrderingComposer,
      $$BusinessNoticesTableAnnotationComposer,
      $$BusinessNoticesTableCreateCompanionBuilder,
      $$BusinessNoticesTableUpdateCompanionBuilder,
      (
        NoticeRow,
        BaseReferences<_$StudyFlowDatabase, $BusinessNoticesTable, NoticeRow>,
      ),
      NoticeRow,
      PrefetchHooks Function()
    >;

class $StudyFlowDatabaseManager {
  final _$StudyFlowDatabase _db;
  $StudyFlowDatabaseManager(this._db);
  $$LocalItemsTableTableManager get localItems =>
      $$LocalItemsTableTableManager(_db, _db.localItems);
  $$AppearanceSettingsTableTableManager get appearanceSettings =>
      $$AppearanceSettingsTableTableManager(_db, _db.appearanceSettings);
  $$AcademicRecordsTableTableManager get academicRecords =>
      $$AcademicRecordsTableTableManager(_db, _db.academicRecords);
  $$BusinessNoticesTableTableManager get businessNotices =>
      $$BusinessNoticesTableTableManager(_db, _db.businessNotices);
}
