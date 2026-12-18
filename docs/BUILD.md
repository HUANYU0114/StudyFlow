# 从源码构建学序 0.11.0

当前源码对应应用版本 `0.11.0+11001`。以下 PowerShell 示例从仓库根目录执行。依赖来自上游官方发行渠道。源码与版本输入可固定，构建环境、调试符号和独立签名会影响二进制哈希。

## 准备工作

- Flutter **3.38.9**，Dart **3.10.8**。以 [Flutter 固定提交](https://github.com/flutter/flutter/tree/67323de285b00232883f53b84095eb72be97d35c)和 `app/pubspec.lock` 为准。
- Android 使用 JDK 17、SDK 与 Build Tools 36.0.0、NDK 28.2.13676358。工程锁定 AGP 8.11.1、Kotlin 2.2.20、Gradle 8.14 及其下载校验值。
- Windows 使用 x64 Windows、Visual Studio 2022 或 Build Tools 的「使用 C++ 的桌面开发」组件、Windows SDK、.NET 10 SDK。调试 Windows 教务需安装 WebView2 Runtime。
- 首次获取依赖需要网络。使用 `flutter doctor -v` 检查平台工具链。SDK、Pub 缓存、Gradle 缓存和输出目录留在 Git 之外。

```powershell
$revision = (git rev-parse HEAD).Trim()
Set-Location app
flutter pub get --enforce-lockfile
flutter analyze
flutter test
Set-Location ..
```

## Android ARM64

从同一个 Flutter SDK 的 Android 缓存恢复 wrapper 脚本和 JAR。仓库保留的是锁定 Gradle 分发版的 `gradle-wrapper.properties`。

```powershell
flutter precache --android
./scripts/bootstrap-android.ps1 -FlutterSdk <你的 Flutter SDK 路径>
Set-Location app
flutter build apk --debug --target-platform android-arm64
Set-Location ..
```

在 Linux 或 macOS 上构建 Android 时，可直接从 Flutter SDK 的 `bin/cache/artifacts/gradle_wrapper` 复制 `gradlew` 到 `app/android/`，将同目录下 `gradle/wrapper/gradle-wrapper.jar` 复制到 `app/android/gradle/wrapper/`，然后给 `gradlew` 设置执行权限。真实设备安装前请核对包名和签名，调试签名不能覆盖现有个人开发版。

自建发布包时先生成 Release。Flutter 输出若没有列出未签名 APK，可用同一套 wrapper 在 `app/android` 运行 `./gradlew :app:assembleRelease -Ptarget-platform=android-arm64`。直接跑 Gradle 前确认 `local.properties` 已按[示例](../examples/README.md)生成。工程没有公用的私钥或正式签名配置。

```powershell
Set-Location app
flutter build apk --release --target-platform android-arm64 `
  --dart-define=STUDYFLOW_RELEASE_VERSION=0.11.0+11001 `
  "--dart-define=STUDYFLOW_BUILD_COMMIT=$revision"
Set-Location ..
```

本工程使用公开包名 `app.studyflow.publicrelease`，Kotlin namespace 和 Flutter 方法通道沿用 8011。自行发行请使用独立的应用 ID 和你管理的 keystore。使用 Build Tools 36.0.0 的 `zipalign -P 16` 和 `apksigner` 对 APK 对齐、签名并独立验证。维护者使用专用发行证书签署官方 APK。私钥和密码在本机单独保管。

## Windows x64

获取 [Microsoft.Web.WebView2 1.0.3537.50](https://www.nuget.org/packages/Microsoft.Web.WebView2/1.0.3537.50)，将官方 NuGet 包解压到源码目录外，然后把 `STUDYFLOW_WEBVIEW2_SDK` 设置为解压目录根。应能在其下找到 `build/native/include/WebView2.h` 和 x64 的 `WebView2LoaderStatic.lib`。

```powershell
$env:STUDYFLOW_WEBVIEW2_SDK = 'C:/dependencies/webview2-1.0.3537.50'
$symbols = Join-Path ([IO.Path]::GetTempPath()) 'studyflow-symbols'
Set-Location app
flutter build windows --release --split-debug-info=$symbols `
  --dart-define=STUDYFLOW_RELEASE_VERSION=0.11.0+11001 `
  "--dart-define=STUDYFLOW_BUILD_COMMIT=$revision"
Set-Location ..

$release = Join-Path (Get-Location).Path 'app/build/windows/x64/runner/Release'
$drawer = 'desktop/studyflow-widget/src/StudyFlow.Widget/StudyFlow.Widget.csproj'
dotnet publish $drawer -c Release -r win-x64 --self-contained false `
  -p:UseAppHost=true -p:DebugType=None -p:DebugSymbols=false `
  -o "$release/widget"
```

上述框架依赖包要求目标机安装 **.NET Desktop Runtime 10**。完整便携包也可随抽屉附带 x64 的 .NET 运行时布局，放在 `widget/runtime/`，含 `dotnet.exe`、`host/fxr` 以及对应版本的 `shared/Microsoft.NETCore.App` 与 `shared/Microsoft.WindowsDesktop.App`，同时保留许可证和第三方通知。该布局中抽屉 DLL 位于 `widget/`。

打包时从完整 Release 目录制作 ZIP，并随附 Flutter、WebView2 SDK、应用和适用的 .NET 声明。调试符号保存在包外。建议在不带私人用户名的构建路径生成公开二进制，并扫描 ZIP 路径、可执行文件与 AOT 内嵌字符串。

### 桌面抽屉测试

```powershell
dotnet run --project desktop/studyflow-widget/src/StudyFlow.Widget.SelfTest -c Release
```

`app/test/widget_ipc_test.dart` 还提供带 WPF 与便携 Bundle 的 Windows 集成用例。它们按环境变量启用，源文件列出所需可执行文件和聚合路径。IPC 样例只使用隔离目录与合成数据。
