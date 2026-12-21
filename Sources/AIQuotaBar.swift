import SwiftUI
import AppKit

// MARK: - Models

struct QuotaWindow {
    let leftPercent: Int
    let resetsAt: Date?
    let fallbackReset: String?

    var resetLabel: String {
        if let date = resetsAt {
            let cal = Calendar.current
            let f = DateFormatter()
            if cal.isDateInToday(date) {
                f.dateFormat = "h:mm a"
                return "Resets \(f.string(from: date))"
            } else if cal.isDateInTomorrow(date) {
                f.dateFormat = "h:mm a"
                return "Resets tmrw \(f.string(from: date))"
            } else {
                f.dateFormat = "MMM d, h:mm a"
                return "Resets \(f.string(from: date))"
            }
        }
        return fallbackReset ?? ""
    }
}

struct DailyPoint: Identifiable {
    let id: String      // YYYY-MM-DD
    let label: String   // Dec 20
    let cost: Double
    let tokens: Int
}

struct ProviderData {
    var session5h: QuotaWindow?
    var weekly: QuotaWindow?
    var plan: String?
    var todayCost: Double = 0
    var todayTokens: Int = 0
    var d30Cost: Double = 0
    var d30Tokens: Int = 0
    var daily14: [DailyPoint] = []

    var isAvailable: Bool {
        session5h != nil || weekly != nil || d30Cost > 0 || d30Tokens > 0
    }
}

enum QuotaTab: String, CaseIterable {
    case agy = "Antigravity"
    case codex = "Codex"
    case claude = "Claude"
    case all = "Overview"
}

enum ChartMetric: String, CaseIterable {
    case cost = "Cost"
    case tokens = "Tokens"
}

// MARK: - Formatters

func fmtUSD(_ val: Double) -> String {
    if val >= 100 { return String(format: "$%.0f", val) }
    return String(format: "$%.2f", val)
}

func fmtTokens(_ count: Int) -> String {
    let d = Double(count)
    if d >= 1_000_000_000 { return String(format: "%.1fB", d / 1_000_000_000) }
    if d >= 1_000_000 { return String(format: "%.1fM", d / 1_000_000) }
    if d >= 1_000 { return String(format: "%.0fK", d / 1_000) }
    return "\(count)"
}

// MARK: - Data Store

@MainActor
final class QuotaStore: ObservableObject {
    @Published var codex = ProviderData()
    @Published var agy = ProviderData()
    @Published var claude = ProviderData()
    @Published var lastUpdated: Date?
    @Published var isRefreshing = false
    @Published var tab: QuotaTab = .agy
    @Published var metric: ChartMetric = .cost
    @Published var hoveredDayID: String? = nil

    private var timer: Timer?

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    var menuBarImage: NSImage {
        var items: [(String, NSColor)] = []
        if codex.isAvailable || (!agy.isAvailable && !claude.isAvailable) {
            let c = codex.session5h.map { "\($0.leftPercent)%" } ?? "--"
            items.append((c, NSColor.white))
        }
        if agy.isAvailable || (!codex.isAvailable && !claude.isAvailable) {
            let a = agy.session5h.map { "\($0.leftPercent)%" } ?? "--"
            items.append((a, NSColor(calibratedRed: 0.29, green: 0.87, blue: 0.50, alpha: 1.0)))
        }
        if claude.isAvailable {
            let cl = claude.session5h.map { "\($0.leftPercent)%" } ?? "--"
            items.append((cl, NSColor(calibratedRed: 0.85, green: 0.47, blue: 0.34, alpha: 1.0)))
        }
        return renderMenuBarBadge(items: items)
    }

