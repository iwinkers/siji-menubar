import Cocoa

/// 四级单词账号站点（沿用原「四级单词」App 的同步入口）
let siteURLString = "https://4kqhmdv8xdwku.doubao.link/app/app_17g16v66kct"
let apiURLString = siteURLString + "/api/english/today"

struct Word: Codable {
    let w: String
    let us: String
    let uk: String
    let m: String
    let p: String?
    let pc: String?
    let e: String?
    let ec: String?

    init(w: String, us: String = "", uk: String = "", m: String = "",
         p: String? = nil, pc: String? = nil, e: String? = nil, ec: String? = nil) {
        self.w = w
        self.us = us
        self.uk = uk
        self.m = m
        self.p = p
        self.pc = pc
        self.e = e
        self.ec = ec
    }
}

struct SyncError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

struct SyncDay: Codable {
    var date: String
    var words: [Word]
    var fetchedAt: String
}

func dayKey(_ date: Date = Date()) -> String {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd"
    f.locale = Locale(identifier: "en_US_POSIX")
    return f.string(from: date)
}

func dayIndex(_ date: Date = Date()) -> Int {
    let cal = Calendar(identifier: .gregorian)
    let start = cal.startOfDay(for: date)
    let ref = cal.date(from: DateComponents(year: 2026, month: 1, day: 1)) ?? start
    return cal.dateComponents([.day], from: ref, to: start).day ?? 0
}

func clockText(_ date: Date = Date()) -> String {
    let f = DateFormatter()
    f.dateFormat = "HH:mm"
    return f.string(from: date)
}

