import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/integrations/generated/platform_host.g.dart',
    dartPackageName: 'studyflow',
    kotlinOut:
        'android/app/src/main/kotlin/app/studyflow/mobile/PlatformHost.g.kt',
    kotlinOptions: KotlinOptions(package: 'app.studyflow.mobile'),
    cppHeaderOut: 'windows/runner/platform_host.g.h',
    cppSourceOut: 'windows/runner/platform_host.g.cpp',
    cppOptions: CppOptions(namespace: 'studyflow'),
  ),
)
enum EducationBackend { androidWebView, windowsWebView2, unavailable }

enum EducationAvailability { notConfigured }

class EducationCapability {
  EducationCapability({required this.backend, required this.state});

  final EducationBackend backend;
  final EducationAvailability state;
}

@HostApi()
abstract class EducationHostApi {
  EducationCapability readCapability();
}

@HostApi()
abstract class LocalStorageHostApi {
  String readSupportDirectory();
}
