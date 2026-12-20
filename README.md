# 学序 StudyFlow

学序是一款面向学生的学业日程工具，在 Android 和 Windows 上管理课程、考试、待办与成绩。数据默认存放在本地，两端可以各自使用，也可以通过已有的 WebDAV 服务加密同步。当前正式版为 **v0.11.1**，应用内版本为 **0.11.1+11002**。

## 功能与平台

| 功能 | Android | Windows |
| --- | --- | --- |
| 首页、日／周／月视图、课程与考试、待办 | 支持 | 支持 |
| 成绩分析、绩点预测与目标规划 | 支持 | 支持 |
| 首页空闲教室、双校区查询与连续空闲节次筛选 | 支持 | 支持 |
| 系统事项提醒与教务变更通知 | 支持 | 支持 |
| 教务授权、手动导入、到期补更 | 支持 | 支持 |
| 桌面看板 | 4×2 和 4×4 桌面组件 | 悬停展开的桌面抽屉，可锁定位置 |
| 本地备份、可选加密 WebDAV 同步、可选 AI 辅助录入 | 支持 | 支持 |

## 界面

截图由 8011 的 Flutter 应用界面在测试环境中渲染，内容为虚构的演示课程和事项。桌面抽屉截图由 WPF 组件在隔离的测试目录中生成。

<img src="docs/images/android-home.png" width="290" alt="学序 Android 首页，显示示例时间轴、考试与待办">

<img src="docs/images/windows-home.png" width="720" alt="学序 Windows 首页，显示同一组演示事项">

<img src="docs/images/windows-drawer.png" width="280" alt="学序 Windows 桌面抽屉，使用隔离的测试记录">

## 安装与使用

[Android ARM64 APK](https://github.com/HUANYU0114/StudyFlow/releases/download/v0.11.1/StudyFlow-Android-arm64-0.11.1%2B11002.apk) · [Windows x64 安装程序](https://github.com/HUANYU0114/StudyFlow/releases/download/v0.11.1/StudyFlow-Windows-x64-0.11.1%2B11002-Setup.exe) · [SHA-256 校验文件](https://github.com/HUANYU0114/StudyFlow/releases/download/v0.11.1/SHA256SUMS.txt) · [发行说明](https://github.com/HUANYU0114/StudyFlow/releases/tag/v0.11.1)

- Android 公开版沿用 `app.studyflow.publicrelease` 和公开 8011 签名，可直接覆盖升级并保留原有业务数据。私人开发版可独立保留。
- Windows 从托盘完全退出旧版后运行安装程序。程序更新到当前用户的 `%LOCALAPPDATA%\Programs\StudyFlow`，原有学业数据和旧程序目录会保留。安装程序未做 Authenticode 签名，教务登录需要 Microsoft Edge WebView2 Runtime。
- 首页可查询长安、友谊两校区的空闲教室。与翱翔教务分开认证，首次可能需要重新登录门户并主动再次查询。访问受限时请稍后再试。当天结果仅保存在内存，官方空闲记录不保证教室开放或无人使用。
- 有明确时间的新建考试、待办和日程默认提前 30 分钟提醒，可修改或关闭。Android 支持核验和遗漏补偿，补发可能延迟，仍受系统调度与权限限制。vivo / iQOO 请分别检查正式版学序的自启动和后台耗电设置。
- 未连接教务时也可正常使用手动课程、考试与待办。导入、同步和 AI 分别在设置中启用。事项提醒需要系统通知许可，具体到达时间还取决于系统的渠道与闹钟设置。
- 在「设置 → 关于学序」可查看应用版本、检查 GitHub 正式发行并打开下载链接。启动时最多每 24 小时自动检查一次。安装更新由用户操作。

## 教务接入

当前实作面向**西北工业大学**的学校门户与学生教务系统。通过学序设置中的官方登录入口完成学校认证，再按应用内导入或自动更新设置读取课表、考试与已发布成绩。其他学校需要自己的接入实现。学校页面改版、登录失效、校网可达性以及访问限制可能影响使用。若学校要求验证码或二次认证，请在官方页面完成。学序为独立项目，与学校无隶属或授权背书关系。请按学校系统使用规则使用。

Android 到期后会尝试复用仍有效的官方会话读取教务数据。若进程已被回收、设备进入深度休眠或系统限制后台运行，更新可能延迟。回到前台后可补查，需要重新认证时请在学校官方页面完成登录。

Windows 的周期更新在托盘驻留时可按计划尝试通过翱翔门户读取。成功取决于学校会话和访问限制。遇到认证失效或 HTTP 412 等限制时，可打开官方门户重新认证或使用手动导入。对受限请求按已保存的更新时间退避。

## 数据与隐私

学业记录默认保存在设备本地 SQLite 数据库。WebDAV 同步为可选功能，连接用户自行配置的服务，并在上传前加密同步内容。登录会话由官方登录页面和应用的浏览器配置管理。AI 录入开启后，选中的输入和附件会发送给用户设置的服务，写入日程前可先核对生成结果。不要在公开 issue 附带凭证、原始数据库、备份、教务网页或未脱敏截图。详见[隐私说明](docs/PRIVACY.md)及[已知限制](docs/LIMITATIONS.md)。

首次配置坚果云、配对手机与电脑或更换设备，请参阅[云同步指南](docs/CLOUD_SYNC_GUIDE.md)。

## 构建与贡献

从[构建说明](docs/BUILD.md)开始，里面列有 Flutter、Android 和 Windows 桌面抽屉的命令与版本要求。[贡献指南](CONTRIBUTING.md)说明如何提出问题和提交修订。[安全披露](SECURITY.md)说明如何私下报告漏洞。项目代码采用 [MIT 许可证](LICENSE)。名称、图标和其他上游组件的使用范围见[品牌说明](docs/BRAND.md)和[第三方声明](THIRD_PARTY_NOTICES.md)。