    func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        Task.detached(priority: .userInitiated) {
            async let cUsage = Self.fetchUsage(provider: "codex")
            async let aUsage = Self.fetchUsage(provider: "antigravity")
            async let clUsage = Self.fetchUsage(provider: "claude")
            async let cCost = Self.fetchCost(provider: "codex")
            async let aCost = Self.fetchCost(provider: "antigravity")
            async let clCost = Self.fetchCost(provider: "claude")

            let (cu, au, clu, cc, ac, clc) = await (cUsage, aUsage, clUsage, cCost, aCost, clCost)
            let codexData = Self.mergeStandard(usage: cu, cost: cc, defaultPlan: nil)
            let agyData = Self.mergeAgy(usage: au, cost: ac)
            let claudeData = Self.mergeStandard(usage: clu, cost: clc, defaultPlan: "Claude")

            await MainActor.run {
                self.codex = codexData
                self.agy = agyData
                self.claude = claudeData
                if self.tab == .claude && !claudeData.isAvailable {
                    self.tab = .agy
                }
                self.lastUpdated = Date()
                self.isRefreshing = false
            }
        }
    }

    nonisolated private static func resolveCodexBarBinary() -> String {
        let candidates = [
            "/opt/homebrew/bin/codexbar",
            "/usr/local/bin/codexbar",
            "\(NSHomeDirectory())/.local/bin/codexbar",
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return "/usr/bin/env"
    }

    nonisolated private static func runCodexBar(args: [String]) -> String? {
        let bin = resolveCodexBarBinary()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: bin)
        proc.arguments = (bin == "/usr/bin/env") ? (["codexbar"] + args) : args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    nonisolated private static func parseJSON(_ raw: String?) -> [String: Any]? {
        guard let raw, let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        if let arr = obj as? [[String: Any]] { return arr.first }
        return obj as? [String: Any]
    }

    nonisolated private static func fetchUsage(provider: String) -> [String: Any]? {
        parseJSON(runCodexBar(args: ["usage", "--provider", provider, "--format", "json"]))
    }

    nonisolated private static func fetchCost(provider: String) -> [String: Any]? {
        parseJSON(runCodexBar(args: ["cost", "--provider", provider, "--format", "json"]))
    }

    nonisolated private static func parseISO(_ str: String?) -> Date? {
        guard let str else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: str) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: str)
    }

    nonisolated private static func parseWindow(_ dict: [String: Any]?) -> QuotaWindow? {
        guard let dict, let used = dict["usedPercent"] as? Double else { return nil }
        let left = max(0, min(100, Int((100.0 - used).rounded())))
        return QuotaWindow(
            leftPercent: left,
            resetsAt: parseISO(dict["resetsAt"] as? String),
            fallbackReset: dict["resetDescription"] as? String
        )
    }

    nonisolated private static func buildDaily14(from costRoot: [String: Any]?) -> [DailyPoint] {
        var byDate: [String: (Double, Int)] = [:]
        if let daily = costRoot?["daily"] as? [[String: Any]] {
            for item in daily {
                if let d = item["date"] as? String {
                    let c = (item["totalCost"] as? Double) ?? 0
                    let t = (item["totalTokens"] as? Int) ?? 0
                    byDate[d] = (c, t)
                }
            }
        }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let isoFmt = DateFormatter()
        isoFmt.dateFormat = "yyyy-MM-dd"
        let lblFmt = DateFormatter()
        lblFmt.dateFormat = "MMM d"

        var pts: [DailyPoint] = []
        for offset in stride(from: -13, through: 0, by: 1) {
            if let dt = cal.date(byAdding: .day, value: offset, to: today) {
                let key = isoFmt.string(from: dt)
                let pair = byDate[key] ?? (0.0, 0)
                pts.append(DailyPoint(id: key, label: lblFmt.string(from: dt), cost: pair.0, tokens: pair.1))
            }
        }
        return pts
    }

    nonisolated private static func applyCost(_ d: inout ProviderData, cost: [String: Any]?) {
        guard let cost else { return }
        d.todayCost = (cost["sessionCostUSD"] as? Double) ?? 0
        d.todayTokens = (cost["sessionTokens"] as? Int) ?? 0
        d.d30Cost = (cost["last30DaysCostUSD"] as? Double) ?? ((cost["totals"] as? [String: Any])?["totalCost"] as? Double) ?? 0
        d.d30Tokens = (cost["last30DaysTokens"] as? Int) ?? ((cost["totals"] as? [String: Any])?["totalTokens"] as? Int) ?? 0
        d.daily14 = buildDaily14(from: cost)
    }

    nonisolated private static func mergeStandard(usage: [String: Any]?, cost: [String: Any]?, defaultPlan: String?) -> ProviderData {
        var d = ProviderData()
        if let u = usage?["usage"] as? [String: Any] {
            d.session5h = parseWindow(u["primary"] as? [String: Any])
            d.weekly = parseWindow(u["secondary"] as? [String: Any])
            d.plan = (u["loginMethod"] as? String)?.capitalized ?? defaultPlan
        }
        applyCost(&d, cost: cost)
        return d
    }

    nonisolated private static func mergeAgy(usage: [String: Any]?, cost: [String: Any]?) -> ProviderData {
        var d = ProviderData()
        if let u = usage?["usage"] as? [String: Any] {
            var w5h: QuotaWindow?
            var wWk: QuotaWindow?
            if let extras = u["extraRateWindows"] as? [[String: Any]] {
                for item in extras {
                    let id = item["id"] as? String ?? ""
                    let w = item["window"] as? [String: Any]
                    if id == "antigravity-quota-summary-gemini-5h" { w5h = parseWindow(w) }
                    if id == "antigravity-quota-summary-gemini-weekly" { wWk = parseWindow(w) }
                }
            }
            if wWk == nil { wWk = parseWindow(u["primary"] as? [String: Any]) }
            d.session5h = w5h
            d.weekly = wWk
            d.plan = "Gemini"
        }
        applyCost(&d, cost: cost)
        return d
    }
}

