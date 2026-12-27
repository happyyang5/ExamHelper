# 悬浮搜题助手 iOS 版（ExamHelper）

安卓版「悬浮搜题助手」的 iOS 移植版（SwiftUI + Vision + App Intents + SQLite）。
项目自带 **XcodeGen 配置** 和 **GitHub Actions 无签名 IPA 构建流程**，推到 GitHub 即可云端出包。

> 包名：`com.amcc.examhelper.ios`　最低系统：iOS 16.0　界面语言：中文

---

## 一、iOS 与安卓的差异（先知道）

iOS 系统对第三方 App 有硬限制：

| 安卓版能力 | iOS 版情况 |
|---|---|
| 悬浮球显示在其它 App 上方 | iOS 不允许，无法实现 |
| 无障碍服务自动读屏 | iOS 不开放，无法实现 |
| 全局自动截屏 | 需要用户点截屏（或快捷指令「截屏」） |
| 本地中文 OCR | ✅ 用系统 **Vision** 框架，离线免费，识别准 |
| 本地题库匹配 + 选项对位 + 判断题语义词 | ✅ 完整移植 |
| AI 提炼题干回搜 + AI 兜底 + AI 视觉 | ✅ 完整移植（OpenAI 兼容接口） |
| Excel(.xlsx)/CSV 题库导入、去重 | ✅ 移植（xlsx 用 ZIPFoundation 解包） |

**iOS 上的推荐用法**：快捷指令绑定「轻点背面」：

```
截屏 → 从图像中提取文本 → 考试助手：文本搜题 → 显示通知
```

考试时轻点背面两下，顶部弹出通知显示答案，效果最接近安卓的悬浮搜题。
另外 App 内「搜题」页也支持：粘贴题目文字、相册选截图、粘贴剪贴板截图。

---

## 二、功能清单

- **搜题**：文本搜题 / 截图搜题（Vision OCR）/ 剪贴板 / 相册选择
- **本地题库匹配**：归一化、2-gram Dice + Jaccard、题号前缀修正、选项相似度加成
- **选项对位**：题库答案是按题库选项顺序算的，会自动按选项文字映射到屏幕选项顺序；改编版（选项对不上）自动转 AI
- **判断题**：自动给「正确 / 错误」语义词，按语义高亮
- **AI 兜底**：本地未命中 → AI 提炼题干回搜本地 → 仍未命中才显示 AI 答案（一次 AI 调用）
- **AI 视觉**：OCR 不可用时直接把图片发给多模态模型（先转录搜本地，再完整解题）
- **题库管理**：列表/搜索/题型筛选/新增/编辑/删除/导入 xlsx/csv/自动去重/命中次数
- **AI 设置**：DeepSeek 官网默认（`https://api.deepseek.com/v1` + `deepseek-flash`），阿里云百炼/智谱/Kimi/硅基流动/自定义；识图模型与文本模型分开；自定义模型记忆；阈值；测试连接
- **快捷指令**：App Intent「考试助手：文本搜题」

---

## 三、项目结构

```
ios/                                  ← 整个目录推到 GitHub 仓库根目录
├── .github/workflows/build-unsigned.yml   # GitHub Actions 构建无签名 IPA
├── project.yml                       # XcodeGen 工程描述（xcodegen generate 生成 .xcodeproj）
├── README.md
└── ExamHelper/
    ├── Info.plist
    ├── App/ExamHelperApp.swift
    ├── Models/Question.swift
    ├── Util/TextUtil.swift            # 归一化/正则/Mini 工具
    ├── Match/
    │   ├── QuestionLocator.swift      # 题目区域定位（选项块锚点、去广告）
    │   ├── QuestionExtractor.swift    # 题干/选项/题型提取
    │   ├── QuestionExtractor+Labels.swift
    │   ├── Matcher.swift              # 本地题库匹配
    │   └── OptionAligner.swift        # 选项对位/判断题语义词
    ├── AI/
    │   ├── AiProvider.swift           # 厂商预置
    │   ├── AiModelCatalog.swift       # 模型目录
    │   ├── AiRequestBody.swift        # 拼请求体（JSON 转义/思考参数）
    │   ├── AiPrompts.swift            # 提炼题干提示词
    │   ├── AiAnswerParser.swift       # 解析 AI JSON
    │   ├── AiClient.swift             # URLSession 调用
    │   └── AiClient+Prompts.swift     # 识图/OCR/文本解题提示词
    ├── Storage/
    │   ├── Prefs.swift                # 设置（UserDefaults）
    │   ├── QuestionDb.swift           # SQLite 表/查询
    │   └── QuestionDb+Write.swift     # 增删改/批量导入去重/导出 CSV
    ├── Excel/
    │   ├── XlsxReader.swift           # xlsx 解包（ZIPFoundation）
    │   ├── XlsxReader+XML.swift       # sharedStrings/worksheet XML 解析
    │   ├── QuestionImporter.swift     # 表头识别/答案规范化/题型推断
    │   └── QuestionImporter+Build.swift
    ├── OCR/VisionOCR.swift            # 系统 Vision 中文 OCR
    ├── Engine/
    │   ├── SearchEngine.swift         # 搜题流水线主入口 + 本地匹配
    │   ├── SearchEngine+Refine.swift  # AI 提炼题干回搜 + 展示
    │   ├── SearchEngine+Vision.swift  # AI 识图兜底
    │   └── AppServices.swift          # 全局服务
    ├── Intents/ExamIntents.swift      # 快捷指令 App Intent
    ├── Views/                         # SwiftUI 界面
    └── Resources/Assets.xcassets/     # App 图标
```

