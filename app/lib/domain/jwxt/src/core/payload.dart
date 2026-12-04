/// 原始响应与状态判定。
///
/// 这一层解决「这份响应到底是什么」——**空响应、认证失败、风控拦截、
/// 结构改版、真的没有数据**，五种情况必须区分开，因为后续动作完全相反：
/// 认证失败要重新登录、空响应要重试、真的空课表要清空旧数据。
library;

/// 一份原始响应。
class RawPayload {
  const RawPayload({
    required this.body,
    this.httpStatus,
    this.contentType,
    this.source = 'unknown',
  });

  /// 响应体原文。
  final String body;

  /// HTTP 状态码；离线夹具通常为 null（视为 200）。
  final int? httpStatus;

  /// `Content-Type`，用于识别「本该是 JSON 却回了 HTML」。
  final String? contentType;

  /// 逻辑来源标识，写进诊断，如 `course-table/print-data`。
  final String source;

  int get length => body.length;

  /// 是否声明为 HTML。
  bool get declaresHtml {
    final type = contentType?.toLowerCase();
    if (type == null) return false;
    return type.contains('text/html') || type.contains('application/xhtml');
  }

  /// 是否声明为 JSON。
  bool get declaresJson {
    final type = contentType?.toLowerCase();
    if (type == null) return false;
    return type.contains('json');
  }

  /// 去掉首尾空白后的响应体。
  String get trimmed => body.trim();

  @override
  String toString() => 'RawPayload($source, ${length}B, http=$httpStatus)';
}

/// 响应状态。
enum SourceStatus {
  /// 结构正常（元素数可能为 0，那是合法的空结果）。
  ok,

  /// 响应体为空 / 是 `null`。**不等于空结果**，不能据此清空旧数据。
  emptyResponse,

  /// 未登录、会话失效，或被风控拦截（HTTP 412）。
  authFailure,

  /// 非 2xx 且不属于鉴权类。
  httpError,

  /// 结构不符合契约（多半是校方改版）。
  malformed,
}

extension SourceStatusLabel on SourceStatus {
  String get label => switch (this) {
    SourceStatus.ok => '正常',
    SourceStatus.emptyResponse => '空响应',
    SourceStatus.authFailure => '认证失败/风控拦截',
    SourceStatus.httpError => 'HTTP 错误',
    SourceStatus.malformed => '结构不符契约',
  };
}

/// 判定一份响应是否可用。
///
/// 顺序很重要：先看状态码（412 是风控，不是「未登录」，但处理方式相同：
/// 停下来，不要重试登录），再看空体，最后看是否被登录页顶替。
SourceStatus classifyPayload(RawPayload payload) {
  final status = payload.httpStatus;
  if (status != null) {
    if (status == 412) return SourceStatus.authFailure; // 风控，不是普通 4xx
    if (status == 401 || status == 403 || status == 407 || status == 419) {
      return SourceStatus.authFailure;
    }
    if (status == 302 || status == 303 || status == 307) {
      // 被重定向到统一认证；外部客户端拿不到最终页面，只能判定为认证问题。
      return SourceStatus.authFailure;
    }
    if (status >= 400) return SourceStatus.httpError;
  }

  final body = payload.trimmed;
  if (body.isEmpty) return SourceStatus.emptyResponse;
  if (body == 'null' || body == 'NULL' || body == 'undefined') {
    return SourceStatus.emptyResponse;
  }

  if (looksLikeLoginPage(body)) return SourceStatus.authFailure;

  return SourceStatus.ok;
}

/// 判断响应体是不是统一认证/登录页。
///
/// 只对「看起来是 HTML」的内容做判断：JSON 里出现「统一认证」是正常文案，
/// 不应误判。判定采用打分，命中 2 个以上特征才算。
bool looksLikeLoginPage(String body) {
  final head = body.trimLeft();
  if (!head.startsWith('<')) return false; // JSON / 纯文本，不做此判断

  final lower = head.toLowerCase();
  var score = 0;
  const strongMarkers = <String>[
    'cas/login',
    'id="fm1"',
    "id='fm1'",
    'name="password"',
    "name='password'",
    'sso-login',
    'login-form',
    '统一身份认证',
  ];
  for (final marker in strongMarkers) {
    if (lower.contains(marker)) score += 2;
  }
  const weakMarkers = <String>[
    '登录',
    '用户名',
    '密码',
    '统一认证',
    '请登录',
    'auth',
  ];
  for (final marker in weakMarkers) {
    if (lower.contains(marker)) score += 1;
  }
  return score >= 4;
}