// MARK: - Helpers

func loadBundledLogo(_ name: String) -> NSImage? {
    guard let url = Bundle.main.url(forResource: name, withExtension: "png") else { return nil }
    return NSImage(contentsOf: url)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }
}

func renderMenuBarBadge(items: [(String, NSColor)]) -> NSImage {
    let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
    let sepFont = NSFont.systemFont(ofSize: 12, weight: .regular)

    let str = NSMutableAttributedString()
    for (idx, item) in items.enumerated() {
        if idx > 0 {
            str.append(NSAttributedString(string: " · ", attributes: [
                .font: sepFont,
                .foregroundColor: NSColor.white.withAlphaComponent(0.45)
            ]))
        }
        str.append(NSAttributedString(string: item.0, attributes: [
            .font: font,
            .foregroundColor: item.1
        ]))
    }

    let sz = str.size()
    let width = max(24, ceil(sz.width) + 2)
    let height: CGFloat = 18

    let img = NSImage(size: NSSize(width: width, height: height))
    img.lockFocus()
    let y = floor((height - sz.height) / 2.0) + 0.5
    str.draw(at: NSPoint(x: 1, y: y))
    img.unlockFocus()
    img.isTemplate = false
    return img
}

// MARK: - UI Components

struct QuotaMeterBar: View {
    let leftPercent: Int?
    let colors: [Color]
    let height: CGFloat

    private var fillColors: [Color] {
        guard let p = leftPercent else { return [Color.white.opacity(0.2)] }
        if p <= 18 { return [Color(hex: 0xEF4444), Color(hex: 0xF87171)] }
        if p <= 35 { return [Color(hex: 0xF59E0B), Color(hex: 0xFBBF24)] }
        return colors
    }

    var body: some View {
        GeometryReader { geo in
            let frac = CGFloat(max(0, min(100, leftPercent ?? 0))) / 100.0
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.09))
                if frac > 0 {
                    Capsule()
                        .fill(LinearGradient(colors: fillColors, startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(height, geo.size.width * frac))
                }
            }
        }
        .frame(height: height)
    }
}

struct StatTile: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.46))
            Text(value)
                .font(.system(size: 15, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.white.opacity(0.07), lineWidth: 1)
        )
    }
}

struct DailyBarChart: View {
    let points: [DailyPoint]
    let barColor: Color
    @ObservedObject var store: QuotaStore

    private var maxVal: Double {
        let vals = points.map { store.metric == .cost ? $0.cost : Double($0.tokens) }
        return max(vals.max() ?? 1, 0.01)
    }

    private var hoveredPoint: DailyPoint? {
        points.first { $0.id == store.hoveredDayID }
    }

    private func barHeight(for pt: DailyPoint) -> CGFloat {
        let val = store.metric == .cost ? pt.cost : Double(pt.tokens)
        let ratio = val > 0 ? max(0.08, val / maxVal) : 0.04
        return max(3, 62 * CGFloat(ratio))
    }

