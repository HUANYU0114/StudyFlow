/// 成绩。
///
/// **独立中间 DTO**：StudyFlow 现有模型完全没有成绩载体（`AcademicKind` 里
/// 没有 grade），所以这里不硬套课表模型，而是定义一套只读、可导出的中间结构，
/// 由接入方决定落库方式（新增 kind / 独立表 / 干脆不落库）。
///
/// 三条不可违反的约束：
/// 1. `published == false` 的记录**保留**并打标记，不静默丢弃；
/// 2. 学分/绩点/成绩缺什么就是 null，不做 0 兜底、不互相推断；
/// 3. 等级制成绩（`优秀`）**绝不**折算成分数，官方 GPA 只取校方给的数。
library;

import '../core/text.dart';

const unclassifiedGradeTerm = 'unclassified';

/// 成绩构成的一项（如「平时 30% 90」）。
class GradeComponent {
  const GradeComponent({
    required this.label,
    required this.rawValue,
    this.weightPercent,
    this.numeric,
  });

  /// 构成项名称，如 `平时`、`期末`、`实验`。
  final String label;

  /// 权重百分比（0-100），解析不出则为 null。
  final double? weightPercent;

  /// 原始取值文本。
  final String rawValue;

  /// 若取值是纯数字则为该数字，否则 null（等级制不折算）。
  final double? numeric;

  Map<String, Object?> toJson() => <String, Object?>{
    'label': label,
    if (weightPercent != null) 'weightPercent': weightPercent,
    'rawValue': rawValue,
    if (numeric != null) 'numeric': numeric,
  };
}

/// 一条成绩记录。
class ParsedGrade {
  ParsedGrade({
    required this.termId,
    required this.name,
    required this.sourceId,
    this.courseId,
    this.courseCode,
    this.credits,
    this.creditsRaw,
    this.gpa,
    this.gpaRaw,
    this.scoreText,
    this.scoreNumeric,
    this.gradeLabel,
    this.adopted = true,
    this.detailHtml,
    this.detailText,
    this.components = const <GradeComponent>[],
    this.raw = const <String, Object?>{},
  });

  final String termId;

  /// 稳定标识，见 `identity/stable_id.dart`。
  final String sourceId;

  final String name;

  /// 教务内部课程 ID（教学班排名等接口的关联键）。
  final String? courseId;

  /// 课程代码。**成绩接口通常不返回它**，缺失时留 null，不要拿课程名冒充。
  final String? courseCode;

  /// 学分。缺失为 null。
  final double? credits;

  /// 学分的原始文本，便于发现「3.0 学分」这类带单位的写法。
  final String? creditsRaw;

  /// 单科绩点。等级制课程常为 null。
  final double? gpa;

  final String? gpaRaw;

  /// 成绩原文（`87` / `优秀` / `Pass`）。
  final String? scoreText;

  /// 成绩是纯数字时的数值，否则 null。
  final double? scoreNumeric;

  /// 非数字成绩的等级文本。
  final String? gradeLabel;

  /// 教务 `published`（是否采用）。false 表示这条不计入统计，但**记录仍然保留**。
  final bool adopted;

  /// 成绩构成原始 HTML 片段。
  final String? detailHtml;

  /// 成绩构成的纯文本（去标签、实体解码、保留行结构）。
  final String? detailText;

  final List<GradeComponent> components;

  /// 原始条目字典，原样保留。
  final Map<String, Object?> raw;

  /// 缺学分、缺分数、未采用——只要命中就不能进加权统计。
  bool get isWeightable =>
      adopted && credits != null && credits! > 0 && scoreNumeric != null;

