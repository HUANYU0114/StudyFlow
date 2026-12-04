const demoPrefix = 'sf-demo-v1:';
const demoTermId = '${demoPrefix}term';

String displayItemTitle(String id, String title) =>
    isDemoRecord(id) ? title.replaceFirst(RegExp(r'^示例\s*·\s*'), '') : title;

bool isDemoRecord(String? id) => id?.startsWith(demoPrefix) ?? false;
