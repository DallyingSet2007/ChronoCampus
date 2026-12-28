# 知时课表（ChronoCampus）

面向高校学习与日常时间管理的原生 **iOS / iPadOS (SwiftUI + SwiftData)** 全能校园日程工具，支持 **安徽财经大学教务直连免校园网导课（课表 + 考试安排与座位号 + 专业年级画像）**、**国产大模型流式对话与预览确认卡片**，以及专治学校数千字公文与全校大表的 **「一键读懂垃圾话通知」**。

---

## 核心特性

1. **全能校园日程与进阶高校排课引擎**
   - 四大核心视图：**今日总览**、**课表与日历**（支持「节次网格周课表」「小时级融合时间轴」「月视图」一键切换）、**待办与考试倒数日**、**AI 助手**。
   - 完整支持多学期切换、安财官方 10 节课（45 分钟/节，第 3 节 10:10 起）及自定义每日节次作息、单双周与任意离散周次、**同节次叠课展示**、**单次临时调课/停课**、**法定节假日放假与整日调休补课**，以及课程聚合关联待办 DDL 与考试安排。
   - 苹果原生现代风 + 莫兰迪/马卡龙/高对比多套色盘 + 自定义课表背景壁纸与毛玻璃模糊度/卡片透明度调节。

2. **多渠道课表导入（内置安财教务直连）**
   - **安徽财经大学教务系统直连**：参考并致谢开源项目 `Sibuxiangx/LoveACE`（Apache-2.0），原生内置 Sangfor EasyConnect WebVPN（RSA 加密、图形验证码拉取与刷新、登录失败冷却保护）与 UAAP CAS 统一身份认证（3DES 加密），**校外流量/Wi-Fi 无需连校园网即可一键拉取各学期个人课表（0/1 周次位图精确解析）、校统考/院系考试安排（含考场与座位号）及培养方案专业年级**。
   - **标准文件与 AI 导课**：同时内置 `.ics` 日历导入导出、WakeUp / 标准 `CSV` 表格导入，以及粘贴乱序文字的 **AI 文本导课**；所有导课统一经过**可视化预览校对页**，支持覆盖、合并去重或新建独立学期。
   - **超星学习通作业 DDL 只读同步（可选 Opt-In + 拒绝权保护）**：参考开源项目 `DanMo661/xuexitong-cli`（MIT），默认严格关闭（零网络请求），首次打开提供完整风险说明与**「拒绝使用并隐藏入口」**选项；自愿开启后采用只读拉取（仅读作业标题、状态与截止时间，绝不涉刷课/答题）、持久化 Cookie 免重复登录、默认仅扫本学期匹配课程、拟人随机间隔及遇 403/429/验证码自动熔断停机保护，并支持随时一键停用并抹除密码与 Cookie。

3. **国产大模型深度适配 + 混合双形态对话窗**
   - 开箱预设 **7 大主流国产平台**（**DeepSeek、阿里云百炼通义千问、火山引擎豆包、智谱 GLM、月之暗面 Kimi、硅基流动 SiliconFlow、腾讯混元**）+ 自定义兼容接口；支持一键拉取 `/models` 模型列表，API Key 硬件级加密保存在 iOS 系统 `Keychain`。
   - 原生支持 `reasoning_content` 与 `<think>` **深度思考（思维链）折叠展示**。
   - **混合双形态交互**：既有底部独立多会话大屏页，又可在看课表时一键呼出（**iPhone 半屏可透视滑动课表的抽屉 Sheet** / **iPad 横屏右侧常驻分栏 Inspector**）。
   - **安全确认落库**：AI 发起的新增/修改/删除日程、分步骤待办、考试或单次调课，均在聊天气泡内生成**预览确认卡片**，勾选点击确认后才真正写入数据库。

4. **「一键读懂垃圾话通知」+ 本地离线文档提取 + 校园身份画像**
   - 内置纯原生离线办公文档解析器（`PDFKit` 提取 `.pdf`、纯 Swift `Compression` + `XMLParser` 提取 `.docx` 段落表格与 `.xlsx` 全工作表行列、隐藏 `WKWebView` 提取老格式 `.doc` / `.xls`），无需多模态视觉模型，纯文本国产模型即可读懂文件与大表格。
   - 结合**我的校园身份画像**（学院/专业/年级/班级/校区/身份标签）自动从全校通知与多学院 Excel 中筛选“与我相关”的时间节点，输出**白话重点报告卡**并自动拆解为**分步骤父子待办事项卡片**一键入库。

5. **专为免费自签优化的数据防丢与本地通知**
   - 零付费特殊 Entitlements，100% 兼容免费 Apple ID 自签（SideStore / AltStore / Sideloadly）。
   - 开启 `UIFileSharingEnabled` 自动在 `Documents/Backups/` 生成滚动快照：即使 7 天签名过期打不开 App，也可直接在 iOS「文件 -> 我的 iPhone -> 知时课表 -> Backups」拷出最新备份无损恢复。

---

## Windows 免 Mac 云端编译 IPA 指南（GitHub Actions）

本项目使用 `XcodeGen` (`project.yml`) + GitHub Actions `macos-latest` 云端自动生成 Xcode 工程并打出无签名 `.ipa`：

1. 在 GitHub 上新建一个仓库（私有或公开均可，例如 `ChronoCampus`）。
2. 在 Windows PowerShell 中进入 `d:\ant\ChronoCampus` 目录并推送代码：
   ```powershell
   cd d:\ant\ChronoCampus
   git init
   git branch -M main
   git add .
   git commit -m "feat: initial ChronoCampus iOS/iPadOS release"
   git remote add origin https://github.com/<你的GitHub用户名>/ChronoCampus.git
   git push -u origin main
   ```
3. 打开 GitHub 仓库的 **Actions** 标签页，等待 `Build Unsigned iOS IPA` 工作流运行完成（约 1~2 分钟），在页面底部 **Artifacts** 下载 `ChronoCampus-unsigned-ipa.zip`，解压得到 `ChronoCampus-unsigned.ipa`。
   - 如果推送形如 `v1.0.0` 的 Git Tag，工作流还会自动创建 GitHub Release 并挂载 `.ipa` 安装包。
4. 使用 **SideStore / AltStore / Sideloadly** 选择 `ChronoCampus-unsigned.ipa`，登录你的免费 Apple ID 即可签名安装到 iPhone 或 iPad！

---

## 后续升级付费开发者账号扩展桌面小组件（WidgetKit）说明

项目已在 `AppSettingsStore.reservedAppGroupIdentifier` 预留 App Group 解耦钩子。未来购买付费 Apple Developer 账号后，只需在 `project.yml` 中添加 `ChronoCampusWidget` Target 与 `group.com.dallying.chronocampus` Entitlement，即可共享日程快照渲染桌面与锁屏小组件。

---

## 开源致谢

- 安徽财经大学 WebVPN、UAAP 统一认证及教务课表/考试协议实现参考自 [Sibuxiangx/LoveACE](https://github.com/Sibuxiangx/LoveACE)（遵循 [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0) 协议）。
- 超星学习通作业截止看板只读会话与防风控熔断设计参考自 [DanMo661/xuexitong-cli](https://github.com/DanMo661/xuexitong-cli)（遵循 MIT License 协议）。
