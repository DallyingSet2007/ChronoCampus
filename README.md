# 知时课表（ChronoCampus · Flutter 跨平台手机版）

专注于**竖屏手机端体验**的跨平台高校日程与 AI 助手应用，基于单套 **Flutter (Dart)** 代码同时覆盖 **Android 手机**、**iOS (iPhone)** 与 **HarmonyOS NEXT（纯血鸿蒙手机）**。你在 Android 真机/模拟器上调试修改的任何配色、布局与功能逻辑，推送后编译出的 iPhone IPA 与鸿蒙 HAP **100% 视觉与功能同步**！

---

## 核心功能亮点

1. **全能高校日程引擎（手机竖屏专属优化）**
   - 四大核心板块：**今日总览**、**课表与日历**（「课表网格」「融合时间轴」「月历」三视图切换）、**待办与考试倒数日**、**AI 助手**（支持独立全屏页 + 任意页面右下角呼出可拖拽**半屏 AI 抽屉**）。
   - 完整支持多学期管理、**安财官方 10 节课（45 分钟/节，第 3 节 `10:10` 起）**与通用 12 节作息模板、单双周及离散周次点选、**同节次叠课展示**、**单次临时调课/停课**、**法定节假日放假与整日调休补课**、课程聚合关联作业 DDL 与考试。
   - 内置 6 款全局主题强调色 + 莫兰迪/马卡龙/高对比活力色盘 + 自定义课表背景图与毛玻璃模糊度实时调节。

2. **多渠道导课（内置安徽财经大学教务直连）**
   - **安财教务直连（100% 纯 Dart 实现）**：参考开源项目 `Sibuxiangx/LoveACE`（Apache-2.0），纯 Dart 实现 Sangfor EasyConnect WebVPN（RSA PKCS#1 加密、图形验证码渲染与点击刷新、连续失败冷却防锁号）与 UAAP 统一认证（3DES 加密），**校外免校园网直连一键导入个人课表（0/1 周次位图精确还原）、校统考安排（含考场与座位号）及培养方案专业年级**。
   - **`.ics` / `CSV` / AI 文本导课**：自动识别 UTF-8 与 GBK 中文编码，统一经过**可视化预览校对页**支持覆盖、合并去重或新建学期。

3. **超星学习通作业“截止时间”只读同步（可选 Opt-In + 拒绝权保护）**
   - 参考 `DanMo661/xuexitong-cli`（MIT），默认**彻底关闭（零触网）**；首次点击展示风险说明并提供**「拒绝使用并隐藏快捷入口」**按钮。
   - 自愿开启后仅做纯只读拉取（绝不含刷课/答题/代签），复用加密会话 Cookie 免重登，默认仅扫描本学期课表匹配课程，带拟人随机延时与 `403/429/验证码` 自动熔断停机保护，随时可**一键停用并擦除全部凭据**。

4. **7 大国产大模型深度适配 +「一键读懂垃圾话通知」**
   - 内置 **DeepSeek、阿里云百炼通义千问、火山引擎豆包、智谱 GLM（含免费 `glm-4-flash`）、月之暗面 Kimi、硅基流动、腾讯混元** + 自定义接口，支持一键拉取 `/models` 列表，API Key 本机 `AES-256` 独立密钥加密存储。
   - 原生支持 `reasoning_content` 与 `<think>` **深度思考（思维链）折叠面板**；所有日程/待办/调课写操作均先在气泡内渲染**预览确认卡片**，勾选确认后才落库。
   - **100% 纯 Dart 离线办公文档提取器**：无需视觉模型，本机直接提取 `.pdf`、`.docx`（保留段落与表格）、`.xlsx`（全工作表行列还原）、`.doc`、`.xls` 及群通知长文本，结合**我的校园身份画像**精准过滤无关学院信息，输出**白话重点卡**并自动拆解为**分步骤父子待办卡片**。

5. **防自签过期快照与跨手机数据互通**
   - 自动在应用文档 `Backups/` 目录保存最近 7 份滚动 JSON 快照（iOS 开启 `UIFileSharingEnabled`，7 天免费自签过期也能从系统「文件」App 直接取出备份）；同时支持全量 JSON 备份分享（可在 Android、iPhone、鸿蒙手机之间一键迁移数据）与 `.ics` 日历导出。

---

## 三端打包与本地热重载指南

### 1. 免本地环境：直接用 GitHub Actions 云端同时打出 Android APK 与 iPhone 免签 IPA
无需在本机安装 Xcode 或 Android Studio，直接推送代码到 GitHub：

```powershell
cd d:\ant\ChronoCampus
git add .
git commit -m "feat: refactor ChronoCampus to Flutter mobile (Android/iOS/HarmonyOS)"
git push -u origin main
```

推送后打开 GitHub 仓库的 **Actions** 标签页，等待 `Build Mobile Apps (Android APK & iOS Unsigned IPA)` 完成，即可直接下载：
- **`ChronoCampus-Android-APK`**：解压得到 `ChronoCampus-android-release.apk`，直接发到 Android 手机安装（或装进鸿蒙卓易通/兼容层，纯血鸿蒙原生打包见下方第 3 步）。
- **`ChronoCampus-iOS-Unsigned-IPA`**：解压得到 `ChronoCampus-ios-unsigned.ipa`，使用 **SideStore / AltStore / Sideloadly** 登录免费 Apple ID 自签即可安装到 iPhone！

### 2. Windows 本地连接 Android 手机 1 秒热重载调试（改颜色/改功能实时预览）
如果你想在 Windows 电脑上边改代码边在 Android 手机上 1 秒热重载看效果：
1. 安装 [Flutter Windows SDK](https://docs.flutter.dev/get-started/install/windows/mobile) 并加入 `PATH`。
2. 在 PowerShell 运行一次初始化脚本生成本地原生壳：
   ```powershell
   cd d:\ant\ChronoCampus
   .\scripts\init_local_flutter.ps1
   ```
3. USB（或无线调试）连上 Android 手机，运行 `flutter run`，按 `r` 即可 1 秒热重载，满意后 `git push` 即可自动同步构建出完全一致的 iPhone IPA！

### 3. HarmonyOS NEXT（纯血鸿蒙手机 `.hap`）编译步骤
本项目核心业务层采用 **100% 纯 Dart** 编写（无第三方私有 C++ FFI 锁死）：
1. 安装 DevEco Studio 与 [OpenHarmony 社区版 Flutter SDK](https://gitcode.com/openharmony-tpc/flutter_flutter)。
2. 运行项目内置的鸿蒙一键适配脚本（自动生成 `ohos/` 目录、附加 OpenHarmony-TPC 官方适配版 `path_provider` / `file_picker` / `share_plus` 覆盖配置并注入网络权限）：
   ```powershell
   cd d:\ant\ChronoCampus
   .\ohos\setup_harmonyos.ps1
   ```
3. 使用 DevEco Studio 打开 `d:\ant\ChronoCampus\ohos` 完成自动签名，点击运行或执行 `flutter build hap --release` 即可安装到纯血鸿蒙手机！

---

## 开源致谢

- 安徽财经大学 WebVPN、UAAP 统一认证及教务课表/考试协议实现参考自 [Sibuxiangx/LoveACE](https://github.com/Sibuxiangx/LoveACE)（遵循 [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0)）。
- 超星学习通作业截止看板只读会话与防风控熔断设计参考自 [DanMo661/xuexitong-cli](https://github.com/DanMo661/xuexitong-cli)（遵循 MIT License）。
