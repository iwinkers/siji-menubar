import AppKit
import AVFoundation
import Combine

/// 「四季」里单词那一半的状态：今天的词、当天成语、同步状态。
/// 逻辑沿用原「四级单词」App：优先用当天账号同步到的词，没有就用内置离线词库，游标按天存。
@MainActor
final class WordsModel: ObservableObject {
    @Published private(set) var words: [Word] = []
    @Published private(set) var synced: SyncDay?
    @Published private(set) var index: Int = 0
    @Published private(set) var status: String = "未同步"
    @Published private(set) var busy = false
    @Published private(set) var idiom: ChineseIdiom?

    private var synth = AVSpeechSynthesizer()
    private var day = dayKey()
    private var ticker: Timer?
    private var didLaunchSync = false

    init() {
        loadOfflineWords()
        synced = SyncStore.load()
        idiom = DailyIdiomStore.today()
        index = storedIndex
        refreshStatus()
        startTicker()
    }

    // MARK: - 数据

    private func loadOfflineWords() {
        guard let url = Bundle.main.url(forResource: "words", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([Word].self, from: data),
              !list.isEmpty else {
            words = [Word(w: "loading", m: "词库加载失败")]
            return
        }
        words = list
    }

    var isSyncedToday: Bool {
        guard let s = synced else { return false }
        return s.date == dayKey() && !s.words.isEmpty
    }

    var currentSet: [Word] {
        if isSyncedToday, let s = synced, !s.words.isEmpty { return s.words }
        return words
    }

    var currentWord: Word {
        let set = currentSet
        guard !set.isEmpty else { return Word(w: "—", m: "") }
        return set[((index % set.count) + set.count) % set.count]
    }

    private var storedIndex: Int {
        (UserDefaults.standard.object(forKey: "override." + dayKey()) as? Int) ?? 0
    }

    var footerText: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEEE"
        let dateText = f.string(from: Date())
        let set = currentSet
        let pos = set.isEmpty ? 1 : ((index % set.count) + set.count) % set.count + 1
        if isSyncedToday {
            return "账号同步 · \(pos) / \(set.count) 个  ·  \(dateText)"
        }
        return "离线词库 · 第 \(pos) / \(set.count) 个  ·  \(dateText)"
    }

    var nextTitle: String { isSyncedToday ? "下一个" : "换一个" }

    /// 菜单栏/面板抬头用：今天的第一个词
    var headline: String { currentWord.w }

    // MARK: - 操作

    func speak() {
        let word = currentWord.w
        guard !word.isEmpty, word != "—" else { return }
        synth.stopSpeaking(at: .immediate)
        let utter = AVSpeechUtterance(string: word)
        utter.voice = AVSpeechSynthesisVoice(language: "en-US")
        utter.rate = 0.45
        synth.speak(utter)
    }

    func next() {
        let n = currentSet.count
        guard n > 0 else { return }
        index = (index + 1) % n
        UserDefaults.standard.set(index, forKey: "override." + dayKey())
        refreshStatus()
    }

    func openSite() {
        if let url = URL(string: siteURLString) { NSWorkspace.shared.open(url) }
    }

    private var syncGeneration = 0

    func sync(interactive: Bool) {
        // 手动登录优先：后台静默同步在跑时也照样让它让位
        if busy {
            guard interactive else { return }
            SyncManager.shared.cancelRunning()
        }
        syncGeneration += 1
        let generation = syncGeneration
        busy = true
        if interactive { status = "等待登录…" } else if !isSyncedToday { status = "同步中…" }
        SyncManager.shared.start(interactive: interactive) { [weak self] result in
            Task { @MainActor in
                guard let self, generation == self.syncGeneration else { return }
                self.busy = false
                switch result {
                case .success(let list):
                    let day = SyncDay(date: dayKey(), words: list, fetchedAt: clockText())
                    SyncStore.save(day)
                    self.synced = day
                    self.index = 0
                    UserDefaults.standard.set(0, forKey: "override." + dayKey())
                    self.status = "已同步 \(list.count) 词 · \(clockText())"
                case .failure(let err):
                    self.status = err.message
                    NSLog("[siji] word sync failed: %@", err.message)
                }
                self.objectWillChange.send()
            }
        }
    }

    /// 启动后静默同步一次（当天没同步过才动）
    func syncIfNeededAtLaunch() {
        guard !didLaunchSync else { return }
        didLaunchSync = true
        if !isSyncedToday { sync(interactive: false) }
    }

    private func refreshStatus() {
        if isSyncedToday, let s = synced {
            status = "已同步 \(s.words.count) 词 · \(s.fetchedAt)"
        } else if status == "未同步" || status.hasPrefix("已同步") {
            status = "离线词库 · 未同步今日账号词表"
        }
        objectWillChange.send()
    }

    /// 跨天：0 点后自动换一批、换成语，并静默同步
    private func startTicker() {
        ticker?.invalidate()
        let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let now = dayKey()
                guard now != self.day else { return }
                self.day = now
                self.index = self.storedIndex
                self.idiom = DailyIdiomStore.today()
                self.synced = SyncStore.load()
                self.refreshStatus()
                if !self.isSyncedToday { self.sync(interactive: false) }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }
}