  /// 内容指纹：用于判断「官方改过分」。
  String get contentHash => shortHash(
    <String>[
      termId,
      name,
      credits == null ? 'null' : formatNumber(credits!),
      scoreText ?? '',
      gpa == null ? 'null' : formatNumber(gpa!),
      adopted ? '1' : '0',
      detailText ?? '',
    ].join('|'),
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'sourceId': sourceId,
    'termId': termId,
    'name': name,
    if (courseId != null) 'courseId': courseId,
    if (courseCode != null) 'courseCode': courseCode,
    if (credits != null) 'credits': credits,
    if (creditsRaw != null && credits == null) 'creditsRaw': creditsRaw,
    if (gpa != null) 'gpa': gpa,
    if (gpaRaw != null && gpa == null) 'gpaRaw': gpaRaw,
    if (scoreText != null) 'scoreText': scoreText,
    if (scoreNumeric != null) 'scoreNumeric': scoreNumeric,
    if (gradeLabel != null) 'gradeLabel': gradeLabel,
    'adopted': adopted,
    if (detailText != null) 'detailText': detailText,
    if (components.isNotEmpty)
      'components': <Object?>[for (final c in components) c.toJson()],
    'isWeightable': isWeightable,
    'contentHash': contentHash,
  };
}

/// 校方 GPA。
class OfficialGpa {
  const OfficialGpa({
    required this.value,
    required this.raw,
    required this.sourcePath,
    this.trusted = true,
  });

  final double? value;

  /// 原始值（可能是字符串、可能是别的包装）。
  final Object? raw;

  /// 在响应里的位置，如 `data.stdGpaRankDto.gpa`，便于对账。
  final String sourcePath;

  /// 是否通过范围校验（0-5）。false 表示取到了数但不敢相信，调用方应提示。
  final bool trusted;

  Map<String, Object?> toJson() => <String, Object?>{
    if (value != null) 'value': value,
    'raw': raw is num || raw is String ? raw : raw?.toString(),
    'sourcePath': sourcePath,
    'trusted': trusted,
  };
}

/// 本地加权统计（**与校方 GPA 是两个口径，必须分开显示**）。
class WeightedSummary {
  const WeightedSummary({
    required this.score,
    required this.usedCredits,
    required this.knownCredits,
    required this.usedCount,
    required this.totalCount,
    required this.excludedUnpublished,
    required this.excludedNoScore,
    required this.excludedNoCredits,
  });

  /// 按学分加权的平均分；无可用记录时为 null。
  final double? score;

  final double usedCredits;

  /// 已采用且有分数的记录学分合计（分母口径）。
  final double knownCredits;

  final int usedCount;
  final int totalCount;

  final int excludedUnpublished;
  final int excludedNoScore;
  final int excludedNoCredits;

  /// 加权覆盖的学分比例（0-1），用于提示「统计不完整」。
  double get coverage =>
      knownCredits <= 0 ? 0 : (usedCredits / knownCredits).clamp(0, 1);

  Map<String, Object?> toJson() => <String, Object?>{
    if (score != null) 'score': double.parse(score!.toStringAsFixed(2)),
    'usedCredits': usedCredits,
    'knownCredits': knownCredits,
    'usedCount': usedCount,
    'totalCount': totalCount,
    'coverage': double.parse(coverage.toStringAsFixed(3)),
    'excluded': <String, Object?>{
      'unpublished': excludedUnpublished,
      'noScore': excludedNoScore,
      'noCredits': excludedNoCredits,
    },
  };
}

/// 重组/重修的候选组。
///
/// 只做「展示时选哪条计入」的标记，**不删除任何记录**。
class RetakeGroup {
  const RetakeGroup({
    required this.key,
    required this.grades,
    required this.countedSourceId,
    required this.reason,
  });

  final String key;
  final List<ParsedGrade> grades;

  /// 建议计入的那条的 `sourceId`。
  final String countedSourceId;

  /// 选择理由（写给人看，也写进报告）。
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
    'key': key,
    'countedSourceId': countedSourceId,
    'reason': reason,
    'sourceIds': <Object?>[for (final g in grades) g.sourceId],
  };
}

/// 单个学期的成绩单。
class GradeSheet {
  GradeSheet({required this.termId, required List<ParsedGrade> grades})
    : grades = List<ParsedGrade>.unmodifiable(grades);

  final String termId;
  final List<ParsedGrade> grades;

  WeightedSummary get weighted => summariseWeighted(grades);

  /// 同课程代码（或同名）出现多条时的分组，用于重修展示。
  List<RetakeGroup> get retakes => groupRetakes(grades);