    private func barFill(for pt: DailyPoint, isToday: Bool) -> Color {
        let val = store.metric == .cost ? pt.cost : Double(pt.tokens)
        guard val > 0 else { return Color.white.opacity(0.08) }
        let isHovered = store.hoveredDayID == pt.id
        return barColor.opacity(isHovered ? 1.0 : (isToday ? 0.95 : 0.65))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Last 14 Days")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.75))
                Spacer()
                HStack(spacing: 2) {
                    ForEach(ChartMetric.allCases, id: \.self) { m in
                        Button {
                            store.metric = m
                        } label: {
                            Text(m.rawValue)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(store.metric == m ? .white : Color.white.opacity(0.5))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    store.metric == m ? Color.white.opacity(0.16) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            HStack(alignment: .bottom, spacing: 5) {
                ForEach(Array(points.enumerated()), id: \.element.id) { idx, pt in
                    let isToday = idx == points.count - 1
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(barFill(for: pt, isToday: isToday))
                            .frame(height: barHeight(for: pt))
                    }
                    .frame(maxWidth: .infinity, maxHeight: 62)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside {
                            store.hoveredDayID = pt.id
                        } else if store.hoveredDayID == pt.id {
                            store.hoveredDayID = nil
                        }
                    }
                }
            }
            .frame(height: 62)

            HStack {
                if let pt = hoveredPoint {
                    Text(pt.label)
                        .foregroundStyle(.white)
                    Spacer()
                    Text("\(fmtUSD(pt.cost)) · \(fmtTokens(pt.tokens)) tok")
                        .foregroundStyle(Color.white.opacity(0.8))
                } else {
                    Text("Hover a bar for daily breakdown")
                        .foregroundStyle(Color.white.opacity(0.45))
                    Spacer()
                    let peak = store.metric == .cost ? fmtUSD(maxVal) : fmtTokens(Int(maxVal))
                    Text("Peak \(peak)")
                        .foregroundStyle(Color.white.opacity(0.55))
                }
            }
            .font(.system(size: 10.5).monospacedDigit())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.07), lineWidth: 1)
        )
    }
}

// MARK: - Main Popover

struct PopoverView: View {
    @ObservedObject var store: QuotaStore

    private var updatedLabel: String {
        guard let d = store.lastUpdated else { return "Syncing..." }
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return "Updated \(f.string(from: d))"
    }

    private var combinedDaily: [DailyPoint] {
        let sources = [store.agy.daily14, store.codex.daily14, store.claude.daily14].filter { !$0.isEmpty }
        guard let first = sources.first else { return [] }
        return first.indices.map { i in
            let cost = sources.reduce(0.0) { $0 + (i < $1.count ? $1[i].cost : 0) }
            let tok = sources.reduce(0) { $0 + (i < $1.count ? $1[i].tokens : 0) }
            return DailyPoint(id: first[i].id, label: first[i].label, cost: cost, tokens: tok)
        }
    }

    private var activeProvider: ProviderData {
        switch store.tab {
        case .codex: return store.codex
        case .claude: return store.claude
        default: return store.agy
        }
    }

    private var cardBorderColor: Color {
        switch store.tab {
        case .agy: return Color(hex: 0x34A853).opacity(0.35)
        case .claude: return Color(hex: 0xD97757).opacity(0.4)
        default: return Color.white.opacity(0.1)
        }
    }

    private var chartBarColor: Color {
        switch store.tab {
        case .codex: return Color(hex: 0xE4E4E7)
        case .claude: return Color(hex: 0xD97757)
        default: return Color(hex: 0x34A853)
        }
    }

