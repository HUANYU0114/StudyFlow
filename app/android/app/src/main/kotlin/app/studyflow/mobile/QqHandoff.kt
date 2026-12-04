package app.studyflow.mobile

internal enum class QqHandoff { BLOCK, CONFIRM, LAUNCH }

internal fun qqHandoff(
    trustedQqPage: Boolean,
    mainFrame: Boolean,
    navigationGesture: Boolean,
    recentQqGesture: Boolean,
    blankPopup: Boolean,
): QqHandoff {
    val direct = trustedQqPage && mainFrame && navigationGesture
    val continued = recentQqGesture && (trustedQqPage || blankPopup)
    return when {
        !direct && !continued -> QqHandoff.BLOCK
        !mainFrame -> QqHandoff.CONFIRM
        else -> QqHandoff.LAUNCH
    }
}

internal fun qqReturnStatus(studentPageRecognized: Boolean): String =
    if (studentPageRecognized) "已识别到教务学生页面" else "已从外部应用返回，认证尚待确认"
