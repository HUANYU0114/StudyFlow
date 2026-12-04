# 第三方声明

学序自有部分的发行许可见 [LICENSE](LICENSE)。上游源码、模板、运行时和二进制各自保留原条款。

| 组件 | 范围与声明 |
| --- | --- |
| Flutter 3.38.9 与 SDK 模板 | The Flutter Authors，BSD-3-Clause。Windows runner 以 Flutter 模板为基础。原许可证在 [app/windows/LICENSE.flutter](app/windows/LICENSE.flutter)。Dart 及 Flutter Engine 依照各自上游声明，运行时的依赖通知随 Flutter 发行物。 |
| Dart 锁定依赖 | [完整版本和许可证清单](third_party/DART_DEPENDENCIES.md)。保留上游声明。MPL-2.0 的 `dbus 0.7.12` 来自文件选择插件的 Linux 实现。若将来分发包含该库的二进制，应提供相应 MPL 源码获取方式及通知。 |
| Material Icons | Apache-2.0，由 Flutter 工具按使用字形打包。字体声明见 [Material Design Icons](https://github.com/google/material-design-icons/blob/master/LICENSE)。 |
| SQLite | 原生 SQLite 为公有领域，Dart 封装的许可证另见锁定清单。[上游说明](https://sqlite.org/copyright.html) |
| Android Gradle、AndroidX、Kotlin | 由官方工具链或 Maven 获取。AndroidX WebKit 直接依赖为 1.12.1。Gradle 及 Android 构建工具许可见上游分发物。SDK 和工具二进制不随源码仓库分发。 |
| Android 条码扫描依赖 | `mobile_scanner` 由 Dart 依赖管理，Android 使用 `com.google.mlkit:barcode-scanning:17.3.0` 随应用部署端上条码识别。Google SDK 和模型适用其原条款。[Android ML Kit 文档](https://developers.google.com/ml-kit/vision/barcode-scanning/android) · [ML Kit 条款与隐私](https://developers.google.com/ml-kit/terms) · [Google APIs 使用条款](https://developers.google.com/terms) |
| Microsoft.Web.WebView2 1.0.3537.50 | [SDK 原许可证](third_party/WEBVIEW2_LICENSE.txt)及 [第三方通知](third_party/WEBVIEW2_NOTICE.txt)。Windows runner 链接 x64 SDK 静态加载器，系统 WebView2 Runtime 作为另行安装的微软组件。 |
| .NET 10、WPF、Windows Forms | 依赖 Microsoft Windows Desktop Runtime。若随 ZIP 附带运行时，应保留官方发行的 `LICENSE.txt` 与 `ThirdPartyNotices.txt`。桌面抽屉没有项目级 NuGet 第三方包。 |
| 平台工具和学序品牌 | SDK 由使用者获取。学序标识由本项目品牌源文件生成。界面演示图使用虚构数据。项目名称和标识的使用范围见[品牌说明](docs/BRAND.md)。 |

Windows Flutter 包的 `data/flutter_assets/NOTICES.Z` 保存编译所选 Flutter 及 Dart 组件通知。依赖锁定项和某一平台实际编译的组件集合可能不同。