    var body: some View {
        VStack(spacing: 11) {
            HStack(spacing: 4) {
                tabButton(.agy, logo: "google")
                tabButton(.codex, logo: "openai_bw")
                if store.claude.isAvailable {
                    tabButton(.claude, logo: "claude")
                }
                tabButton(.all, logo: nil)
            }
            .padding(3)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 11) {
                if store.tab == .all {
                    meterRow(
                        title: "Codex 5h · \(store.codex.session5h.map { "\($0.leftPercent)% left" } ?? "--")",
                        right: store.codex.session5h?.resetLabel ?? "",
                        window: store.codex.session5h,
                        colors: [Color(hex: 0xD4D4D8), .white]
                    )
                    Divider().overlay(Color.white.opacity(0.07))
                    meterRow(
                        title: "Antigravity 5h · \(store.agy.session5h.map { "\($0.leftPercent)% left" } ?? "--")",
                        right: store.agy.session5h?.resetLabel ?? "",
                        window: store.agy.session5h,
                        colors: [Color(hex: 0x34A853), Color(hex: 0x6EE77D)]
                    )
                    if store.claude.isAvailable {
                        Divider().overlay(Color.white.opacity(0.07))
                        meterRow(
                            title: "Claude 5h · \(store.claude.session5h.map { "\($0.leftPercent)% left" } ?? "--")",
                            right: store.claude.session5h?.resetLabel ?? "",
                            window: store.claude.session5h,
                            colors: [Color(hex: 0xD97757), Color(hex: 0xF2A689)]
                        )
                    }
                } else {
                    let p = activeProvider
                    let grad5: [Color] = switch store.tab {
                    case .codex: [Color(hex: 0xD4D4D8), .white]
                    case .claude: [Color(hex: 0xD97757), Color(hex: 0xF2A689)]
                    default: [Color(hex: 0x34A853), Color(hex: 0x6EE77D)]
                    }
                    let gradW: [Color] = switch store.tab {
                    case .codex: [Color(hex: 0x71717A), Color(hex: 0xE4E4E7)]
                    case .claude: [Color(hex: 0xB85C3E), Color(hex: 0xD97757)]
                    default: [Color(hex: 0x4285F4), Color(hex: 0x34A853)]
                    }

                    meterRow(
                        title: "5-hour · \(p.session5h.map { "\($0.leftPercent)% left" } ?? "--")",
                        right: p.session5h?.resetLabel ?? "",
                        window: p.session5h,
                        colors: grad5
                    )
                    meterRow(
                        title: "Weekly · \(p.weekly.map { "\($0.leftPercent)% left" } ?? "--")",
                        right: p.weekly?.resetLabel ?? "",
                        window: p.weekly,
                        colors: gradW
                    )
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 12)
            .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(cardBorderColor, lineWidth: 1)
            )

            if store.tab == .all {
                HStack(spacing: 8) {
                    StatTile(label: "Combined Today", value: fmtUSD(store.codex.todayCost + store.agy.todayCost + store.claude.todayCost))
                    StatTile(label: "Combined 30d", value: fmtUSD(store.codex.d30Cost + store.agy.d30Cost + store.claude.d30Cost))
                }
            } else {
                let p = activeProvider
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        StatTile(label: "Today", value: fmtUSD(p.todayCost))
                        StatTile(label: "30d Total", value: fmtUSD(p.d30Cost))
                    }
                    HStack(spacing: 8) {
                        StatTile(label: "Today Tokens", value: fmtTokens(p.todayTokens))
                        StatTile(label: "30d Tokens", value: fmtTokens(p.d30Tokens))
                    }
                }
            }

            DailyBarChart(
                points: store.tab == .all ? combinedDaily : activeProvider.daily14,
                barColor: chartBarColor,
                store: store
            )

            HStack(spacing: 8) {
                Text(updatedLabel)
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.42))

                Spacer()

                Button {
                    store.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(store.isRefreshing ? 0.35 : 0.75))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(store.isRefreshing)

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.45))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Quit AIQuotaBar")
            }
        }
        .padding(14)
        .frame(width: 344)
        .background(
            LinearGradient(
                colors: [Color(hex: 0x1A1A22), Color(hex: 0x101016)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    @ViewBuilder
    private func tabButton(_ target: QuotaTab, logo: String?) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.14)) { store.tab = target }
        } label: {
            HStack(spacing: 5) {
                if let logo, let img = loadBundledLogo(logo) {
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 13, height: 13)
                }
                Text(target.rawValue)
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(store.tab == target ? .white : Color.white.opacity(0.55))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(
                store.tab == target ? Color.white.opacity(0.14) : Color.clear,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func meterRow(title: String, right: String, window: QuotaWindow?, colors: [Color]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                Spacer()
                Text(right)
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.5))
            }
            QuotaMeterBar(
                leftPercent: window?.leftPercent,
                colors: colors,
                height: 8.5
            )
        }
    }
}

// MARK: - App Entry

@main
struct AIQuotaBarApp: App {
    @StateObject private var store = QuotaStore()

    var body: some Scene {
        MenuBarExtra {
            PopoverView(store: store)
                .preferredColorScheme(.dark)
        } label: {
            Image(nsImage: store.menuBarImage)
        }
        .menuBarExtraStyle(.window)
    }
}