---

## 四、GitHub 云端构建无签名 IPA

1. 在 GitHub 新建一个仓库（公开/私有都行）。
2. 把本目录 `ios/` 里的**所有内容**（包括 `.github` 隐藏目录）推到仓库根目录：

```bash
cd ios
git init
git add -A
git commit -m "ExamHelper iOS v1.0.0"
git branch -M main
git remote add origin https://github.com/<你的用户名>/<仓库名>.git
git push -u origin main
```

3. 推送后 GitHub 自动运行 **Build Unsigned IPA**（也可在 Actions 页手动 Run workflow）。
4. 构建完成后在本次运行页面底部 **Artifacts** 下载 `ExamHelper-unsigned-ipa`（里面是 `ExamHelper-unsigned.ipa`）。
5. 打 tag 会自动创建 Release 并附带 IPA：

```bash
git tag v1.0.0
git push origin v1.0.0
```

构建流程做的事：
- `brew install xcodegen` → `xcodegen generate`
- `xcodebuild -configuration Release -sdk iphoneos CODE_SIGNING_ALLOWED=NO ... build`
- 把 `ExamHelper.app` 放进 `Payload/` 打包成 `ExamHelper-unsigned.ipa`

> 首次构建 SwiftPM 需要拉取 `ZIPFoundation`，GitHub runner 有外网，没问题。

---

## 五、安装（无签名 IPA 需要自己签名）

无签名 IPA **不能直接安装**，用下面任一工具用自己的 Apple ID 重签安装：

- **AltStore / SideStore**（Windows/Mac 端 AltServer）
- **Sideloadly**（Windows/Mac）
- **爱思助手**（Windows）

免费 Apple ID 签名 7 天过期，过期后重签即可；付费开发者账号 1 年。
App 本身数据（题库/设置）在重装覆盖签名后保留；卸载会清空题库，注意备份。

---

## 六、首次使用步骤

1. 打开 App → **设置**：
   - 默认已经是 DeepSeek 官网 `https://api.deepseek.com/v1`、模型 `deepseek-flash`；
   - 填入自己的 API Key（`sk-` 开头，在 platform.deepseek.com 创建时当场复制完整串）；
   - 点「保存设置」→「测试连接」。
   - 不用 AI 也可以：只导入本地题库即可离线匹配。
2. **题库** → 右上角导入，选择 `.xlsx` 或 `.csv`（把题库放到「文件」App 或通过 AirDrop/微信存到文件）。
   - 旧版 `.xls` 不支持，请先用 WPS/Excel 另存为 `.xlsx` 或 `.csv`。
3. （推荐）配置快捷指令：
   - 打开「快捷指令」→ 新建
   - 依次添加：**截屏** → **从图像中提取文本** → **考试助手：文本搜题**（在操作搜索里搜「考试助手」）→ **显示通知**
   - 把「文本搜题」的输出变量放进「显示通知」的文本里
   - 命名为「搜题」，到 **设置 → 辅助功能 → 触控 → 轻点背面 → 轻点两下** 选择该快捷指令（iPhone 15 Pro 以上也可绑定操作按钮）
4. 考试时：轻点背面两下 → 截屏 → 自动提取文字 → 本地题库/AI → 通知显示答案。
5. 也可以在 App 内「搜题」页直接粘贴文字或选相册截图。

---

## 七、本地构建（可选，需要 Mac + Xcode 15+）

```bash
brew install xcodegen
cd ios
xcodegen generate
open ExamHelper.xcodeproj

# 或命令行无签名构建
xcodebuild -project ExamHelper.xcodeproj -scheme ExamHelper \
  -configuration Release -sdk iphoneos -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
```

---

## 八、说明 / 注意

- 默认 AI 使用 **DeepSeek 官网**，不要填内网 MyMin 网关（Key 不通用且不可用）。
- iOS 的 OCR 使用系统 Vision（`zh-Hans` + `en-US`），与安卓 RapidOCR 不同但同样离线；识别行序按坐标从上到下、同行从左到右。
- App 已允许 HTTP 明文（`NSAllowsArbitraryLoads`），方便自建 OpenAI 兼容接口；如只走 HTTPS 可自行收紧。
- 与安卓版共用同一套题库格式（表头自动识别，xlsx/csv 均可）。
