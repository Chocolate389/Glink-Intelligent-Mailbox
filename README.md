# Glink Smart Mailbox / 捷联智控 智能信箱

English | 简体中文
---|---
Glink Smart Mailbox - a lightweight Flutter app for viewing and managing smart mailbox devices. | 本项目为 Glink 智能信箱的 Flutter 客户端，提供设备列表、信件数量展示与单台信箱详情查看等功能。

---

**Device Introduction / 设备介绍**

- Glink Smart Mailbox is a networked mailbox device that reports telemetry such as mailbox ID, mail count, door status and battery voltage. The app fetches devices from the platform and displays concise info on the first page. |
- Glink 智能信箱是一种联网信箱设备，会上报设备 ID（信箱编号）、信件数量、门状态、电池电压等遥测数据。APP 首页面仅展示信箱编号与信件数量，点击进入可查看详细信息。

---

**Quick Start (APK) / 快速开始（APK）**

1. Download the release APK from the repository: `build/app/outputs/flutter-apk/app-release.apk` or from Releases if available.  
2. Install on an Android device:  
	- Using adb: `adb install -r build/app/outputs/flutter-apk/app-release.apk`  
3. Launch the app, login with your platform account, then view mailboxes on the first page.  

1. 在仓库中下载 APK：`build/app/outputs/flutter-apk/app-release.apk`（或 Releases 页面）。  
2. 使用 adb 安装：`adb install -r build/app/outputs/flutter-apk/app-release.apk`。  
3. 启动应用，登录后在主页查看信箱列表，点击进入单个信箱查看详情。

---

**Build from source / 从源码构建**

Prerequisites: Flutter SDK, configured Android toolchain.  

```bash
# fetch deps
flutter pub get
# build release apk
flutter build apk --release
```

构建前请确保已安装 Flutter SDK 与 Android 编译环境：

```bash
# 获取依赖
flutter pub get
# 构建 release APK
flutter build apk --release
```

---

**Usage / 使用说明**

- Home page: shows mailbox number and mail count only. Tap the "进入信箱" / "Open mailbox" button to refresh that device's telemetry and open the detail page.  
- Detail page: shows last report time, door status, battery, and other telemetry. Use the refresh control to manually update.  

- 主页：仅展示信箱编号和信件数量，点击“进入信箱”会在进入前刷新该设备数据并打开详情页。  
- 详情页：展示上报时间、门状态、电池等遥测，页面内有手动刷新按钮用于更新当前设备数据。

---

**Notes / 注意**

- This app talks to the Glink platform REST API; a valid account and network access are required.  
- APK stored in repo for convenience; for production distribution use `.aab` and release signing as required by Google Play.  

- 本应用通过 Glink 平台 REST API 获取设备数据，需有效账号与网络。  
- 仓库内附带 APK 仅便于测试；正式上架请使用 `.aab` 并按 Google Play 要求签名与上传。

---

**Contributing / 贡献**

Feel free to open issues or pull requests. | 欢迎提交 issue 或 PR。


A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Lab: Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Cookbook: Useful Flutter samples](https://docs.flutter.dev/cookbook)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.