  Map<String, Object?> toJson() => <String, Object?>{
    'termId': termId,
    'gradeCount': grades.length,
    'weighted': weighted.toJson(),
    'retakes': <Object?>[for (final group in retakes) group.toJson()],
    'grades': <Object?>[for (final grade in grades) grade.toJson()],
  };
}

/// 一次成绩采集的结果（可能跨多个学期）。
class GradeBatch {
  GradeBatch({required List<GradeSheet> sheets, this.officialGpa})
    : sheets = List<GradeSheet>.unmodifiable(sheets);

  final List<GradeSheet> sheets;

  /// 校方总 GPA（单独接口 `getMyGpa` 提供，是学生级而非学期级）。
  final OfficialGpa? officialGpa;

  Iterable<ParsedGrade> get allGrades => sheets.expand((sheet) => sheet.grades);

  Map<String, Object?> toJson() => <String, Object?>{
    'termCount': sheets.length,
    'gradeCount': allGrades.length,
    if (officialGpa != null) 'officialGpa': officialGpa!.toJson(),
    'sheets': <Object?>[for (final sheet in sheets) sheet.toJson()],
  };
}

/// 按学分加权。
///
/// 三条排除规则分别计数，报告里能解释「为什么平均分和你自己算的不一样」。
WeightedSummary summariseWeighted(List<ParsedGrade> grades) {
  var usedCredits = 0.0;
  var knownCredits = 0.0;
  var weightedSum = 0.0;
  var used = 0;
  var noScore = 0;
  var noCredits = 0;
  var unpublished = 0;

  for (final grade in grades) {
    if (!grade.adopted) {
      unpublished++;
      continue;
    }
    if (grade.credits == null || grade.credits! <= 0) {
      noCredits++;
      continue;
    }
    knownCredits += grade.credits!;
    if (grade.scoreNumeric == null) {
      noScore++;
      continue;
    }
    usedCredits += grade.credits!;
    weightedSum += grade.credits! * grade.scoreNumeric!;
    used++;
  }

  return WeightedSummary(
    score: usedCredits > 0 ? weightedSum / usedCredits : null,
    usedCredits: usedCredits,
    knownCredits: knownCredits,
    usedCount: used,
    totalCount: grades.length,
    excludedUnpublished: unpublished,
    excludedNoScore: noScore,
    excludedNoCredits: noCredits,
  );
}

/// 找出同课程多条成绩（重修），并给出「计入哪条」的建议。
///
/// 依据：同一学期内课程代码相同（无代码时课程名归一化后相同）视为同一门课。
/// 建议计入分数最高的一条——这是**展示口径**，不改动原始数据。
List<RetakeGroup> groupRetakes(List<ParsedGrade> grades) {
  final buckets = <String, List<ParsedGrade>>{};
  for (final grade in grades) {
    final key = grade.courseCode != null && grade.courseCode!.isNotEmpty
        ? 'code:${grade.courseCode}'
        : 'name:${identityNorm(grade.name)}';
    buckets.putIfAbsent(key, () => <ParsedGrade>[]).add(grade);
  }

  final groups = <RetakeGroup>[];
  for (final entry in buckets.entries) {
    final bucket = entry.value;
    if (bucket.length < 2) continue;

    var best = bucket.first;
    for (final candidate in bucket.skip(1)) {
      final bestScore = best.scoreNumeric;
      final candidateScore = candidate.scoreNumeric;
      if (candidateScore != null &&
          (bestScore == null || candidateScore > bestScore)) {
        best = candidate;
        continue;
      }
      if (candidateScore == bestScore) {
        final bestGpa = best.gpa ?? -1;
        final candidateGpa = candidate.gpa ?? -1;
        if (candidateGpa > bestGpa) best = candidate;
      }
    }

    groups.add(
      RetakeGroup(
        key: entry.key,
        grades: List<ParsedGrade>.unmodifiable(bucket),
        countedSourceId: best.sourceId,
        reason: best.scoreNumeric != null
            ? '计入分数最高的一条（${best.scoreText ?? best.scoreNumeric}），其余保留备查'
            : '均无数字成绩，计入首条，其余保留备查',
      ),
    );
  }
  return groups;
}
