import AppKit
import Foundation
import QuartzCore
import ServiceManagement
import SQLite3
import UniformTypeIdentifiers

// Semantic foreground stays legible in the panel's vibrant material.
// Secondary hierarchy comes from type size and weight, not a low-contrast gray.
extension NSColor {
    static var aidockSecondary: NSColor { .labelColor }
}

struct QuotaSnapshot {
    var lines: [String]
    var weeklyRemaining: Double? = nil
    var resetsAt: Date? = nil
    var resetCredits: Int? = nil
    var ordinaryUsageAllowed: Bool? = nil
    var rawResult: [String: Any]? = nil
    var displayLines: [String] { rawResult.map { Quota.lines($0) } ?? lines.map(L) }
}
struct Quota {
    // Only the Codex weekly window belongs in this icon, never another model's bucket.
    static func weeklyWindow(_ result: [String: Any]) -> [String: Any]? {
        let buckets = result["rateLimitsByLimitId"] as? [String: [String: Any]]
        let legacy = result["rateLimits"] as? [String: Any]
        let legacyIsCodex = (legacy?["limitId"] as? String).map { $0 == "codex" } ?? true
        let bucket = buckets?["codex"] ?? (legacyIsCodex ? legacy : nil)
        for kind in ["primary", "secondary"] {
            if let w = bucket?[kind] as? [String: Any], w["windowDurationMins"] as? Int == 10080 { return w }
        }
        return nil
    }
    static func weeklyRemaining(_ result: [String: Any]) -> Double? {
        guard let used = weeklyWindow(result)?["usedPercent"] as? Double, used.isFinite else { return nil }
        return max(0, min(1, (100 - used) / 100))
    }
    static func snapshot(_ result: [String: Any]) -> QuotaSnapshot {
        let reset = weeklyWindow(result)?["resetsAt"] as? Double
        let credits = (result["rateLimitResetCredits"] as? [String: Any])?["availableCount"] as? Int
        return QuotaSnapshot(lines: lines(result), weeklyRemaining: weeklyRemaining(result),
            resetsAt: reset.flatMap { $0.isFinite ? Date(timeIntervalSince1970: $0) : nil },
            resetCredits: credits.flatMap { $0 > 0 ? $0 : nil },
            ordinaryUsageAllowed: result["ordinaryUsageAllowed"] as? Bool, rawResult: result)
    }
    static func countdown(_ reset: Date?, now: Date = Date()) -> String {
        guard let reset = reset else { return L("重置时间未知") }
        let seconds = reset.timeIntervalSince(now)
        guard seconds > 0 else { return L("重置时间已到，等待同步") }
        if seconds < 3600 { return L("距重置不足 1 小时") }
        let hours = Int(seconds / 3600)
        return T("距重置 \(hours / 24) 天 \(hours % 24) 小时", "Resets in \(hours / 24)d \(hours % 24)h")
    }
    static func lines(_ result: [String: Any]) -> [String] {
        let buckets = result["rateLimitsByLimitId"] as? [String: [String: Any]] ?? ["codex": result["rateLimits"] as? [String: Any] ?? [:]]
        var lines: [String] = []
        for key in buckets.keys.sorted() {
            for kind in ["primary", "secondary"] {
                guard let w = buckets[key]?[kind] as? [String: Any], let used = w["usedPercent"] as? Double, used.isFinite else { continue }
                let mins = w["windowDurationMins"] as? Int
                let label = mins == 10080 ? L("周额度") : mins == 300 ? L("5 小时额度") : mins.map { T("\($0) 分钟额度", "\($0)-minute quota") } ?? L("额度")
                lines.append(T("\(key) \(label)：剩余 \(Int(max(0, min(100, 100-used))))%", "\(key) \(label): \(Int(max(0, min(100, 100-used))))% remaining"))
                if let reset = w["resetsAt"] as? Double {
                    let f = DateFormatter(); f.dateFormat = "M/d HH:mm"; lines.append(T("重置：\(f.string(from: Date(timeIntervalSince1970: reset)))（本地时间）", "Resets: \(f.string(from: Date(timeIntervalSince1970: reset))) (local time)"))
                }
            }
        }
        if result["ordinaryUsageAllowed"] as? Bool == false { lines.append(L("服务端提示：常规额度暂不可用")) }
        return lines.isEmpty ? [L("当前账户未提供额度数据")] : lines
    }
}
func fetchQuota(path: String = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex", arguments: [String] = ["app-server", "--stdio"], timeout: Double = 8) -> QuotaSnapshot {
    let p = Process(); p.executableURL = URL(fileURLWithPath: path)
    p.arguments = arguments
    let input = Pipe(), output = Pipe(); p.standardInput = input; p.standardOutput = output; p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return QuotaSnapshot(lines: [L("未找到 Codex CLI")]) }
    let deadline = ProcessInfo.processInfo.systemUptime + timeout
    defer {
        if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        p.waitUntilExit()
        try? input.fileHandleForWriting.close(); try? output.fileHandleForReading.close()
    }
    func send(_ value: [String: Any]) { if let data = try? JSONSerialization.data(withJSONObject: value) { try? input.fileHandleForWriting.write(contentsOf: data + Data([10])) } }
    send(["id":1,"method":"initialize","params":["clientInfo":["name":"codex_companion","version":"0.1.0"],"capabilities":NSNull()]])
    var pending = Data()
    while p.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
        var descriptor = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        guard poll(&descriptor, 1, 100) > 0 else { continue }
        let data = output.fileHandleForReading.availableData
        if data.isEmpty { break }; pending.append(data)
        if pending.count > 2_000_000 { break }
        while let newline = pending.firstIndex(of: 10) {
            let line = pending.prefix(upTo: newline); pending.removeSubrange(...newline)
            guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], let id = obj["id"] as? Int else { continue }
            if obj["error"] != nil { return QuotaSnapshot(lines: [L("额度读取失败，请检查 Codex 登录和网络")]) }
            if id == 1 { send(["method":"initialized"]); send(["id":2,"method":"account/rateLimits/read","params":["excludeResetCreditDetails":true]]) }
            if id == 2, let result = obj["result"] as? [String: Any] { return Quota.snapshot(result) }
        }
    }
    return QuotaSnapshot(lines: [L("额度读取超时，请检查 Codex 登录和网络")])
}

enum BudgetPeriod: String, CaseIterable {
    case off, day, week, month

    static var selected: BudgetPeriod {
        let prefs = AppPreferences.store
        if let name = prefs.string(forKey: "budgetPeriod"), let period = BudgetPeriod(rawValue: name) {
            return period
        }
        // Earlier versions only saved a weekly amount.
        return prefs.double(forKey: "deepseekWeeklyBudget") > 0 ? .week : .off
    }
    var amountKey: String? {
        switch self {
        case .off: return nil
        case .day: return "dailyBudget"
        case .week: return "deepseekWeeklyBudget"
        case .month: return "monthlyBudget"
        }
    }
    var amount: Double {
        guard let amountKey else { return 0 }
        return AppPreferences.store.double(forKey: amountKey)
    }
    var title: String {
        switch self {
        case .off: return T("关闭", "Off")
        case .day: return T("日", "Day")
        case .week: return T("周", "Week")
        case .month: return T("月", "Month")
        }
    }
    var label: String {
        switch self {
        case .off: return T("来源额度", "Provider quota")
        case .day: return T("共享日预算", "Daily budget")
        case .week: return T("共享周预算", "Weekly budget")
        case .month: return T("共享月预算", "Monthly budget")
        }
    }
    var resetText: String {
        switch self {
        case .off: return ""
        case .day: return T("每天 00:00 重置", "Resets daily at 00:00")
        case .week: return T("每周一 00:00 重置", "Resets Monday at 00:00")
        case .month: return T("每月 1 日 00:00 重置", "Resets on the first of each month at 00:00")
        }
    }
    func spend(today: Double?, week: Double?, month: Double?) -> Double? {
        switch self {
        case .off: return nil
        case .day: return today
        case .week: return week
        case .month: return month
        }
    }
    static func monthStart(_ now: Date, calendar: Calendar) -> Date {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return gregorian.dateInterval(of: .month, for: now)!.start
    }
}

// cc-switch keeps its local usage history in a read-only SQLite database. AI Dock
// only reads usage aggregates and app types; provider credentials live in a
// different column and are never selected, logged or copied.
struct CCSwitchUsageSnapshot {
    var available = false
    var todayCost: Double?
    var todayInput = 0
    var todayOutput = 0
    var todayRequests = 0
    var monthSpend: Double?
    var weekCost: Double?
    var weekInput = 0
    var weekOutput = 0
    var weekRequests = 0
    var lastUpdated: Date?
    var insufficientToday = 0
    var weekStart: Date?
    var providerCount = 0
    var coversCodex = false
    var note: String?
    var totalTokensToday: Int { todayInput + todayOutput }
    var totalTokensWeek: Int { weekInput + weekOutput }
    // The query suppresses partial sums. Only an empty period implies zero spend.
    var todaySpend: Double? { todayRequests == 0 ? 0 : todayCost }
    var weekSpend: Double? { weekRequests == 0 ? 0 : weekCost }
    var isStale: Bool {
        guard let lastUpdated = lastUpdated else { return false }
        return Date().timeIntervalSince(lastUpdated) > 24 * 3600
    }
    static func costText(_ usdValue: Double?) -> String {
        guard let usdValue = usdValue, usdValue.isFinite else { return "—" }
        let value = UsageCurrency.displayAmount(fromUSD: usdValue)
        let symbol = T("¥", "$")
        if value == 0 { return "\(symbol)0" }
        if value >= 1 { return String(format: "%@%.2f", symbol, value) }
        if value >= 0.01 { return String(format: "%@%.3f", symbol, value) }
        return String(format: "%@%.4f", symbol, value)
    }
    static func tokenText(_ value: Int) -> String {
        if value >= 1_000_000 { return String(format: "%.1fM", Double(value) / 1_000_000) }
        if value >= 1_000 { return String(format: "%.0fK", Double(value) / 1_000) }
        return "\(value)"
    }
    static func parseBudget(_ text: String) -> Double? {
        let normalized = text.replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(normalized), value.isFinite, value >= 0 else { return nil }
        return value
    }
}
enum UsageCurrency {
    // Both usage databases store estimates in USD. Magpie's own UI converts
    // those figures with the same cached rate it uses for its menu-bar totals.
    private static let fallbackCNYRate = 6.688236
    private static var cachedFileDate: Date?
    private static var cachedCNYRate: Double?
    static var testingRate: Double?

    static var cnyRate: Double {
        if let testingRate, testingRate.isFinite, testingRate > 0 { return testingRate }
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/magpie/fxrate.json")
        let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if let cachedCNYRate, cachedFileDate == modified { return cachedCNYRate }
        var rate = fallbackCNYRate
        if let data = try? Data(contentsOf: url),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let value = object["rate"] as? Double,
           value.isFinite, value > 0 {
            rate = value
        }
        cachedFileDate = modified
        cachedCNYRate = rate
        return rate
    }

    static func displayAmount(fromUSD value: Double) -> Double {
        L10n.english ? value : value * cnyRate
    }

    static func usdAmount(fromDisplay value: Double) -> Double {
        L10n.english ? value : value / cnyRate
    }

