import SwiftUI

struct HelpView: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("iOS 版怎么用", systemImage: "iphone")
                                .font(.headline)
                            Text("iOS 系统不允许第三方 App 做「跨应用悬浮窗」和「无障碍读屏」，所以 iOS 版采用「截屏 → OCR/提取文字 → 本地题库匹配 / AI → 通知显示答案」的方案，功能与安卓版核心一致。")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("巨魔版（TrollStore 安装 tipa）").font(.headline)
                            Text("设置里开「开启全局悬浮球」后，右侧出现蓝色「搜」球。考试时点悬浮球自动识别当前屏幕并弹出答案卡（不挡考试页点击）；若系统私有截屏 API 不可用，会回退为按 电源键+音量上 截屏自动识别。巨魔版同时保留下面普通版的快捷指令/应用内搜题；普通签名 ipa 没有悬浮球。")
                                .font(.subheadline).foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("① 导入题库").font(.headline)
                            Text("把 .xlsx / .csv 题库放到「文件」App，或直接点题库页右上角导入。支持表头自动识别（题干/选项A-F/答案/类型/解析），自动去重。")
                                .font(.subheadline).foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("② 配置 AI（可选）").font(.headline)
                            Text("设置里默认 DeepSeek 官网（https://api.deepseek.com/v1，模型 deepseek-flash）。填入自己的 API Key，点「保存设置」→「测试连接」。也可切换阿里百炼 / 智谱 / Kimi / 硅基流动 / 自定义 OpenAI 兼容接口。")
                                .font(.subheadline).foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("③ 快捷指令（考试时最接近悬浮搜题的用法）").font(.headline)
                            Text("1. 打开「快捷指令」App → 新建快捷指令\n2. 添加操作「截屏」\n3. 添加操作「从图像中提取文本」\n4. 添加操作「考试助手：文本搜题」（本 App 提供）\n5. 添加操作「显示通知」，把「文本搜题」的输出放进去\n6. 命名为「搜题」，绑定到「轻点背面」（设置 → 辅助功能 → 触控 → 轻点背面）或操作按钮 / 辅助触控")
                                .font(.subheadline).foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("考试时：轻点背面两下 → 自动截屏、提取文字、查题库/AI → 顶部弹出通知显示答案。")
                                .font(.footnote).foregroundColor(.blue)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("④ 应用内搜题").font(.headline)
                            Text("「搜题」页可以直接粘贴题目文字、从相册选考试截图、或粘贴剪贴板截图。App 内用系统 Vision 框架做中文 OCR，再匹配本地题库；本地未命中可让 AI 提炼题干回搜，仍未命中才用 AI 答案。")
                                .font(.subheadline).foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("关于无签名 IPA").font(.headline)
                            Text("本项目通过 GitHub Actions 构建无签名 ExamHelper-unsigned.ipa。下载后用 AltStore / Sideloadly / 爱思助手 等工具用自己的 Apple ID 签名安装（免费账号 7 天需重签，付费开发者 1 年）。没有签名证书的 IPA 不能直接安装。")
                                .font(.subheadline).foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("使用说明")
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
        }
    }
}