import Foundation
import UIKit

/// 巨魔版全局悬浮 HUD：
/// - 小悬浮球常驻（穿透点击，不影响考试 App）
/// - 监听系统截屏目录 DCIM，发现新截图自动 OCR + 本地题库/AI 搜题
/// - 顶部悬浮答案卡片，自动隐藏
@objc(HUDViewController)
final class HUDViewController: UIViewController {

    private let ball = UIView()
    private let ballLabel = UILabel()
    private let panel = UIView()
    private let titleLabel = UILabel()
    private let answerLabel = UILabel()
    private let optionsStack = UIStackView()
    private let footerLabel = UILabel()

    private var scanTimer: Timer?
    private var lastSeenDate = Date()
    private var isSearching = false
    private var hideWork: DispatchWorkItem?
    private var lastTick = CFAbsoluteTimeGetCurrent()
    private var tickCount = 0
    private let scanQueue = DispatchQueue(label: "com.amcc.examhelper.hud.scan")
    private let tapQueue = DispatchQueue(label: "com.amcc.examhelper.hud.tap", qos: .userInitiated)
    private let dcimPath = "/var/mobile/Media/DCIM"

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        setupViews()
        eh_log_s("[hud] HUDViewController viewDidLoad, uid=\(getuid()), screen=\(UIScreen.main.bounds)")
        lastSeenDate = Date()
        let timer = Timer(timeInterval: 0.9, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let now = CFAbsoluteTimeGetCurrent()
            let gap = now - self.lastTick
            if gap > 4.0 {
                // 定时器停摆超过 5 个周期：说明进程刚被系统挂起过，记一笔便于排查
                eh_log_s("[hud] 定时器恢复，停摆 \(Int(gap))s（进程此前被挂起/冻结）")
            }
            self.lastTick = now
            self.tickCount += 1
            eh_write_heartbeat()
            if self.tickCount % 4 == 0 {
                eh_fix_data_ownership()
            }
            if self.tickCount % 20 == 0 {
                eh_log_s(String(format: "[hud] 存活 footprint=%.1fMB", eh_footprint_mb()))
            }
            self.scanForScreenshot()
        }
        RunLoop.main.add(timer, forMode: .common)
        scanTimer = timer
        // 静默截屏准备（主线程读屏幕尺寸/取符号），再在 tapQueue 上预热一次渲染服务（结果丢弃）
        eh_silent_prepare()
        tapQueue.asyncAfter(deadline: .now() + 1.0) { _ = eh_silent_screen_image() }
        // 回退用的 HID 派发客户端同样提前建好：首次 IOHIDEventSystemClientCreate 实测要 5~8 秒
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.0) { eh_sysshot_warmup() }
        NotificationCenter.default.addObserver(self, selector: #selector(onHUDTap),
                                               name: NSNotification.Name("EH.HUD.Tap"), object: nil)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        eh_log_s("[hud] HUDViewController viewDidAppear")
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        eh_log_s(String(format: "[hud] didReceiveMemoryWarning footprint=%.1fMB", eh_footprint_mb()))
        // 能扔的缓存先扔掉（OCR / AI 请求的 URL 缓存），别等系统来收
        URLCache.shared.removeAllCachedResponses()
    }

    @objc private func onHUDTap() {
        tapSearch()
    }

    /// 点悬浮球：优先静默截屏（CARenderServerRenderDisplay 直接抓整屏，不产生相册文件、无快门声、无动画）；
    /// 静默失败才回退到注入「音量上 + 电源」组合键让 SpringBoard 截屏、等 DCIM 新图。
    private func tapSearch() {
        if isSearching { return }
        eh_log_s("[hud] 球被点击，静默截屏")
        isSearching = true
        ballLabel.text = "…"
        // 悬浮球和答案卡片也是合成进屏幕的，截屏前必须藏起来；
        // 等 0.18 秒让 CoreAnimation 提交隐藏并刷新一帧，再让渲染服务取图
        ball.isHidden = true
        panel.isHidden = true
        hideWork?.cancel()
        // 独立队列：DCIM 扫描在 scanQueue 上，不能挡住这里的截屏/按键注入
        tapQueue.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            guard let self = self else { return }
            if let img = eh_silent_screen_image(), img.size.width > 100 {
                eh_log_s("[hud] 静默截屏成功 \(Int(img.size.width))x\(Int(img.size.height))")
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.ball.isHidden = false
                    self.isSearching = false
                    self.startSearch(image: img)
                }
                return
            }
            self.fallbackSystemScreenshot()
        }
    }

    /// 回退路径：注入「音量上 + 电源」组合键，等 DCIM 出现新截图后接手 OCR + 搜题
    private func fallbackSystemScreenshot() {
        eh_log_s("[hud] 静默截屏失败，回退系统组合键")
        let trig = eh_trigger_system_screenshot()
        // 计时从“组合键派发完之后”开始：首次创建 HID 客户端可能耗时数秒，
        // 2.1.5 首点失败就是因为 startTime 在派发前记、6 秒窗口在按键发出前就过期了
        let startTime = Date()
        var found: (URL, Date, UIImage)? = nil
        if trig != 0 {
            let deadline = Date().addingTimeInterval(6.0)
            while Date() < deadline {
                if let r = self.findNewestScreenshot(after: startTime),
                   let data = try? Data(contentsOf: r.0),
                   let img = UIImage(data: data), img.size.width > 100 {
                    found = (r.0, r.1, img)
                    break
                }
                Thread.sleep(forTimeInterval: 0.12)
            }
            // 至少藏 1.2 秒再恢复悬浮球（系统截屏动画约 0.3~0.5 秒）
            let elapsed = Date().timeIntervalSince(startTime)
            if elapsed < 1.2 { Thread.sleep(forTimeInterval: 1.2 - elapsed) }
        }
        if let f = found {
            lastSeenDate = f.1
            deleteShotIfNeeded(f.0)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.ball.isHidden = false
            if let f = found {
                self.isSearching = false
                eh_log_s("[hud] 系统截屏成功：\(f.0.lastPathComponent) \(Int(f.2.size.width))x\(Int(f.2.size.height))")
                self.startSearch(image: f.2)
                return
            }
            eh_log_s("[hud] 系统截屏未产出新图（trig=\(trig)），尝试直接抓屏")
            if let img = eh_capture_screen_image() {
                self.isSearching = false
                self.startSearch(image: img)
                return
            }
            self.isSearching = false
            self.ballLabel.text = "搜"
            eh_log_s("[hud] 无最近截图，提示手动截屏")
            self.showPanel(title: "请手动截屏",
                           answer: "自动截屏未成功",
                           color: .systemOrange,
                           options: [],
                           footer: "请同时按 电源键 + 音量上 截屏，约 1 秒后悬浮球会自动识别并弹出答案")
        }
    }

    /// 设置里「自动删除搜题截图」开着时，把这次搜题用到的相册截图删掉（连同 .AAE 编辑附属文件）
    private func deleteShotIfNeeded(_ url: URL) {
        guard Prefs.shared.autoDeleteShot else { return }
        let fm = FileManager.default
        let name = url.lastPathComponent
        do {
            try fm.removeItem(at: url)
            let dir = url.deletingLastPathComponent()
            let prefix = name + "."
            if let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                for u in items where u.lastPathComponent.hasPrefix(prefix) {
                    try? fm.removeItem(at: u)
                }
            }
            eh_log_s("[hud] 已删除搜题截图 \(name)")
        } catch {
            eh_log_s("[hud] 删除截图失败 \(name)：\(error.localizedDescription)")
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let h = view.bounds.height
        ball.frame = CGRect(x: w - 74, y: h * 0.40, width: 58, height: 58)
        ball.layer.cornerRadius = 29
    }

    private func setupViews() {
        // 悬浮球
        ball.backgroundColor = UIColor(red: 0.20, green: 0.42, blue: 0.95, alpha: 0.92)
        ball.layer.cornerRadius = 29
        ball.layer.borderWidth = 2
        ball.layer.borderColor = UIColor.white.withAlphaComponent(0.85).cgColor
        ball.layer.shadowColor = UIColor.black.cgColor
        ball.layer.shadowOpacity = 0.28
        ball.layer.shadowRadius = 8
        ball.layer.shadowOffset = CGSize(width: 0, height: 3)
        ball.isUserInteractionEnabled = false
        ballLabel.text = "搜"
        ballLabel.textColor = .white
        ballLabel.font = UIFont.systemFont(ofSize: 22, weight: .bold)
        ballLabel.textAlignment = .center
        ballLabel.frame = CGRect(x: 0, y: 0, width: 58, height: 58)
        ball.addSubview(ballLabel)
        view.addSubview(ball)

        // 答案卡片
        panel.backgroundColor = UIColor(white: 0.07, alpha: 0.90)
        panel.layer.cornerRadius = 16
        panel.layer.borderWidth = 1
        panel.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.35
        panel.layer.shadowRadius = 12
        panel.layer.shadowOffset = CGSize(width: 0, height: 5)
        panel.isHidden = true
        panel.isUserInteractionEnabled = false
        panel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(panel)

        titleLabel.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = UIColor(white: 0.9, alpha: 0.9)
        titleLabel.numberOfLines = 1

        answerLabel.font = UIFont.systemFont(ofSize: 20, weight: .bold)
        answerLabel.textColor = .systemGreen
        answerLabel.numberOfLines = 0

        optionsStack.axis = .vertical
        optionsStack.spacing = 4
        optionsStack.alignment = .fill

        footerLabel.font = UIFont.systemFont(ofSize: 11)
        footerLabel.textColor = UIColor(white: 0.8, alpha: 0.85)
        footerLabel.numberOfLines = 2

        let stack = UIStackView(arrangedSubviews: [titleLabel, answerLabel, optionsStack, footerLabel])
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(stack)

        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            panel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            panel.topAnchor.constraint(equalTo: view.topAnchor, constant: 92),
            stack.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: panel.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -12)
        ])
    }

    // MARK: - 截屏监听

    private func scanForScreenshot() {
        if isSearching { return }
        let since = lastSeenDate
        scanQueue.async { [weak self] in
            guard let self = self else { return }
            guard let found = self.findNewestScreenshot(after: since) else { return }
            let url = found.0
            let date = found.1
            guard let data = try? Data(contentsOf: url), let img = UIImage(data: data), img.size.width > 100 else {
                return
            }
            self.lastSeenDate = date
            self.deleteShotIfNeeded(url)
            DispatchQueue.main.async { [weak self] in
                self?.startSearch(image: img)
            }
        }
    }

    /// 只看 DCIM 下一层目录（100APPLE 等），不再递归枚举全部文件 —— 相册大了以后旧写法每 0.9 秒扫一遍会卡住扫描队列
    private func findNewestScreenshot(after since: Date) -> (URL, Date)? {
        let fm = FileManager.default
        guard let subs = try? fm.contentsOfDirectory(atPath: dcimPath) else { return nil }
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        var best: (URL, Date)? = nil
        for sub in subs where !sub.hasPrefix(".") {
            let dir = (dcimPath as NSString).appendingPathComponent(sub)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else { continue }
            guard let items = try? fm.contentsOfDirectory(at: URL(fileURLWithPath: dir, isDirectory: true),
                                                          includingPropertiesForKeys: Array(keys),
                                                          options: [.skipsHiddenFiles]) else { continue }
            for u in items {
                let lower = u.lastPathComponent.lowercased()
                if !(lower.hasSuffix(".png") || lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") || lower.hasSuffix(".heic")) { continue }
                guard let v = try? u.resourceValues(forKeys: keys), let m = v.contentModificationDate, m > since else { continue }
                if let b = best {
                    if m > b.1 { best = (u, m) }
                } else {
                    best = (u, m)
                }
            }
        }
        return best
    }

    private func startSearch(image: UIImage) {
        if isSearching { return }
        isSearching = true
        ballLabel.text = "…"
        hideWork?.cancel()
        eh_log_s("[hud] startSearch size=\(Int(image.size.width))x\(Int(image.size.height))")
        showPanel(title: "识别中…", answer: "正在 OCR / 搜题", color: .white, options: [], footer: "")
        Task {
            let result = await AppServices.shared.solve(image: image)
            await MainActor.run {
                self.isSearching = false
                self.ballLabel.text = "搜"
                eh_log_s("[hud] solve done success=\(result.success) fromAi=\(result.fromAi) msg=\(result.message)")
                self.render(result)
            }
        }
    }

    // MARK: - 渲染

    private func showPanel(title: String, answer: String, color: UIColor, options: [String], footer: String) {
        titleLabel.text = title
        answerLabel.text = answer
        answerLabel.textColor = color
        footerLabel.text = footer
        optionsStack.arrangedSubviews.forEach { v in
            v.removeFromSuperview()
            optionsStack.removeArrangedSubview(v)
        }
        for line in options {
            let l = UILabel()
            l.numberOfLines = 0
            l.font = UIFont.systemFont(ofSize: 14)
            l.textColor = .white
            l.text = line
            optionsStack.addArrangedSubview(l)
        }
        panel.isHidden = false
        panel.alpha = 1
    }

    private func render(_ r: SearchResult) {
        if !r.success {
            showPanel(title: "未找到答案",
                      answer: r.message.isEmpty ? "未识别到题目" : r.message,
                      color: .systemOrange,
                      options: [],
                      footer: "先按 电源键 + 音量上 截屏，悬浮球会自动识别")
            scheduleHide()
            return
        }
        var ans = r.answerWord
        if ans.isEmpty {
            ans = r.finalLetters.map { String($0) }.joined(separator: " ")
        }
        if ans.isEmpty { ans = "—" }

        let options = r.displayOptions
        let letters = r.finalLetters
        // 高亮正确的选项文字，这里用简单文本列表展示
        var lines: [String] = []
        for (i, o) in options.enumerated() {
            let l = Question.letter(i)
            var on = false
            if !r.answerWord.isEmpty {
                on = OptionAligner.sameJudgeMeaning(o, r.answerWord)
            } else if let ch = l.first, letters.contains(ch) {
                on = true
            }
            let prefix = on ? "✓ " : "   "
            lines.append("\(prefix)\(l). \(TextUtil.ellipsis(o, 60))")
        }
        let title = r.fromAi ? "AI 结果（仅供参考）" : "本地题库命中"
        let footer: String
        if let q = r.best, !q.analysis.isEmpty {
            footer = "解析：" + TextUtil.ellipsis(q.analysis, 70)
        } else {
            footer = "来源：\(r.source)"
        }
        showPanel(title: title,
                  answer: "答案：\(ans)",
                  color: r.fromAi ? .systemOrange : .systemGreen,
                  options: lines,
                  footer: footer)
        scheduleHide()
    }

    private func scheduleHide() {
        hideWork?.cancel()
        hideWork = nil
        let prefs = Prefs.shared
        // 「自动关闭」关掉 = 答案框一直留着，等下一次识别/点球自然替换（旧代码反着写成 max(10,…) 后照样关）
        if !prefs.panelAutoClose {
            eh_log_s("[hud] 答案框自动关闭已关，保持显示")
            return
        }
        // 旧代码写死 max(3, sec)，设 1~2 秒会被抬成 3 秒，所以“改了没用”；现在按设置原值走（Prefs 已限 1...300）
        let sec = Double(max(1, prefs.panelAutoCloseSec))
        eh_log_s("[hud] 答案框 \(sec) 秒后自动关闭")
        let work = DispatchWorkItem { [weak self] in self?.hidePanel() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + sec, execute: work)
    }

    private func hidePanel() {
        UIView.animate(withDuration: 0.25, animations: { [weak self] in
            self?.panel.alpha = 0
        }, completion: { [weak self] _ in
            // 动画期间如果又弹出了新答案（showPanel 把 alpha 设回 1），这次完成回调不能再把它藏掉
            if let self = self, self.panel.alpha == 0 { self.panel.isHidden = true }
        })
    }
}