    static func displayNumber(fromUSD value: Double, decimals: Int = 2) -> String {
        String(format: "%.\(decimals)f", displayAmount(fromUSD: value))
    }
}
enum CCSwitchUsageStore {
    static var defaultDatabaseURL: URL {
        if let home = ProcessInfo.processInfo.environment["CC_SWITCH_HOME"], !home.isEmpty {
            return URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("cc-switch.db")
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cc-switch/cc-switch.db")
    }
    static func databaseExists() -> Bool { FileManager.default.fileExists(atPath: defaultDatabaseURL.path) }
    // A weekly budget resets on Monday 00:00 local time, matching the ISO week
    // shown by most Chinese and European calendars rather than the US Sunday start.
    static func weekStart(_ now: Date, calendar: Calendar = .current) -> Date {
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = calendar.timeZone
        return iso.dateInterval(of: .weekOfYear, for: now)?.start ?? iso.startOfDay(for: now)
    }
    static func read(now: Date = Date(), databasePath: URL? = nil,
                     calendar: Calendar = .current) -> CCSwitchUsageSnapshot {
        var snapshot = CCSwitchUsageSnapshot()
        snapshot.weekStart = weekStart(now, calendar: calendar)
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2((databasePath ?? defaultDatabaseURL).path, &db, flags, nil) == SQLITE_OK,
              let db = db else {
            snapshot.note = L("未找到 cc-switch 用量数据库")
            return snapshot
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 800)
        guard tableExists(db, "proxy_request_logs") else {
            snapshot.note = L("cc-switch 用量表结构不可用")
            return snapshot
        }
        let sql = """
        SELECT CASE WHEN COUNT(CASE WHEN l.created_at >= ?1 AND l.total_cost_usd IS NULL THEN 1 END) = 0
                    THEN SUM(CASE WHEN l.created_at >= ?1 THEN l.total_cost_usd END) END,
               SUM(CASE WHEN l.created_at >= ?1 THEN l.input_tokens END),
               SUM(CASE WHEN l.created_at >= ?1 THEN l.output_tokens END),
               SUM(CASE WHEN l.created_at >= ?1 THEN 1 ELSE 0 END),
               SUM(CASE WHEN l.created_at >= ?1 AND l.status_code = 402 THEN 1 ELSE 0 END),
               MAX(l.created_at),
               CASE WHEN COUNT(l.total_cost_usd) = COUNT(*) THEN SUM(l.total_cost_usd) END,
               SUM(l.input_tokens),
               SUM(l.output_tokens),
               COUNT(*),
               SUM(CASE WHEN l.app_type = 'codex' THEN 1 ELSE 0 END),
               COUNT(DISTINCT l.provider_id),
               (SELECT CASE WHEN COUNT(total_cost_usd) = COUNT(*) THEN COALESCE(SUM(total_cost_usd), 0) END
                  FROM proxy_request_logs WHERE created_at BETWEEN ?3 AND ?4)
        FROM proxy_request_logs l
        WHERE l.created_at BETWEEN ?2 AND ?4
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else {
            snapshot.note = L("cc-switch 用量查询失败")
            return snapshot
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, Int64(calendar.startOfDay(for: now).timeIntervalSince1970))
        sqlite3_bind_int64(stmt, 2, Int64((snapshot.weekStart ?? now).timeIntervalSince1970))
        sqlite3_bind_int64(stmt, 3, Int64(BudgetPeriod.monthStart(now, calendar: calendar).timeIntervalSince1970))
        sqlite3_bind_int64(stmt, 4, Int64(now.timeIntervalSince1970))
        guard sqlite3_step(stmt) == SQLITE_ROW else {
            snapshot.note = L("cc-switch 用量查询失败")
            return snapshot
        }
        snapshot.todayCost = doubleColumn(stmt, 0)
        snapshot.todayInput = Int(sqlite3_column_int64(stmt, 1))
        snapshot.todayOutput = Int(sqlite3_column_int64(stmt, 2))
        snapshot.todayRequests = Int(sqlite3_column_int64(stmt, 3))
        snapshot.insufficientToday = Int(sqlite3_column_int64(stmt, 4))
        if sqlite3_column_type(stmt, 5) != SQLITE_NULL {
            snapshot.lastUpdated = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5))
        }
        snapshot.weekCost = doubleColumn(stmt, 6)
        snapshot.weekInput = Int(sqlite3_column_int64(stmt, 7))
        snapshot.weekOutput = Int(sqlite3_column_int64(stmt, 8))
        snapshot.weekRequests = Int(sqlite3_column_int64(stmt, 9))
        snapshot.coversCodex = sqlite3_column_int64(stmt, 10) > 0
        snapshot.providerCount = Int(sqlite3_column_int64(stmt, 11))
        snapshot.monthSpend = doubleColumn(stmt, 12)
        snapshot.available = true
        return snapshot
    }
    private static func doubleColumn(_ stmt: OpaquePointer, _ index: Int32) -> Double? {
        sqlite3_column_type(stmt, index) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, index)
    }
    private static func tableExists(_ db: OpaquePointer, _ name: String) -> Bool {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT 1 FROM sqlite_master WHERE type='table' AND name=? LIMIT 1", -1, &stmt, nil) == SQLITE_OK else { return false }
        sqlite3_bind_text(stmt, 1, name, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        return sqlite3_step(stmt) == SQLITE_ROW
    }
}
struct MagpieAllowance {
    let provider: String
    let balance: String?
    let windows: [String]
    var readAt: Date?
    var cached = false
    var upstream: Upstream?
    var monthly: MonthlyQuota?

    // Magpie marks statistics-only groups as aside. Only the configured
    // monthly group represents this balance, not every auxiliary window.
    struct MonthlyQuota {
        let remaining: Double
        let resetsAt: Date

        init?(_ spans: [[String: Any]]) {
            let matches = spans.filter { $0["name"] as? String == "relaymonth" }
            guard matches.count == 1, let span = matches.first,
                  span["group"] as? Bool == true, span["aside"] as? Bool == true,
                  span["notReadSince"] == nil, span["unlimited"] as? Bool != true,
                  span["text"] as? Bool != true,
                  let percent = span["remaining"] as? NSNumber,
                  CFGetTypeID(percent) != CFBooleanGetTypeID(), (0...100).contains(percent.doubleValue),
                  let reset = MagpieAllowance.timestamp(span["resetsAt"]) else { return nil }
            remaining = percent.doubleValue / 100
            resetsAt = reset
        }
    }

    func currentMonth(at now: Date) -> MonthlyQuota? {
        guard let monthly, let readAt, readAt.timeIntervalSince(now) <= 60,
              !isStale(at: now), monthly.resetsAt > now else { return nil }
        return monthly
    }

    // Magpie joins labelled Balance Field expressions into a single string.
    // Scope is optional: a wallet need not provide member allocations.
    struct Upstream {
        let amount: String
        let unit: String
        let scope: String
        let sampledAt: Date
        let stale: Bool

        init?(_ text: String) {
            var fields = [String: String]()
            for part in text.components(separatedBy: " · ") {
                let pair = part.split(separator: " ", maxSplits: 1)
                guard pair.count == 2 else { return nil }
                let label = String(pair[0])
                guard ["Remaining", "Unit", "Scope", "Status", "Updated"].contains(label),
                      fields[label] == nil else { return nil }
                fields[label] = String(pair[1])
            }
            // Sub2API uses -1 for unlimited, not a negative wallet balance.
            // Magpie renders a missing configured field as an em dash.
            let scopeValue = fields["Scope"] ?? "unknown"
            guard let raw = fields["Remaining"], let value = Double(raw), value.isFinite, value >= 0,
                  let unit = fields["Unit"], ["CNY", "USD", "credits", "tokens"].contains(unit),
                  ["shared_pool", "individual", "unknown", "—"].contains(scopeValue),
                  let status = fields["Status"], ["ok", "stale"].contains(status),
                  let date = MagpieAllowance.timestamp(fields["Updated"]) else { return nil }
            self.unit = unit
            scope = scopeValue == "—" ? "unknown" : scopeValue
            stale = status == "stale"
            sampledAt = date
            switch unit {
            case "CNY": amount = "¥" + raw
            case "USD": amount = "$" + raw
            default:
                let count = raw.hasSuffix(".00") ? String(raw.dropLast(3)) : raw
                amount = "\(count) \(unit)"
            }
        }

        var scopeText: String {
            switch scope {
            case "shared_pool": return T("共享池", "Shared pool")
            case "individual": return T("个人额度", "Individual allowance")
            default: return T("归属未确认", "Scope unconfirmed")
            }
        }
    }

    // Both the gateway read time and the optional upstream sample use RFC 3339.
    static func timestamp(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        return (try? Date(text, strategy: .iso8601))
            ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }

    func isStale(at now: Date) -> Bool {
        // Three missed five-minute refreshes. Never date a cached reading from now.
        if let upstream {
            let age = now.timeIntervalSince(upstream.sampledAt)
            if upstream.stale || age >= 15 * 60 || age < -60 { return true }
        }
        guard let readAt else { return cached }
        return now.timeIntervalSince(readAt) >= 15 * 60
    }

    var readTimeText: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d HH:mm"
        var text = T("Magpie 读取时间未知", "Magpie read time unknown")
        if let readAt {
            let time = formatter.string(from: readAt)
            text = cached ? T("Magpie 缓存于 \(time)", "Magpie cache: \(time)")
                          : T("Magpie 读取于 \(time)", "Magpie read: \(time)")
        }
        if let upstream {
            let sample = formatter.string(from: upstream.sampledAt)
            text += "\n" + upstream.scopeText + " · " + T("上游采样于 \(sample)", "Upstream sample: \(sample)")
        }
        return text
    }

    var summary: String {
        if isStale(at: Date()) { return T("余量待更新", "Update due") }
        if let upstream {
            if upstream.scope == "shared_pool" { return T("共享 \(upstream.amount)", "Pool \(upstream.amount)") }
            if upstream.unit == "credits" || upstream.unit == "tokens" { return upstream.amount }
        }
        if let balance { return T("余额 \(balance)", "Balance \(balance)") }
        return windows.first ?? "—"
    }

    static func read(_ payload: [String: Any], usage: [String: Any]) -> MagpieAllowance? {
        guard let rows = payload["data"] as? [[String: Any]],
              let providers = usage["providers"] as? [[String: Any]] else { return nil }
        let active = Set(providers.compactMap { row -> String? in
            guard (row["calls"] as? Int ?? 0) > 0 else { return nil }
            return row["id"] as? String
        })
        // Match Magpie's opaque provider/key references in memory only. The
        // gateway-wide "last" flag alone can refer to another app's account.
        var pins: [String: Set<String>] = [:]
        for key in usage["providerKeys"] as? [[String: Any]] ?? [] {
            guard let id = key["provider"] as? String, active.contains(id),
                  let keyID = key["providerKeyId"] as? String, !keyID.isEmpty,
                  (key["calls"] as? Int ?? 0) > 0 else { continue }
            pins[id, default: []].insert("\(id)/\(keyID)")
        }
        let matches = rows.filter { row in
            guard let id = row["provider"] as? String, active.contains(id),
                  (row["from"] as? String ?? "").isEmpty else { return false }
            if let references = pins[id], let pin = row["pin"] as? String, !pin.isEmpty,
               !references.contains(pin) { return false }
            return row["kind"] as? String == "balance" || row["kind"] as? String == "plan"
        }
        let latest = matches.filter { $0["last"] as? Bool == true }
        let candidates = latest.isEmpty && active.count == 1 ? matches : latest
        guard candidates.count == 1, let row = candidates.first,
              let provider = row["provider"] as? String,
              (row["error"] as? String ?? "").isEmpty,
              (row["readError"] as? String ?? "").isEmpty,
              row["readDeferred"] as? Bool != true else { return nil }
        let amount = (row["balance"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let spans = row["windows"] as? [[String: Any]] ?? []
        let monthly = MonthlyQuota(spans)
        let windows = spans.compactMap { span -> String? in
            guard span["notReadSince"] == nil, span["aside"] as? Bool != true,
                  span["text"] as? Bool != true, span["unlimited"] as? Bool != true,
                  let name = span["name"] as? String else { return nil }
            if let balance = span["balance"] as? Double, balance.isFinite {
                let unit = span["unit"] as? String ?? ""
                return "\(name) \(balance.formatted()) \(unit)".trimmingCharacters(in: .whitespaces)
            }
            guard let remaining = span["remaining"] as? Double, (0...100).contains(remaining) else { return nil }
            let percent = Int(remaining.rounded())
            return T("\(name) 余 \(percent)%", "\(name) \(percent)% left")
        }
        var balance = amount.flatMap { ["", "—", "null"].contains($0.lowercased()) ? nil : $0 }
        var upstream: Upstream?
        if let amount, amount.hasPrefix("Remaining "),
           (amount.contains(" · Unit ") || amount.contains(" · Updated ")) {
            guard let sample = Upstream(amount) else { return nil }
            balance = sample.amount
            upstream = sample
        }
        guard balance != nil || !windows.isEmpty || monthly != nil else { return nil }
        let asOf = timestamp(row["asOf"])
        let readAt = timestamp(row["readAt"]) ?? asOf
        guard readAt != nil || (row["readAt"] == nil && row["asOf"] == nil) else { return nil }
        return MagpieAllowance(provider: provider, balance: balance, windows: windows,
                                readAt: readAt, cached: asOf != nil, upstream: upstream, monthly: monthly)
    }
}
struct MagpieUsageSnapshot {
    var available = false
    var allowance: MagpieAllowance?
    var allowanceReadFailed = false
    var todayUnpriced = 0
    var weekUnpriced = 0
    var todayCost: Double?
    var todayInput = 0
    var todayOutput = 0
    var todayCacheRead = 0
    var todayCalls = 0
    var todayErrors = 0
    var monthSpend: Double?
    var weekCost: Double?
    var weekInput = 0
    var weekOutput = 0
    var weekCacheRead = 0
    var weekCalls = 0
    var weekErrors = 0
    var coversCodex = false
    var note: String?
    var totalTokensToday: Int { todayInput + todayOutput }
    var totalTokensWeek: Int { weekInput + weekOutput }
    var todaySpend: Double? { todayUnpriced > 0 ? nil : (todayCalls == 0 ? 0 : todayCost) }
    var weekSpend: Double? { weekUnpriced > 0 ? nil : (weekCalls == 0 ? 0 : weekCost) }
    static func decode(today: [String: Any], week: [String: Any]) -> MagpieUsageSnapshot {
        var snapshot = MagpieUsageSnapshot()
        snapshot.todayUnpriced = today["unpriced"] as? Int ?? 0
        snapshot.weekUnpriced = week["unpriced"] as? Int ?? 0
        let todayTotals = MagpieUsageStore.totals(today)
        let weekTotals = MagpieUsageStore.totals(week)
        snapshot.todayCost = todayTotals.cost
        snapshot.todayInput = todayTotals.input
        snapshot.todayOutput = todayTotals.output
        snapshot.todayCacheRead = todayTotals.cacheRead
        snapshot.todayCalls = todayTotals.calls
        snapshot.todayErrors = todayTotals.errors
        snapshot.weekCost = weekTotals.cost
        snapshot.weekInput = weekTotals.input
        snapshot.weekOutput = weekTotals.output
        snapshot.weekCacheRead = weekTotals.cacheRead
        snapshot.weekCalls = weekTotals.calls
        snapshot.weekErrors = weekTotals.errors
        let agents = week["agents"] as? [[String: Any]] ?? []
        snapshot.coversCodex = agents.contains {
            (($0["id"] as? String)?.caseInsensitiveCompare("codex") == .orderedSame) && number($0["calls"]).map { $0 > 0 } == true
        }
        snapshot.available = true
        return snapshot
    }
    private static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let value = value as? Double, value.isFinite { return value }
        return nil
    }
}
enum MagpieUsageStore {
    static let defaultBaseURL = URL(string: "http://127.0.0.1:3425")!
    static func weekPeriod(_ now: Date, calendar: Calendar = .current) -> String {
        period(from: CCSwitchUsageStore.weekStart(now, calendar: calendar), to: now, calendar: calendar)
    }
    static func period(from start: Date, to now: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return "\(formatter.string(from: start))..\(formatter.string(from: now))"
    }
    static func monthSpend(_ payload: [String: Any], expectedPeriod: String) -> Double? {
        guard payload["period"] as? String == expectedPeriod,
              let calls = payload["calls"] as? Int, calls >= 0,
              (payload["unpriced"] as? Int ?? 0) == 0 else { return nil }
        return calls == 0 ? 0 : number(payload["cost"])
    }
    static func read(baseURL: URL = defaultBaseURL, includeMonth: Bool = false) -> MagpieUsageSnapshot {
        let now = Date()
        let period = weekPeriod(now)
        guard let today = fetch("usage", period: "today", baseURL: baseURL),
              let week = fetch("usage", period: period, baseURL: baseURL),
              week["period"] as? String == period else {
            var unavailable = MagpieUsageSnapshot()
            unavailable.note = T("Magpie 本地用量不可用", "Magpie local usage unavailable")
            return unavailable
        }
        var snapshot = MagpieUsageSnapshot.decode(today: today, week: week)
        let activity = snapshot.todayCalls > 0 ? today : week
        if let providers = activity["providers"] as? [[String: Any]], !providers.isEmpty {
            if let quotas = fetch("quotas", baseURL: baseURL) {
                snapshot.allowance = MagpieAllowance.read(quotas, usage: activity)
            } else {
                snapshot.allowanceReadFailed = true
            }
        }
        if includeMonth {
            let start = BudgetPeriod.monthStart(now, calendar: .current)
            let range = self.period(from: start, to: now, calendar: .current)
            let monthly = range == period ? week : fetch("usage", period: range, baseURL: baseURL)
            snapshot.monthSpend = monthly.flatMap { monthSpend($0, expectedPeriod: range) }
        }
        return snapshot
    }
    static func totals(_ payload: [String: Any]) -> (cost: Double?, input: Int, output: Int, cacheRead: Int, calls: Int, errors: Int) {
        (number(payload["cost"]),
         Int(number(payload["input"]) ?? 0),
         Int(number(payload["output"]) ?? 0),
         Int(number(payload["cache_read"]) ?? 0),
         Int(number(payload["calls"]) ?? 0),
         Int(number(payload["errors"]) ?? 0))
    }
    private static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let value = value as? Double, value.isFinite { return value }
        return nil
    }
    private static func fetch(_ endpoint: String, period: String? = nil, baseURL: URL) -> [String: Any]? {
        guard var components = URLComponents(url: baseURL.appendingPathComponent("v1/magpie/\(endpoint)"),
                                             resolvingAgainstBaseURL: false) else { return nil }
        if let period { components.queryItems = [URLQueryItem(name: "period", value: period)] }
        guard let url = components.url else { return nil }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 3
        config.timeoutIntervalForResource = 4
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var result: [String: Any]?
        let lock = NSLock()
        let semaphore = DispatchSemaphore(value: 0)
        session.dataTask(with: URLRequest(url: url)) { data, response, error in
            if error == nil,
               let response = response as? HTTPURLResponse,
               response.statusCode == 200,
               let data,
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                lock.lock()
                result = object
                lock.unlock()
            }
            semaphore.signal()
        }.resume()
        guard semaphore.wait(timeout: .now() + 4) == .success else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return result
    }
}
// A local observation is a completed request, never a synthetic model call.
struct APIObservation: Equatable {
    enum Source: String { case magpie = "Magpie", ccSwitch = "cc-switch" }
    let source: Source
    let provider: String
    let time: Date
    let status: Int
    let firstTokenMS: Int?

    var title: String {
        switch provider.lowercased() {
        case let id where id.hasPrefix("relay"): return "Relay API"
        case let id where id.hasPrefix("momenta"): return "Momenta"
        case "openai": return "OpenAI"
        case "deepseek": return "DeepSeek"
        default: return "API"
        }
    }
    var succeeded: Bool { (200..<300).contains(status) }
    var state: ProbeState { succeeded ? .normal : .failed }
    var value: String {
        if succeeded { return L("正常") }
        switch status {
        case 0: return L("未连通")
        case 401: return T("认证失败", "Auth error")
        case 402: return T("余额不足", "Payment")
        case 403: return T("无权限", "Denied")
        case 408, 504: return T("超时", "Timeout")
        case 429: return T("限流", "Limited")
        default: return "HTTP \(status)"
        }
    }
    var detail: String {
        let timestamp = time.formatted(date: .omitted, time: .standard)
        let result = status == 0 ? value : "HTTP \(status)"
        var parts = [source.rawValue, title, T("最近请求 \(timestamp)", "Last request \(timestamp)"), result]
        if succeeded, let ms = firstTokenMS, ms > 0 {
            let duration = ms >= 1000
                ? String(format: "%.1f", Double(ms) / 1000) + T(" 秒", " s")
                : "\(ms) ms"
            parts.append(T("首个 token 等待 \(duration)", "Time to first token \(duration)"))
        } else if !succeeded && value != result { parts.append(value) }
        return parts.joined(separator: " · ")
    }
    func isRecent(at now: Date) -> Bool {
        (0..<300).contains(now.timeIntervalSince(time))
    }

    // Decode only usage metadata. The final line may still be in flight.
    private struct MagpieRow: Decodable {
        let provider: String
        let t: String
        let status: Int
        let ms: Int?
        let ttft_ms: Int?
        let host: String?
        let canceled: Bool?
    }
    static func magpie(from url: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/magpie/usage.jsonl"), now: Date = Date()) -> APIObservation? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        let limit = 32 * 1024
        guard let end = try? file.seekToEnd() else { return nil }
        let offset = end > limit ? end - UInt64(limit) : 0
        guard (try? file.seek(toOffset: offset)) != nil,
              let data = try? file.read(upToCount: limit) else { return nil }
        let decoder = JSONDecoder()
        let lines = data.split(separator: 10, omittingEmptySubsequences: false).dropLast()
        var latest: APIObservation?
        for line in lines.dropFirst(offset == 0 ? 0 : 1).reversed() {
            guard let row = try? decoder.decode(MagpieRow.self, from: line),
                  row.canceled != true, row.status != 499, !row.provider.isEmpty,
                  let start = MagpieAllowance.timestamp(row.t) else { continue }
            let completed = start.addingTimeInterval(Double(row.ms ?? 0) / 1000)
            guard completed <= now, completed > (latest?.time ?? .distantPast) else { continue }
            let host = row.host?.lowercased().split(separator: ":").first
            let official = host == "chatgpt.com" || host?.hasSuffix(".chatgpt.com") == true
            let provider = official ? "chatgpt" : row.provider
            let sample = APIObservation(source: .magpie, provider: provider, time: completed,
                                        status: row.status, firstTokenMS: row.ttft_ms)
            if sample.isRecent(at: now) { latest = sample }
        }
        return latest
    }
    static func ccSwitch(from url: URL = CCSwitchUsageStore.defaultDatabaseURL, now: Date = Date()) -> APIObservation? {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        let sql = """
        SELECT provider_id, created_at, status_code, first_token_ms
        FROM proxy_request_logs
        WHERE data_source = 'proxy' AND created_at BETWEEN ?1 AND ?2 AND status_code != 499
        ORDER BY created_at DESC, rowid DESC LIMIT 1
        """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_double(stmt, 1, now.timeIntervalSince1970 - 300)
        sqlite3_bind_double(stmt, 2, now.timeIntervalSince1970)
        guard sqlite3_step(stmt) == SQLITE_ROW, let id = sqlite3_column_text(stmt, 0) else { return nil }
        let time = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1))
        let sample = APIObservation(source: .ccSwitch, provider: String(cString: id), time: time,
                                    status: Int(sqlite3_column_int(stmt, 2)), firstTokenMS: Int(sqlite3_column_int(stmt, 3)))
        return sample.isRecent(at: now) ? sample : nil
    }
    static func latest(magpie: Bool, ccSwitch: Bool) -> APIObservation? {
        let now = Date()
        let samples = [magpie ? Self.magpie(now: now) : nil, ccSwitch ? Self.ccSwitch(now: now) : nil]
        guard let newest = samples.compactMap({ $0 }).max(by: { $0.time < $1.time }),
              newest.provider.lowercased() != "chatgpt" else { return nil }
        return newest
    }
}

// No auth, cookies, local proxy config or session data are used for this probe.
// URLSession follows the system networking configuration; no proxy settings are changed.
enum ProbeTarget: CaseIterable {
    case chatGPT, google
    var name: String { self == .chatGPT ? "ChatGPT" : "Google" }
    var url: URL { URL(string: self == .chatGPT ? "https://chatgpt.com/cdn-cgi/trace" : "https://www.google.com/generate_204")! }
    var expectedStatus: Int { self == .chatGPT ? 200 : 204 }
    func accepts(_ response: HTTPURLResponse) -> Bool {
        response.statusCode == expectedStatus && response.url?.scheme == "https" && response.url?.host == url.host
    }
}
func probe(_ target: ProbeTarget = .chatGPT) -> Int? {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 6; config.timeoutIntervalForResource = 8
    config.httpCookieStorage = nil; config.urlCredentialStorage = nil
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    var request = URLRequest(url: target.url)
    request.httpMethod = "GET"; request.cachePolicy = .reloadIgnoringLocalCacheData
    let semaphore = DispatchSemaphore(value: 0)
    let start = Date(); var milliseconds: Int?
    let lock=NSLock()
    session.dataTask(with: request) { _, response, error in
        if error == nil, let response = response as? HTTPURLResponse,
           target.accepts(response) {
            // Validate the target response. Discard the body; never log or save it.
            lock.lock();milliseconds = Int(Date().timeIntervalSince(start) * 1000);lock.unlock()
        }
        semaphore.signal()
    }.resume()
    guard semaphore.wait(timeout: .now()+9) == .success else { return nil }
    lock.lock();defer { lock.unlock() };return milliseconds
}
struct FailureReminder {
    var failures = 0
    var successes = 0
    var notified = false
    var lastAlert = Date.distantPast
    mutating func record(reachable: Bool, now: Date = Date()) -> Bool {
        if reachable {
            failures = 0
            successes += 1
            if successes >= 3 { notified = false }
            return false
        }
        successes = 0
        failures += 1
        guard failures >= 2, !notified, now.timeIntervalSince(lastAlert) >= 1800 else { return false }
        notified = true
        lastAlert = now
        return true
    }
}
enum ProbeState: Equatable {
    case unknown, normal, slow, failed
    static func state(checked: Bool, latency: Int?, threshold: Int) -> ProbeState {
        guard checked else { return .unknown }
        guard let latency = latency else { return .failed }
        return latency > threshold ? .slow : .normal
    }
    var color: NSColor {
        switch self {
        case .unknown: return .aidockSecondary
        case .normal: return .systemGreen
        case .slow: return .systemOrange
        case .failed: return .systemRed
        }
    }
}
enum LampStyle: Equatable {
    case hollow, white, gray, neutral, green, orange, red
    static func resolve(state: ProbeState, monochrome: Bool, persistentFailure: Bool) -> LampStyle {
        if monochrome {
            if state == .unknown { return .hollow }
            switch state {
            case .normal: return .white
            case .slow: return .gray
            case .failed: return .red
            case .unknown: return .hollow
            }
        }
        switch state {
        case .unknown: return .neutral
        case .normal: return .green
        case .slow: return .orange
        case .failed: return .red
        }
    }
    var color: NSColor {
        switch self {
        case .hollow, .white: return .white
        case .gray: return NSColor(white: 0.55, alpha: 1)
        case .neutral: return .aidockSecondary
        case .green: return .systemGreen
        case .orange: return .systemOrange
        case .red: return .systemRed
        }
    }
}
struct LampAnimationPlan {
    static let transitionDuration: TimeInterval = 0.36
    static let flashDuration: TimeInterval = 0.28
    static let framesPerSecond = 60.0
    static func shouldFlash(target: LampStyle, monochrome: Bool) -> Bool {
        target == .red && !monochrome
    }
    static func eased(_ progress: CGFloat) -> CGFloat {
        let p = min(1, max(0, progress))
        return p * p * (3 - 2 * p)
    }
    static func flashAlpha(_ progress: CGFloat) -> CGFloat {
        1 - 0.55 * sin(.pi * min(1, max(0, progress)))
    }
}
func blendedColor(from: NSColor, to: NSColor, progress: CGFloat) -> NSColor {
    let a = from.usingColorSpace(.deviceRGB) ?? from
    let b = to.usingColorSpace(.deviceRGB) ?? to
    let p = LampAnimationPlan.eased(progress)
    return NSColor(deviceRed: a.redComponent + (b.redComponent - a.redComponent) * p,
                   green: a.greenComponent + (b.greenComponent - a.greenComponent) * p,
                   blue: a.blueComponent + (b.blueComponent - a.blueComponent) * p,
                   alpha: a.alphaComponent + (b.alphaComponent - a.alphaComponent) * p)
}
func persistentProbeFailure(_ failures: [Bool]) -> Bool {
    failures.count >= 2 && failures.suffix(2).allSatisfy { $0 }
}
func statusIcon(remaining: Double?, state: ProbeState, monochrome: Bool = false, persistentFailure: Bool = false,
                animatedLampColor: NSColor? = nil, animatedLampAlpha: CGFloat = 1) -> NSImage {
    let lamp = LampStyle.resolve(state: state, monochrome: monochrome, persistentFailure: persistentFailure)
    let image = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { _ in
        let center = NSPoint(x: 10, y: 10)
        let ring = NSBezierPath()
        ring.appendArc(withCenter: center, radius: 8, startAngle: 225, endAngle: -45, clockwise: true)
        ring.lineWidth = 2; ring.lineCapStyle = .round
        NSColor.labelColor.withAlphaComponent(remaining == nil ? 0.5 : 0.2).setStroke()
        if remaining == nil { ring.setLineDash([1.5, 2], count: 2, phase: 0) }
        ring.stroke()
        if let remaining = remaining, remaining > 0 {
            NSColor.labelColor.withAlphaComponent(0.95).setStroke()
            let arc = NSBezierPath(); arc.lineWidth = 2; arc.lineCapStyle = .round
            arc.appendArc(withCenter: center, radius: 8,
                          startAngle: 225, endAngle: 225 - CGFloat(min(1, remaining) * 270), clockwise: true)
            arc.stroke()
        }
        let light = NSBezierPath(ovalIn: NSRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6))
        if lamp == .hollow && animatedLampColor == nil {
            lamp.color.setStroke(); light.lineWidth = 1; light.stroke()
        } else {
            (animatedLampColor ?? lamp.color).withAlphaComponent(animatedLampAlpha).setFill(); light.fill()
            NSColor.labelColor.withAlphaComponent(0.3).setStroke(); light.lineWidth = 0.5; light.stroke()
        }
        return true
    }
    image.isTemplate = false // Preserve the green/orange/red lamp.
    return image
}
func probeLabel(_ name: String, checked: Bool, latency: Int?, threshold: Int) -> String {
    guard checked else { return "●  \(name)  — · \(L("检测中"))" }
    guard let latency = latency else { return "●  \(name)  — · \(L("未连通"))" }
    return "●  \(name)  \(latency) ms · \(latency > threshold ? L("偏慢") : L("正常"))"
}
func frameKeepingTopEdge(_ frame: NSRect, topEdge: CGFloat) -> NSRect {
    var aligned = frame
    aligned.origin.y = topEdge - aligned.height
    return aligned
}
func vibrantPanelAppearance(matching appearance: NSAppearance) -> NSAppearance {
    let name = appearance.bestMatch(from: [.darkAqua, .aqua])
    return NSAppearance(named: name == .darkAqua ? .vibrantDark : .vibrantLight)
        ?? appearance
}
func baseAquaAppearance(matching appearance: NSAppearance) -> NSAppearance {
    let name = appearance.bestMatch(from: [.darkAqua, .aqua]) ?? .aqua
    return NSAppearance(named: name) ?? appearance
}
func usageCardFillColor(for appearance: NSAppearance) -> NSColor {
    let base = baseAquaAppearance(matching: appearance)
    let isDark = base.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    var resolved = NSColor.white.withAlphaComponent(isDark ? 0.07 : 0.2)
    base.performAsCurrentDrawingAppearance {
        let color = isDark ? NSColor.labelColor : NSColor.controlBackgroundColor
        let component = color.usingColorSpace(.deviceRGB) ?? color
        resolved = component.withAlphaComponent(isDark ? 0.07 : 0.2)
    }
    return resolved
}
func usageCardBorderColor(for appearance: NSAppearance) -> NSColor {
    var resolved = NSColor.separatorColor
    baseAquaAppearance(matching: appearance).performAsCurrentDrawingAppearance {
        resolved = NSColor.separatorColor.usingColorSpace(.deviceRGB)
            ?? NSColor.separatorColor
    }
    return resolved
}
func usageTrackFillColor(for appearance: NSAppearance) -> NSColor {
    var resolved = NSColor.quaternaryLabelColor
    baseAquaAppearance(matching: appearance).performAsCurrentDrawingAppearance {
        resolved = NSColor.quaternaryLabelColor.usingColorSpace(.deviceRGB)
            ?? NSColor.quaternaryLabelColor
    }
    return resolved
}
func panelSeparatorColor(for appearance: NSAppearance) -> NSColor {
    let isDark = baseAquaAppearance(matching: appearance)
        .bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    // Native dark menus use a translucent white hairline. `NSBox.separator`
    // resolves nearly black over the HUD material, so resolve it explicitly.
    return isDark
        ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.14)
        : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.12)
}
func statusItemViewScreenFrame(_ statusView: NSView) -> NSRect? {
    guard let window = statusView.window else { return nil }
    let frameInWindow = statusView.convert(statusView.bounds, to: nil)
    let frame = window.convertToScreen(frameInWindow)
    guard frame.width > 0, frame.height > 0 else { return nil }
    return frame
}
func centeredFrame(around target: NSRect, size: NSSize) -> NSRect {
    NSRect(
        x: target.midX - size.width / 2,
        y: target.midY - size.height / 2,
        width: size.width,
        height: size.height
    )
}
enum StatusSelectionGeometry {
    // One geometry drives both the visible fill and its transparent click
    // target. The status-item host is one level above `.statusBar`; the fill
    // sits above the host and the click target above the fill.
    static let size = NSSize(width: 36, height: 24)
    static let selectionLevel = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
    static let clickTargetLevel = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)

    static func frame(around statusView: NSView) -> NSRect? {
        statusItemViewScreenFrame(statusView).map {
            centeredFrame(around: $0, size: size)
        }
    }
}
final class PanelBackgroundView: NSVisualEffectView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        isEmphasized = false
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }
}
final class PanelChromeView: NSView {
    static let cornerRadius: CGFloat = 18

    let materialView = PanelBackgroundView(frame: .zero)
    let contentHost = NSView(frame: .zero)

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(materialView)
        addSubview(contentHost)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    func setContentSize(_ size: NSSize) {
        setFrameSize(size)
        materialView.frame = NSRect(origin: .zero, size: size)
        contentHost.frame = NSRect(origin: .zero, size: size)
        materialView.maskImage = panelMaskImage(bodySize: size)
    }

    private func panelMaskImage(bodySize: NSSize) -> NSImage {
        return NSImage(size: bodySize, flipped: false) { _ in
            NSColor.black.setFill()
            let body = NSRect(origin: .zero, size: bodySize)
            NSBezierPath(roundedRect: body, xRadius: Self.cornerRadius, yRadius: Self.cornerRadius).fill()
            return true
        }
    }
}
final class UsageCardView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsDisplay = true
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
        usageCardFillColor(for: effectiveAppearance).setFill()
        path.fill()
        usageCardBorderColor(for: effectiveAppearance).setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}
final class UsageTrackBackgroundView: NSView {
    convenience init(y: CGFloat, remaining: Double, description: String) {
        self.init(frame: NSRect(x: 18, y: y, width: 272, height: 6))
        toolTip = description
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityLabel(description)
        setAccessibilityValue(remaining)
        setAccessibilityMinValue(0)
        setAccessibilityMaxValue(1)
        let fill = NSView(frame: NSRect(x: 0, y: 0, width: bounds.width * remaining, height: bounds.height))
        fill.wantsLayer = true
        fill.layer?.cornerRadius = bounds.height / 2
        fill.layer?.backgroundColor = (remaining <= 0 ? NSColor.systemRed : remaining <= 0.2 ? NSColor.systemOrange : NSColor.controlAccentColor).cgColor
        addSubview(fill)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        usageTrackFillColor(for: effectiveAppearance).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    }
}
final class PanelSeparatorView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }
    override var isOpaque: Bool { false }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        panelSeparatorColor(for: effectiveAppearance).setFill()
        NSBezierPath(rect: bounds).fill()
    }
}
final class HoverButton: NSButton {
    private var hoverTrackingArea: NSTrackingArea?
    private var isHovering = false

    override func updateTrackingAreas() {
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let trackingArea = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(trackingArea)
        hoverTrackingArea = trackingArea
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        setHovering(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHovering(false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    private func setHovering(_ hovering: Bool) {
        guard isHovering != hovering else { return }
        isHovering = hovering
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        usageCardFillColor(for: effectiveAppearance).setFill()
        path.fill()
        if isHovering || isHighlighted {
            NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.23 : 0.12).setFill()
            path.fill()
        }
        usageCardBorderColor(for: effectiveAppearance).setStroke()
        path.lineWidth = 1
        path.stroke()
        var content = bounds
        if let image, let font, !title.isEmpty {
            let textWidth = (title as NSString).size(withAttributes: [.font: font]).width
            let width = min(bounds.width, ceil(textWidth + image.size.width + 26))
            content = bounds.insetBy(dx: (bounds.width - width) / 2, dy: 0)
        }
        cell?.drawInterior(withFrame: content, in: self)
    }
}
final class StatusItemView: NSView {
    var onAccessibilityPress: (() -> Void)?
    var iconImage: NSImage? { didSet { needsDisplay = true } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    // The transparent status click target handles pointer input. Keeping this
    // view out of hit testing prevents the status-item host from entering its
    // own pressed state and drawing a second, differently sized backdrop.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let iconImage else { return }
        let size = iconImage.size
        let iconRect = NSRect(
            x: (bounds.width - size.width) / 2,
            y: (bounds.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
        iconImage.draw(in: iconRect)
    }

    override func accessibilityPerformPress() -> Bool {
        onAccessibilityPress?()
        return true
    }
}
final class StatusSelectionFillView: NSView {
    // The menu-bar backdrop is independent of the app's light/dark appearance.
    // A fixed light fill avoids resolving labelColor to black in light mode.
    static let fillColor = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.18)

    override func draw(_ dirtyRect: NSRect) {
        Self.fillColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    }
}
final class StatusSelectionWindow: NSPanel {
    private let fillView = StatusSelectionFillView(
        frame: NSRect(origin: .zero, size: StatusSelectionGeometry.size)
    )

    init() {
        super.init(
            contentRect: NSRect(origin: .zero, size: StatusSelectionGeometry.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = StatusSelectionGeometry.selectionLevel
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        contentView = fillView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(around statusView: NSView) {
        guard let frame = StatusSelectionGeometry.frame(around: statusView) else { hide(); return }
        setFrame(frame, display: false)
        fillView.needsDisplay = true
        orderFrontRegardless()
    }

    func hide() {
        orderOut(nil)
    }
}
final class StatusClickView: NSView {
    var onClick: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }
}
final class StatusClickWindow: NSPanel {
    private let clickView = StatusClickView(
        frame: NSRect(origin: .zero, size: StatusSelectionGeometry.size)
    )

    var onClick: (() -> Void)? {
        get { clickView.onClick }
        set { clickView.onClick = newValue }
    }

    init() {
        super.init(
            contentRect: NSRect(origin: .zero, size: StatusSelectionGeometry.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = StatusSelectionGeometry.clickTargetLevel
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        ignoresMouseEvents = false
        isReleasedWhenClosed = false
        contentView = clickView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(around statusView: NSView) {
        guard let frame = StatusSelectionGeometry.frame(around: statusView) else {
            orderOut(nil)
            return
        }
        setFrame(frame, display: false)
        clickView.frame = NSRect(origin: .zero, size: StatusSelectionGeometry.size)
        orderFrontRegardless()
    }
}
final class StatusPanelWindow: NSPanel {
    var cancelAction: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { cancelAction?() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { cancelAction?(); return }
        super.keyDown(with: event)
    }
}
final class StatusPanel: NSObject, NSWindowDelegate {
    // Native menu extras leave about 5 pt between the menu bar and the panel's
    // visible edge. Keep that gap as one geometry constant.
    static let menuBarGap: CGFloat = 5
    private static let iconLeftInset: CGFloat = 27

    let window: StatusPanelWindow
    private let chrome = PanelChromeView()
    var contentViewController: NSViewController?
    var onClose: (() -> Void)?
    var anchorX: CGFloat?
    private var storedContentSize = NSSize(width: 320, height: 292)
    private var lastDismissedAt = Date.distantPast

    var isShown: Bool { window.isVisible }
    var wasDismissedRecently: Bool { Date().timeIntervalSince(lastDismissedAt) < 0.2 }
    var contentSize: NSSize {
        get { storedContentSize }
        set {
            storedContentSize = newValue
            let previousTop = window.frame.maxY
            installContentIfNeeded()
            chrome.setContentSize(newValue)
            window.setContentSize(chrome.frame.size)
            if isShown {
                window.setFrameOrigin(frameKeepingTopEdge(window.frame, topEdge: previousTop).origin)
            }
        }
    }

    override init() {
        window = StatusPanelWindow(
            contentRect: NSRect(origin: .zero, size: NSSize(width: 320, height: 292)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .statusBar
        window.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        window.animationBehavior = .none
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = chrome
        chrome.setContentSize(storedContentSize)
        window.setContentSize(chrome.frame.size)
        window.cancelAction = { [weak self] in self?.performClose(nil) }
    }

    func show(relativeTo _: NSRect, of positioningView: NSView, preferredEdge _: NSRectEdge) {
        guard contentViewController?.view != nil else { return }
        installContentIfNeeded()
        chrome.setContentSize(storedContentSize)
        window.setContentSize(chrome.frame.size)

        if let itemFrame = statusItemViewScreenFrame(positioningView) {
            window.appearance = vibrantPanelAppearance(matching: NSApp.effectiveAppearance)
            anchorX = itemFrame.midX
        } else {
            window.appearance = nil
            let accessibilityAnchor = positioningView.accessibilityFrame()
            if accessibilityAnchor.width > 0, accessibilityAnchor.height > 0 {
                anchorX = accessibilityAnchor.midX
            } else {
                let mouse = NSEvent.mouseLocation
                if let mouseScreen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }),
                   mouse.y >= mouseScreen.visibleFrame.maxY - 12 {
                    anchorX = mouse.x
                }
            }
        }
        guard let resolvedAnchorX = anchorX else { return }
        let targetScreen = NSScreen.screens.first {
            $0.frame.contains(NSPoint(x: resolvedAnchorX, y: $0.visibleFrame.maxY))
        } ?? NSScreen.main
        let visible = targetScreen?.visibleFrame ?? .zero
        let width = storedContentSize.width
        let height = chrome.frame.height
        let minX = visible.minX + 8
        let maxX = visible.maxX - width - 8
        let preferredX = resolvedAnchorX - Self.iconLeftInset
        let fallbackX = resolvedAnchorX - width + Self.iconLeftInset
        let x = preferredX <= maxX
            ? max(preferredX, minX)
            : fallbackX >= minX ? fallbackX : min(max(preferredX, minX), maxX)
        let frame = NSRect(x: x, y: visible.maxY - Self.menuBarGap - height, width: width, height: height)
        window.setFrame(frame, display: false)
        window.makeKeyAndOrderFront(nil)
    }

    private func installContentIfNeeded() {
        guard let contentView = contentViewController?.view else { return }
        contentView.setFrameSize(storedContentSize)
        if contentView.superview !== chrome.contentHost {
            contentView.removeFromSuperview()
            chrome.contentHost.addSubview(contentView)
        }
    }

    func performClose(_ sender: Any?) {
        guard window.isVisible else { return }
        lastDismissedAt = Date()
        window.orderOut(nil)
        onClose?()
    }

    func windowDidResignKey(_ notification: Notification) {
        guard window.isVisible else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window.isVisible, !self.window.isKeyWindow else { return }
            self.performClose(nil)
        }
    }
}
final class RefreshGlyphButton: NSButton {
    enum Phase { case idle, running, success, failure }
    private let glyph = CALayer()
    private var phase: Phase = .idle
    private var rotationStarted: CFTimeInterval?
    private var renderedAppearance: NSAppearance.Name?
    private var renderedScale: CGFloat = 0
    var fixedSymbol: String? { didSet { renderedAppearance=nil; update(.idle) } }
    // Read-only geometry used by the window-backed animation regression harness.
    var animationLayerForValidation: CALayer { glyph }
    var drawingScale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); update(phase) }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        update(phase)
    }
    override init(frame:NSRect) {
        super.init(frame:frame)
        title="";isBordered=false;wantsLayer=true
        // Animate an owned child layer, never an AppKit-managed view backing layer.
        glyph.bounds = CGRect(x:0,y:0,width:32,height:32)
        glyph.anchorPoint = CGPoint(x:0.5,y:0.5)
        glyph.position = CGPoint(x:16,y:16)
        glyph.contentsGravity = .resizeAspect
        layer?.addSublayer(glyph)
        update(.idle)
    }
    required init?(coder:NSCoder) { fatalError("init(coder:) is unsupported") }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { glyph.removeAllAnimations() }
        else {
            // The same button instance is reused across dashboard and settings
            // rebuilds. Force a fresh raster when it is attached to a new window
            // so a detached render cannot leave a blank toolbar slot.
            renderedAppearance = nil
            renderedScale = 0
            update(phase)
        }
    }
    var isSpinning: Bool { glyph.animation(forKey:"rotation") != nil }
    func forceRedraw() {
        renderedAppearance = nil
        renderedScale = 0
        update(phase)
    }
    func hasFixedRotationCenter()->Bool {
        glyph.bounds == CGRect(x:0,y:0,width:32,height:32) && glyph.position == CGPoint(x:16,y:16) && glyph.anchorPoint == CGPoint(x:0.5,y:0.5) && CATransform3DIsIdentity(layer!.transform)
    }
    // The visible arc, not the symbol's asymmetric ink bounds, defines the pivot.
    static let arcCenter = NSPoint(x:16,y:16)
    static let arcRadius: CGFloat = 6.5
    static let refreshOpticalScale: CGFloat = 0.9375
    static var renderedArcRadius: CGFloat { arcRadius * refreshOpticalScale }
    static func drawRefreshArrow() {
        let path=NSBezierPath()
        path.appendArc(withCenter:arcCenter,radius:arcRadius,startAngle:-45,endAngle:45,clockwise:true)
        let q=CGFloat(1 / sqrt(2.0))
        let tip=NSPoint(x:arcCenter.x+arcRadius*q,y:arcCenter.y+arcRadius*q)
        // A balanced 90-degree arrowhead, tangent to the circle. Stroke both
        // subpaths in ONE pass: no double alpha/round-cap overpainting at the tip.
        path.move(to:NSPoint(x:tip.x,y:tip.y+4.6*q))
        path.line(to:tip)
        path.line(to:NSPoint(x:tip.x-4.6*q,y:tip.y))
        path.lineWidth=1.2;path.lineCapStyle = .round;path.lineJoinStyle = .round
        NSColor.labelColor.setStroke();path.stroke()
    }
    static func raster(symbol: String?, scale: CGFloat, appearance: NSAppearance) -> CGImage? {
        let pixels=Int(32*scale)
        guard let context=CGContext(data:nil,width:pixels,height:pixels,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x:scale,y:scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=NSGraphicsContext(cgContext:context,flipped:false)
        appearance.performAsCurrentDrawingAppearance {
            if let name=symbol,
               let image=NSImage(systemSymbolName:name,accessibilityDescription:nil)?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize:14,weight:.regular)) {
                context.saveGState()
                let size=image.size
                image.draw(in:NSRect(x:(32-size.width)/2,y:(32-size.height)/2,width:size.width,height:size.height))
                NSColor.labelColor.setFill()
                NSRect(x:0,y:0,width:32,height:32).fill(using:.sourceIn)
                context.restoreGState()
            } else {
                context.saveGState()
                context.translateBy(x:16,y:16)
                context.scaleBy(x:refreshOpticalScale,y:refreshOpticalScale)
                context.translateBy(x:-16,y:-16)
                drawRefreshArrow()
                context.restoreGState()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        if symbol == "power", let native=context.makeImage() {
            // Scale the resolved image: re-drawing SF Symbols at fractional font
            // sizes can hint to a smaller rather than larger optical outline.
            context.clear(CGRect(x:0,y:0,width:32,height:32))
            context.interpolationQuality = .high
            context.translateBy(x:16,y:16)
            context.scaleBy(x:1.0345,y:1.0345)
            context.draw(native,in:CGRect(x:-16,y:-16,width:32,height:32))
        }
        return context.makeImage()
    }
    func update(_ next:Phase) {
        let symbol = fixedSymbol ?? (next == .success ? "checkmark" : next == .failure ? "exclamationmark.circle" : nil)
        let scale=drawingScale
        isEnabled = next != .running
        // Keep the same semantic tint as the other toolbar symbols while disabled.
        glyph.opacity = 1
        let text = next == .running ? L("正在刷新") : next == .success ? L("刷新完成") : next == .failure ? L("刷新完成，部分数据未获取") : L("刷新额度与连接状态")
        if fixedSymbol == nil { toolTip=text;setAccessibilityLabel(text) }
        guard next != phase || glyph.contents == nil || renderedAppearance != effectiveAppearance.name || renderedScale != scale || (next == .running && !isSpinning) else { return }
        renderedAppearance = effectiveAppearance.name
        renderedScale=scale
        if next == .running && phase != .running { rotationStarted = CACurrentMediaTime() }
        if next != .running { rotationStarted = nil }
        let reduce=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        glyph.removeAllAnimations()
        CATransaction.begin();CATransaction.setDisableActions(true)
        glyph.transform=CATransform3DIdentity
        glyph.contentsScale=scale
        glyph.contents=Self.raster(symbol:symbol,scale:scale,appearance:effectiveAppearance)
        CATransaction.commit()
        // Completion symbols crossfade; the refresh arc keeps a geometric pivot.
        if !reduce && next != .running && fixedSymbol == nil {
            let transition=CATransition()
            transition.type = .fade;transition.duration=0.28
            transition.timingFunction=CAMediaTimingFunction(name:.easeInEaseOut)
            glyph.add(transition,forKey:"symbolTransition")
        }
        if !reduce && next == .running {
            let spin=CABasicAnimation(keyPath:"transform.rotation.z")
            let angle = 2 * Double.pi * ((CACurrentMediaTime() - (rotationStarted ?? CACurrentMediaTime())) / 1.1).truncatingRemainder(dividingBy:1)
            spin.fromValue=angle;spin.toValue = angle + 2*Double.pi
            spin.duration=1.1;spin.repeatCount = .infinity
            spin.timingFunction=CAMediaTimingFunction(name:.linear)
            glyph.add(spin,forKey:"rotation")
        }
        phase=next
    }
}
struct ProxyAppChoice {
    static let key = "proxyApplicationBookmark"
    static func resolve(defaults: UserDefaults = AppPreferences.store) -> URL? {
        if let data = defaults.data(forKey:key) {
            var stale = false
            guard let url = try? URL(resolvingBookmarkData:data, options:[.withoutUI, .withoutMounting], relativeTo:nil, bookmarkDataIsStale:&stale), valid(url) else { return nil }
            if stale, let renewed = try? url.bookmarkData(options:[], includingResourceValuesForKeys:nil, relativeTo:nil) { defaults.set(renewed, forKey:key) }
            return url
        }
        let fallback = URL(fileURLWithPath:"/Applications/Clash Verge.app")
        return valid(fallback) ? fallback : nil
    }
    static func valid(_ url:URL) -> Bool {
        url.pathExtension.lowercased() == "app" && Bundle(url:url)?.executableURL.map { FileManager.default.isExecutableFile(atPath:$0.path) } == true
    }
    static func name(_ url:URL) -> String { FileManager.default.displayName(atPath:url.path).replacingOccurrences(of:".app",with:"") }
    static func matches(_ application: NSRunningApplication) -> Bool {
        guard let expected = resolve()?.standardizedFileURL else { return false }
        if application.bundleURL?.standardizedFileURL == expected { return true }
        if let bundleID = Bundle(url: expected)?.bundleIdentifier,
           application.bundleIdentifier == bundleID { return true }
        let applicationName = application.bundleURL?.deletingPathExtension().lastPathComponent
        return applicationName?.caseInsensitiveCompare(expected.deletingPathExtension().lastPathComponent) == .orderedSame
    }
    static func isRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains(where: matches)
    }
}
struct CodexApp {
    static let bundleIdentifiers = ["com.openai.codex"]
    static func resolve() -> URL? {
        let candidates = [
            URL(fileURLWithPath: "/Applications/ChatGPT.app"),
            URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications/ChatGPT.app"),
        ]
        if let installed = candidates.first(where: ProxyAppChoice.valid) { return installed }
        return bundleIdentifiers.lazy.compactMap {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
        }.first
    }
    static func matches(_ application: NSRunningApplication) -> Bool {
        if bundleIdentifiers.contains(application.bundleIdentifier ?? "") { return true }
        guard let expected = resolve()?.standardizedFileURL else { return false }
        return application.bundleURL?.standardizedFileURL == expected
    }
    static func isRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains(where: matches)
    }
}
// Wake can post more than one notification for a single lid/screen burst.
// Refresh once per burst instead of once per notification.
// cc-switch is installed as a normal .app; find it by display name so the
// launcher works regardless of the exact bundle identifier or case.
struct CCSwitchApp {
    static let bundleIdentifiers = [
        "com.ccswitch.desktop",
        "com.farion.cc-switch",
        "com.ccswitch.app",
        "com.cc-switch.app",
    ]
    static func resolve() -> URL? {
        let fm = FileManager.default
        for dir in ["/Applications", NSHomeDirectory() + "/Applications"] {
            guard let names = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for name in names where name.lowercased().hasSuffix(".app") {
                let lower = name.lowercased()
                guard lower.hasPrefix("cc switch") || lower.hasPrefix("cc-switch") else { continue }
                let url = URL(fileURLWithPath: dir).appendingPathComponent(name)
                if ProxyAppChoice.valid(url) { return url }
            }
        }
        for id in bundleIdentifiers {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return url }
        }
        return nil
    }
    static func matches(_ application: NSRunningApplication) -> Bool {
        let bundleID = resolve().flatMap { Bundle(url: $0)?.bundleIdentifier }
        if let bundleID, application.bundleIdentifier == bundleID { return true }
        if let bundleID, bundleIdentifiers.contains(bundleID), bundleIdentifiers.contains(application.bundleIdentifier ?? "") { return true }
        if application.executableURL?.lastPathComponent.lowercased() == "cc-switch" { return true }
        guard let expected = resolve()?.standardizedFileURL, let actual = application.bundleURL?.standardizedFileURL else { return false }
        return expected == actual
    }
    static func isRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains(where: matches)
    }
}
struct MagpieApp {
    static let bundleIdentifier = "com.yetone.magpie"
    static func resolve() -> URL? {
        let candidates = [
            URL(fileURLWithPath: "/Applications/magpie.app"),
            URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications/magpie.app"),
        ]
        if let installed = candidates.first(where: ProxyAppChoice.valid) { return installed }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
    }
    static func matches(_ application: NSRunningApplication) -> Bool {
        application.bundleIdentifier == bundleIdentifier
            || application.bundleURL?.lastPathComponent.caseInsensitiveCompare("magpie.app") == .orderedSame
    }
    static func isRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains(where: matches)
    }
}
struct RefreshCoalescer {
    let minimumInterval: TimeInterval
    // Explicit initializer: the synthesized memberwise one would inherit the
    // private access of `last` and become uncallable from other files/builds.
    init(minimumInterval: TimeInterval) { self.minimumInterval = minimumInterval }
    private var last: Date = .distantPast
    mutating func allows(now: Date = Date()) -> Bool {
        guard now.timeIntervalSince(last) >= minimumInterval else { return false }
        last = now
        return true
    }
}
final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    enum UsageCardKind {
        case codex, ccSwitch, magpie
    }
    var status: NSStatusItem!; var statusItemView: StatusItemView!; var timer: Timer?
    let statusSelection = StatusSelectionWindow()
    let statusClickWindow = StatusClickWindow()
    // Test instrumentation: how many popover view builds actually happened.
    var panelBuildCount = 0
    var wakeCoalescer = RefreshCoalescer(minimumInterval: 10)
    let popoverContainer = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 292))
    lazy var popover: StatusPanel = {
        let panel = StatusPanel()
        panel.onClose = { [weak self] in
            self?.popoverDidClose(Notification(name: NSPopover.didCloseNotification))
        }
        return panel
    }()
    var manualRefresh = false
    var refreshFinished: Date?
    var refreshHadFailure = false
    var settingsOpen = false
    var loginError: String?
    let refreshGlyph = RefreshGlyphButton(frame:NSRect(x:0,y:0,width:32,height:32))
    var snapshot = QuotaSnapshot(lines: [L("额度读取中…")]); var weeklyRemaining: Double?
    private var appearanceObserver: NSKeyValueObservation?
    private var applicationAppearanceObserver: NSKeyValueObservation?
    private var synchronizedPanelAppearance: NSAppearance.Name?
    var quota = [L("额度读取中…")], latency: Int?, checked = false, quotaBusy = false, probeBusy = false
    var usage = CCSwitchUsageSnapshot(); var usageBusy = false
    var magpieUsage = MagpieUsageSnapshot(); var magpieUsageBusy = false
    // Selftests install a deterministic value; production follows the running app.
    var ccSwitchUsageVisibilityOverride: Bool?
    var magpieUsageVisibilityOverride: Bool?
    var codexRunningOverride: Bool?
    var proxyRunningOverride: Bool?
    private weak var budgetField: NSTextField?
    private var settingsClickMonitor: Any?
    private var statusMouseMonitors: [Any] = []
    private var statusGeometryTimer: Timer?
    private var ccSwitchProcessSource: DispatchSourceProcess?
    private var ccSwitchProcessID: pid_t?
    private var magpieProcessSource: DispatchSourceProcess?
    private var magpieProcessID: pid_t?
    var googleLatency: Int?, googleChecked = false, googleBusy = false
    var apiObservation: APIObservation?
    private var primaryGeneration = 0
    private var googleGeneration = 0
    private var primaryState: ProbeState {
        if let apiObservation { return apiObservation.state }
        return proxyRunning ? ProbeState.state(checked: checked, latency: latency, threshold: threshold) : .unknown
    }
    private var showConnectivity: Bool { apiObservation != nil || proxyRunning }
    var recentFailures: [Bool] = []; var reminder = FailureReminder(); var launcherError: String?
    private var displayedLamp: LampStyle?
    private var lampAnimationGeneration = 0
    private var lampAnimationRunning = false
    private var lastExpandedBeginAt = Date.distantPast
    var monochrome: Bool { AppPreferences.store.bool(forKey: "monochromeIcon") }
    var threshold: Int { let n = AppPreferences.store.integer(forKey: "threshold"); return n == 0 ? 3000 : n }
    var codexRunning: Bool { codexRunningOverride ?? CodexApp.isRunning() }
    var proxyRunning: Bool { proxyRunningOverride ?? ProxyAppChoice.isRunning() }
    var showCCSwitchUsage: Bool { ccSwitchUsageVisibilityOverride ?? CCSwitchApp.isRunning() }
    var showMagpieUsage: Bool { magpieUsageVisibilityOverride ?? MagpieApp.isRunning() }
    var codexCoveredByUsageSource: Bool {
        (showCCSwitchUsage && usage.coversCodex) || (showMagpieUsage && magpieUsage.coversCodex)
    }
    var usageCards: [UsageCardKind] {
        var cards: [UsageCardKind] = []
        // Usage coverage alone cannot replace an actual quota when budgeting is off.
        if !codexCoveredByUsageSource || (BudgetPeriod.selected.amount == 0 && providerMonth == nil && weeklyRemaining != nil) {
            cards.append(.codex)
        }
        if showCCSwitchUsage { cards.append(.ccSwitch) }
        if showMagpieUsage { cards.append(.magpie) }
        return cards.isEmpty ? [.codex] : cards
    }
    var combinedSpend: Double? {
        let period = BudgetPeriod.selected
        var spends: [Double] = []
        if showCCSwitchUsage {
            guard usage.available, let spend = period.spend(today: usage.todaySpend, week: usage.weekSpend, month: usage.monthSpend),
                  spend.isFinite else { return nil }
            spends.append(spend)
        }
        if showMagpieUsage {
            guard magpieUsage.available,
                  let spend = period.spend(today: magpieUsage.todaySpend, week: magpieUsage.weekSpend, month: magpieUsage.monthSpend),
                  spend.isFinite else { return nil }
            spends.append(spend)
        }
        guard !spends.isEmpty else { return nil }
        return spends.reduce(0, +)
    }
    var sharedBudgetRemaining: Double? {
        let amount = BudgetPeriod.selected.amount
        guard amount > 0, let spend = combinedSpend else { return nil }
        return max(0, min(1, (amount - spend) / amount))
    }
    private var providerMonth: MagpieAllowance.MonthlyQuota? {
        showMagpieUsage ? magpieUsage.allowance?.currentMonth(at: Date()) : nil
    }
    var showsBudget: Bool {
        BudgetPeriod.selected.amount > 0 && (showMagpieUsage || showCCSwitchUsage)
    }
    var menuRemaining: Double? {
        showsBudget ? sharedBudgetRemaining : providerMonth?.remaining ?? weeklyRemaining
    }
    var menuQuotaText: String {
        if showsBudget {
            let period = BudgetPeriod.selected
            if let remaining = sharedBudgetRemaining {
                let spent = CCSwitchUsageSnapshot.costText(combinedSpend)
                let budget = CCSwitchUsageSnapshot.costText(period.amount)
                return T("\(period.label)剩余 \(Int((remaining * 100).rounded()))%（\(spent) / \(budget)）",
                         "\(period.label) remaining: \(Int((remaining * 100).rounded()))% (\(spent) / \(budget))")
            }
            return T("\(period.label)用量不可用", "\(period.label) usage unavailable")
        }
        if let month = providerMonth {
            let percent = Int((month.remaining * 100).rounded())
            return T("Magpie 本月额度剩余 \(percent)%", "Magpie monthly quota remaining: \(percent)%")
        }
        return weeklyRemaining.map { T("Codex 周额度剩余 \(Int(($0 * 100).rounded()))%", "Codex weekly remaining: \(Int(($0 * 100).rounded()))%") } ?? L("Codex 周额度未知")
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Keep the existing bundle ID and preference domain across the display-name migration.
        if let bundleID = Bundle.main.bundleIdentifier,
           let existing = NSWorkspace.shared.runningApplications.first(where: { ($0.bundleIdentifier == bundleID || $0.executableURL?.lastPathComponent == "CodexCompanion") && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
            existing.activate(options: [])
            NSApp.terminate(nil)
            return
        }
        status = NSStatusBar.system.statusItem(withLength: 20)
        let itemView = StatusItemView(frame: NSRect(x: 0, y: 0, width: 20, height: 24))
        itemView.onAccessibilityPress = { [weak self] in self?.togglePanel() }
        statusClickWindow.onClick = { [weak self] in self?.togglePanel() }
        status.view = itemView
        statusItemView = itemView
        appearanceObserver = itemView.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            self?.synchronizePanelAppearance(rebuildContent: true)
        }
        applicationAppearanceObserver = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            self?.synchronizePanelAppearance(rebuildContent: true)
        }
        let controller = NSViewController()
        controller.view = popoverContainer
        popover.contentViewController = controller
        popover.contentSize = popoverContainer.frame.size
        refreshMenu(); refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.checkPrimary(); self?.checkGoogle() }
        // Let the system coalesce the periodic wake-ups instead of pinning them.
        timer?.tolerance = 3
        Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            self?.checkQuota(); self?.checkUsage(); self?.checkMagpieUsage()
        }.tolerance = 15
        // Timers do not fire while asleep, so results are stale right after wake.
        // Refresh once per wake burst; nothing here blocks the sleep notification.
        NotificationCenter.default.addObserver(self, selector: #selector(dayChanged(_:)), name: .NSCalendarDayChanged, object: nil)
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceCenter.addObserver(self, selector: #selector(handleWake), name: NSWorkspace.didWakeNotification, object: nil)
        workspaceCenter.addObserver(self, selector: #selector(usageApplicationChanged(_:)), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        workspaceCenter.addObserver(self, selector: #selector(usageApplicationChanged(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        trackRunningUsageApps()
        installSettingsClickMonitor()
        installStatusClickMonitors()
        updateStatusClickWindow()
        statusGeometryTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.updateStatusClickWindow()
        }
        statusGeometryTimer?.tolerance = 0.2
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !popover.isShown { togglePanel() }
        return true
    }
    func setStatusItemHighlighted(_ highlighted: Bool) {
        guard highlighted, let itemView = statusItemView else {
            statusSelection.hide()
            return
        }
        statusSelection.show(around: itemView)
    }
    private func updateStatusClickWindow() {
        guard let itemView = statusItemView else { return }
        statusClickWindow.show(around: itemView)
    }
    private func synchronizePanelAppearance(rebuildContent: Bool) {
        guard let itemView = statusItemView else { return }
        let appearance = vibrantPanelAppearance(matching: NSApp.effectiveAppearance)
        popover.window.appearance = appearance
        if statusSelection.isVisible { statusSelection.show(around: itemView) }
        guard synchronizedPanelAppearance != appearance.name else { return }
        synchronizedPanelAppearance = appearance.name
        if rebuildContent, popover.isShown || settingsOpen {
            refreshMenu(forceSettings: settingsOpen, forcePanel: true)
        }
    }
    func item(_ title: String, _ action: Selector? = nil) -> NSMenuItem { let i = NSMenuItem(title:title,action:action,keyEquivalent:"");i.target=self;return i }
    func updateStatusItem(state: ProbeState) {
        guard let itemView = statusItemView else { return }
        let quotaText = menuQuotaText
        let probeText: String
        if let apiObservation {
            probeText = apiObservation.detail
        } else if proxyRunning {
            probeText = probeLabel("ChatGPT", checked: checked, latency: latency, threshold: threshold)
        } else {
            probeText = T("等待 API 请求", "Waiting for API activity")
        }
        let targetLamp = LampStyle.resolve(state: state, monochrome: monochrome, persistentFailure: persistentProbeFailure(recentFailures))
        let previousLamp = displayedLamp
        displayedLamp = targetLamp
        if let previousLamp, previousLamp != targetLamp {
            lampAnimationGeneration += 1
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                lampAnimationRunning = false
                itemView.iconImage = statusIcon(remaining: menuRemaining, state: state, monochrome: monochrome,
                                                persistentFailure: persistentProbeFailure(recentFailures))
            } else {
                lampAnimationRunning = true
                let generation = lampAnimationGeneration
                animateStatusLamp(from: previousLamp, to: targetLamp, state: state, generation: generation)
            }
        } else if !lampAnimationRunning {
            lampAnimationGeneration += 1
            itemView.iconImage = statusIcon(remaining: menuRemaining, state: state, monochrome: monochrome,
                                            persistentFailure: persistentProbeFailure(recentFailures))
        }
        let googleText = probeLabel("Google", checked: googleChecked, latency: googleLatency, threshold: threshold)
        let description = proxyRunning
            ? "\(quotaText); \(probeText); \(googleText)"
            : "\(quotaText); \(probeText)"
        itemView.toolTip = description
        itemView.setAccessibilityLabel(description)
        itemView.setAccessibilityHelp(description)
    }
    private func animateStatusLamp(from: LampStyle, to: LampStyle, state: ProbeState, generation: Int) {
        let transitionFrames = Int(LampAnimationPlan.transitionDuration * LampAnimationPlan.framesPerSecond)
        let flash = LampAnimationPlan.shouldFlash(target: to, monochrome: monochrome)
        let flashFrames = flash ? Int(LampAnimationPlan.flashDuration * LampAnimationPlan.framesPerSecond) : 0
        let totalFrames = transitionFrames + flashFrames
        let remaining = menuRemaining
        let isMonochrome = monochrome
        let persistentFailure = persistentProbeFailure(recentFailures)
        for frame in 0...totalFrames {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(frame) / LampAnimationPlan.framesPerSecond) { [weak self] in
                guard let self, self.lampAnimationGeneration == generation, let itemView = self.statusItemView else { return }
                if frame == totalFrames {
                    self.lampAnimationRunning = false
                    itemView.iconImage = statusIcon(remaining: self.menuRemaining, state: state, monochrome: isMonochrome,
                                                    persistentFailure: persistentFailure)
                    return
                }
                let transitionProgress = CGFloat(min(frame, transitionFrames)) / CGFloat(max(1, transitionFrames))
                let color = blendedColor(from: from.color, to: to.color, progress: transitionProgress)
                let alpha: CGFloat
                if frame > transitionFrames {
                    alpha = LampAnimationPlan.flashAlpha(CGFloat(frame - transitionFrames) / CGFloat(max(1, flashFrames)))
                } else if from == .hollow {
                    alpha = LampAnimationPlan.eased(transitionProgress)
                } else {
                    alpha = 1
                }
                itemView.iconImage = statusIcon(remaining: remaining, state: state, monochrome: isMonochrome,
                                                persistentFailure: persistentFailure, animatedLampColor: color,
                                                animatedLampAlpha: alpha)
            }
        }
    }
    func finishPendingManualRefresh() {
        guard manualRefresh, !quotaBusy, !probeBusy, !googleBusy, !usageBusy, !magpieUsageBusy else { return }
        manualRefresh = false
        refreshFinished = Date()
        refreshHadFailure = (usageCards.contains(.codex) && weeklyRemaining == nil)
            || (showsBudget && sharedBudgetRemaining == nil)
            || primaryState == .failed || (proxyRunning && googleLatency == nil)
            || (showCCSwitchUsage && !usage.available)
            || (showMagpieUsage && (!magpieUsage.available || magpieUsage.allowanceReadFailed))
        let completion = refreshFinished
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self = self, !self.manualRefresh, self.refreshFinished == completion else { return }
            self.refreshFinished = nil
            self.refreshMenu()
        }
    }
    func setPopoverContentSize(_ size: NSSize) {
        guard popoverContainer.frame.size != size else { return }
        let window = popoverContainer.window
        let previousTopEdge = window?.frame.maxY
        popoverContainer.setFrameSize(size)
        popover.contentSize = size
        if let window, let previousTopEdge {
            let frame = window.frame
            if abs(frame.maxY - previousTopEdge) > 0.5 {
                window.setFrameOrigin(frameKeepingTopEdge(frame, topEdge: previousTopEdge).origin)
            }
        }
    }
    func installPopoverContent(_ view: NSView, size: NSSize) {
        let oldViews = popoverContainer.subviews
        let oldSize = popoverContainer.frame.size
        let shouldReplaceInPlace = popover.isShown && oldSize != size && !oldViews.isEmpty
        guard shouldReplaceInPlace else {
            view.frame = NSRect(origin: .zero, size: size)
            view.alphaValue = 1
            popoverContainer.addSubview(view)
            setPopoverContentSize(size)
            oldViews.forEach { $0.removeFromSuperview() }
            return
        }

        oldViews.forEach { $0.removeFromSuperview() }

        // Match Magpie's status panel: one persistent native window, one
        // persistent material host, and an in-place page replacement. The
        // top stays fixed while the bottom edge follows the new page height.
        view.frame = NSRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()
        popoverContainer.addSubview(view)
        setPopoverContentSize(size)
        popoverContainer.window?.displayIfNeeded()
    }
    func refreshMenu(forceSettings: Bool = false, forcePanel: Bool = false) {
        let state = primaryState
        updateStatusItem(state: state)
        finishPendingManualRefresh()
        refreshGlyph.update(manualRefresh ? .running : refreshFinished != nil ? (refreshHadFailure ? .failure : .success) : .idle)
        // A closed panel is not visible: only the menu-bar item has to stay
        // current. Rebuilding its view tree on every 30 s result was pure churn.
        guard forcePanel || popover.isShown || settingsOpen else { return }
        if settingsOpen {
            if !forceSettings, popoverContainer.subviews.contains(where: {
                $0.identifier == NSUserInterfaceItemIdentifier("settings")
            }) { return }
            panelBuildCount += 1
            let view = settingsView()
            installPopoverContent(view, size: view.frame.size)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.settingsOpen else { return }
                self.popoverContainer.window?.makeFirstResponder(nil)
            }
            return
        }
        panelBuildCount += 1
        let dashboard = dashboardView(state: state)
        let launchers = launcherView()
        let launcherHeight = launchers.frame.height
        let dashboardBottom = launcherHeight + (showConnectivity ? 4 : 12)
        let rootSize = NSSize(width: 320, height: dashboard.frame.height + dashboardBottom)
        let root = NSView(frame: NSRect(origin: .zero, size: rootSize))
        root.identifier = NSUserInterfaceItemIdentifier("overview-root")
        dashboard.identifier = NSUserInterfaceItemIdentifier("dashboard")
        dashboard.setFrameOrigin(NSPoint(x: 6, y: dashboardBottom))
        root.addSubview(dashboard)
        if showConnectivity {
            let line = PanelSeparatorView(
                frame: NSRect(x: 12, y: launcherHeight + 6, width: 296, height: 1)
            )
            line.identifier = NSUserInterfaceItemIdentifier("launcher-separator")
            root.addSubview(line)
        }
        launchers.setFrameOrigin(NSPoint(x: 6, y: 4))
        launchers.identifier = NSUserInterfaceItemIdentifier("launchers")
        root.addSubview(launchers)
        installPopoverContent(root, size: rootSize)
    }
    @objc func togglePanel() {
        if popover.isShown || popover.wasDismissedRecently {
            popover.performClose(nil)
            return
        }
        // Draw the selection before any content work. The first opening can
        // need a full page build, and the status-item fill must not wait for it.
        setStatusItemHighlighted(true)
        settingsOpen = false
        let needsImmediateContent = popoverContainer.subviews.isEmpty
            || popoverContainer.subviews.contains {
                $0.identifier == NSUserInterfaceItemIdentifier("settings")
            }
        if needsImmediateContent {
            refreshMenu(forcePanel: true)
        }
        if let itemView = statusItemView {
            popover.show(relativeTo: itemView.bounds, of: itemView, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            // Show the cached page immediately. Rebuilding running-app state and
            // usage cards now happens after the window is already on screen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
                guard let self, self.popover.isShown, !self.settingsOpen else { return }
                self.refreshMenu(forcePanel: true)
            }
        }
    }
    func popoverDidClose(_ notification: Notification) {
        popoverContainer.window?.makeFirstResponder(nil)
        settingsOpen = false
        setStatusItemHighlighted(false)
    }
    @objc func openSettings(_ sender: NSButton) { settingsOpen = true; refreshMenu() }
    @objc func closeSettings() {
        popoverContainer.window?.makeFirstResponder(nil)
        settingsOpen = false
        refreshMenu()
    }
    @objc func setThresholdChoice(_ sender: NSSegmentedControl) {
        let choices = [1000,2000,3000,5000]
        guard choices.indices.contains(sender.selectedSegment) else { return }
        AppPreferences.store.set(choices[sender.selectedSegment],forKey:"threshold")
        refreshMenu(forceSettings:true)
    }
    @objc func setLanguage(_ sender: NSPopUpButton) {
        let values = ["system", "zh-Hans", "en"]
        guard values.indices.contains(sender.indexOfSelectedItem) else { return }
        AppPreferences.store.set(values[sender.indexOfSelectedItem], forKey: "language")
        refreshMenu(forceSettings:true)
    }
    @objc func setBudgetPeriod(_ sender: NSSegmentedControl) {
        let options = BudgetPeriod.allCases
        guard options.indices.contains(sender.selectedSegment) else { return }
        popoverContainer.window?.makeFirstResponder(nil)
        let period = options[sender.selectedSegment]
        AppPreferences.store.set(period.rawValue, forKey: "budgetPeriod")
        if period == .month && period.amount > 0 { checkMagpieUsage() }
        refreshMenu(forceSettings: true)
    }
    @objc func setBudget(_ sender: NSTextField) {
        let period = BudgetPeriod.selected
        guard let key = period.amountKey, sender.identifier?.rawValue == key else { return }
        let text = sender.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let previous = period.amount
        if let value = CCSwitchUsageSnapshot.parseBudget(text) {
            // Avoid rounding a saved USD amount when the CNY field simply loses focus.
            if text != UsageCurrency.displayNumber(fromUSD: previous) || value == 0 {
                AppPreferences.store.set(UsageCurrency.usdAmount(fromDisplay: value), forKey: key)
            }
        } else if !text.isEmpty {
            NSSound.beep()
        }
        sender.stringValue = period.amount > 0 ? UsageCurrency.displayNumber(fromUSD: period.amount) : ""
        if period == .month && previous == 0 && period.amount > 0 { checkMagpieUsage() }
        updateStatusItem(state: primaryState)
    }
    @objc func toggleLogin(_ sender: NSSwitch) {
        do {
            if sender.state == .on { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch { loginError = T("未能更改，请检查系统登录项", "Could not change login item") }
        refreshMenu(forceSettings:true)
    }
    func settingsView() -> NSView {
        let period = BudgetPeriod.selected
        let extra: CGFloat = period == .off ? 0 : 32
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 324 + extra))
        view.identifier=NSUserInterfaceItemIdentifier("settings")
        func text(_ title:String,_ x:CGFloat,_ y:CGFloat,_ width:CGFloat,_ size:CGFloat = 12)->NSTextField {
            let label=NSTextField(labelWithString:title)
            label.font = .systemFont(ofSize:size)
            label.frame=NSRect(x:x,y:y,width:width,height:18)
            view.addSubview(label);return label
        }
        let title = text(L("设置"), 48, 288 + extra, 190, 14)
        title.font = .systemFont(ofSize:14,weight:.semibold)
        let back = RefreshGlyphButton(frame:NSRect(x:12,y:view.bounds.height-42,width:32,height:32))
        back.fixedSymbol="chevron.left";back.target=self;back.action = #selector(closeSettings)
        back.toolTip=L("返回首页");back.setAccessibilityLabel(L("返回首页"));view.addSubview(back)
        for y: CGFloat in [127, 203 + extra] {
            view.addSubview(PanelSeparatorView(frame: NSRect(x: 18, y: y, width: 284, height: 1)))
        }
        func row(_ title: String, center: CGFloat) {
            _ = text(title, 16, center - 10, 126)
        }
        func controlFrame(center: CGFloat, height: CGFloat = 22) -> NSRect {
            NSRect(x: 150, y: center - height / 2, width: 152, height: height)
        }
        row(L("语言"), center: 257 + extra)
        let language = NSPopUpButton(frame:controlFrame(center: 257 + extra),pullsDown:false)
        language.controlSize = .small
        language.addItems(withTitles:[L("跟随系统"), "简体中文", "English"])
        language.selectItem(at:["system", "zh-Hans", "en"].firstIndex(of:AppPreferences.store.string(forKey:"language") ?? "system") ?? 0)
        language.target=self;language.action = #selector(setLanguage(_:))
        language.setAccessibilityLabel(L("语言"));language.toolTip=L("语言")
        view.addSubview(language)

        let appName = ProxyAppChoice.resolve().map { ProxyAppChoice.name($0) } ?? T("选择应用…", "Choose app…")
        let proxy = NSButton(title: appName, target: self, action: #selector(chooseProxy))
        proxy.bezelStyle = .rounded;proxy.controlSize = .small;proxy.font = .systemFont(ofSize:11)
        proxy.frame=controlFrame(center: 225 + extra)
        proxy.cell?.lineBreakMode = .byTruncatingTail
        proxy.toolTip=T("选择要打开的代理应用（不控制连接）", "Choose a proxy app to open; does not control connections")
        proxy.setAccessibilityLabel(T("选择代理应用", "Choose proxy app"));view.addSubview(proxy)
        row(T("代理应用", "Proxy app"), center: 225 + extra)

        let periodTitle = T("预算周期", "Budget period")
        row(periodTitle, center: 181 + extra)
        let periods = NSSegmentedControl(labels: BudgetPeriod.allCases.map(\.title), trackingMode: .selectOne,
                                         target: self, action: #selector(setBudgetPeriod(_:)))
        periods.controlSize = .small
        periods.font = .systemFont(ofSize: 11)
        periods.frame = controlFrame(center: 181 + extra, height: 20)
        periods.selectedSegment = BudgetPeriod.allCases.firstIndex(of: period)!
        periods.setAccessibilityLabel(periodTitle)
        periods.toolTip = T("关闭预算时显示来源提供的额度", "Off shows the provider quota")
        view.addSubview(periods)
        if let key = period.amountKey {
            let title = period.label + T(" (¥)", " ($)")
            row(title, center: 181)
            let budget = NSTextField(frame: controlFrame(center: 181))
            budget.identifier = NSUserInterfaceItemIdentifier(key)
            budget.controlSize = .small
            budget.alignment = .right
            budget.focusRingType = .none
            budget.placeholderString = T("未设置", "Not set")
            budget.stringValue = period.amount > 0 ? UsageCurrency.displayNumber(fromUSD: period.amount) : ""
            budget.target = self
            budget.action = #selector(setBudget(_:))
            budget.cell?.sendsActionOnEndEditing = true
            budget.toolTip = T("所有活跃来源合计花费 · ", "Combined spend across active sources · ") + period.resetText
            budget.setAccessibilityLabel(title)
            budgetField = budget
            view.addSubview(budget)
        }

        row(L("HTTPS 偏慢阈值"), center: 149)
        let choices = NSSegmentedControl(labels: [L("1 秒"), L("2 秒"), L("3 秒"), L("5 秒")], trackingMode: .selectOne,
                                         target: self, action: #selector(setThresholdChoice(_:)))
        choices.controlSize = .small;choices.font = .systemFont(ofSize:11)
        choices.frame=controlFrame(center: 149, height: 20)
        choices.selectedSegment=[1000,2000,3000,5000].firstIndex(of:threshold) ?? 2
        choices.setAccessibilityLabel(L("HTTPS 偏慢阈值"))
        choices.toolTip = L("仅用于 ChatGPT 和 Google 的 HTTPS 检测")
        view.addSubview(choices)

        func toggleRow(_ title:String,_ centerY:CGFloat,_ state:NSControl.StateValue,_ action:Selector) {
            let label=text(title,16,centerY-10,224)
            label.toolTip=title
            let toggle=NSSwitch();toggle.controlSize = .small;toggle.sizeToFit()
            toggle.setFrameOrigin(NSPoint(x:307-toggle.frame.width,y:centerY-toggle.frame.height/2))
            toggle.target=self;toggle.action=action;toggle.state=state
            toggle.setAccessibilityLabel(title);view.addSubview(toggle)
        }
        let loginStatus = SMAppService.mainApp.status
        toggleRow(T("开机启动", "Launch at login"),105,loginStatus == .enabled ? .on : .off,#selector(toggleLogin(_:)))
        toggleRow(L("单色菜单栏图标"),73,monochrome ? .on : .off,#selector(toggleMonochrome))
        toggleRow(T("故障提示音", "Failure alert sound"),41,AppPreferences.store.bool(forKey:"sound") ? .on : .off,#selector(toggleSound))

        let status = loginStatus == .requiresApproval
            ? T("请在系统设置的登录项中允许启动", "Allow AI Dock in System Settings > Login Items")
            : T("额度每 5 分钟更新 · 网络每 30 秒", "Quota every 5 min · Network every 30 s")
        let note = loginError ?? status
        let footer=text(note,16,6,221,10);footer.textColor = .secondaryLabelColor
        footer.lineBreakMode = .byTruncatingTail;footer.toolTip=note
        let branding=text("AI Dock 1.0",240,6,64,10)
        branding.alignment = .right;branding.textColor = .secondaryLabelColor
        branding.toolTip = "AI Dock " + (Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "1.0")
            + " · " + (Bundle.main.object(forInfoDictionaryKey:"AIDockCommit") as? String ?? "dev")
        return view
    }
    func dashboardView(state: ProbeState) -> NSView {
        refreshGlyph.removeFromSuperview()
        refreshGlyph.isHidden = false
        let cards = usageCards
        let month = providerMonth
        let showBudget = showsBudget
        let gap: CGFloat = 8
        let showNetwork = showConnectivity
        let bottom: CGFloat = showNetwork ? 38 : 8
        let budgetHeight: CGFloat = 52
        func cardHeight(_ kind: UsageCardKind) -> CGFloat {
            switch kind {
            case .codex: return 80
            case .ccSwitch: return 60
            case .magpie: return month == nil ? 60 : 98
            }
        }
        let sourceHeight = cards.map(cardHeight).reduce(0, +) + CGFloat(cards.count - 1) * gap
        let height = 50 + sourceHeight + (showBudget ? budgetHeight + gap : 0) + bottom
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 308, height: height))
        func label(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ size: CGFloat, _ color: NSColor = .labelColor, _ weight: NSFont.Weight = .regular) -> NSTextField {
            let field = NSTextField(labelWithString: text)
            field.font = .systemFont(ofSize: size, weight: weight)
            field.textColor = color
            field.frame = NSRect(x: x, y: y, width: width, height: 18)
            field.lineBreakMode = .byTruncatingTail
            view.addSubview(field)
            return field
        }

        var top = height - 50
        for card in cards {
            let y = top - cardHeight(card)
            switch card {
            case .codex:
                addSourceCard(to: view, identifier: "codex-quota-card", y: y, height: top - y)
                addCodexCard(to: view, y: y, label: label)
            case .ccSwitch:
                addSourceCard(to: view, identifier: "cc-switch-usage-card", y: y, height: top - y)
                addCCSwitchUsageCard(y: y, label: label)
            case .magpie:
                addSourceCard(to: view, identifier: "magpie-usage-card", y: y, height: top - y)
                addMagpieUsageCard(to: view, y: y, top: top, month: month, label: label)
            }
            top = y - gap
        }
        if showBudget {
            let budget = sharedBudgetRemaining
            addSourceCard(to: view, identifier: "shared-budget-card", y: bottom, height: budgetHeight)
            let period = BudgetPeriod.selected
            let description = menuQuotaText + " · " + period.resetText
            let title = label(period.label + T("剩余", " left"), 16, bottom + 24, 206, 12, .labelColor, .medium)
            let value = budget.map { "\(Int(($0 * 100).rounded()))%" } ?? "—"
            let percent = label(value, 224, bottom + 24, 68, 13, .labelColor, .semibold)
            percent.alignment = .right
            title.toolTip = description
            percent.toolTip = description
            if let budget {
                let track = UsageTrackBackgroundView(y: bottom + 12, remaining: budget, description: description)
                track.identifier = NSUserInterfaceItemIdentifier("shared-budget")
                view.addSubview(track)
            } else {
                let note = T("等待完整用量与定价数据", "Waiting for usage and pricing data")
                _ = label(note, 16, bottom + 4, 276, 11, .secondaryLabelColor)
            }
        }

        if showNetwork {
            func reading(_ name: String, value: String, status: ProbeState, detail: String, x: CGFloat, width: CGFloat) {
                let swatch = NSView(frame: NSRect(x: x, y: 19, width: 7, height: 7))
                swatch.wantsLayer = true
                swatch.layer?.cornerRadius = 3.5
                swatch.layer?.backgroundColor = status == .unknown ? NSColor.secondaryLabelColor.cgColor : status.color.cgColor
                view.addSubview(swatch)
                let resultWidth = max(55, ceil((value as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11)]).width) + 5)
                let title = label(name, x + 11, 12, width - 11 - resultWidth, 11, .labelColor, .medium)
                let result = label(value, x + width - resultWidth, 12, resultWidth, 11, .secondaryLabelColor)
                result.alignment = .right
                title.toolTip = detail
                result.toolTip = detail
                result.setAccessibilityLabel(detail)
            }
            func https(_ name: String, checked: Bool, latency: Int?, busy: Bool, x: CGFloat) {
                let status = busy ? ProbeState.unknown : ProbeState.state(checked: checked, latency: latency, threshold: threshold)
                let value = busy ? L("检测中…") : !checked ? L("等待检测") : latency.map { "\($0) ms" } ?? L("未连通")
                let detail = probeLabel(name, checked: checked && !busy, latency: latency, threshold: threshold)
                reading(name, value: value, status: status, detail: detail + "\n" + L("独立 HTTPS 请求耗时，沿系统网络和当前代理规则访问；不同域名可能走不同路由。可达不代表 VPN 已连接或 Codex 会话正常。"), x: x, width: 129)
            }
            let withGoogle = proxyRunning
            if let apiObservation {
                reading(apiObservation.title, value: apiObservation.value, status: state,
                        detail: apiObservation.detail, x: 15, width: withGoogle ? 129 : 278)
            } else {
                https("ChatGPT", checked: checked, latency: latency, busy: probeBusy, x: 15)
            }
            if withGoogle {
                view.addSubview(PanelSeparatorView(frame: NSRect(x: 154, y: 15, width: 1, height: 14)))
                https("Google", checked: googleChecked, latency: googleLatency, busy: googleBusy, x: 171)
            }
        }

        let actions: [(String, String, Selector)] = [
            ("arrow.clockwise", L("刷新额度与连接状态"), #selector(refresh)),
            ("power", L("退出 AI Dock"), #selector(quit)),
            ("gearshape", L("设置"), #selector(openSettings(_:)))
        ]
        for (index, action) in actions.enumerated() {
            if index == 0 {
                refreshGlyph.target = self; refreshGlyph.action = action.2
                refreshGlyph.frame = NSRect(x:238,y:Int(height)-42,width:32,height:32)
                view.addSubview(refreshGlyph)
                let phase: RefreshGlyphButton.Phase = manualRefresh ? .running : refreshFinished != nil ? (refreshHadFailure ? .failure : .success) : .idle
                refreshGlyph.update(phase)
                continue
            }
            let button = RefreshGlyphButton(frame:NSRect(x:index == 1 ? 270 : 6,y:Int(height)-42,width:32,height:32))
            button.fixedSymbol=action.0
            button.target=self;button.action=action.2
            button.toolTip = action.1; button.setAccessibilityLabel(action.1)
            view.addSubview(button)
        }
        return view
    }
    private func addCodexCard(to view: NSView, y: CGFloat,
                              label: (String, CGFloat, CGFloat, CGFloat, CGFloat, NSColor, NSFont.Weight) -> NSTextField) {
        let quotaTitleColor: NSColor = weeklyRemaining == nil ? .secondaryLabelColor : .labelColor
        _ = label("Codex", 16, y + 52, 50, 13, quotaTitleColor, .semibold)
        let percentage = label(weeklyRemaining.map { "\(Int(($0 * 100).rounded()))%" } ?? "—", 214, y + 52, 78, 13, .labelColor, .semibold)
        percentage.alignment = .right
        percentage.setAccessibilityLabel(weeklyRemaining.map { T("Codex 本周剩余额度 \(Int(($0 * 100).rounded()))%", "Codex weekly remaining: \(Int(($0 * 100).rounded()))%") } ?? L("Codex 本周额度不可用"))
        _ = label(T("本周剩余", "Weekly quota left"), 66, y + 51, 140, 11, .secondaryLabelColor, .regular)
        if let remaining = weeklyRemaining {
            let track = UsageTrackBackgroundView(y: y + 37, remaining: min(1, max(0, remaining)),
                                                 description: L("Codex 本周剩余额度；不是已用额度"))
            view.addSubview(track)
        }
        let quotaDetail = weeklyRemaining == nil
            ? (quotaBusy ? L("正在读取 Codex 额度…") : (snapshot.displayLines.first ?? L("当前账户未提供周额度")))
            : Quota.countdown(snapshot.resetsAt)
        var details = [quotaDetail]
        if let credits=snapshot.resetCredits { details.append(T("可用重置 \(credits) 次", "Available resets: \(credits)")) }
        if snapshot.ordinaryUsageAllowed == false { details.insert(L("常规额度暂不可用"),at:0) }
        let detail = label(details.joined(separator:" · "), 16, y + 8, 276, 11, .secondaryLabelColor, .regular)
        detail.lineBreakMode = .byTruncatingTail
        detail.toolTip = details.joined(separator:"\n")
        detail.setAccessibilityLabel(details.joined(separator:"；"))
    }
    private func addSourceCard(to view: NSView, identifier: String, y: CGFloat, height: CGFloat) {
        let card = UsageCardView(frame:NSRect(x:6,y:y,width:296,height:height))
        card.identifier = NSUserInterfaceItemIdentifier(identifier)
        view.addSubview(card)
    }
    private func addCCSwitchUsageCard(y: CGFloat,
                                      label: (String, CGFloat, CGFloat, CGFloat, CGFloat, NSColor, NSFont.Weight) -> NSTextField) {
        let titleColor: NSColor = usage.available ? .labelColor : .secondaryLabelColor
        let title = label("cc-switch", 16, y + 32, 90, 13, titleColor, .semibold)
        let spend = CCSwitchUsageSnapshot.costText(usage.todaySpend)
        let value = label(usage.available ? T("今日 \(spend)", "Today \(spend)") : "—",
                          106, y + 32, 186, 13, titleColor, .medium)
        value.alignment = .right
        var parts: [String] = []
        if !usage.available {
            parts.append(usageBusy ? L("正在读取 cc-switch 用量…") : (usage.note ?? L("cc-switch 用量不可用")))
        } else {
            parts.append("\(CCSwitchUsageSnapshot.tokenText(usage.totalTokensToday)) tokens")
            parts.append(T("\(usage.todayRequests) 次", "\(usage.todayRequests) requests"))
            if usage.insufficientToday > 0 { parts.append(T("402 ×\(usage.insufficientToday)", "402 ×\(usage.insufficientToday)")) }
            if usage.isStale { parts.append(L("数据偏旧")) }
        }
        let detailText = parts.joined(separator: " · ")
        let detail = label(detailText, 16, y + 8, 276, 11, .secondaryLabelColor, .regular)
        detail.lineBreakMode = .byTruncatingTail
        var tip: [String] = [T("来源：cc-switch 本地用量记录（只读，不含密钥）", "Source: cc-switch local usage (read-only, no credentials)")]
        if usage.available {
            tip.append(T("今日：\(CCSwitchUsageSnapshot.costText(usage.todaySpend)) · 输入 \(usage.todayInput) · 输出 \(usage.todayOutput) · \(usage.todayRequests) 次",
                         "Today: \(CCSwitchUsageSnapshot.costText(usage.todaySpend)) · input \(usage.todayInput) · output \(usage.todayOutput) · \(usage.todayRequests) requests"))
            tip.append(T("本周：\(CCSwitchUsageSnapshot.costText(usage.weekSpend)) · 输入 \(usage.weekInput) · 输出 \(usage.weekOutput) · \(usage.weekRequests) 次",
                         "This week: \(CCSwitchUsageSnapshot.costText(usage.weekSpend)) · input \(usage.weekInput) · output \(usage.weekOutput) · \(usage.weekRequests) requests"))
            if usage.providerCount > 0 {
                tip.append(T("\(usage.providerCount) 个供应商", "\(usage.providerCount) providers"))
            }
            if let last = usage.lastUpdated {
                let formatter = DateFormatter(); formatter.dateFormat = "M/d HH:mm"
                tip.append(T("最后更新：\(formatter.string(from: last))（本地时间）", "Last update: \(formatter.string(from: last)) (local time)"))
            }
            if usage.insufficientToday > 0 {
                tip.append(T("今日有 \(usage.insufficientToday) 次 402 余额不足记录", "\(usage.insufficientToday) HTTP 402 insufficient-balance responses today"))
            }
        } else if let note = usage.note {
            tip.append(note)
        }
        detail.toolTip = tip.joined(separator: "\n")
        title.toolTip = detail.toolTip
        value.toolTip = detail.toolTip
        detail.setAccessibilityLabel(tip.joined(separator: "；"))
    }
    private func addMagpieUsageCard(to view: NSView, y: CGFloat, top: CGFloat, month: MagpieAllowance.MonthlyQuota?,
                                    label: (String, CGFloat, CGFloat, CGFloat, CGFloat, NSColor, NSFont.Weight) -> NSTextField) {
        let titleColor: NSColor = magpieUsage.available ? .labelColor : .secondaryLabelColor
        let allowance = magpieUsage.allowance
        let title = label("Magpie", 16, top - 28, 76, 13, titleColor, .semibold)
        let value = label(allowance?.summary ?? T("余额 —", "Balance —"), 92, top - 28, 200, 13, titleColor, .medium)
        value.alignment = .right
        if let month {
            let percent = Int((month.remaining * 100).rounded())
            let reset = month.resetsAt.formatted(date: .abbreviated, time: .shortened)
            let description = T("本月额度剩余 \(percent)%，\(reset) 重置", "Monthly quota: \(percent)% remaining, resets \(reset)")
            let caption = label(T("本月额度剩余", "Monthly quota left"), 16, y + 46, 206, 12, .labelColor, .regular)
            let percentage = label("\(percent)%", 224, y + 46, 68, 13, .labelColor, .semibold)
            caption.toolTip = description
            percentage.toolTip = description
            percentage.alignment = .right
            let track = UsageTrackBackgroundView(y: y + 33, remaining: month.remaining, description: description)
            track.identifier = NSUserInterfaceItemIdentifier("magpie-monthly-quota")
            view.addSubview(track)
        }
        var parts: [String] = []
        if !magpieUsage.available {
            parts.append(magpieUsageBusy ? T("正在读取 Magpie 用量…", "Reading Magpie usage…") : (magpieUsage.note ?? T("Magpie 用量不可用", "Magpie usage unavailable")))
        } else {
            if magpieUsage.todayUnpriced > 0 {
                parts.append(T("今日 \(magpieUsage.todayCalls) 次", "\(magpieUsage.todayCalls) calls today"))
                parts.append(T("\(magpieUsage.todayUnpriced) 次未定价", "\(magpieUsage.todayUnpriced) unpriced"))
            } else {
                parts.append(T("今日 \(CCSwitchUsageSnapshot.costText(magpieUsage.todaySpend))",
                               "Today \(CCSwitchUsageSnapshot.costText(magpieUsage.todaySpend))"))
            }
            if magpieUsage.totalTokensToday > 0 {
                parts.append("\(CCSwitchUsageSnapshot.tokenText(magpieUsage.totalTokensToday)) tokens")
            }
            if magpieUsage.todayCalls > 0 && magpieUsage.todayUnpriced == 0 {
                parts.append(T("\(magpieUsage.todayCalls) 次", "\(magpieUsage.todayCalls) requests"))
            }
            if magpieUsage.todayErrors > 0 {
                parts.append(T("错误 ×\(magpieUsage.todayErrors)", "errors ×\(magpieUsage.todayErrors)"))
            }
        }
        let detail = label(parts.joined(separator: " · "), 16, y + 8, 276, 11, .secondaryLabelColor, .regular)
        detail.lineBreakMode = .byTruncatingTail
        var tip = [T("来源：Magpie 本地用量与额度", "Source: Magpie local usage and quotas")]
        if let allowance {
            tip.append("\(allowance.provider) · \(allowance.readTimeText)")
            if allowance.isStale(at: Date()) {
                tip.append(T("余量数据已过期，请刷新。", "Allowance out of date. Refresh to update."))
            } else {
                let readings = [allowance.balance].compactMap { $0 } + allowance.windows
                tip.append(readings.joined(separator: " · "))
            }
        } else if magpieUsage.allowanceReadFailed {
            tip.append(T("Magpie 额度接口暂时不可用，请稍后刷新。", "Magpie quotas unavailable. Try refreshing later."))
        } else if magpieUsage.available {
            tip.append(T("暂无可匹配的上游余量，请检查 Magpie 的供应商余额设置。", "No matching allowance. Check the provider balance settings in Magpie."))
        }
        if magpieUsage.weekUnpriced > 0 {
            tip.append(T("本周有 \(magpieUsage.weekUnpriced) 次请求缺少价格。",
                         "\(magpieUsage.weekUnpriced) requests lack prices this week."))
        }
        value.toolTip = tip.joined(separator: "\n")
        title.toolTip = value.toolTip
        if magpieUsage.available {
            tip.append(T("今日：\(CCSwitchUsageSnapshot.costText(magpieUsage.todaySpend)) · 输入 \(magpieUsage.todayInput) · 输出 \(magpieUsage.todayOutput) · 缓存读取 \(magpieUsage.todayCacheRead) · \(magpieUsage.todayCalls) 次",
                         "Today: \(CCSwitchUsageSnapshot.costText(magpieUsage.todaySpend)) · input \(magpieUsage.todayInput) · output \(magpieUsage.todayOutput) · cache read \(magpieUsage.todayCacheRead) · \(magpieUsage.todayCalls) requests"))
            tip.append(T("本周：\(CCSwitchUsageSnapshot.costText(magpieUsage.weekSpend)) · 输入 \(magpieUsage.weekInput) · 输出 \(magpieUsage.weekOutput) · 缓存读取 \(magpieUsage.weekCacheRead) · \(magpieUsage.weekCalls) 次",
                         "This week: \(CCSwitchUsageSnapshot.costText(magpieUsage.weekSpend)) · input \(magpieUsage.weekInput) · output \(magpieUsage.weekOutput) · cache read \(magpieUsage.weekCacheRead) · \(magpieUsage.weekCalls) requests"))
            if magpieUsage.todayErrors > 0 {
                tip.append(T("今日有 \(magpieUsage.todayErrors) 次请求错误", "\(magpieUsage.todayErrors) request errors today"))
            }
        } else if let note = magpieUsage.note {
            tip.append(note)
        }
        detail.toolTip = tip.joined(separator: "\n")
        detail.setAccessibilityLabel(tip.joined(separator: "；"))
    }
    func launcherView() -> NSView {
        let proxy = ProxyAppChoice.resolve()
        let isClash = proxy.map { Bundle(url:$0)?.bundleIdentifier == "io.github.clash-verge-rev.clash-verge-rev" || ProxyAppChoice.name($0).lowercased().hasPrefix("clash") } ?? false
        let proxyTitle = proxy.map { T("打开 \(ProxyAppChoice.name($0))", "Open \(ProxyAppChoice.name($0))") }
            ?? T("选择 VPN 应用…", "Choose VPN app…")
        var entries: [(title: String, short: String, symbol: String, resource: String?, action: Selector)] = []
        if codexRunning {
            entries.append((L("打开 Codex"), "Codex", "terminal", "LauncherCodex", #selector(openCodex)))
        }
        if showCCSwitchUsage {
            entries.append((T("打开 cc-switch", "Open cc-switch"), "cc-switch", "switch.2", nil, #selector(openCCSwitch)))
        }
        if showMagpieUsage {
            entries.append((T("打开 Magpie", "Open Magpie"), "Magpie", "chart.bar.xaxis", nil, #selector(openMagpie)))
        }
        let proxyIndex = entries.count
        entries.append((proxyTitle, "", "lock.shield", isClash ? "LauncherClash" : nil, #selector(openProxy)))
        let twoRows = proxyIndex == 3
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 308, height: twoRows ? 100 : 52))
        let diameter: CGFloat = 40
        let gap: CGFloat = 8
        let rowWidth = view.bounds.width - 12
        let compact = entries.count >= 3
        for (index, entry) in entries.enumerated() {
            let isProxy = index == proxyIndex
            let button = HoverButton(title: entry.title, target: self, action: entry.action)
            button.bezelStyle = .push
            if compact { button.controlSize = .large }
            else if #available(macOS 26.0, *) { button.controlSize = .extraLarge }
            else { button.controlSize = .large }
            button.isBordered = true
            button.font = .systemFont(ofSize: compact ? 12 : 13, weight: .medium)
            button.title = entry.short
            let iconSize: CGFloat = compact ? 16 : 20
            if let resource = entry.resource, let iconURL = Bundle.main.url(forResource: resource, withExtension: "svg"), let icon = NSImage(contentsOf: iconURL) {
                // Clash source has ~9% inset on each side; normalize visible mark size.
                let size: CGFloat = isProxy ? 22 : iconSize
                icon.size = NSSize(width: size, height: size)
                icon.isTemplate = true
                button.image = icon
            } else {
                var image = NSImage(systemSymbolName: entry.symbol, accessibilityDescription: nil)
                if image == nil && entry.symbol == "switch.2" {
                    image = NSImage(systemSymbolName: "arrow.left.arrow.right", accessibilityDescription: nil)
                }
                let pointSize: CGFloat = isProxy ? 17 : (compact ? 14 : 18)
                button.image = image?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular))
            }
            button.imageScaling = .scaleProportionallyDown
            if isProxy {
                button.identifier = NSUserInterfaceItemIdentifier("vpn-launcher")
                button.imagePosition = .imageOnly
                button.frame = NSRect(x: 6 + rowWidth - diameter, y: 6, width: diameter, height: diameter)
            } else {
                let topRow = twoRows && index < 2
                let width = topRow ? rowWidth : rowWidth - diameter - gap
                let paired = topRow || proxyIndex == 2
                let buttonWidth = paired ? (width - gap) / 2 : width
                button.imagePosition = .imageLeading
                button.frame = NSRect(x: 6 + CGFloat(index % 2) * (buttonWidth + gap),
                                      y: topRow ? 54 : 6, width: buttonWidth, height: diameter)
            }
            button.cell?.wraps = false
            button.cell?.isScrollable = true
            button.cell?.lineBreakMode = .byTruncatingTail
            button.toolTip = entry.title
            button.setAccessibilityLabel(entry.title)
            view.addSubview(button)
        }
        return view
    }
    @objc func setThreshold(_ sender: NSMenuItem) { AppPreferences.store.set(sender.tag,forKey:"threshold");refreshMenu(forceSettings:true) }
    @objc func toggleMonochrome() { AppPreferences.store.set(!monochrome, forKey: "monochromeIcon"); refreshMenu(forceSettings:true) }
    @objc func toggleSound() {
        let enabled = !AppPreferences.store.bool(forKey:"sound")
        AppPreferences.store.set(enabled, forKey:"sound")
        if enabled { NSSound.beep() } // Immediate preview also confirms the Mac's alert volume.
        refreshMenu(forceSettings:true)
    }
    // Timers are silent while the Mac sleeps, so wake is the only hint that the
    // menu-bar reading is stale. Wi-Fi and VPN usually need a moment to come back,
    // so the refresh waits out a short grace period instead of probing immediately.
    static let wakeGraceSeconds: TimeInterval = 5
    @objc func handleWake() {
        if Thread.isMainThread { armWakeRefresh() }
        else { DispatchQueue.main.async { [weak self] in self?.armWakeRefresh() } }
    }
    @objc func usageApplicationChanged(_ notification: Notification) {
        guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        if CCSwitchApp.matches(application), showCCSwitchUsage {
            trackCCSwitch(application)
            checkUsage()
        } else if MagpieApp.matches(application), showMagpieUsage {
            trackMagpie(application)
            checkMagpieUsage()
        }
        let proxyChanged = ProxyAppChoice.matches(application)
        if proxyChanged || CCSwitchApp.matches(application) || MagpieApp.matches(application) {
            checkPrimary(reselect: true)
        }
        if proxyChanged { checkGoogle() }
        refreshMenu(forcePanel: true)
    }
    private func installSettingsClickMonitor() {
        guard settingsClickMonitor == nil else { return }
        settingsClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.settingsOpen, event.window === self.popoverContainer.window else { return event }
            if let budget = self.budgetField, budget.window === event.window {
                let point = budget.convert(event.locationInWindow, from: nil)
                if budget.bounds.contains(point) { return event }
            }
            event.window?.makeFirstResponder(nil)
            return event
        }
    }
    private func installStatusClickMonitors() {
        guard statusMouseMonitors.isEmpty else { return }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] event in
            guard let self else { return event }
            if self.popover.isShown, !self.popover.window.frame.contains(NSEvent.mouseLocation) {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.popover.isShown else { return }
                    self.popover.performClose(nil)
                }
            }
            return event
        }) {
            statusMouseMonitors.append(local)
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] _ in
            guard let self else { return }
            let point = NSEvent.mouseLocation
            let statusFrame = self.statusItemView.flatMap(statusItemViewScreenFrame)
            let clickedStatus = statusFrame?.insetBy(dx: -2, dy: -2).contains(point) == true
            if clickedStatus || !self.popover.window.frame.contains(point) {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.popover.isShown else { return }
                    self.popover.performClose(nil)
                }
            }
        }) {
            statusMouseMonitors.append(global)
        }
    }
    private func trackRunningUsageApps() {
        if let application = NSWorkspace.shared.runningApplications.first(where: CCSwitchApp.matches) {
            trackCCSwitch(application)
        }
        if let application = NSWorkspace.shared.runningApplications.first(where: MagpieApp.matches) {
            trackMagpie(application)
        }
    }
    private func trackCCSwitch(_ application: NSRunningApplication) {
        guard !application.isTerminated, ccSwitchProcessID != application.processIdentifier else { return }
        ccSwitchProcessSource?.cancel()
        ccSwitchProcessID = application.processIdentifier
        let source = DispatchSource.makeProcessSource(identifier: application.processIdentifier, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.ccSwitchProcessSource?.cancel()
            self.ccSwitchProcessSource = nil
            self.ccSwitchProcessID = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self, !self.showCCSwitchUsage else { return }
                self.usage = CCSwitchUsageSnapshot()
                self.usageBusy = false
                self.checkPrimary(reselect: true)
                self.refreshMenu(forcePanel: true)
            }
        }
        ccSwitchProcessSource = source
        source.resume()
    }
    private func trackMagpie(_ application: NSRunningApplication) {
        guard !application.isTerminated, magpieProcessID != application.processIdentifier else { return }
        magpieProcessSource?.cancel()
        magpieProcessID = application.processIdentifier
        let source = DispatchSource.makeProcessSource(identifier: application.processIdentifier, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.magpieProcessSource?.cancel()
            self.magpieProcessSource = nil
            self.magpieProcessID = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self, !self.showMagpieUsage else { return }
                self.magpieUsage = MagpieUsageSnapshot()
                self.magpieUsageBusy = false
                self.checkPrimary(reselect: true)
                self.refreshMenu(forcePanel: true)
            }
        }
        magpieProcessSource = source
        source.resume()
    }
    @objc func dayChanged(_ notification: Notification) {
        usage = CCSwitchUsageSnapshot()
        magpieUsage = MagpieUsageSnapshot(allowance: magpieUsage.allowance)
        refreshMenu()
        checkUsage()
        checkMagpieUsage()
    }
    func armWakeRefresh() {
        guard wakeCoalescer.allows() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.wakeGraceSeconds) { [weak self] in
            guard let self = self, !self.manualRefresh else { return }
            self.checkQuota(); self.checkPrimary(); self.checkGoogle(); self.checkUsage(); self.checkMagpieUsage()
        }
    }
    @objc func refresh() {
        guard !manualRefresh else { return }
        refreshFinished = nil
        manualRefresh = true
        checkQuota(); checkPrimary(); checkGoogle(); checkUsage(); checkMagpieUsage()
        refreshMenu()
    }
    func checkQuota() { guard !quotaBusy else{return};quotaBusy=true
        DispatchQueue.global(qos:.utility).async { let result=fetchQuota();DispatchQueue.main.async { self.snapshot=result;self.quota=result.lines;self.weeklyRemaining=result.weeklyRemaining;self.quotaBusy=false;self.refreshMenu() } }
    }
    func checkUsage() {
        guard showCCSwitchUsage, !usageBusy else { return }
        usageBusy = true
        let started = Date()
        DispatchQueue.global(qos: .utility).async {
            let result = CCSwitchUsageStore.read(now: started)
            DispatchQueue.main.async {
                self.usageBusy = false
                guard Calendar.current.isDateInToday(started) else {
                    self.checkUsage()
                    return
                }
                self.usage = result
                self.refreshMenu()
            }
        }
    }
    func checkMagpieUsage() {
        guard showMagpieUsage, !magpieUsageBusy else { return }
        magpieUsageBusy = true
        let includeMonth = BudgetPeriod.selected == .month && BudgetPeriod.month.amount > 0
        let started = Date()
        DispatchQueue.global(qos: .utility).async {
            let result = MagpieUsageStore.read(includeMonth: includeMonth)
            DispatchQueue.main.async {
                self.magpieUsageBusy = false
                guard Calendar.current.isDateInToday(started) else {
                    self.checkMagpieUsage()
                    return
                }
                self.magpieUsage = result
                // A period change can arrive while the standard usage read is in flight.
                if !includeMonth && BudgetPeriod.selected == .month && BudgetPeriod.month.amount > 0 {
                    self.checkMagpieUsage()
                }
                self.refreshMenu()
            }
        }
    }
    func checkPrimary(reselect: Bool = false) {
        guard !probeBusy || reselect else { return }
        primaryGeneration += 1
        let generation = primaryGeneration
        let magpie = showMagpieUsage
        let ccSwitch = showCCSwitchUsage
        let useHTTPS = proxyRunning
        probeBusy = true
        DispatchQueue.global(qos: .utility).async {
            let sample = APIObservation.latest(magpie: magpie, ccSwitch: ccSwitch)
            let httpsLatency = sample == nil && useHTTPS ? probe(.chatGPT) : nil
            DispatchQueue.main.async {
                guard generation == self.primaryGeneration else { return }
                self.probeBusy = false
                self.applyPrimary(sample, httpsChecked: useHTTPS && sample == nil, httpsLatency: httpsLatency)
                self.refreshMenu()
            }
        }
    }
    func applyPrimary(_ sample: APIObservation?, httpsChecked: Bool, httpsLatency: Int?) {
        let previous = apiObservation
        apiObservation = sample
        checked = httpsChecked
        latency = httpsLatency
        if previous?.source != sample?.source || previous?.provider != sample?.provider || (sample == nil && !httpsChecked) {
            recentFailures.removeAll()
            reminder = FailureReminder(lastAlert: reminder.lastAlert)
        }
        // Polling the same request twice must never count as two failures.
        guard sample != previous || httpsChecked else { return }
        let reachable = sample?.succeeded ?? (httpsLatency != nil)
        recentFailures.append(!reachable)
        recentFailures = Array(recentFailures.suffix(10))
        if reminder.record(reachable: reachable), AppPreferences.store.bool(forKey: "sound") {
            NSSound.beep()
        }
    }
    func checkGoogle() {
        guard proxyRunning else {
            googleGeneration += 1
            googleChecked = false; googleLatency = nil; googleBusy = false
            refreshMenu()
            return
        }
        guard !googleBusy else { return }
        googleBusy = true
        let generation = googleGeneration
        DispatchQueue.global(qos: .utility).async {
            let value = probe(.google)
            DispatchQueue.main.async {
                guard generation == self.googleGeneration else { return }
                self.googleLatency = value
                self.googleChecked = true
                self.googleBusy = false
                self.refreshMenu()
            }
        }
    }
    @objc func openCodex() {
        popover.performClose(nil)
        launcherError = NSWorkspace.shared.open(URL(string: "codex://")!) ? nil : L("无法打开 Codex")
        refreshMenu()
    }
    @objc func chooseProxy() {
        _ = selectProxyApplication()
        togglePanel()
        settingsOpen = true
        refreshMenu()
    }
    private func selectProxyApplication() -> URL? {
        popover.performClose(nil)
        let panel=NSOpenPanel()
        panel.title=T("选择代理应用", "Choose proxy app")
        panel.message=T("只打开应用，不会更改代理连接。", "Opens the app only; does not change your connection.")
        panel.canChooseFiles=true;panel.canChooseDirectories=false;panel.allowsMultipleSelection=false
        panel.directoryURL=URL(fileURLWithPath:"/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        NSApp.activate(ignoringOtherApps:true)
        if panel.runModal() == .OK, let url=panel.url {
            do {
                guard ProxyAppChoice.valid(url) else { throw CocoaError(.fileReadUnsupportedScheme) }
                let data=try url.bookmarkData(options:[],includingResourceValuesForKeys:nil,relativeTo:nil)
                AppPreferences.store.set(data,forKey:ProxyAppChoice.key)
                checkPrimary(reselect: true)
                checkGoogle()
                return url
            } catch { showLauncherError(T("无法使用这个应用，请重新选择。", "Cannot use this app. Please choose another.")) }
        }
        return nil
    }
    func showLauncherError(_ message:String) {
        let alert=NSAlert();alert.messageText=message;alert.addButton(withTitle:L("知道了"));alert.runModal()
    }
    @objc func openProxy() {
        guard let url = ProxyAppChoice.resolve() ?? selectProxyApplication() else { return }
        popover.performClose(nil)
        let config = NSWorkspace.OpenConfiguration(); config.activates = true
        NSWorkspace.shared.openApplication(at:url, configuration:config) { _, error in
            DispatchQueue.main.async {
                if error != nil { self.showLauncherError(T("无法打开所选代理应用，请在设置中重新选择。", "Could not open the proxy app. Choose it again in Settings.")) }
            }
        }
    }
    @objc func openCCSwitch() {
        guard let url = CCSwitchApp.resolve() else {
            showLauncherError(T("未找到 cc-switch，请先安装。", "cc-switch not found. Install it first."))
            return
        }
        popover.performClose(nil)
        let config = NSWorkspace.OpenConfiguration(); config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
            DispatchQueue.main.async {
                if error != nil { self.showLauncherError(T("无法打开 cc-switch。", "Could not open cc-switch.")) }
            }
        }
    }
    @objc func openMagpie() {
        guard let url = MagpieApp.resolve() else {
            showLauncherError(T("未找到 Magpie，请先安装。", "Magpie not found. Install it first."))
            return
        }
        popover.performClose(nil)
        let config = NSWorkspace.OpenConfiguration(); config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
            DispatchQueue.main.async {
                if error != nil { self.showLauncherError(T("无法打开 Magpie。", "Could not open Magpie.")) }
            }
        }
    }
    @objc func quit() {
        popover.performClose(nil)
        let alert = NSAlert()
        alert.messageText = L("退出 AI Dock？")
        alert.informativeText = L("退出后将停止额度和连接状态检测。")
        alert.addButton(withTitle: L("取消"))
        alert.addButton(withTitle: L("退出"))
        alert.buttons[0].keyEquivalent = "\r"
        alert.buttons[1].keyEquivalent = ""
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn { NSApp.terminate(nil) }
        else { togglePanel() }
    }
}
if CommandLine.arguments.contains("--self-test") {
    L10n.override = "zh-Hans"
    UsageCurrency.testingRate = 6.7
    let _ = NSApplication.shared
    let panelBackground = PanelBackgroundView(frame: .zero)
    precondition(panelBackground.material == .hudWindow)
    precondition(!panelBackground.isEmphasized)
    precondition(panelBackground.appearance == nil,
                 "Panel material must follow the active menu-bar appearance")
    precondition(vibrantPanelAppearance(matching: NSAppearance(named: .darkAqua)!).name == .vibrantDark)
    precondition(vibrantPanelAppearance(matching: NSAppearance(named: .aqua)!).name == .vibrantLight)
    let selectionFrame = centeredFrame(
        around: NSRect(x: 975, y: 958, width: 22, height: 24),
        size: StatusSelectionGeometry.size
    )
    precondition(selectionFrame == NSRect(x: 968, y: 958, width: 36, height: 24),
                 "Status selection must stay centered on the actual status item")
    let selectionFill = StatusSelectionFillView.fillColor.usingColorSpace(.deviceRGB)!
    precondition(selectionFill.redComponent > 0.99 && selectionFill.greenComponent > 0.99
                 && selectionFill.blueComponent > 0.99 && selectionFill.alphaComponent > 0.15
                 && selectionFill.alphaComponent < 0.25,
                 "Status selection must use one fixed light fill independent of app appearance")
    let selectionWindow = StatusSelectionWindow()
    let clickWindow = StatusClickWindow()
    precondition(selectionWindow.frame.size == StatusSelectionGeometry.size
                 && clickWindow.frame.size == StatusSelectionGeometry.size,
                 "Status fill and click target must share one fixed geometry")
    precondition(selectionWindow.ignoresMouseEvents && !clickWindow.ignoresMouseEvents,
                 "Only the transparent click target may receive pointer input")
    precondition(StatusSelectionGeometry.clickTargetLevel.rawValue
                 == StatusSelectionGeometry.selectionLevel.rawValue + 1,
                 "The click target must stay above the visible fill")
    precondition(selectionWindow.level == StatusSelectionGeometry.selectionLevel
                 && clickWindow.level == StatusSelectionGeometry.clickTargetLevel,
                 "Status windows must use the shared levels")
    let statusView = StatusItemView(frame: NSRect(x: 0, y: 0, width: 20, height: 24))
    precondition(statusView.hitTest(NSPoint(x: 10, y: 12)) == nil,
                 "The status-item host must never enter its own pressed state")
    let fixture = App()
    AppPreferences.resetTestStore()
    let savedBudget = AppPreferences.store.object(forKey: "deepseekWeeklyBudget")
    AppPreferences.store.set(0.0, forKey: "deepseekWeeklyBudget")
    fixture.magpieUsageVisibilityOverride = false
    fixture.codexRunningOverride = true
    fixture.proxyRunningOverride = true
    fixture.usage.coversCodex = false
    fixture.ccSwitchUsageVisibilityOverride = true
    precondition(!fixture.showsBudget, "Without a cc-switch budget the ring must retain Codex quota")
    fixture.ccSwitchUsageVisibilityOverride = false
    precondition(!fixture.showsBudget)
    let offSettings = fixture.settingsView()
    precondition(BudgetPeriod.selected == .off && offSettings.frame.height == 324)
    precondition(!offSettings.subviews.contains { ($0 as? NSTextField)?.isEditable == true })
    let periodPicker = offSettings.subviews.compactMap { $0 as? NSSegmentedControl }.first { $0.action == #selector(App.setBudgetPeriod(_:)) }!
    precondition(periodPicker.segmentCount == 4 && periodPicker.selectedSegment == 0)
    periodPicker.selectedSegment = 2
    fixture.setBudgetPeriod(periodPicker)
    let settings = fixture.settingsView()
    precondition(settings.subviews.allSatisfy { settings.bounds.contains($0.frame) })
    precondition(settings.frame.size == NSSize(width: 320, height: 356))
    precondition(settings.subviews.compactMap { $0 as? NSSwitch }.count == 3, "usage sources must not expose manual visibility switches")
    let initialBudgetField = settings.subviews.compactMap { $0 as? NSTextField }.first { $0.isEditable }!
    let thresholdControl = settings.subviews.compactMap { $0 as? NSSegmentedControl }.first { $0.action == #selector(App.setThresholdChoice(_:)) }!
    let languageControl = settings.subviews.compactMap { $0 as? NSPopUpButton }.first!
    let proxyControl = settings.subviews.compactMap { $0 as? NSButton }.first { $0.action == #selector(App.chooseProxy) }!
    precondition(initialBudgetField.frame.midY - thresholdControl.frame.midY == 32)
    precondition(languageControl.frame.midY - proxyControl.frame.midY == 32)
    precondition([thresholdControl, languageControl, proxyControl].allSatisfy {
        $0.frame.minX == initialBudgetField.frame.minX && $0.frame.maxX == initialBudgetField.frame.maxX
    }, "Settings controls must align in one column")
    precondition(initialBudgetField.focusRingType == .none,
                 "Budget field must not draw a default focus ring before or after clicking")
    precondition(fixture.popoverContainer.frame.size == NSSize(width:320,height:292))
    let topAlignedFrame = frameKeepingTopEdge(NSRect(x: 100, y: 250, width: 320, height: 250),
                                              topEdge: 592)
    precondition(topAlignedFrame.maxY == 592 && topAlignedFrame.minX == 100,
                 "Page resizing must preserve the panel top edge")
    let lightAppearance = NSAppearance(named: .aqua)!
    let darkAppearance = NSAppearance(named: .darkAqua)!
    let lightCardFill = usageCardFillColor(for: lightAppearance)
    let darkCardFill = usageCardFillColor(for: darkAppearance)
    let lightTrackFill = usageTrackFillColor(for: lightAppearance)
    let darkTrackFill = usageTrackFillColor(for: darkAppearance)
    let lightSeparator = panelSeparatorColor(for: lightAppearance).usingColorSpace(.deviceRGB)!
    let darkSeparator = panelSeparatorColor(for: darkAppearance).usingColorSpace(.deviceRGB)!
    precondition(StatusPanel.menuBarGap == 5,
                 "The panel must keep the compact native menu-bar gap")
    precondition(darkSeparator.redComponent > 0.99 && darkSeparator.greenComponent > 0.99
                 && darkSeparator.blueComponent > 0.99
                 && abs(darkSeparator.alphaComponent - 0.14) < 0.0001,
                 "Dark separators must be a translucent white hairline")
    precondition(lightSeparator.redComponent < 0.01 && lightSeparator.greenComponent < 0.01
                 && lightSeparator.blueComponent < 0.01
                 && abs(lightSeparator.alphaComponent - 0.12) < 0.0001,
                 "Light separators must remain a translucent dark hairline")
    precondition(lightCardFill.redComponent > 0.99 && darkCardFill.redComponent > 0.99,
                 "Usage cards must use the launcher-matched gray surface")
    precondition(lightCardFill.alphaComponent > 0.15 && darkCardFill.alphaComponent > 0.04
                 && lightCardFill.alphaComponent < 0.25 && darkCardFill.alphaComponent < 0.12,
                 "Usage card surface must remain legible in both appearances")
    precondition(lightTrackFill.redComponent < 0.01 && darkTrackFill.redComponent > 0.99,
                 "Usage tracks must follow the system label appearance")
    let savedRemaining = fixture.weeklyRemaining
    fixture.weeklyRemaining = nil
    let failedQuotaTitle = fixture.dashboardView(state:.normal).subviews
        .compactMap { $0 as? NSTextField }.first { $0.stringValue == "Codex" }
    precondition(failedQuotaTitle?.textColor?.isEqual(NSColor.secondaryLabelColor) == true,
                 "Codex title must be gray when quota is unavailable")
    fixture.weeklyRemaining = 0.8
    let availableQuotaTitle = fixture.dashboardView(state:.normal).subviews
        .compactMap { $0 as? NSTextField }.first { $0.stringValue == "Codex" }
    precondition(availableQuotaTitle?.textColor?.isEqual(NSColor.labelColor) == true,
                 "Codex title must return to primary color when quota is available")
    fixture.weeklyRemaining = savedRemaining
    precondition(fixture.dashboardView(state:.normal).frame.height == 168)
    precondition(fixture.dashboardView(state:.normal).frame.height + fixture.launcherView().frame.height + 4 == 224,
                 "Dashboard must collapse when the usage card is hidden")
    fixture.snapshot.resetCredits=2;fixture.snapshot.ordinaryUsageAllowed=false
    precondition(fixture.dashboardView(state:.normal).frame.height == 168)
    fixture.settingsOpen=true
    fixture.popoverDidClose(Notification(name:NSPopover.didCloseNotification))
    precondition(!fixture.settingsOpen)
    fixture.refreshGlyph.update(.running)
    precondition(!fixture.refreshGlyph.isEnabled && fixture.refreshGlyph.hasFixedRotationCenter())
    fixture.refreshGlyph.frame.origin = NSPoint(x:220,y:118)
    fixture.refreshGlyph.update(.running)
    precondition(fixture.refreshGlyph.hasFixedRotationCenter())
    fixture.refreshGlyph.update(.success)
    precondition(fixture.refreshGlyph.isEnabled && fixture.refreshGlyph.toolTip == "刷新完成")
    fixture.refreshGlyph.update(.failure)
    precondition(fixture.refreshGlyph.toolTip!.contains("部分数据"))
    precondition(RefreshGlyphButton.arcCenter == NSPoint(x:16,y:16))
    precondition(!fixture.refreshGlyph.isSpinning)
    fixture.refreshGlyph.update(.idle)
    precondition(!fixture.refreshGlyph.isSpinning)
    let dashboard=fixture.dashboardView(state:.normal)
    let gear=dashboard.subviews.compactMap { $0 as? NSButton }.first { $0.toolTip == L("设置") }!
    let back=settings.subviews.compactMap { $0 as? NSButton }.first { $0.toolTip == L("返回首页") }!
    // The panel is top-anchored, so a taller Settings page keeps Back at the
    // same on-screen position even though its frame y is larger.
    let dashboardOriginY = fixture.launcherView().frame.height + 4
    let rootHeight = dashboard.frame.height + dashboardOriginY
    let backTopGap = settings.frame.height - back.frame.maxY
    let gearTopGap = rootHeight - (gear.frame.maxY + dashboardOriginY)
    precondition(abs(backTopGap - gearTopGap) < 0.5, "Back must share the on-screen Settings hit target")
    precondition(back.frame.minX == gear.frame.minX + 6, "Back must share the Settings horizontal inset")
    let timedStart=ProcessInfo.processInfo.systemUptime
    let timed=fetchQuota(path:"/bin/sh",arguments:["-c", "trap '' TERM; while :; do read line || :; done"],timeout:0.3)
    precondition(timed.weeklyRemaining == nil && timed.lines.first!.contains("超时"))
    precondition(ProcessInfo.processInfo.systemUptime-timedStart < 1.5, "Quota timeout must reap unresponsive child")
    let missing=fetchQuota(path:"/nonexistent/aidock-test-cli",timeout:0.1)
    precondition(missing.lines == [L("未找到 Codex CLI")])
    var gate = RefreshCoalescer(minimumInterval: 10)
    let wakeTime = Date(timeIntervalSince1970: 60000)
    precondition(gate.allows(now: wakeTime), "First wake must refresh")
    precondition(!gate.allows(now: wakeTime.addingTimeInterval(1)), "Duplicate wake must be coalesced")
    precondition(!gate.allows(now: wakeTime.addingTimeInterval(9.9)))
    precondition(gate.allows(now: wakeTime.addingTimeInterval(10.1)), "A later wake must refresh again")
    fixture.settingsOpen = false
    let buildsBefore = fixture.panelBuildCount
    fixture.refreshMenu()
    precondition(fixture.panelBuildCount == buildsBefore, "Closed panel must not rebuild its view tree")
    fixture.refreshMenu(forcePanel: true)
    precondition(fixture.panelBuildCount == buildsBefore + 1, "Opening the panel must build it exactly once")
    precondition(fixture.popoverContainer.frame.size == NSSize(width: 320, height: 224))
    fixture.settingsOpen = true
    fixture.refreshMenu()
    precondition(fixture.panelBuildCount == buildsBefore + 2, "Settings must still build while on screen")
    precondition(fixture.popoverContainer.frame.size == settings.frame.size)
    fixture.refreshMenu()
    precondition(fixture.panelBuildCount == buildsBefore + 2, "Background refreshes must preserve the Settings view and text focus")
    let budgetField = settings.subviews.compactMap { $0 as? NSTextField }.first { $0.isEditable }
    let budgetBuildCount = fixture.panelBuildCount
    budgetField?.stringValue = "1.50"
    if let budgetField { fixture.setBudget(budgetField) }
    precondition(fixture.panelBuildCount == budgetBuildCount, "Committing the budget must not replace the focused text field")
    let committedBudget = AppPreferences.store.double(forKey: "deepseekWeeklyBudget")
    precondition(abs(committedBudget - 1.5 / 6.7) < 0.000001)
    budgetField?.stringValue = ""
    if let budgetField { fixture.setBudget(budgetField) }
    precondition(abs(AppPreferences.store.double(forKey: "deepseekWeeklyBudget") - committedBudget) < 0.000001,
                 "An incidental empty field must restore the saved budget instead of clearing it")
    precondition(budgetField?.stringValue.isEmpty == false)
    budgetField?.stringValue = "0"
    if let budgetField { fixture.setBudget(budgetField) }
    precondition(AppPreferences.store.double(forKey: "deepseekWeeklyBudget") == 0,
                 "An explicit zero must still clear the budget")
    fixture.settingsOpen = false
    let suite="app.aidock.selftest."+UUID().uuidString
    let defaults=UserDefaults(suiteName:suite)!
    defaults.set(Data([0,1,2]),forKey:ProxyAppChoice.key)
    precondition(ProxyAppChoice.resolve(defaults:defaults) == nil, "Invalid saved choice must not silently fall back")
    defaults.removePersistentDomain(forName:suite)
    precondition(!ProxyAppChoice.valid(URL(fileURLWithPath:"/tmp")))
    print("PASS: bounded unresponsive CLI cleanup, missing CLI, stopped animations, same-position Back, invalid app selection")
    print("PASS: duplicate wake coalescing, closed panel never rebuilt, on-screen settings still rebuilt")
    print("PASS: native symbols, contained settings controls, refresh running/success/failure states")
    for target in ProbeTarget.allCases {
        precondition(target.accepts(HTTPURLResponse(url: target.url, statusCode: target.expectedStatus, httpVersion: nil, headerFields: nil)!))
        precondition(!target.accepts(HTTPURLResponse(url: target.url, statusCode: 403, httpVersion: nil, headerFields: nil)!))
        precondition(!target.accepts(HTTPURLResponse(url: URL(string: "https://example.com/")!, statusCode: target.expectedStatus, httpVersion: nil, headerFields: nil)!))
    }
    precondition(probeLabel("ChatGPT", checked: true, latency: 5000, threshold: 3000).contains("偏慢"))
    precondition(probeLabel("Google", checked: true, latency: 100, threshold: 3000).contains("正常"))
    precondition(probeLabel("Google", checked: true, latency: nil, threshold: 3000).contains("未连通"))
    precondition(probeLabel("Google", checked: false, latency: nil, threshold: 3000).contains("检测中"))
    print("PASS: independent target response validation and compact per-target status labels")
    let apiTime = Date(timeIntervalSince1970: 1_800_000_000)
    let apiFile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let history = """
    {"t":"\(apiTime.addingTimeInterval(-25).ISO8601Format())","provider":"relay","status":200,"ms":21000,"ttft_ms":15300}
    {"t":"\(apiTime.ISO8601Format())","provider":"relay","status":499}
    {"partial":
    """
    try! Data(history.utf8).write(to: apiFile)
    let good = APIObservation.magpie(from: apiFile, now: apiTime)!
    precondition(APIObservation.magpie(from: apiFile, now: apiTime.addingTimeInterval(300)) == nil)
    try? FileManager.default.removeItem(at: apiFile)
    precondition(good.title == "Relay API" && !good.isRecent(at: apiTime.addingTimeInterval(296)))
    precondition(good.state == .normal && good.value == "正常" && good.detail.contains("首个 token 等待 15.3 秒"))
    let untimed = APIObservation(source: .ccSwitch, provider: "other", time: apiTime, status: 204, firstTokenMS: nil)
    precondition(untimed.state == .normal && untimed.value == "正常" && !untimed.detail.contains("token"))
    L10n.override = "en"
    precondition(good.value == "OK" && good.detail.contains("Time to first token 15.3 s"))
    L10n.override = "zh-Hans"
    fixture.applyPrimary(good, httpsChecked: false, httpsLatency: nil)
    let apiPanel = fixture.dashboardView(state: .normal)
    let apiFields = apiPanel.subviews.compactMap { $0 as? NSTextField }
    precondition(apiFields.contains { $0.stringValue == "Relay API" && $0.toolTip == good.detail })
    precondition(apiFields.contains { $0.stringValue == "正常" && $0.toolTip == good.detail })
    precondition(!apiFields.contains { $0.stringValue.contains("15.3") })
    precondition(apiFields.contains { $0.stringValue == "Google" } && !apiFields.contains { $0.stringValue == "ChatGPT" })
    let limited = APIObservation(source: .magpie, provider: "relay", time: apiTime, status: 429, firstTokenMS: nil)
    fixture.applyPrimary(limited, httpsChecked: false, httpsLatency: nil)
    fixture.applyPrimary(limited, httpsChecked: false, httpsLatency: nil)
    precondition(limited.state == .failed && limited.value == "限流" && fixture.reminder.failures == 1)
    fixture.proxyRunningOverride = false
    let standalone = fixture.dashboardView(state: .failed).subviews.compactMap { $0 as? NSTextField }
    precondition(standalone.contains { $0.stringValue == "限流" } && !standalone.contains { $0.stringValue == "Google" })
    fixture.proxyRunningOverride = true
    fixture.applyPrimary(nil, httpsChecked: true, httpsLatency: 120)
    precondition(fixture.apiObservation == nil && fixture.reminder.failures == 0 && fixture.latency == 120)
    print("PASS: HTTP-based API status, bilingual first-token tooltip, partial records, expiry, deduplication and fallback")
    let w:[String:Any] = ["usedPercent":19.0,"windowDurationMins":10080,"resetsAt":1794882500.0]
    precondition(Quota.lines(["rateLimits":["primary":w]])[0].contains("81%"))
    precondition(Quota.lines([:]) == ["当前账户未提供额度数据"])
    precondition(Quota.lines(["rateLimits":["primary":["usedPercent":140.0]]])[0].contains("0%"))
    precondition(Quota.lines(["ordinaryUsageAllowed":false]).contains("服务端提示：常规额度暂不可用"))
    var reminder = FailureReminder()
    let testTime = Date(timeIntervalSince1970: 10000)
    for _ in 0..<20 { precondition(!reminder.record(reachable: true, now: testTime)) }
    precondition(!reminder.record(reachable: false, now: testTime))
    precondition(reminder.record(reachable: false, now: testTime))
    precondition(!reminder.record(reachable: false, now: testTime.addingTimeInterval(3600)))
    for _ in 0..<2 { precondition(!reminder.record(reachable: true, now: testTime)) }
    for _ in 0..<2 { precondition(!reminder.record(reachable: false, now: testTime.addingTimeInterval(3600))) }
    for _ in 0..<3 { precondition(!reminder.record(reachable: true, now: testTime)) }
    for _ in 0..<2 { precondition(!reminder.record(reachable: false, now: testTime.addingTimeInterval(100))) }
    precondition(reminder.record(reachable: false, now: testTime.addingTimeInterval(1800)))
    print("PASS: no modal failure alert; optional sound gated by two failures, one per incident, 30-minute cooldown")
    precondition(Quota.weeklyRemaining(["rateLimits": ["secondary": w]]) == 0.81)
    precondition(Quota.weeklyRemaining([:]) == nil)
    precondition(Quota.weeklyRemaining(["rateLimits": ["primary": ["usedPercent": 20.0, "windowDurationMins": 300]]]) == nil)
    precondition(Quota.weeklyRemaining(["rateLimitsByLimitId": ["other": ["secondary": w]]]) == nil)
    precondition(Quota.weeklyRemaining(["rateLimits": ["limitId": "other", "secondary": w]]) == nil)
    for (used, expected) in [(100.0, 0.0), (140.0, 0.0), (-10.0, 1.0), (0.0, 1.0)] {
        precondition(Quota.weeklyRemaining(["rateLimits": ["primary": ["usedPercent": used, "windowDurationMins": 10080] as [String: Any]]]) == expected)
    }
    precondition(Quota.weeklyRemaining(["rateLimits": ["primary": ["usedPercent": Double.nan, "windowDurationMins": 10080]]]) == nil)
    precondition(ProbeState.state(checked: false, latency: nil, threshold: 3000) == .unknown)
    precondition(ProbeState.state(checked: true, latency: nil, threshold: 3000) == .failed)
    precondition(ProbeState.state(checked: true, latency: 3000, threshold: 3000) == .normal)
    precondition(ProbeState.state(checked: true, latency: 3001, threshold: 3000) == .slow)
    let now = Date(timeIntervalSince1970: 1000)
    precondition(Quota.countdown(now.addingTimeInterval(49 * 3600), now: now) == "距重置 2 天 1 小时")
    precondition(Quota.countdown(now.addingTimeInterval(60), now: now) == "距重置不足 1 小时")
    precondition(Quota.countdown(now, now: now).contains("等待同步"))
    precondition(Quota.snapshot([:]).resetCredits == nil)
    precondition(Quota.snapshot(["rateLimitResetCredits": ["availableCount": 0]]).resetCredits == nil)
    precondition(Quota.snapshot(["rateLimitResetCredits": ["availableCount": 2]]).resetCredits == 2)
    precondition(!persistentProbeFailure([]))
    precondition(!persistentProbeFailure([true]))
    precondition(!persistentProbeFailure([true, false, true]))
    precondition(persistentProbeFailure([false, true, true]))
    precondition(!persistentProbeFailure([true, true, false]))
    precondition(LampStyle.resolve(state: .unknown, monochrome: true, persistentFailure: false) == .hollow)
    precondition(LampStyle.resolve(state: .normal, monochrome: true, persistentFailure: true) == .white)
    precondition(LampStyle.resolve(state: .slow, monochrome: true, persistentFailure: true) == .gray)
    precondition(LampStyle.resolve(state: .failed, monochrome: true, persistentFailure: false) == .red)
    precondition(LampStyle.resolve(state: .failed, monochrome: true, persistentFailure: true) == .red)
    precondition(LampStyle.resolve(state: .failed, monochrome: false, persistentFailure: false) == .red)
    precondition(LampAnimationPlan.shouldFlash(target: .red, monochrome: false))
    precondition(!LampAnimationPlan.shouldFlash(target: .red, monochrome: true))
    precondition(!LampAnimationPlan.shouldFlash(target: .orange, monochrome: false))
    precondition(abs(LampAnimationPlan.eased(0.5) - 0.5) < 0.0001)
    precondition(abs(LampAnimationPlan.flashAlpha(0.5) - 0.45) < 0.0001)
    // Menu-bar slow must match the panel swatch: both are system orange, not yellow.
    precondition(LampStyle.resolve(state: .slow, monochrome: false, persistentFailure: false) == .orange)
    precondition(ProbeState.state(checked: true, latency: 3001, threshold: 3000) == .slow)
    precondition(ProbeState.state(checked: true, latency: 3001, threshold: 3000).color == NSColor.systemOrange)
    precondition(ProbeState.state(checked: true, latency: 100, threshold: 3000).color == NSColor.systemGreen)
    print("PASS: optional monochrome lamp, hollow unknown, consecutive failure gate and recovery")
    print("PASS: slow lamp and panel swatch share system orange; green/red unchanged")
    print("PASS: countdown and authoritative optional reset credits")
    print("PASS: weekly selection, unknown/nonweekly/other buckets, quota bounds, nonfinite data, all lamp states")
    print("PASS: quota parsing, missing data, clamping, backend denial; failure reminder policy")
    var usageCalendar = Calendar(identifier: .iso8601)
    usageCalendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    let usageNow = usageCalendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 15))!
    let usageToday = Int(usageNow.timeIntervalSince1970)
    let usageDB = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("aidock-usage-\(UUID().uuidString).db")
    var usageHandle: OpaquePointer?
    precondition(sqlite3_open(usageDB.path, &usageHandle) == SQLITE_OK)
    if let handle = usageHandle {
        let sql = """
        CREATE TABLE providers (id TEXT NOT NULL, app_type TEXT NOT NULL, name TEXT NOT NULL, PRIMARY KEY (id, app_type));
        CREATE TABLE proxy_request_logs (provider_id TEXT, app_type TEXT, created_at INTEGER, total_cost_usd REAL, input_tokens INTEGER, output_tokens INTEGER, status_code INTEGER, model TEXT);
        INSERT INTO providers VALUES ('p1','claude-desktop','DeepSeek');
        INSERT INTO proxy_request_logs VALUES ('p1','claude-desktop',\(usageToday + 86400),NULL,1,1,200,NULL);
        INSERT INTO proxy_request_logs VALUES ('p1','claude-desktop',\(usageToday + 86400 * 20),1.25,1,1,200,NULL);
        INSERT INTO providers VALUES ('p2','codex','Other');
        INSERT INTO proxy_request_logs VALUES ('p1','claude-desktop',\(usageToday),0.10,1000,500,200,'deepseek-flash');
        INSERT INTO proxy_request_logs VALUES ('p1','claude-desktop',\(usageToday - 3600),0.05,200,100,402,'deepseek-flash');
        INSERT INTO proxy_request_logs VALUES ('p1','claude-desktop',\(usageToday - 86400 * 2),0.20,3000,1000,200,'deepseek-flash');
        INSERT INTO proxy_request_logs VALUES ('p1','claude-desktop',\(usageToday - 86400 * 8),9.99,999999,999999,200,'deepseek-flash');
        INSERT INTO proxy_request_logs VALUES ('p2','codex',\(usageToday),5.00,50000,50000,200,NULL);
        """
        precondition(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(handle)
    }
    let apiDB = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var apiDBHandle: OpaquePointer?
    precondition(sqlite3_open(apiDB.path, &apiDBHandle) == SQLITE_OK)
    let apiSQL = """
    CREATE TABLE proxy_request_logs (provider_id TEXT, created_at INTEGER, status_code INTEGER, first_token_ms INTEGER, data_source TEXT);
    INSERT INTO proxy_request_logs VALUES ('test',\(usageToday - 10),402,NULL,'proxy');
    INSERT INTO proxy_request_logs VALUES ('test',\(usageToday - 1),200,100,'import');
    """
    precondition(sqlite3_exec(apiDBHandle, apiSQL, nil, nil, nil) == SQLITE_OK)
    sqlite3_close(apiDBHandle)
    precondition(APIObservation.ccSwitch(from: apiDB, now: usageNow)?.value == "余额不足")
    precondition(APIObservation.ccSwitch(from: apiDB, now: usageNow.addingTimeInterval(300)) == nil)
    try? FileManager.default.removeItem(at: apiDB)
    precondition(APIObservation.ccSwitch(from: usageDB, now: usageNow) == nil)
    let usage = CCSwitchUsageStore.read(now: usageNow, databasePath: usageDB, calendar: usageCalendar)
    precondition(usage.available)
    precondition(abs((usage.todayCost ?? -1) - 5.15) < 0.0001)
    precondition(usage.todayRequests == 3 && usage.todayInput == 51200 && usage.todayOutput == 50600)
    precondition(usage.weekRequests == 4 && usage.totalTokensWeek == 105800)
    precondition(abs((usage.weekCost ?? -1) - 5.35) < 0.0001)
    precondition(usage.insufficientToday == 1)
    precondition(usage.providerCount == 2 && usage.coversCodex)
    precondition(abs((usage.monthSpend ?? -1) - 15.34) < 0.0001)
    let nextMonth = usageCalendar.date(from: DateComponents(year: 2027, month: 1, day: 1))!
    let rollover = CCSwitchUsageStore.read(now: nextMonth, databasePath: usageDB, calendar: usageCalendar)
    precondition(rollover.monthSpend == 0 && rollover.todaySpend == 0 && rollover.weekSpend == 1.25)
    let partial = CCSwitchUsageStore.read(now: usageNow.addingTimeInterval(86400), databasePath: usageDB, calendar: usageCalendar)
    precondition(partial.monthSpend == nil && partial.weekSpend == nil && partial.todaySpend == nil)
    precondition(BudgetPeriod.monthStart(usageNow, calendar: usageCalendar) == usageCalendar.date(from: DateComponents(year: 2026, month: 12, day: 1)))
    let emptyUsage = CCSwitchUsageSnapshot(available: true)
    precondition(emptyUsage.todaySpend == 0 && emptyUsage.weekSpend == 0)
    var unpricedUsage = CCSwitchUsageSnapshot(available: true)
    unpricedUsage.weekRequests = 1
    precondition(unpricedUsage.weekSpend == nil, "Unpriced rows must not be reported as zero spend")
    let usageWeekStart = CCSwitchUsageStore.weekStart(usageNow, calendar: usageCalendar)
    precondition(usageCalendar.component(.weekday, from: usageWeekStart) == 2, "Weekly budget must start on Monday")
    precondition(usageCalendar.startOfDay(for: usageWeekStart) == usageWeekStart)
    precondition(MagpieUsageStore.weekPeriod(usageNow, calendar: usageCalendar) == "2026-12-07..2026-12-11")
    precondition(MagpieUsageStore.weekPeriod(usageWeekStart, calendar: usageCalendar) == "2026-12-07..2026-12-07")
    let missingUsage = CCSwitchUsageStore.read(databasePath: URL(fileURLWithPath: "/nonexistent/aidock-usage.db"), calendar: usageCalendar)
    precondition(!missingUsage.available && missingUsage.note != nil)
    let oldUsageDB = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("aidock-usage-old-\(UUID().uuidString).db")
    var oldUsageHandle: OpaquePointer?
    precondition(sqlite3_open(oldUsageDB.path, &oldUsageHandle) == SQLITE_OK)
    if let handle = oldUsageHandle {
        let sql = """
        CREATE TABLE providers (id TEXT, app_type TEXT, name TEXT);
        CREATE TABLE proxy_request_logs (provider_id TEXT, app_type TEXT, created_at INTEGER, total_cost_usd REAL, input_tokens INTEGER, output_tokens INTEGER);
        """
        precondition(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(handle)
    }
    let oldUsage = CCSwitchUsageStore.read(now: usageNow, databasePath: oldUsageDB, calendar: usageCalendar)
    precondition(!oldUsage.available, "Old cc-switch schema must degrade instead of returning wrong totals")
    fixture.usage = usage
    fixture.ccSwitchUsageVisibilityOverride = true
    fixture.magpieUsageVisibilityOverride = false
    fixture.refreshMenu(forcePanel: true)
    precondition(fixture.popoverContainer.frame.size == NSSize(width: 320, height: 204),
                 "A source covering Codex should replace the native Codex card")
    let usageDashboard = fixture.dashboardView(state: .normal)
    precondition(usageDashboard.frame.height == 148, "One source usage card must keep the compact height")
    let quotaCard = usageDashboard.subviews.first { $0.identifier?.rawValue == "codex-quota-card" }
    let usageCard = usageDashboard.subviews.first { $0.identifier?.rawValue == "cc-switch-usage-card" }
    precondition(quotaCard == nil && usageCard != nil, "Codex must hide when cc-switch covers it")
    if let usageCard {
        let connectivityTitle = usageDashboard.subviews
            .compactMap { $0 as? NSTextField }.first { $0.stringValue == "ChatGPT" }
        precondition(connectivityTitle != nil)
        if let connectivityTitle {
            precondition(usageCard.frame.minY - connectivityTitle.frame.maxY == 8,
                         "The last usage card must keep 8 pt from connectivity")
        }
    }
    fixture.usage.coversCodex = false
    let uncoveredUsageDashboard = fixture.dashboardView(state: .normal)
    precondition(uncoveredUsageDashboard.frame.height == 236,
                 "Codex and cc-switch must both remain when the source does not cover Codex")
    let uncoveredQuotaCard = uncoveredUsageDashboard.subviews.first { $0.identifier?.rawValue == "codex-quota-card" }
    let uncoveredSourceCard = uncoveredUsageDashboard.subviews.first { $0.identifier?.rawValue == "cc-switch-usage-card" }
    precondition(uncoveredQuotaCard != nil && uncoveredSourceCard != nil)
    if let uncoveredQuotaCard, let uncoveredSourceCard {
        precondition(uncoveredQuotaCard.frame.minY - uncoveredSourceCard.frame.maxY == 8,
                     "Usage cards must keep 8 pt between them")
    }
    fixture.usage = usage
    AppPreferences.store.set(10.0, forKey: "deepseekWeeklyBudget")
    precondition(abs((fixture.menuRemaining ?? -1) - 0.465) < 0.0001)
    precondition(fixture.menuQuotaText.contains("47%"))
    let threeButtons = fixture.launcherView().subviews.compactMap { $0 as? NSButton }
    precondition(threeButtons.count == 3)
    precondition(threeButtons.allSatisfy { $0 is HoverButton })
    precondition(threeButtons.map { $0.frame.width } == [120, 120, 40])
    precondition(threeButtons.contains { $0.title == "cc-switch" && $0.image != nil })
    func verifyVPN(_ buttons: [NSButton]) {
        let vpn = buttons.filter { $0.identifier?.rawValue == "vpn-launcher" }
        precondition(vpn.count == 1 && vpn[0].frame == NSRect(x: 262, y: 6, width: 40, height: 40))
        precondition(vpn[0].title.isEmpty && vpn[0].imagePosition == .imageOnly && vpn[0].image != nil)
        precondition(vpn[0].action == #selector(App.openProxy) && vpn[0].toolTip?.isEmpty == false)
        precondition(buttons.dropLast().allSatisfy { !$0.frame.intersects(vpn[0].frame) })
    }
    verifyVPN(threeButtons)
    for button in threeButtons {
        let textWidth = (button.title as NSString).size(withAttributes: [.font: button.font!]).width
        precondition(textWidth <= button.frame.width - 30, "Launcher title must not clip: \(button.title)")
    }
    L10n.override = "en"
    let englishButtons = fixture.launcherView().subviews.compactMap { $0 as? NSButton }
    precondition(englishButtons.count == 3 && englishButtons.allSatisfy { !$0.title.contains("…") })
    precondition(englishButtons.contains { $0.title == "cc-switch" })
    verifyVPN(englishButtons)
    precondition(englishButtons.last?.toolTip?.hasPrefix(ProxyAppChoice.resolve() == nil ? "Choose" : "Open") == true)
    L10n.override = "zh-Hans"
    let magpieToday: [String: Any] = [
        "calls": 4, "errors": 1, "input": 1000, "output": 500,
        "cache_read": 200, "cost": 0.125
    ]
    let magpieWeek: [String: Any] = [
        "calls": 9, "errors": 2, "input": 4000, "output": 2000,
        "cache_read": 900, "cost": 0.75,
        "agents": [
            ["id": "codex", "calls": 6, "cost": 0.6],
            ["id": "claude-desktop", "calls": 3, "cost": 0.15]
        ]
    ]
    let magpie = MagpieUsageSnapshot.decode(today: magpieToday, week: magpieWeek)
    precondition(magpie.available && magpie.coversCodex)
    precondition(abs((magpie.todaySpend ?? -1) - 0.125) < 0.0001)
    precondition(abs((magpie.weekSpend ?? -1) - 0.75) < 0.0001)
    precondition(magpie.totalTokensToday == 1500 && magpie.totalTokensWeek == 6000)
    fixture.magpieUsage = magpie
    fixture.magpieUsageVisibilityOverride = true
    fixture.ccSwitchUsageVisibilityOverride = false
    fixture.refreshMenu(forcePanel: true)
    precondition(fixture.popoverContainer.frame.size == NSSize(width: 320, height: 264),
                 "Magpie covering Codex should use one usage card")
    let magpieOnly = fixture.dashboardView(state: .normal)
    precondition(magpieOnly.frame.height == 208)
    precondition(magpieOnly.subviews.contains { $0.identifier?.rawValue == "magpie-usage-card" })
    precondition(!magpieOnly.subviews.contains { $0.identifier?.rawValue == "codex-quota-card" })
    precondition(abs((fixture.combinedSpend ?? -1) - 0.75) < 0.0001)
    precondition(abs((fixture.sharedBudgetRemaining ?? -1) - 0.925) < 0.0001)
    precondition(fixture.showsBudget && fixture.menuQuotaText.contains("93%"))
    let activity: [String: Any] = ["providers": [["id": "relay", "calls": 4]]]
    let relay: [String: Any] = ["provider": "relay", "kind": "balance", "balance": "¥30.84"]
    let other: [String: Any] = ["provider": "another", "kind": "balance", "balance": "$20"]
    let allowance = MagpieAllowance.read(["data": [other, relay]], usage: activity)
    precondition(allowance?.summary == "余额 ¥30.84")
    precondition(MagpieAllowance.read(["data": [other]], usage: activity) == nil)
    precondition(MagpieAllowance.read(["data": [relay, relay]], usage: activity) == nil)
    var keyedActivity = activity
    keyedActivity["providerKeys"] = [["provider": "relay", "providerKeyId": "a", "calls": 4]]
    var matching = relay, unrelated = relay
    matching["pin"] = "relay/a"
    unrelated["pin"] = "relay/b"
    unrelated["last"] = true
    unrelated["balance"] = "$9"
    precondition(MagpieAllowance.read(["data": [unrelated, matching]], usage: keyedActivity)?.balance == "¥30.84")
    precondition(MagpieAllowance.read(["data": [unrelated]], usage: keyedActivity) == nil)
    var stale = relay
    stale["readError"] = "unavailable"
    precondition(MagpieAllowance.read(["data": [stale]], usage: activity) == nil)
    var cachedWallet = relay
    cachedWallet["readAt"] = "2020-12-11T10:30:25.123456789+08:00"
    cachedWallet["asOf"] = "2020-12-11T02:31:00Z"
    let cached = MagpieAllowance.read(["data": [cachedWallet]], usage: activity)!
    precondition(cached.cached && cached.readAt != nil && cached.summary == "余量待更新")
    precondition(!cached.isStale(at: cached.readAt!.addingTimeInterval(899)))
    precondition(cached.isStale(at: cached.readAt!.addingTimeInterval(900)))
    cachedWallet.removeValue(forKey: "readAt")
    let fallbackDate = MagpieAllowance.read(["data": [cachedWallet]], usage: activity)!.readAt!
    precondition(abs(fallbackDate.timeIntervalSince(cached.readAt!) - 34.877) < 0.01)
    cachedWallet["asOf"] = "not-a-date"
    precondition(MagpieAllowance.read(["data": [cachedWallet]], usage: activity) == nil)
    cachedWallet.removeValue(forKey: "asOf")
    fixture.magpieUsage.allowance = cached
    let staleFields = fixture.dashboardView(state: .normal).subviews.compactMap { $0 as? NSTextField }
    precondition(staleFields.contains { $0.stringValue == "余量待更新" && $0.toolTip?.contains("缓存于") == true })
    precondition(!staleFields.contains { $0.toolTip?.contains("¥30.84") == true })
    for invalid in ["—", "null", " "] {
        cachedWallet["balance"] = invalid
        precondition(MagpieAllowance.read(["data": [cachedWallet]], usage: activity) == nil)
    }
    var emptyWallet = relay
    emptyWallet["balance"] = "$0.00"
    emptyWallet["last"] = true
    precondition(MagpieAllowance.read(["data": [relay, emptyWallet]], usage: activity)?.balance == "$0.00")
    let sampleNow = Date()
    func sample(_ amount: String, _ unit: String, scope: String? = "shared_pool",
                status: String = "ok", age: Double = 0) -> MagpieAllowance? {
        var row = relay
        row["readAt"] = sampleNow.ISO8601Format()
        let updated = sampleNow.addingTimeInterval(-age).ISO8601Format()
        let scopeField = scope.map { " · Scope \($0)" } ?? ""
        row["balance"] = "Remaining \(amount) · Unit \(unit)\(scopeField) · Status \(status) · Updated \(updated)"
        return MagpieAllowance.read(["data": [row]], usage: activity)
    }
    let pool = sample("0.00", "CNY")!
    precondition(pool.summary == "共享 ¥0.00" && pool.readTimeText.contains("上游采样于"))
    precondition(sample("4.25", "USD", scope: "individual")?.summary == "余额 $4.25")
    precondition(sample("12.50", "credits", scope: "unknown")?.summary == "12.50 credits")
    precondition(sample("500.00", "tokens")?.summary == "共享 500 tokens")
    precondition(sample("—", "CNY") == nil && sample("nan", "USD") == nil)
    precondition(sample("0.00", "USD", status: "unavailable") == nil)
    precondition(sample("1.00", "USD", status: "stale")?.summary == "余量待更新")
    precondition(sample("1.00", "CNY", age: 901)?.isStale(at: sampleNow) == true)
    precondition(sample("1.00", "CNY", age: -120)?.isStale(at: sampleNow) == true)
    precondition(sample("5.00", "unknown") == nil)
    let wallet = sample("0.00", "USD", scope: nil)
    precondition(wallet?.summary == "余额 $0.00" && wallet?.upstream?.scope == "unknown")
    precondition(sample("8.25", "CNY", scope: "—")?.summary == "余额 ¥8.25")
    precondition(sample("-1.00", "USD", scope: nil) == nil)
    precondition(sample("5.00", "USD", scope: "unknown · Unit CNY") == nil)
    precondition(sample("12.00", "USD", scope: nil, status: "unavailable") == nil)
    L10n.override = "en"
    precondition(pool.summary == "Pool ¥0.00" && pool.readTimeText.contains("Upstream sample"))
    L10n.override = "zh-Hans"
    print("PASS: provider scope and units, real zero, unknown values, upstream freshness independent of Magpie")
    let plan: [String: Any] = ["provider": "relay", "kind": "plan", "windows": [
        ["name": "stale", "remaining": 100.0, "notReadSince": "2026-12-01"],
        ["name": "Weekly", "remaining": 42.0]
    ]]
    precondition(MagpieAllowance.read(["data": [plan]], usage: activity)?.windows == ["Weekly 余 42%"])
    let monthReset = sampleNow.addingTimeInterval(86400)
    let monthWindow: [String: Any] = ["name": "relaymonth", "group": true, "aside": true,
                                     "remaining": 37.5, "resetsAt": monthReset.ISO8601Format()]
    func monthlySample(_ changes: [String: Any] = [:]) -> MagpieAllowance? {
        var row = matching
        row["readAt"] = sampleNow.ISO8601Format()
        row["windows"] = [monthWindow.merging(changes) { _, replacement in replacement }]
        return MagpieAllowance.read(["data": [unrelated, row]], usage: keyedActivity)
    }
    let monthly = monthlySample()!
    precondition(monthly.currentMonth(at: sampleNow)?.remaining == 0.375 && monthly.windows.isEmpty)
    precondition(monthlySample(["remaining": 0])?.currentMonth(at: sampleNow)?.remaining == 0)
    precondition(monthlySample(["remaining": 100])?.currentMonth(at: sampleNow)?.remaining == 1)
    precondition(monthly.currentMonth(at: sampleNow.addingTimeInterval(901)) == nil)
    for invalid: [String: Any] in [["name": "other"], ["group": false], ["aside": false], ["notReadSince": "old"],
                                   ["remaining": true], ["remaining": -1], ["remaining": 101], ["remaining": NSNull()],
                                   ["unlimited": true], ["resetsAt": sampleNow.ISO8601Format()]] {
        precondition(monthlySample(invalid)?.currentMonth(at: sampleNow) == nil)
    }
    fixture.magpieUsage.allowance = monthly
    for budget in [0.0, 10.0] {
        AppPreferences.store.set(budget, forKey: "deepseekWeeklyBudget")
        let panel = fixture.dashboardView(state: .normal)
        let tracks = panel.subviews.compactMap { $0 as? UsageTrackBackgroundView }
        let monthTrack = tracks.first { $0.identifier?.rawValue == "magpie-monthly-quota" }!
        precondition(monthTrack.subviews.first?.frame.width == 272 * 0.375)
        precondition(tracks.count == (budget == 0 ? 1 : 2))
        precondition(panel.frame.height == (budget == 0 ? 186 : 246))
        precondition(tracks.allSatisfy { $0 === monthTrack || !$0.frame.intersects(monthTrack.frame) })
        let fields = panel.subviews.compactMap { $0 as? NSTextField }
        let caption = fields.first { $0.stringValue == "本月额度剩余" }!
        let percent = fields.first { $0.stringValue == "38%" }!
        precondition(caption.frame.midY == percent.frame.midY && caption.frame.maxX < percent.frame.minX)
        precondition(caption.frame.minY > monthTrack.frame.maxY)
        precondition(fields.allSatisfy { !$0.frame.intersects(monthTrack.frame) })
        precondition(fields.contains { $0.stringValue == "余额 ¥30.84" })
    }
    print("PASS: Magpie monthly statistics, bounds, reset, expiry and separate weekly budget track")
    fixture.magpieUsage.allowance = allowance
    for language in ["en", "zh-Hans"] {
        L10n.override = language
        let fields = fixture.dashboardView(state: .normal).subviews.compactMap { $0 as? NSTextField }
        let balance = fields.first { $0.stringValue.contains("¥30.84") }
        let budget = fields.first { $0.stringValue.contains("93%") }
        precondition(balance != nil && budget != nil && !balance!.frame.intersects(budget!.frame))
        precondition([balance!, budget!].allSatisfy { $0.attributedStringValue.size().width <= $0.frame.width })
    }
    var unpricedToday = magpieToday
    unpricedToday["unpriced"] = 3
    var unpricedWeek = magpieWeek
    unpricedWeek["unpriced"] = 5
    fixture.magpieUsage = MagpieUsageSnapshot.decode(today: unpricedToday, week: unpricedWeek)
    precondition(fixture.magpieUsage.todaySpend == nil && fixture.combinedSpend == nil)
    precondition(fixture.menuRemaining == nil && fixture.magpieUsage.totalTokensToday == 1500)
    fixture.magpieUsage = magpie
    print("PASS: provider allowance matching, bilingual balance and budget, ambiguous, stale and unpriced data")
    fixture.ccSwitchUsageVisibilityOverride = true
    fixture.refreshMenu(forcePanel: true)
    precondition(fixture.popoverContainer.frame.size == NSSize(width: 320, height: 380))
    let bothSources = fixture.dashboardView(state: .normal)
    precondition(bothSources.frame.height == 276)
    precondition(bothSources.subviews.filter { $0 is UsageTrackBackgroundView }.count == 1,
                 "Two usage sources share one weekly budget bar")
    precondition(bothSources.subviews.contains { $0.identifier?.rawValue == "cc-switch-usage-card" })
    precondition(bothSources.subviews.contains { $0.identifier?.rawValue == "magpie-usage-card" })
    precondition(abs((fixture.combinedSpend ?? -1) - 6.10) < 0.0001,
                 "One shared budget must sum all active usage sources")
    precondition(abs((fixture.sharedBudgetRemaining ?? -1) - 0.39) < 0.0001)
    precondition(fixture.showsBudget && fixture.menuQuotaText.contains("39%"))
    AppPreferences.store.removeObject(forKey: "budgetPeriod")
    precondition(BudgetPeriod.selected == .week && BudgetPeriod.week.amount == 10)
    let range = "2026-12-01..2026-12-11"
    let monthData: [String: Any] = ["period": range, "calls": 9, "cost": 2.5, "unpriced": 0]
    precondition(MagpieUsageStore.monthSpend(monthData, expectedPeriod: "another period") == nil)
    precondition(MagpieUsageStore.monthSpend(["period": range, "calls": 1, "unpriced": 1, "cost": 0], expectedPeriod: range) == nil)
    fixture.magpieUsage.monthSpend = MagpieUsageStore.monthSpend(monthData, expectedPeriod: range)
    fixture.magpieUsage.allowance = monthly
    for (index, period) in BudgetPeriod.allCases.enumerated() {
        periodPicker.selectedSegment = index
        fixture.setBudgetPeriod(periodPicker)
        precondition(BudgetPeriod.selected == period)
        if let key = period.amountKey, period != .week { AppPreferences.store.set(20.0, forKey: key) }
        let panel = fixture.dashboardView(state: .normal)
        let bars = panel.subviews.compactMap { $0 as? UsageTrackBackgroundView }
        precondition(bars.count == (period == .off ? 1 : 2))
        precondition(bars.first?.identifier?.rawValue == "magpie-monthly-quota")
        switch period {
        case .off:
            precondition(fixture.menuRemaining == 0.375 && fixture.menuQuotaText.contains("38%"))
            fixture.weeklyRemaining = 0.6
            fixture.magpieUsage.allowance = nil
            precondition(fixture.menuRemaining == 0.6 && fixture.usageCards.contains(.codex))
            fixture.magpieUsage.allowance = monthly
            fixture.weeklyRemaining = savedRemaining
        case .day:
            precondition(abs((fixture.combinedSpend ?? -1) - 5.275) < 0.0001)
        case .week:
            precondition(abs((fixture.menuRemaining ?? -1) - 0.39) < 0.0001)
        case .month:
            precondition(abs((fixture.combinedSpend ?? -1) - 17.84) < 0.0001)
            precondition(abs((fixture.menuRemaining ?? -1) - 0.108) < 0.0001)
            fixture.magpieUsage.monthSpend = nil
            precondition(fixture.menuRemaining == nil)
        }
    }
    AppPreferences.store.set("week", forKey: "budgetPeriod")
    fixture.magpieUsage = magpie
    precondition(BudgetPeriod.selected.amount == 10)
    print("PASS: budget off, daily, weekly and monthly totals, legacy amount and provider quota fallback")
    let fourButtons = fixture.launcherView()
    let fourLaunchers = fourButtons.subviews.compactMap { $0 as? NSButton }
    precondition(fourLaunchers.count == 4 && fourButtons.frame.height == 100,
                 "Four running apps must use a two-row launcher without clipping")
    precondition(fourLaunchers.map { $0.frame.width } == [144, 144, 248, 40])
    verifyVPN(fourLaunchers)
    precondition(fourLaunchers.contains { $0.title == "Magpie" })
    fixture.magpieUsage.coversCodex = false
    fixture.ccSwitchUsageVisibilityOverride = false
    fixture.refreshMenu(forcePanel: true)
    let codexAndMagpie = fixture.dashboardView(state: .normal)
    precondition(codexAndMagpie.frame.height == 296)
    let codexWithMagpieCard = codexAndMagpie.subviews.first { $0.identifier?.rawValue == "codex-quota-card" }
    let lastMagpieCard = codexAndMagpie.subviews.first { $0.identifier?.rawValue == "magpie-usage-card" }
    let magpieConnectivityTitle = codexAndMagpie.subviews
        .compactMap { $0 as? NSTextField }.first { $0.stringValue == "ChatGPT" }
    precondition(codexWithMagpieCard != nil && lastMagpieCard != nil && magpieConnectivityTitle != nil)
    let weeklyCard = codexAndMagpie.subviews.first { $0.identifier?.rawValue == "shared-budget-card" }!
    precondition(lastMagpieCard!.frame.minY - weeklyCard.frame.maxY == 8)
    precondition(weeklyCard.frame.minY - magpieConnectivityTitle!.frame.maxY == 8,
                 "Shared budget must keep 8 pt from connectivity")
    fixture.usage.coversCodex = false
    fixture.ccSwitchUsageVisibilityOverride = true
    fixture.refreshMenu(forcePanel: true)
    precondition(fixture.popoverContainer.frame.size == NSSize(width: 320, height: 468),
                 "Three unsuppressed usage cards must expand the panel")
    let threeCards = fixture.dashboardView(state: .normal)
    precondition(threeCards.frame.height == 364)
    precondition(threeCards.subviews.contains { $0.identifier?.rawValue == "codex-quota-card" })
    precondition(threeCards.subviews.contains { $0.identifier?.rawValue == "cc-switch-usage-card" })
    precondition(threeCards.subviews.contains { $0.identifier?.rawValue == "magpie-usage-card" })
    fixture.ccSwitchUsageVisibilityOverride = false
    fixture.usage.coversCodex = true
    fixture.magpieUsage = MagpieUsageSnapshot(note: "offline")
    let unavailableMagpie = fixture.dashboardView(state: .normal)
    let unavailableMagpieTitle = unavailableMagpie.subviews.compactMap { $0 as? NSTextField }
        .first { $0.stringValue.contains("Magpie") }
    precondition(unavailableMagpieTitle?.textColor?.isEqual(NSColor.secondaryLabelColor) == true,
                 "Magpie title must be gray when its data is unavailable")
    fixture.magpieUsage = MagpieUsageSnapshot()
    fixture.magpieUsageVisibilityOverride = false
    fixture.ccSwitchUsageVisibilityOverride = false
    fixture.codexRunningOverride = false
    fixture.proxyRunningOverride = false
    fixture.refreshMenu(forcePanel: true)
    let vpnOnly = fixture.launcherView().subviews.compactMap { $0 as? NSButton }
    precondition(vpnOnly.count == 1)
    verifyVPN(vpnOnly)
    precondition(fixture.popoverContainer.frame.size == NSSize(width: 320, height: 202),
                 "The VPN launcher must remain available with all apps stopped")
    let hiddenUsageDashboard = fixture.dashboardView(state: .normal)
    precondition(hiddenUsageDashboard.frame.height == 138, "Hidden usage and connectivity must collapse the dashboard")
    precondition(!hiddenUsageDashboard.subviews.contains { $0.identifier?.rawValue == "cc-switch-usage-card" },
                 "Disabled cc-switch usage must not render a placeholder card")
    let collapsedQuotaCard = hiddenUsageDashboard.subviews.first { $0.identifier?.rawValue == "codex-quota-card" }
    let collapsedConnectivityTitle = hiddenUsageDashboard.subviews
        .compactMap { $0 as? NSTextField }.first { $0.stringValue == "ChatGPT" }
    precondition(collapsedQuotaCard?.frame.minY == 8 && collapsedConnectivityTitle == nil,
                 "The last card must use the freed connectivity space")
    fixture.codexRunningOverride = true
    fixture.refreshMenu(forcePanel: true)
    let offlineRoot = fixture.popoverContainer.subviews.first {
        $0.identifier?.rawValue == "overview-root"
    }
    let offlineDashboard = offlineRoot?.subviews.first {
        $0.identifier?.rawValue == "dashboard"
    }
    let offlineLaunchers = offlineRoot?.subviews.first {
        $0.identifier?.rawValue == "launchers"
    }
    let offlineCard = offlineDashboard?.subviews.first {
        $0.identifier?.rawValue == "codex-quota-card"
    }
    precondition(offlineRoot?.subviews.contains {
        $0.identifier?.rawValue == "launcher-separator"
    } == false, "Proxy-off overview must not draw a launcher separator")
    if let offlineDashboard, let offlineLaunchers, let offlineCard {
        let cardBottom = offlineDashboard.frame.minY + offlineCard.frame.minY
        precondition(cardBottom - offlineLaunchers.frame.maxY == 16,
                     "Proxy-off overview must keep 16 pt between launchers and usage")
    } else {
        preconditionFailure("Proxy-off overview layout parts must exist")
    }
    fixture.proxyRunningOverride = true
    fixture.refreshMenu(forcePanel: true)
    let onlineRoot = fixture.popoverContainer.subviews.first {
        $0.identifier?.rawValue == "overview-root"
    }
    let launcherSeparator = onlineRoot?.subviews.first {
        $0.identifier?.rawValue == "launcher-separator"
    }
    precondition(launcherSeparator is PanelSeparatorView
                 && launcherSeparator?.frame == NSRect(
                    x: 12,
                    y: fixture.launcherView().frame.height + 6,
                    width: 296,
                    height: 1
                 ),
                 "Proxy-on overview must use the fixed 1 pt appearance-aware separator")
    AppPreferences.store.set(0.0, forKey: "deepseekWeeklyBudget")
    let twoButtons = fixture.launcherView().subviews.compactMap { $0 as? NSButton }
    precondition(twoButtons.count == 2)
    precondition(twoButtons.map { $0.frame.width } == [248, 40])
    verifyVPN(twoButtons)
    precondition(CCSwitchUsageSnapshot.parseBudget("12,5") == 12.5)
    precondition(CCSwitchUsageSnapshot.parseBudget(" 0 ") == 0)
    precondition(CCSwitchUsageSnapshot.parseBudget("-1") == nil)
    precondition(CCSwitchUsageSnapshot.parseBudget("abc") == nil)
    precondition(CCSwitchUsageSnapshot.costText(nil) == "—")
    L10n.override = "zh-Hans"
    precondition(CCSwitchUsageSnapshot.costText(2.0) == "¥13.40")
    precondition(CCSwitchUsageSnapshot.costText(magpie.todaySpend) == "¥0.838")
    precondition(abs(UsageCurrency.usdAmount(fromDisplay: 13.4) - 2.0) < 0.000001)
    L10n.override = "en"
    precondition(CCSwitchUsageSnapshot.costText(2.0) == "$2.00")
    precondition(CCSwitchUsageSnapshot.costText(magpie.todaySpend) == "$0.125")
    L10n.override = "zh-Hans"
    precondition(CCSwitchUsageSnapshot.tokenText(1_500) == "2K")
    try? FileManager.default.removeItem(at: usageDB)
    try? FileManager.default.removeItem(at: oldUsageDB)
    print("PASS: cc-switch + Magpie aggregation, Codex coverage, one-to-three-card sizing, fallbacks and source transitions")
    let cachedError = QuotaSnapshot(lines:[L("未找到 Codex CLI")])
    let savedLanguage = AppPreferences.store.string(forKey:"language")
    L10n.override = "en"
    precondition(cachedError.displayLines == ["Codex CLI not found"])
    precondition(Quota.countdown(now.addingTimeInterval(49 * 3600), now:now) == "Resets in 2d 1h")
    precondition(probeLabel("Google",checked:true,latency:nil,threshold:3000).contains("Offline"))
    fixture.refreshGlyph.update(.idle)
    precondition(fixture.refreshGlyph.toolTip == "Refresh quota and connection status")
    for language in ["en", "zh-Hans"] {
        L10n.override = language
        let settings = fixture.settingsView()
        precondition(settings.frame.size == NSSize(width: 320, height: 356))
        precondition(settings.subviews.allSatisfy { settings.bounds.contains($0.frame) })
        for field in settings.subviews.compactMap({ $0 as? NSTextField }) {
            precondition(field.attributedStringValue.size().width <= field.frame.width + 1, "Settings text overflow: " + field.stringValue)
        }
        precondition(fixture.dashboardView(state:.normal).frame.height == 168)
    }
    precondition(AppPreferences.store.string(forKey:"language") == savedLanguage)
    fixture.ccSwitchUsageVisibilityOverride = nil
    fixture.magpieUsageVisibilityOverride = nil
    fixture.codexRunningOverride = nil
    fixture.proxyRunningOverride = nil
    if let savedBudget = savedBudget { AppPreferences.store.set(savedBudget, forKey:"deepseekWeeklyBudget") }
    else { AppPreferences.store.removeObject(forKey:"deepseekWeeklyBudget") }
    AppPreferences.store.removePersistentDomain(forName: AppPreferences.testSuiteName)
    L10n.override = nil
    print("PASS: cached error localization, English countdown/status, bilingual settings fit, unchanged user language preference")

} else if CommandLine.arguments.contains("--diagnose") {
    let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "1.0"
    let commit = Bundle.main.object(forInfoDictionaryKey:"AIDockCommit") as? String ?? "dev"
    print("AI Dock \(version) · \(commit)")
    print(fetchQuota().lines.joined(separator:"\n"))
    let usage = CCSwitchUsageStore.read()
    if usage.available {
        print("cc-switch: today \(CCSwitchUsageSnapshot.costText(usage.todayCost)), week \(CCSwitchUsageSnapshot.costText(usage.weekCost)), \(usage.todayRequests)/\(usage.weekRequests) requests, covers Codex \(usage.coversCodex)")
    } else {
        print("cc-switch usage unavailable: \(usage.note ?? "unknown")")
    }
    let magpie = MagpieUsageStore.read()
    if magpie.available {
        print("Magpie: today \(CCSwitchUsageSnapshot.costText(magpie.todaySpend)), week \(CCSwitchUsageSnapshot.costText(magpie.weekSpend)), \(magpie.todayCalls)/\(magpie.weekCalls) requests, covers Codex \(magpie.coversCodex)")
        print("Magpie allowance: \(magpie.allowance?.summary ?? "—"), unpriced today: \(magpie.todayUnpriced)")
    } else {
        print("Magpie usage unavailable: \(magpie.note ?? "unknown")")
    }
    let activity = APIObservation.latest(magpie: MagpieApp.isRunning(), ccSwitch: CCSwitchApp.isRunning())
    if let activity { print(activity.detail) }
    for target in ProbeTarget.allCases where target != .chatGPT || activity == nil {
        print(probe(target).map { "\(target.name) HTTPS latency: \($0) ms" } ?? "\(target.name) HTTPS probe unavailable")
    }
} else {
    let app=NSApplication.shared
    let delegate=App();app.delegate=delegate;app.setActivationPolicy(.accessory);app.run()
}
