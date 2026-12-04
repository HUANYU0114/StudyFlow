/// SF-PROTOTYPE-002｜西工大教务数据离线解析原型
///
/// 纯 Dart、零运行时依赖、**不做任何网络请求**。
/// 输入是响应文本（或离线夹具），输出是：
/// 1. 学期与显式教学周（[parseSemesterListFromHtml]、[parseSemesterDetail]）；
/// 2. 课表（[parseScheduleTable]）；
/// 3. 考试（[parseExamArrangement]）；
/// 4. 成绩与 GPA（[parseGradeSheets]、[parseOfficialGpa]）；
/// 5. 导入计划（[planImport]）——完整性判定、稳定标识、去重与「不误删」。
///
/// 典型用法见 `tool/demo.dart`。
library;

export 'src/core/dates.dart';
export 'src/core/diagnostics.dart';
export 'src/core/payload.dart';
export 'src/core/result.dart';
export 'src/core/text.dart';
export 'src/html/html_node.dart';
export 'src/html/html_parser.dart';
export 'src/html/html_query.dart';
export 'src/identity/stable_id.dart';
export 'src/import/apply_plan.dart';
export 'src/import/import_plan.dart';
export 'src/model/course.dart';
export 'src/model/exam.dart';
export 'src/model/grade.dart';
export 'src/model/term.dart';
export 'src/model/weeks.dart';
export 'src/parse/course_catalog.dart';
export 'src/parse/exam_parser.dart';
export 'src/parse/grade_parser.dart';
export 'src/parse/html_text.dart';
export 'src/parse/schedule_parser.dart';
export 'src/parse/semester_parser.dart';
