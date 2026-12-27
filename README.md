# 悬浮搜题助手 iOS 双版本（普通签名 + 巨魔 TrollStore）

一套源码，同时出两种包：

| 包 | 给谁用 | 功能 |
|---|---|---|
| `ExamHelper-unsigned.ipa` | 普通手机（AltStore / Sideloadly / 爱思签名） | 应用内搜题 + 快捷指令（截屏→提取文本→文本搜题→显示通知） |
| `ExamHelper-trollstore.tipa` | 巨魔 TrollStore（iOS 14.0 beta2–16.6.1 / 16.7 RC / 17.0） | **全局悬浮球**（点球自动识别）+ 悬浮答案卡片；同时保留快捷指令/应用内搜题 |

> 包名 `com.amcc.examhelper.ios`　最低 iOS 16.0　默认 AI：DeepSeek 官网 `https://api.deepseek.com/v1` + `deepseek-flash`（不用 MyMin 网关）
> 用户设备 iOS 16.5.1：可用巨魔包。

---

## 一、巨魔版怎么用（iPhone iOS 16.5.1）

1. **安装**：把 Actions 产出的 `ExamHelper-trollstore.tipa` 用 **TrollStore 巨魔商店** 打开安装（巨魔会按 `HUD/Entitlements.plist` 保留 entitlements）。
2. 打开 App → **设置** → 填 AI Key（可选）→ 保存 → 测试连接。
3. **设置 → 巨魔全局悬浮球 → 开启全局悬浮球**。成功后右侧出现蓝色「搜」悬浮球（root HUD 进程；点球直接识别，除球区域外不挡考试页面）。
4. 题库：题库页右上角导入 `.xlsx` / `.csv`。
5. 考试时：**直接点右侧蓝色「搜」悬浮球** → 自动抓当前屏幕 → Vision OCR → 本地题库 / AI → 顶部弹出答案卡片（选项前面 ✓ 标正确答案）；按设置的秒数自动收起。若私有截屏 API 在你的系统上不可用，会自动回退：按 电源+音量上 截屏，HUD 也会自动识别。
6. 不用时回 App 设置里关闭悬浮球。

> HUD 窗口是安全窗口（`_isSecure`），截屏不会把悬浮球/答案卡拍进去，截到的是干净考试页面。

### 巨魔版原理（参考开源 TrollSpeed / TrollCM 的思路）

- 主 App 带 `platform-application` + `no-sandbox` + `persona-mgmt` entitlements，用 `posix_spawn` + persona 以 **root** 启动自身 `-hud` 进程（不需也不能装 LaunchDaemon）。
- HUD 进程用私有 `GSInitialize/BKSDisplayServicesStart/UIApplicationInitialize` 引导 UIKit，创建 `HUDWindow`（`_isSystemWindow` + `_ignoresHitTest YES` 穿透 + `_isSecure YES`），再用 `SBSAccessibilityWindowHostingController` 注册为系统级悬浮窗口。
- HUD 进程与主 App 共用 `/var/mobile/Library/Caches/com.amcc.examhelper.ios/` 下的题库 SQLite 与 `prefs.plist`。
- 点悬浮球：全局 IOHID 触摸监听检测球区域点击（球区域另有一个小拦截窗，避免误点考试页），优先调用私有截屏 `UIGetScreenImage` 直接抓屏；失败则尝试 `SBScreenShotter` 系统截屏，再回退到扫描 `/var/mobile/Media/DCIM` 新截图。识别跑现有 Swift 搜题引擎（Vision OCR + 本地题库 + AI 兜底）。
- 除悬浮球区域外不拦截触摸：球区域由独立小窗口接住，其余屏幕照常点击考试 App。

---

## 二、普通手机怎么用

1. 下载 `ExamHelper-unsigned.ipa`，用 **AltStore / Sideloadly / 爱思助手** 用自己的 Apple ID 重签安装（免费账号 7 天重签）。
2. 功能：App 内「搜题」页粘贴文字/选截图/粘贴截图；或快捷指令：
   `截屏 → 从图像中提取文本 → 考试助手：文本搜题 → 显示通知`，绑定「轻点背面」/操作按钮。
3. 普通安装是沙盒模式，设置里「巨魔全局悬浮球」会提示需要巨魔包，其余功能正常。

---

## 三、GitHub 构建

```bash
cd /vol1/1000/update/考试软件/ios-universal
git init
git add -A
git commit -m "ExamHelper iOS dual v2.1.1"
git branch -M main
git remote add origin https://github.com/<你的用户名>/<仓库名>.git
git push -u origin main
```

Actions（macos-15-intel）：
1. `brew install xcodegen ldid-procursus`
2. `xcodegen generate`
3. `xcodebuild -resolvePackageDependencies`
4. 无签名 Release 构建（`CODE_SIGNING_ALLOWED=NO`）
5. 打普通 `ExamHelper-unsigned.ipa`
6. 复制一份 `ldid -S ExamHelper/HUD/Entitlements.plist .../ExamHelper` 出 `ExamHelper-trollstore.tipa`
7. 上传 Artifacts（打 tag `v*` 自动发 Release）

---

## 四、相对第一版新增/修改

```
ios-universal/
├── .github/workflows/build-unsigned.yml   # 同时出普通 ipa + 巨魔 tipa
├── project.yml                            # 加 bridging header / dynamic_lookup
├── README.md
└── ExamHelper/
    ├── App/AppDelegate.swift + main.swift # 原 SwiftUI @main 改 UIKit 入口，支持 -hud/-exit/-check
    ├── Bridge/Bridging-Header.h           # Swift ↔ ObjC HUD 函数声明
    ├── HUD/
    │   ├── Entitlements.plist             # 巨魔 entitlements（ldid 签名用）
    │   ├── TrollHUD.m                     # root spawn / pid / HUD 进程 UIKit 私有引导
    │   ├── HUDWindow.m                    # HUDWindow + HUDAppDelegate + accessibility window 注册
    │   ├── HUDTouch.m                     # 全局 IOHID 触摸监听（点悬浮球触发）
    │   └── HUDViewController.swift        # 悬浮球 + 答案卡片 + DCIM 截屏监听 + 搜题
    ├── Storage/AppPaths.swift             # 巨魔共享目录 / 普通沙盒目录
    ├── Storage/Prefs.swift                # 改为 plist 文件（双进程共享）
    ├── Storage/QuestionDb.swift           # DB 路径改到 AppPaths
    ├── Views/SettingsView.swift           # 加「巨魔全局悬浮球」开关
    └── ...                                # 其余核心/界面与原 ios 项目一致
```

---

## 五、已知限制 / 注意

- 巨魔只支持 **iOS 14.0 beta2 – 16.6.1、16.7 RC、17.0**；17.0.1+ 不行。你的 16.5.1 可用。
- 必须用 `.tipa` 经巨魔安装（保留 entitlements）；普通签名版里开启悬浮球会提示失败。
- 读取系统截屏靠 root + no-sandbox 直接读 `/var/mobile/Media/DCIM`；若系统目录权限收紧，HUD 会提示未找到答案，可改用快捷指令方案。
- 点悬浮球自动识别依赖私有截屏 API（`UIGetScreenImage` / `SBScreenShotter`）；若都不行则回退为按电源+音量上截屏自动识别。
- 默认 AI 走 DeepSeek 官网；Key 自己填，可自定义其它 OpenAI 兼容接口。
