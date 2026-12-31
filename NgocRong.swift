import Foundation

// MARK: - Calculation model (also compiled by the CI self-test)
enum PriceUnit: String, Codable, CaseIterable, Identifiable {
    case vnd = "VNĐ"
    case gold = "Vàng"
    var id: String { rawValue }
}
struct Rates: Codable, Equatable {
    var goldX: Double = 16
    var gemsPerTenThousand: Double = 150
    func goldValue(_ gold: Double) -> Double { gold / (max(0.001, goldX) * 1000) }
    func gemValue(_ gems: Double) -> Double { gems * 10000 / max(1, gemsPerTenThousand) }
}
struct FarmItem: Codable, Identifiable {
    var id = UUID()
    var name: String
    var quantity: Int
    var minutes: Double
    var price: Double
    var unit: PriceUnit
    var active: Bool = true
    var consumedSeconds: Double = 0
    var secondsPerItem: Double { max(1, minutes * 60) }
    var remaining: Double { max(0, Double(quantity) * secondsPerItem - consumedSeconds) }
    var count: Int { max(0, Int(ceil(remaining / secondsPerItem))) }
    func priceVND(_ rates: Rates) -> Double { unit == .gold ? rates.goldValue(price) : price }
    func priceGold(_ rates: Rates) -> Double { unit == .gold ? price : price * rates.goldX * 1000 }
    func valueLeft(_ rates: Rates) -> Double { remaining / secondsPerItem * priceVND(rates) }
    mutating func consume(_ seconds: Double, rates: Rates) -> Double {
        guard active else { return 0 }
        let use = min(max(0, seconds), remaining)
        consumedSeconds += use
        return use / secondsPerItem * priceVND(rates)
    }
}
struct FarmAccount: Codable, Identifiable {
    var id = UUID()
    var name: String
    var goldPerHour: Double = 1_300_000_000
    var gemsPer24h: Double = 13_000
    var plannedHours: Double = 24
    var running = false
    var lastUpdated = Date()
    var elapsed: Double = 0
    var revenue: Double = 0
    var gemCost: Double = 0
    var itemCost: Double = 0
    var items: [FarmItem] = []
    var armorSeconds: Double? = nil
    var armorActive: Bool? = nil
    var profit: Double { revenue - gemCost - itemCost }
    var remainingCount: Int { items.reduce(0) { $0 + $1.count } }
    var remainingSeconds: Double { items.reduce(0) { $0 + $1.remaining } }
    func remainingValue(_ rates: Rates) -> Double { items.reduce(0) { $0 + $1.valueLeft(rates) } }
    func estimate(_ rates: Rates) -> Double {
        let seconds = plannedHours * 3600
        let income = rates.goldValue(goldPerHour * plannedHours)
        let gems = rates.gemValue(gemsPer24h * plannedHours / 24)
        let itemExpense = items.filter { $0.active }.reduce(0.0) { total, item in
            total + min(item.remaining, seconds) / item.secondsPerItem * item.priceVND(rates)
        }
        return income - gems - itemExpense
    }
    mutating func settle(_ now: Date, rates: Rates) {
        guard now >= lastUpdated else { return }
        let seconds = now.timeIntervalSince(lastUpdated)
        lastUpdated = now
        guard running, seconds > 0 else { return }
        elapsed += seconds
        revenue += rates.goldValue(goldPerHour * seconds / 3600)
        gemCost += rates.gemValue(gemsPer24h * seconds / 86400)
        for index in items.indices {
            let cost = items[index].consume(seconds, rates: rates)
            itemCost += cost
        }
    }
    func projected(_ now: Date, rates: Rates) -> FarmAccount {
        var copy = self
        copy.settle(now, rates: rates)
        return copy
    }
}
struct FarmData: Codable {
    var rates = Rates()
    var accounts: [FarmAccount]
    static func initial() -> FarmData {
        let gold: [Double] = [1_300_000_000, 1_200_000_000, 1_500_000_000, 1_100_000_000, 1_100_000_000]
        let accounts = gold.enumerated().map { index, value in
            FarmAccount(name: "Acc \(index + 1)", goldPerHour: value)
        }
        return FarmData(accounts: accounts)
    }
    mutating func settle(_ now: Date) {
        for index in accounts.indices { accounts[index].settle(now, rates: rates) }
    }
}

// MARK: - Live data and automatic durations (also covered by CI self-tests)
enum DotDisplay {
    static let foodIDs: Set<Int> = [663, 664, 665, 666, 667]
    static let foodNames: Set<String> = ["banh pudding", "xuc xich", "kem dau", "mi ly", "sushi"]
    static func normalized(_ name: String) -> String {
        name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "vi_VN"))
            .replacingOccurrences(of: "đ", with: "d")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func isFood(_ item: DotLiveItem) -> Bool {
        if let id = item.id { return foodIDs.contains(id) }
        return foodNames.contains(normalized(item.kind)) || normalized(item.kind) == "thuc an"
    }
    static func preset(_ item: DotLiveItem) -> Double? {
        if let id = item.id {
            if foodIDs.contains(id) || id == 381 { return 10 }
            if id == 764 || id == 1635 { return 30 }
        }
        let name = normalized(item.kind)
        if name.range(of: #"(^|[^a-z0-9])e10([^a-z0-9]|$)"#, options: .regularExpression) != nil { return 10 }
        switch name {
        case "cuong no", "ta ac", "thuc an", "e10", "nang luong e10": return 10
        case "khau trang", "co bon la", "co 4 la": return 30
        default: return isFood(item) ? 10 : nil
        }
    }
    static func minutes(_ item: DotLiveItem, saved: [String: Double] = [:]) -> Double? {
        if let value = preset(item) { return value }
        let value = saved[item.key] ?? Double(item.minutesPerItem)
        return value.isFinite && value > 0 && value <= 1440 ? value : nil
    }
    static func stockSeconds(_ item: DotLiveItem, saved: [String: Double] = [:]) -> Double? {
        guard let q = item.quantity, q >= 0, let m = minutes(item, saved: saved) else { return nil }
        return min(Double(q) * m * 60, 100_000_000)
    }
    static func duration(_ seconds: Double) -> String {
        let total = Int(max(0, min(seconds, 100_000_000)) / 60)
        let days = total / 1440
        let hours = total / 60 % 24
        let mins = total % 60
        if days > 0 { return "\(days)n \(hours)g \(mins)p" }
        if hours > 0 { return "\(hours)g \(mins)p" }
        return "\(mins)p"
    }
    static func goldValue(_ raw: String) -> Double? {
        let token = raw.split(separator: "/", maxSplits: 1).first.map(String.init) ?? raw
        let cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: " ", with: "")
        guard !cleaned.isEmpty else { return nil }
        // RuntimeStats uses full grouping (1.672.247.937); also accept 1.1b and 1,1b.
        if let suffix = cleaned.last, let scale = ["b": 1e9, "m": 1e6, "k": 1e3][String(suffix)] {
            guard let value = Double(String(cleaned.dropLast()).replacingOccurrences(of: ",", with: ".")), value >= 0, value.isFinite else { return nil }
            return value * scale
        }
        // Accept already compact text such as 1B1.
        if let marker = cleaned.firstIndex(where: { "bmk".contains($0) }),
           let scale = ["b": 1e9, "m": 1e6, "k": 1e3][String(cleaned[marker])] {
            let left = String(cleaned[..<marker])
            let right = String(cleaned[cleaned.index(after: marker)...])
            guard !left.isEmpty, !right.isEmpty, left.allSatisfy({ $0.isASCII && $0.isNumber }),
                  right.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let value = Double(left + "." + right), value.isFinite else { return nil }
            return value * scale
        }
        let digits = cleaned.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: "")
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Double(digits), value.isFinite else { return nil }
        return value
    }
    static func fullNumber(_ value: Double) -> String {
        guard value.isFinite, value >= 0, value <= 1e15 else { return "—" }
        let digits = String(Int64(value.rounded()))
        let reversed = Array(digits.reversed())
        var grouped = ""
        for (i, ch) in reversed.enumerated() {
            if i > 0 && i % 3 == 0 { grouped.append(".") }
            grouped.append(ch)
        }
        return String(grouped.reversed())
    }
    static func goldFull(_ raw: String) -> String {
        guard let value = goldValue(raw) else { return "—" }
        return fullNumber(value)
    }
    static func isCompactGold(_ raw: String) -> Bool {
        let token = raw.split(separator: "/", maxSplits: 1).first.map(String.init) ?? raw
        return token.lowercased().contains { "bmk".contains($0) }
    }
    static func goldSpeedFull(_ raw: String) -> String {
        let full = goldFull(raw)
        return full != "—" && isCompactGold(raw) ? "~" + full : full
    }
    static func goldCompact(_ raw: String) -> String {
        guard let value = goldValue(raw), value.isFinite, value >= 0, value <= 1e15 else { return "—" }
        let scale: Double
        let label: String
        if value >= 1e9 { scale = 1e9; label = "B" }
        else if value >= 1e6 { scale = 1e6; label = "M" }
        else if value >= 1e3 { scale = 1e3; label = "K" }
        else { return String(Int(value)) }
        let parts = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value / scale).split(separator: ".")
        let remainder = String(parts.last ?? "").replacingOccurrences(of: "0+$", with: "", options: .regularExpression)
        return String(parts.first ?? "") + label + remainder
    }
    static func foodSummary(_ items: [DotLiveItem], limited: Bool) -> (quantity: Int64?, seconds: Double?, partial: Bool) {
        let foods = items.filter(isFood)
        guard !foods.isEmpty else { return (nil, nil, true) }
        var count: Int64 = 0
        var known = 0
        for item in foods {
            guard let q = item.quantity, q >= 0, q <= 1_000_000_000 else { continue }
            count += q
            known += 1
        }
        guard known > 0 else { return (nil, nil, true) }
        return (count, min(Double(count) * 600, 100_000_000), limited || known != foods.count)
    }
}
struct DotLiveItem: Codable, Equatable {
    let id: Int?
    let kind: String
    let quantity: Int64?
    let activeSeconds: Int64?
    let minutesPerItem: Int64
    let readAt: Int64
    var key: String { id.map { String($0) } ?? kind }
}
struct DotLiveAccount: Decodable, Identifiable {
    let name: String
    let status: String
    let goldPerHour: String
    let goldPerHourReadAt: Int64?
    let updatedAt: Int64
    func freshSpeed(at timestamp: Int64) -> Bool {
        let readAt = goldPerHourReadAt ?? updatedAt
        guard readAt > 0, timestamp >= readAt - 5000, timestamp - readAt <= 60_000 else { return false }
        guard let speed = DotDisplay.goldValue(goldPerHour) else { return false }
        return speed.isFinite && speed >= 0 && speed <= 1e15
    }
    let gems: String?
    let pink: String?
    let goldEarned: String?
    let gold: String?
    let goldCash: Int64?
    let goldBars: Int64?
    let nrjBars: Int64?
    let totalGold: Int64?
    let goldReadAt: Int64?
    let train: String?
    let location: String?
    let bag: String?
    let items: [DotLiveItem]
    let autoItems: [DotLiveItem]?
    let autoVerified: Bool?
    let autoLimited: Bool?
    var id: String { name }
    var visibleItems: [DotLiveItem] {
        if autoVerified == true { return autoItems ?? [] }
        if autoVerified == nil { return items }
        return []
    }
}
struct DotLiveSnapshot: Decodable {
    let schema: Int
    let running: Bool
    let generatedAt: Int64
    let accounts: [DotLiveAccount]
    let statsGold: Int64?
    let statsReadAt: Int64?
    let estimatedStatsGold: Int64?
    let statsCashGold: Int64?
    let statsGoldBars: Int64?
    let statsNrjBars: Int64?
    let statsRowsGold: Int64?
    let statsRowsRead: Int?
    let statsRowsComplete: Bool?
    let statsRowsReadAt: Int64?
    let dailyGold: Int64?
    let dailyActiveSeconds: Int64?
    let dailyStartAt: Int64?
    let dailyObservedAt: Int64?
    let dailyPartial: Bool?
}


// MARK: - Gold sale calculator and local sale notes
enum SaleGoldUnit: String, Codable, CaseIterable, Identifiable {
    case billion = "Tỷ", million = "Triệu", exact = "Vàng"
    var id: String { rawValue }
    var multiplier: Int64 {
        switch self { case .billion: return 1_000_000_000; case .million: return 1_000_000; case .exact: return 1 }
    }
}

struct GoldSaleCalculation: Codable, Equatable {
    static let barGold: Int64 = 36_900_000
    static let nrjGold: Int64 = 195_000_000
    static let limit: Int64 = 1_000_000_000_000_000
    let cash: Int64
    let bars: Int64
    let nrj: Int64
    let totalGold: Int64

    private static func digits(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.allSatisfy { $0 >= 48 && $0 <= 57 }
    }
    static func count(_ raw: String) -> Int64? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return 0 }
        if digits(text) { return Int64(text) }
        // A pasted full integer may use Vietnamese grouping, not a fractional bar.
        let separator: Character = text.contains(".") ? "." : ","
        let parts = text.split(separator: separator, omittingEmptySubsequences: false)
        guard parts.count > 1, (1...3).contains(parts[0].count),
              parts.allSatisfy({ digits(String($0)) }),
              parts.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
        return Int64(parts.joined())
    }
    static func gold(_ raw: String, unit: SaleGoldUnit) -> Int64? {
        if unit == .exact { return count(raw) }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return 0 }
        let normalized = text.replacingOccurrences(of: ",", with: ".")
        let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), parts.allSatisfy({ digits(String($0)) }),
              let amount = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        let converted = amount * Decimal(unit.multiplier)
        guard converted >= 0, converted <= Decimal(limit) else { return nil }
        let integer = NSDecimalNumber(decimal: converted).int64Value
        guard Decimal(integer) == converted else { return nil }
        return integer
    }
    static func make(cash: String, unit: SaleGoldUnit, bars: String, nrj: String) -> GoldSaleCalculation? {
        guard let cashGold = gold(cash, unit: unit), let tv = count(bars), let n = count(nrj),
              cashGold >= 0, cashGold <= limit, tv >= 0, n >= 0,
              tv <= limit / barGold, n <= limit / nrjGold else { return nil }
        let total = cashGold + tv * barGold + n * nrjGold
        guard total <= limit else { return nil }
        return GoldSaleCalculation(cash: cashGold, bars: tv, nrj: n, totalGold: total)
    }
    func vnd(rate: Rates) -> Double { rate.goldValue(Double(totalGold)) }
}

struct GoldSaleTarget {
    let targetGold: Int64
    let onlyNRJ: GoldSaleCalculation
    let onlyBars: GoldSaleCalculation
    let mixed: GoldSaleCalculation

    static func make(vnd: String, rate: Rates) -> GoldSaleTarget? {
        guard let amount = GoldSaleCalculation.count(vnd), amount > 0,
              rate.goldX.isFinite, rate.goldX > 0,
              let x = Decimal(string: String(rate.goldX), locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        var raw = Decimal(amount) * x * 1000
        var rounded = Decimal()
        NSDecimalRound(&rounded, &raw, 0, .up)
        guard rounded > 0, rounded <= Decimal(GoldSaleCalculation.limit) else { return nil }
        let target = NSDecimalNumber(decimal: rounded).int64Value
        let n = GoldSaleCalculation.nrjGold, b = GoldSaleCalculation.barGold
        func ceilDiv(_ value: Int64, _ divisor: Int64) -> Int64 { (value + divisor - 1) / divisor }
        func sale(_ nrj: Int64, _ bars: Int64) -> GoldSaleCalculation? {
            GoldSaleCalculation.make(cash: "", unit: .exact, bars: String(bars), nrj: String(nrj))
        }
        let wholeNRJ = target / n
        guard let allNRJ = sale(ceilDiv(target, n), 0),
              let allBars = sale(0, ceilDiv(target, b)),
              let combo = sale(wholeNRJ, ceilDiv(target % n, b)) else { return nil }
        return GoldSaleTarget(targetGold: target, onlyNRJ: allNRJ, onlyBars: allBars, mixed: combo)
    }
}

struct GoldSaleNote: Codable, Identifiable {
    let id: UUID
    let createdAt: Date
    let sale: GoldSaleCalculation
    let rateX: Double
    let amountVND: Double
    let note: String
    init(sale: GoldSaleCalculation, rate: Rates, note: String) {
        self.id = UUID()
        self.createdAt = Date()
        self.sale = sale
        self.rateX = rate.goldX
        self.amountVND = sale.vnd(rate: rate)
        self.note = note
    }
}

struct CurrentGoldHolding {
    let amount: Int64
    let estimate: Bool
    let readAt: Int64?
}
extension DotLiveSnapshot {
    var currentGoldHolding: CurrentGoldHolding? {
        // statsGold is already the converted total: never add the bars a second time.
        if let gold = statsGold, gold >= 0 {
            return CurrentGoldHolding(amount: gold, estimate: false, readAt: statsReadAt)
        }
        if let estimate = estimatedStatsGold, estimate >= 0 {
            return CurrentGoldHolding(amount: estimate, estimate: true, readAt: nil)
        }
        return nil
    }
}

// MARK: - Daily projection and last confirmed warehouse inventory
struct DailyForecast {
    let gold: Double
    let actualGold: Double
    let accountHours: Double
    let remainingHours: Double
    let currentRate: Double
    let grossVND: Double
    let partial: Bool
    static func make(_ snapshot: DotLiveSnapshot, rates: Rates) -> DailyForecast? {
        guard let earned = snapshot.dailyGold, earned >= 0,
              let start = snapshot.dailyStartAt, start > 0,
              let seconds = snapshot.dailyActiveSeconds, seconds >= 0,
              snapshot.generatedAt >= start, snapshot.generatedAt - start < 86_400_000 else { return nil }
        var rate: Double = 0
        var partial = snapshot.dailyPartial ?? true
        for acc in snapshot.accounts {
            let status = DotDisplay.normalized(acc.status)
            let isActive = status.contains("dang danh quai") || status.contains("dang up") || status.contains("dang train")
            guard isActive else { continue }
            guard acc.freshSpeed(at: snapshot.generatedAt),
                  let value = DotDisplay.goldValue(acc.goldPerHour), value.isFinite, value >= 0, value <= 1e15 else {
                partial = true
                continue
            }
            rate += value
        }
        let hours = Double(86_400_000 - (snapshot.generatedAt - start)) / 3_600_000
        let gold = Double(earned) + rate * hours
        guard gold.isFinite, gold <= 1e15 else { return nil }
        return DailyForecast(gold: gold, actualGold: Double(earned), accountHours: Double(seconds) / 3600,
                             remainingHours: hours, currentRate: rate, grossVND: rates.goldValue(gold), partial: partial)
    }
}

struct WarehouseAccount: Codable, Equatable, Identifiable {
    let name: String
    var items: [DotLiveItem]
    var readAt: Int64
    var partial: Bool
    var id: String { name }
}
struct WarehouseTotal: Identifiable {
    let id: String
    let kind: String
    var quantity: Int64
}
enum WarehouseCache {
    static func merge(_ cached: [WarehouseAccount], _ snapshot: DotLiveSnapshot) -> [WarehouseAccount] {
        var result = cached
        for acc in snapshot.accounts {
            guard acc.autoVerified == true, let incoming = acc.autoItems, !incoming.isEmpty else { continue }
            let stamp = incoming.map(\.readAt).max() ?? 0
            guard stamp > 0 else { continue }
            let at = result.firstIndex { $0.name == acc.name }
            let old = at.map { result[$0] }
            guard stamp >= (old?.readAt ?? 0) else { continue }
            var items = acc.autoLimited == true ? (old?.items ?? []) : []
            var partial = acc.autoLimited == true
            for item in incoming {
                let previous = old?.items.first { $0.key == item.key }
                let valid = item.quantity.map { $0 >= 0 && $0 <= 1_000_000_000 } ?? false
                let resolved: DotLiveItem?
                if !valid {
                    partial = true
                    resolved = previous
                } else if let previous = previous, previous.readAt > item.readAt {
                    resolved = previous
                } else {
                    resolved = item
                }
                guard let resolved = resolved else { continue }
                if let index = items.firstIndex(where: { $0.key == resolved.key }) {
                    items[index] = resolved
                } else {
                    items.append(resolved)
                }
            }
            guard !items.isEmpty else { continue }
            items.sort { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
            let next = WarehouseAccount(name: acc.name, items: items, readAt: stamp, partial: partial)
            if let at = at { result[at] = next } else { result.append(next) }
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    static func totals(_ accounts: [WarehouseAccount]) -> [WarehouseTotal] {
        var grouped: [String: WarehouseTotal] = [:]
        for acc in accounts {
            for item in acc.items {
                guard let q = item.quantity, q >= 0, q <= 1_000_000_000 else { continue }
                var sum = grouped[item.key] ?? WarehouseTotal(id: item.key, kind: item.kind, quantity: 0)
                sum.quantity += q
                grouped[item.key] = sum
            }
        }
        return grouped.values.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }
    static func icon(_ id: String, _ name: String) -> String {
        let n = DotDisplay.normalized(name)
        if id == "381" || n.contains("cuong no") { return "flame.fill" }
        if let i = Int(id), DotDisplay.foodIDs.contains(i) { return "fork.knife" }
        if id == "764" || n.contains("khau trang") { return "facemask.fill" }
        if id == "1635" || n.contains("co bon la") || n.contains("co 4 la") { return "leaf.fill" }
        if n.contains("e10") { return "bolt.fill" }
        if id == "2098" || n.contains("ta ac") { return "flame.circle.fill" }
        return "shippingbox.fill"
    }
}

// MARK: - Item depletion reminders based on a confirmed VPS snapshot
enum AlertItem: String, Codable, CaseIterable, Identifiable {
    case rage, food, evil, e10, clover, mask
    var id: String { rawValue }
    var label: String {
        switch self {
        case .rage: return "Cuồng nộ"
        case .food: return "Thức ăn"
        case .evil: return "Năng lượng tà ác"
        case .e10: return "Năng lượng E10"
        case .clover: return "Cỏ bốn lá"
        case .mask: return "Khẩu trang"
        }
    }
    static func classify(_ item: DotLiveItem) -> AlertItem? {
        let n = DotDisplay.normalized(item.kind)
        if item.id == 381 || n == "cuong no" { return .rage }
        if DotDisplay.isFood(item) || n == "thuc an" { return .food }
        if item.id == 2098 || n.contains("ta ac") { return .evil }
        if n.range(of: #"(^|[^a-z0-9])e10([^a-z0-9]|$)"#, options: .regularExpression) != nil { return .e10 }
        if item.id == 1635 || n == "co bon la" || n == "co 4 la" { return .clover }
        if item.id == 764 || n == "khau trang" { return .mask }
        return nil
    }
    var secondsPerItem: Double { self == .clover || self == .mask ? 1800 : 600 }
}
// Prices for confirmed automatic-use items. Gem purchases are converted using the saved gem rate.
struct LiveItemPrices: Codable, Equatable {
    var ragePack = 65_000.0
    var maskGems = 2.0
    var e10Gems = 2.0
    var cloverGems = 10.0
    var evilVND = 3_500.0
    func hourly(_ item: AlertItem, rates: Rates) -> Double? {
        let price: Double
        switch item {
        case .rage: price = ragePack / 999
        case .mask: price = rates.gemValue(maskGems)
        case .e10: price = rates.gemValue(e10Gems)
        case .clover: price = rates.gemValue(cloverGems)
        case .evil: price = evilVND
        case .food: return nil
        }
        return price * 3600 / item.secondsPerItem
    }
}
struct LiveItemExpenses {
    struct Entry: Identifiable {
        let kind: AlertItem
        let hourly: Double
        var id: AlertItem { kind }
    }
    let entries: [Entry]
    let missing: [String]
    let confirmed: Bool
    var complete: Bool { confirmed && missing.isEmpty }
    var hourly: Double { entries.reduce(0) { $0 + $1.hourly } }
    static func make(account: DotLiveAccount, generatedAt: Int64, prices: LiveItemPrices, rates: Rates) -> LiveItemExpenses {
        guard account.autoVerified == true, let items = account.autoItems else {
            return LiveItemExpenses(entries: [], missing: [], confirmed: false)
        }
        var seen = Set<AlertItem>()
        var entries: [Entry] = []
        var missing = Set<String>()
        for item in items {
            guard item.readAt > 0, generatedAt - item.readAt <= 180_000, item.readAt <= generatedAt + 5000 else {
                missing.insert(item.kind + " (dữ liệu cũ)"); continue
            }
            if item.quantity == 0 && (item.activeSeconds ?? 0) <= 0 {
                // Configured but empty: do not assume that it is presently consumed.
                missing.insert(item.kind + " (đã hết)"); continue
            }
            guard let kind = AlertItem.classify(item), let hourly = prices.hourly(kind, rates: rates) else {
                missing.insert(item.kind + " (chưa có giá)"); continue
            }
            if seen.insert(kind).inserted { entries.append(Entry(kind: kind, hourly: hourly)) }
        }
        return LiveItemExpenses(entries: entries.sorted { $0.kind.rawValue < $1.kind.rawValue },
                                missing: missing.sorted(), confirmed: account.autoLimited != true)
    }
}

struct ItemAlertPreferences: Codable, Equatable {
    var enabled = false
    var selected = Set(AlertItem.allCases)
    var warnMinutes = 60
    var empty = true
    var sound = true
}
struct ItemAlertPlan {
    let account: String
    let displayName: String
    let item: AlertItem
    let warning: Bool
    let quantity: Int64
    let due: Date
    var title: String { (warning ? "Sắp hết (dự kiến): " : "Dự kiến hết: ") + item.label }
    var body: String {
        displayName + " • " + (warning ? "Cần kiểm tra và bổ sung item." : "Kho có thể đã hết item.") +
        " Theo lần đồng bộ gần nhất, giả sử vẫn up liên tục."
    }
}
enum ItemAlertPlanner {
    static func active(_ account: DotLiveAccount, timestamp: Int64) -> Bool {
        let s = DotDisplay.normalized(account.status)
        let age = timestamp - account.updatedAt
        return age >= -5_000 && age <= 180_000 &&
            (s.contains("dang danh quai") || s.contains("dang up") || s.contains("dang train") || s == "online")
            && !s.contains("offline") && !s.contains("chua ket noi")
    }
    static func make(_ snapshot: DotLiveSnapshot, preferences: ItemAlertPreferences, now: Date) -> [ItemAlertPlan] {
        let nowMS = Int64(now.timeIntervalSince1970 * 1000)
        guard preferences.enabled, snapshot.running, snapshot.generatedAt > 0,
              snapshot.generatedAt <= nowMS + 60_000, nowMS - snapshot.generatedAt <= 300_000 else { return [] }
        let warning = Double(max(0, min(1440, preferences.warnMinutes))) * 60
        var result: [ItemAlertPlan] = []
        let nameCounts = Dictionary(grouping: snapshot.accounts, by: \.name)
        for (index, account) in snapshot.accounts.enumerated() {
            guard nameCounts[account.name]?.count == 1, active(account, timestamp: snapshot.generatedAt), account.autoVerified == true,
                  account.autoLimited != true, let stock = account.autoItems, !stock.isEmpty else { continue }
            let name = account.name.contains("@") || account.name.isEmpty ? "Tài khoản " + String(index + 1) : account.name
            for kind in preferences.selected {
                let group = stock.filter { AlertItem.classify($0) == kind }
                // Missing item is unknown, not zero. Do not notify on incomplete data.
                guard !group.isEmpty, Set(group.map(\.key)).count == group.count else { continue }
                var q: Int64 = 0
                var oldest = snapshot.generatedAt
                var valid = true
                for item in group {
                    guard let count = item.quantity, count >= 0, count <= 1_000_000_000,
                          item.readAt > 0, item.readAt <= snapshot.generatedAt + 5_000,
                          snapshot.generatedAt - item.readAt <= 600_000 else { valid = false; break }
                    q += count
                    oldest = min(oldest, item.readAt)
                }
                guard valid else { continue }
                let end = Date(timeIntervalSince1970: Double(oldest) / 1000).addingTimeInterval(min(Double(q) * kind.secondsPerItem, 100_000_000))
                if preferences.empty {
                    result.append(ItemAlertPlan(account: account.name, displayName: name, item: kind, warning: false, quantity: q, due: end))
                }
                if warning > 0 && q > 0 && end.timeIntervalSince(now) > 30 {
                    result.append(ItemAlertPlan(account: account.name, displayName: name, item: kind, warning: true, quantity: q, due: end.addingTimeInterval(-warning)))
                }
            }
        }
        return result.sorted { $0.due < $1.due }
    }
}

#if SELF_TEST
@main struct FarmSelfTests {
    static func near(_ a: Double, _ b: Double) {
        precondition(abs(a - b) < 0.0001, "\(a) != \(b)")
    }
    static func main() throws {
        let r = Rates()
        let speedFixture = Data(#"{"name":"test","status":"Đang up","goldPerHour":"1.672.247.937","updatedAt":1000000,"goldPerHourReadAt":900000,"items":[]}"#.utf8)
        let speedAccount = try JSONDecoder().decode(DotLiveAccount.self, from: speedFixture)
        precondition(!speedAccount.freshSpeed(at: 1000000) && speedAccount.freshSpeed(at: 900000))
        let oldSpeedFixture = Data(#"{"name":"test","status":"Đang up","goldPerHour":"1.672.247.937","updatedAt":1000000,"items":[]}"#.utf8)
        let oldSpeedAccount = try JSONDecoder().decode(DotLiveAccount.self, from: oldSpeedFixture)
        precondition(oldSpeedAccount.freshSpeed(at: 1000000))
        near(r.goldValue(1_000_000_000), 62_500)
        let sale = GoldSaleCalculation.make(cash: "1,5", unit: .billion, bars: "2", nrj: "3")!
        precondition(sale.totalGold == 2_158_800_000)
        near(sale.vnd(rate: r), 134_925)
        let reverse = GoldSaleTarget.make(vnd: "500.000", rate: r)!
        precondition(reverse.targetGold == 8_000_000_000)
        precondition(reverse.onlyNRJ.nrj == 42 && reverse.onlyBars.bars == 217)
        precondition(reverse.mixed.nrj == 41 && reverse.mixed.bars == 1)
        precondition(reverse.mixed.totalGold >= reverse.targetGold)
        precondition(GoldSaleTarget.make(vnd: "-1", rate: r) == nil)
        precondition(GoldSaleTarget.make(vnd: "", rate: r) == nil)
        let prices = LiveItemPrices()
        near(prices.hourly(.rage, rates: r)!, 65_000.0 / 999 * 6)
        near(prices.hourly(.mask, rates: r)!, 2 * r.gemValue(2))
        near(prices.hourly(.e10, rates: r)!, 6 * r.gemValue(2))
        near(prices.hourly(.clover, rates: r)!, 2 * r.gemValue(10))
        near(prices.hourly(.evil, rates: r)!, 21_000)
        precondition(prices.hourly(.food, rates: r) == nil)
        precondition(DotDisplay.goldSpeedFull("1.672.247.937 / giờ") == "1.672.247.937")
        precondition(DotDisplay.goldSpeedFull("1B67") == "~1.670.000.000")
        precondition(GoldSaleCalculation.make(cash: "1.000.000.000", unit: .exact, bars: "", nrj: "")?.totalGold == 1_000_000_000)
        precondition(GoldSaleCalculation.make(cash: "", unit: .billion, bars: "", nrj: "10")?.totalGold == 1_950_000_000)
        precondition(GoldSaleCalculation.make(cash: "500", unit: .million, bars: "0", nrj: "0")?.totalGold == 500_000_000)
        precondition(GoldSaleCalculation.make(cash: "1", unit: .billion, bars: "1,5", nrj: "") == nil)
        precondition(GoldSaleCalculation.make(cash: "-1", unit: .exact, bars: "", nrj: "") == nil)
        precondition(GoldSaleCalculation.make(cash: "1.2.3", unit: .billion, bars: "", nrj: "") == nil)
        let saleNote = GoldSaleNote(sale: sale, rate: r, note: "Khách A")
        let savedSale = try JSONEncoder().encode([saleNote])
        let decodedSales = try JSONDecoder().decode([GoldSaleNote].self, from: savedSale)
        precondition(decodedSales.first?.sale == sale && decodedSales.first?.note == "Khách A")
        near(decodedSales.first!.amountVND, 134_925)
        near(r.gemValue(13_000), 866_666.6666666666)
        var a = FarmAccount(name: "A", goldPerHour: 1_500_000_000, plannedHours: 22)
        let start = Date(timeIntervalSince1970: 100000)
        a.lastUpdated = start
        a.running = true
        a.items = [
            FarmItem(name: "Vàng", quantity: 10, minutes: 10, price: 52_800_000, unit: .gold),
            FarmItem(name: "Tiền", quantity: 2, minutes: 5, price: 1000, unit: .vnd, active: false)
        ]
        near(a.items[0].priceVND(r), 3300)
        near(a.items[1].priceGold(r), 16_000_000)
        a.settle(start.addingTimeInterval(1200), rates: r)
        precondition(a.items[0].count == 8 && a.items[1].count == 2)
        near(a.items[0].remaining, 4800)
        near(a.itemCost, 6600)
        near(a.profit, 31_250 - 866_666.6666666666 / 72 - 6600)
        a.running = false
        a.settle(start.addingTimeInterval(1800), rates: r)
        near(a.items[0].remaining, 4800)
        near(a.elapsed, 1200)
        a.running = true
        a.items[0].active = false
        a.items[1].active = true
        a.settle(start.addingTimeInterval(2400), rates: r)
        precondition(a.items[1].count == 0)
        near(a.itemCost, 8600)
        var b = FarmAccount(name: "B")
        b.lastUpdated = start
        let snapshot = FarmData(rates: r, accounts: [a, b])
        let encoded = try JSONEncoder().encode(snapshot)
        var decoded = try JSONDecoder().decode(FarmData.self, from: encoded)
        decoded.settle(start.addingTimeInterval(3000))
        near(decoded.accounts[1].elapsed, 0)
        near(decoded.accounts[0].items[0].remaining, 4800)
        near(decoded.accounts[0].itemCost, 8600)
        near(decoded.accounts[0].estimate(r), r.goldValue(a.goldPerHour * 22) - r.gemValue(a.gemsPer24h * 22 / 24))
        var c = FarmAccount(name: "C", goldPerHour: 1_000_000_000, gemsPer24h: 0)
        c.lastUpdated = start
        c.running = true
        c.settle(start.addingTimeInterval(3600), rates: r)
        near(c.revenue, 62500)
        var new = r
        new.goldX = 20
        c.settle(start.addingTimeInterval(7200), rates: new)
        near(c.revenue, 112500)
        var armor = FarmAccount(name: "Armor")
        armor.lastUpdated = start
        armor.running = true
        armor.armorSeconds = 600
        armor.armorActive = true
        armor.settle(start.addingTimeInterval(120), rates: r)
        near(armor.armorSeconds ?? -1, 600)
        armor.running = false
        armor.settle(start.addingTimeInterval(240), rates: r)
        near(armor.armorSeconds ?? -1, 600)
        armor.running = true
        armor.armorActive = false
        armor.settle(start.addingTimeInterval(360), rates: r)
        near(armor.armorSeconds ?? -1, 600)
        armor.armorActive = true
        armor.settle(start.addingTimeInterval(1000), rates: r)
        near(armor.armorSeconds ?? -1, 600)
        precondition(DotDisplay.goldCompact("1.100.000.000 / giờ") == "1B1")
        precondition(DotDisplay.goldCompact("1.672.247.937 / giờ") == "1B67")
        precondition(DotDisplay.goldCompact("1,1b") == "1B1")
        precondition(DotDisplay.goldCompact("950.000.000 / giờ") == "950M")
        precondition(DotDisplay.goldCompact("—") == "—")
        let foods = [62, 99, 0, 99, 99].enumerated().map { index, q in
            DotLiveItem(id: 663 + index, kind: "Food", quantity: Int64(q), activeSeconds: nil, minutesPerItem: 0, readAt: 1)
        }
        let totalFood = DotDisplay.foodSummary(foods, limited: false)
        precondition(totalFood.quantity == 359 && totalFood.seconds == 215400 && !totalFood.partial)
        precondition(DotDisplay.duration(totalFood.seconds!) == "2n 11g 50p")
        let mask = DotLiveItem(id: 764, kind: "Khẩu trang", quantity: 44, activeSeconds: nil, minutesPerItem: 0, readAt: 1)
        precondition(DotDisplay.stockSeconds(mask, saved: ["764": 1]) == 79200)
        let leaf = DotLiveItem(id: 1635, kind: "Cỏ bốn lá", quantity: 44, activeSeconds: nil, minutesPerItem: 0, readAt: 1)
        precondition(DotDisplay.stockSeconds(leaf) == 79200)
        let unknown = DotLiveItem(id: 663, kind: "Pudding", quantity: nil, activeSeconds: nil, minutesPerItem: 0, readAt: 1)
        precondition(DotDisplay.stockSeconds(unknown) == nil)
        precondition(DotDisplay.foodSummary([foods[1], unknown], limited: false).partial)
        precondition(DotDisplay.foodSummary([unknown], limited: false).quantity == nil)
        precondition(DotDisplay.stockSeconds(foods[2]) == 0)
        let e10 = DotLiveItem(id: nil, kind: "Năng lượng E10", quantity: 12, activeSeconds: nil, minutesPerItem: 0, readAt: 1)
        precondition(DotDisplay.stockSeconds(e10) == 7200)
        precondition(DotDisplay.goldFull("1.100.000.000 / giờ") == "1.100.000.000")
        precondition(DotDisplay.goldFull("1,1b") == "1.100.000.000")
        precondition(DotDisplay.fullNumber(135578531528) == "135.578.531.528")
        let old = Data(#"{"schema":1,"running":true,"generatedAt":1,"accounts":[]}"#.utf8)
        let oldSnapshot = try JSONDecoder().decode(DotLiveSnapshot.self, from: old)
        precondition(oldSnapshot.statsGold == nil)
        let alertNow = Date(timeIntervalSince1970: 1_800_000_000)
        let ms: Int64 = 1_800_000_000_000
        let fixture = """
        {"schema":1,"running":true,"generatedAt":\(ms),"accounts":[
        {"name":"A","status":"Đang đánh quái","goldPerHour":"1b","updatedAt":\(ms),"items":[],"autoVerified":true,"autoLimited":false,"autoItems":[
        {"id":381,"kind":"Cuồng nộ","quantity":12,"minutesPerItem":10,"readAt":\(ms)},
        {"id":663,"kind":"Bánh Pudding","quantity":0,"minutesPerItem":10,"readAt":\(ms)},
        {"id":764,"kind":"Khẩu trang","quantity":null,"minutesPerItem":30,"readAt":\(ms)}]},
        {"name":"B","status":"OFFLINE","goldPerHour":"0","updatedAt":\(ms),"items":[],"autoVerified":true,"autoLimited":false,"autoItems":[{"id":381,"kind":"Cuồng nộ","quantity":0,"minutesPerItem":10,"readAt":\(ms)}]},
        {"name":"C","status":"Đang đánh quái","goldPerHour":"1b","updatedAt":\(ms),"items":[],"autoVerified":true,"autoLimited":true,"autoItems":[{"id":381,"kind":"Cuồng nộ","quantity":0,"minutesPerItem":10,"readAt":\(ms)}]}]}
        """
        let alertSnapshot = try JSONDecoder().decode(DotLiveSnapshot.self, from: Data(fixture.utf8))
        let confirmedCosts = LiveItemExpenses.make(account: alertSnapshot.accounts[0], generatedAt: ms, prices: prices, rates: r)
        precondition(confirmedCosts.confirmed && !confirmedCosts.complete)
        precondition(confirmedCosts.entries.count == 2)
        near(confirmedCosts.hourly, 65_000.0 / 999 * 6 + r.gemValue(2) * 2)
        precondition(!LiveItemExpenses.make(account: alertSnapshot.accounts[2], generatedAt: ms, prices: prices, rates: r).confirmed)
        var alertPrefs = ItemAlertPreferences()
        precondition(ItemAlertPlanner.make(alertSnapshot, preferences: alertPrefs, now: alertNow).isEmpty)
        alertPrefs.enabled = true
        let plans = ItemAlertPlanner.make(alertSnapshot, preferences: alertPrefs, now: alertNow)
        precondition(plans.count == 3 && plans.allSatisfy { $0.account == "A" })
        precondition(plans.first(where: { $0.item == .rage && $0.warning })?.due == alertNow.addingTimeInterval(3600))
        precondition(plans.first(where: { $0.item == .rage && !$0.warning })?.due == alertNow.addingTimeInterval(7200))
        precondition(plans.first(where: { $0.item == .food })?.due == alertNow)
        alertPrefs.selected = [.mask]
        precondition(ItemAlertPlanner.make(alertSnapshot, preferences: alertPrefs, now: alertNow).isEmpty)
        alertPrefs.selected = [.rage]
        precondition(ItemAlertPlanner.make(alertSnapshot, preferences: alertPrefs, now: alertNow.addingTimeInterval(600)).isEmpty)
        let newer = Data(#"{"schema":1,"running":true,"generatedAt":2,"accounts":[],"statsGold":135578531528,"statsReadAt":1}"#.utf8)
        let newSnapshot = try JSONDecoder().decode(DotLiveSnapshot.self, from: newer)
        precondition(newSnapshot.statsGold == 135578531528)
        let iconStats = Data(#"{"schema":1,"running":true,"generatedAt":1000000,"statsGold":305626790403,"statsReadAt":1000000,"statsCashGold":14942267706,"statsGoldBars":400,"statsNrjBars":1415,"statsRowsGold":305627267706,"statsRowsRead":5,"statsRowsComplete":true,"statsRowsReadAt":1000000,"accounts":[{"name":"A","status":"Đang up vàng","goldPerHour":"1100000000","updatedAt":1000000,"goldCash":2314554685,"goldBars":200,"nrjBars":240,"totalGold":56494554685,"goldReadAt":1000000,"items":[]}]}"#.utf8)
        let iconSnapshot = try! JSONDecoder().decode(DotLiveSnapshot.self, from: iconStats)
        precondition(iconSnapshot.statsGold == 305626790403 && iconSnapshot.statsGoldBars == 400 && iconSnapshot.statsNrjBars == 1415)
        precondition(iconSnapshot.currentGoldHolding?.amount == 305626790403 && iconSnapshot.currentGoldHolding?.estimate == false)
        near(r.goldValue(Double(iconSnapshot.currentGoldHolding!.amount)), 19_101_674.4001875)
        precondition(iconSnapshot.accounts[0].goldCash == 2314554685 && iconSnapshot.accounts[0].goldBars == 200 && iconSnapshot.accounts[0].nrjBars == 240)
        precondition(oldSnapshot.statsGoldBars == nil)
        let day: Int64 = 1_800_000_000_000
        let now = day + 43_200_000
        let sample = """
        {"schema":1,"running":true,"generatedAt":\(now),"dailyGold":1000000000,"dailyStartAt":\(day),"dailyActiveSeconds":7200,"dailyPartial":false,"accounts":[
        {"name":"A","status":"Đang đánh quái","goldPerHour":"1.000.000.000 / giờ","updatedAt":\(now),"items":[],"autoVerified":true,"autoLimited":false,"autoItems":[{"id":381,"kind":"Cuồng nộ","quantity":10,"minutesPerItem":10,"readAt":\(now)}]},
        {"name":"B","status":"Đang đánh quái","goldPerHour":"1.000.000.000 / giờ","updatedAt":\(now),"items":[],"autoVerified":true,"autoLimited":false,"autoItems":[{"id":381,"kind":"Cuồng nộ","quantity":20,"minutesPerItem":10,"readAt":\(now)}]},
        {"name":"C","status":"Đã đóng","goldPerHour":"3.000.000.000 / giờ","updatedAt":\(now),"items":[]}
        ]}
        """
        let observed = try JSONDecoder().decode(DotLiveSnapshot.self, from: Data(sample.utf8))
        let forecast = DailyForecast.make(observed, rates: r)!
        near(forecast.gold, 25_000_000_000)
        near(forecast.grossVND, 1_562_500)
        near(forecast.accountHours, 2)
        let firstWarehouse = WarehouseCache.merge([], observed)
        precondition(firstWarehouse.count == 2 && WarehouseCache.totals(firstWarehouse).first?.quantity == 30)
        let roundTrip = try JSONDecoder().decode([WarehouseAccount].self, from: JSONEncoder().encode(firstWarehouse))
        precondition(roundTrip == firstWarehouse)
        let limited = """
        {"schema":1,"running":true,"generatedAt":\(now + 1000),"accounts":[
        {"name":"A","status":"Đang đánh quái","goldPerHour":"1b","updatedAt":\(now + 1000),"items":[],"autoVerified":true,"autoLimited":true,"autoItems":[{"id":381,"kind":"Cuồng nộ","quantity":0,"minutesPerItem":10,"readAt":\(now + 1000)},{"id":764,"kind":"Khẩu trang","quantity":null,"minutesPerItem":30,"readAt":\(now + 1000)}]}
        ]}
        """
        let second = try JSONDecoder().decode(DotLiveSnapshot.self, from: Data(limited.utf8))
        let merged = WarehouseCache.merge(firstWarehouse, second)
        precondition(merged.count == 2 && merged[0].partial)
        precondition(WarehouseCache.totals(merged).first?.quantity == 20)
        precondition(WarehouseCache.merge(merged, observed) == merged)
        precondition(DailyForecast.make(oldSnapshot, rates: r) == nil)
        print("PASS: daily forecast and persistent warehouse, verified quantities, zero and partial reads")
        print("PASS: automatic live item durations, partial food stocks, compact gold")
        print("PASS: gold, gems, both item currencies, separate accounts, pause, persistence, planned hours and historical costs")
    }
}
#else
import SwiftUI
import CryptoKit
import Security
// MARK: - Local notifications (scheduled by iOS, no APNs required)
import UserNotifications
import UIKit

final class ItemNotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}

private struct ItemAlertRecord: Codable {
    let scope: String
    let account: String
    let item: AlertItem
    let warning: Bool
    let due: Date
    let quantity: Int64
}
@MainActor final class ItemAlerts: ObservableObject {
    static let shared = ItemAlerts()
    private let center = UNUserNotificationCenter.current()
    private let preferencesKey = "dot-item-alert-preferences-v1"
    private let recordsKey = "dot-item-alert-records-v1"
    private let prefix = "dot.item.alert."
    @Published var preferences = ItemAlertPreferences() {
        didSet {
            guard oldValue != preferences else { return }
            if let data = try? JSONEncoder().encode(preferences) {
                UserDefaults.standard.set(data, forKey: preferencesKey)
            }
            if oldValue.warnMinutes != preferences.warnMinutes {
                let ids = records.filter { $0.value.warning }.map(\.key)
                remove(ids)
            }
            reschedule()
        }
    }
    @Published private(set) var permission = "Chưa kiểm tra quyền"
    @Published private(set) var status = "Chưa có lịch thông báo"
    private var records: [String: ItemAlertRecord] = [:]
    private var snapshot: DotLiveSnapshot?
    private var scope: String?
    private var updateTask: Task<Void, Never>?
    private var revision = UUID()
    private var launchPermissionChecked = false
    private var requestingPermission = false
    private init() {
        if let data = UserDefaults.standard.data(forKey: preferencesKey),
           let saved = try? JSONDecoder().decode(ItemAlertPreferences.self, from: data) {
            preferences = saved
        }
        if let data = UserDefaults.standard.data(forKey: recordsKey),
           let saved = try? JSONDecoder().decode([String: ItemAlertRecord].self, from: data) {
            records = saved
        }
    }
    private func saveRecords() {
        if let data = try? JSONEncoder().encode(records) { UserDefaults.standard.set(data, forKey: recordsKey) }
    }
    private func remove(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
        for id in ids { records.removeValue(forKey: id) }
        saveRecords()
    }
    func changeScope(_ key: String) {
        if scope != key {
            snapshot = nil
            scope = key
            remove(records.filter { $0.value.scope != key }.map(\.key))
            reschedule()
        }
    }
    func disconnected() {
        snapshot = nil
        scope = nil
        revision = UUID()
        remove(Array(records.keys))
        center.removePendingNotificationRequests(withIdentifiers: [prefix + "test"])
        reschedule()
        status = "Đã ngắt kết nối và hủy lịch"
    }
    func receive(_ value: DotLiveSnapshot, scope key: String) {
        if scope != key { changeScope(key) }
        snapshot = value
        reschedule()
    }
    func setEnabled(_ enabled: Bool) {
        preferences.enabled = enabled
        if enabled {
            Task { await requestPermission() }
        }
    }
    func checkPermission() async {
        let current = await center.notificationSettings()
        switch current.authorizationStatus {
        case .authorized, .provisional, .ephemeral: permission = "Đã cho phép"
        case .denied: permission = "Đã tắt quyền trong Cài đặt iPhone"
        default: permission = "Chưa cấp quyền"
        }
    }
    // Run when the app's root first appears: iOS itself displays its native
    // Allow / Don't Allow notification dialog. Never request again after a
    // decision; respect settings from previous installations or updates.
    func prepareOnLaunch() async {
        guard !launchPermissionChecked else { return }
        launchPermissionChecked = true
        let existing = await center.notificationSettings()
        if existing.authorizationStatus == .notDetermined {
            await requestPermission(enableIfGranted: true)
        } else {
            await checkPermission()
            if UserDefaults.standard.data(forKey: preferencesKey) == nil,
               [.authorized, .provisional, .ephemeral].contains(existing.authorizationStatus) {
                preferences.enabled = true
            }
            reschedule()
        }
    }
    func requestPermission(enableIfGranted: Bool = false) async {
        guard !requestingPermission else { return }
        requestingPermission = true
        defer { requestingPermission = false }
        do {
            let current = await center.notificationSettings()
            let granted: Bool
            if current.authorizationStatus == .notDetermined {
                granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            } else {
                granted = [.authorized, .provisional, .ephemeral].contains(current.authorizationStatus)
            }
            if enableIfGranted && granted { preferences.enabled = true }
        } catch { status = "Không xin được quyền thông báo" }
        await checkPermission()
        reschedule()
    }
    private func makeID(scope: String, plan: ItemAlertPlan) -> String {
        let key = scope + "|" + plan.account + "|" + plan.item.rawValue + (plan.warning ? "|warn" : "|empty")
        return prefix + SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", Int($0)) }.joined()
    }
    private func reschedule() {
        revision = UUID()
        guard updateTask == nil else { return }
        updateTask = Task {
            while true {
                let current = revision
                await reconcile(current)
                if current == revision { break }
            }
            updateTask = nil
        }
    }
    private func reconcile(_ current: UUID) async {
        let prefs = preferences
        let pending = await center.pendingNotificationRequests()
        guard current == revision, !Task.isCancelled else { return }
        let ourPending = Set(pending.map(\.identifier).filter { $0.hasPrefix(prefix) })
        // Orphan requests can remain after interruption between add and save;
        // only remove our namespaced forecasts, not unrelated notifications.
        let orphans = ourPending.filter { $0 != prefix + "test" && records[$0] == nil }
        center.removePendingNotificationRequests(withIdentifiers: Array(orphans))
        if !prefs.enabled {
            remove(Array(Set(records.keys).union(ourPending)))
            status = "Thông báo đang tắt"
            return
        }
        remove(records.filter {
            !prefs.selected.contains($0.value.item) ||
            ($0.value.warning ? prefs.warnMinutes <= 0 : !prefs.empty)
        }.map(\.key))
        let auth = await center.notificationSettings()
        guard current == revision, !Task.isCancelled else { return }
        guard [.authorized, .provisional, .ephemeral].contains(auth.authorizationStatus) else {
            status = "Cần cấp quyền thông báo"
            return
        }
        guard let snapshot = snapshot, let scope = scope else {
            status = "Mở app và đồng bộ VPS để tạo lịch"
            return
        }
        let now = Date()
        let nowMS = Int64(now.timeIntervalSince1970 * 1000)
        guard snapshot.generatedAt > 0, snapshot.generatedAt <= nowMS + 60_000,
              nowMS - snapshot.generatedAt <= 300_000 else {
            status = "Dữ liệu VPS cũ; giữ lịch đã hẹn"
            return
        }
        if !snapshot.running {
            remove(records.filter { $0.value.scope == scope }.map(\.key))
            status = "Dot đang dừng; đã hủy lịch"
            return
        }
        let stopped = Set(snapshot.accounts.filter {
            let age = snapshot.generatedAt - $0.updatedAt
            return age >= -5_000 && age <= 180_000 && !ItemAlertPlanner.active($0, timestamp: snapshot.generatedAt)
        }.map(\.name))
        remove(records.filter { $0.value.scope == scope && stopped.contains($0.value.account) }.map(\.key))
        var allPrefs = prefs
        allPrefs.empty = true
        let completePlans = ItemAlertPlanner.make(snapshot, preferences: allPrefs, now: now)
        let validWarningIDs = Set(completePlans.filter { $0.warning }.map { makeID(scope: scope, plan: $0) })
        let observedEmptyIDs = Set(completePlans.filter { !$0.warning }.map { plan in
            makeID(scope: scope, plan: ItemAlertPlan(account: plan.account, displayName: plan.displayName,
                item: plan.item, warning: true, quantity: plan.quantity, due: plan.due))
        })
        remove(records.filter { key, record in
            record.warning && observedEmptyIDs.contains(key) && !validWarningIDs.contains(key)
        }.map(\.key))
        let plans = completePlans.filter { $0.warning || prefs.empty }
        var planIDs = Set<String>()
        var scheduled = 0
        var failed = 0
        for plan in plans {
            guard current == revision, !Task.isCancelled else { return }
            let id = makeID(scope: scope, plan: plan)
            guard planIDs.insert(id).inserted else { continue }
            if let old = records[id], old.due <= now, plan.quantity <= old.quantity { continue }
            if scheduled >= 60 { continue } // iOS has a bounded local notification queue
            // Replenished stock is a new cycle. A delivered event is only rearmed
            // after its observed quantity has increased, avoiding refresh spam.
            let fire = max(now.addingTimeInterval(2), plan.due)
            if let old = records[id], ourPending.contains(id),
               pending.first(where: { $0.identifier == id }).map({ ($0.content.sound != nil) == prefs.sound }) == true,
               abs(old.due.timeIntervalSince(fire)) < 60 {
                scheduled += 1
                continue
            }
            let content = UNMutableNotificationContent()
            content.title = plan.title
            content.body = plan.body
            content.sound = prefs.sound ? .default : nil
            content.threadIdentifier = "dot-item-" + plan.item.rawValue
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, fire.timeIntervalSinceNow), repeats: false)
            do {
                try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
                guard current == revision, !Task.isCancelled else {
                    // Work is serial. Undo this outdated request, then let the
                    // latest settings reconcile it without a force-quit race.
                    center.removePendingNotificationRequests(withIdentifiers: [id])
                    return
                }
                records[id] = ItemAlertRecord(scope: scope, account: plan.account, item: plan.item,
                                              warning: plan.warning, due: fire, quantity: plan.quantity)
                saveRecords()
                scheduled += 1
            } catch { failed += 1 }
        }
        // Keep at most the earliest 60 of every pending forecast, including
        // older incomplete readings. Never treat a missing row as zero.
        let actual = await center.pendingNotificationRequests()
        guard current == revision, !Task.isCancelled else { return }
        let ordered = actual.filter { $0.identifier.hasPrefix(prefix) && $0.identifier != prefix + "test" }
            .sorted { (records[$0.identifier]?.due ?? .distantFuture) < (records[$1.identifier]?.due ?? .distantFuture) }
        remove(ordered.dropFirst(60).map(\.identifier))
        // Retain delivered records for deduplication; trim very old entries.
        let liveIDs = Set(ordered.prefix(60).map(\.identifier))
        records = records.filter { liveIDs.contains($0.key) || $0.value.due > now.addingTimeInterval(-7 * 86400) }
        saveRecords()
        let count = min(60, ordered.count)
        status = failed > 0 ? "Đã hẹn \(count); lỗi \(failed) lịch" :
            count > 0 ? "Đã hẹn \(count) thông báo dự kiến" : "Chưa có lịch từ item đã xác nhận"
    }
    func testNotification() async {
        let settings = await center.notificationSettings()
        guard preferences.enabled, [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else {
            status = "Hãy bật và cấp quyền trước"
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "Ngọc Rồng • Thông báo thử"
        content.body = "Thông báo hoạt động ngay cả khi bạn đóng app sau khi hẹn."
        content.sound = preferences.sound ? .default : nil
        do {
            try await center.add(UNNotificationRequest(identifier: prefix + "test", content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)))
            status = "Thông báo thử sau 5 giây"
        } catch { status = "Không gửi được thông báo thử" }
    }
}

@MainActor struct ItemNotificationSection: View {
    @ObservedObject var alerts = ItemAlerts.shared
    var body: some View {
        Section("Thông báo item") {
            Toggle("Nhận thông báo", isOn: Binding(get: { alerts.preferences.enabled }, set: { alerts.setEnabled($0) }))
            Text(alerts.permission).font(.caption).foregroundColor(.secondary)
            if alerts.permission.contains("Đã tắt") {
                Button("Mở cài đặt iPhone") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
            if alerts.preferences.enabled {
                Button("Cấp quyền / kiểm tra quyền") { Task { await alerts.requestPermission() } }
                Picker("Báo trước", selection: $alerts.preferences.warnMinutes) {
                    Text("Không báo trước").tag(0)
                    Text("30 phút").tag(30)
                    Text("1 giờ").tag(60)
                    Text("2 giờ").tag(120)
                    Text("6 giờ").tag(360)
                }
                Toggle("Báo khi dự kiến hết", isOn: $alerts.preferences.empty)
                Toggle("Âm thanh", isOn: $alerts.preferences.sound)
                ForEach(AlertItem.allCases) { kind in
                    Toggle(kind.label, isOn: Binding(get: { alerts.preferences.selected.contains(kind) },
                        set: { on in
                            if on { alerts.preferences.selected.insert(kind) }
                            else { alerts.preferences.selected.remove(kind) }
                        }))
                }
                Button("Thông báo thử sau 5 giây") { Task { await alerts.testNotification() } }
                Text(alerts.status).font(.caption).foregroundColor(.secondary)
            }
            Text("Lịch dự kiến dựa trên số item đã đồng bộ và giả sử acc up liên tục. iOS vẫn hiển thị khi đóng app. Mở lại để cập nhật lịch; không phải cảnh báo trực tiếp từ VPS khi đã tắt app.")
                .font(.caption).foregroundColor(.secondary)
        }
        .task { await alerts.checkPermission() }
    }
}


// MARK: - Presentation helpers
private let navy = Color(red: 0.10, green: 0.23, blue: 0.38)
private let blue = Color(red: 0.14, green: 0.39, blue: 0.72)
private let paleBlue = Color(red: 0.90, green: 0.95, blue: 1.0)
private let canvas = Color(red: 0.95, green: 0.97, blue: 1.0)
private func number(_ value: Double, decimals: Int = 0) -> String {
    value.formatted(.number.precision(.fractionLength(0...decimals)).locale(Locale(identifier: "vi_VN")))
}
private func money(_ value: Double) -> String { number(value) + " đ" }
private func hoursText(_ value: Double) -> String { number(value, decimals: 2) + " giờ" }
private func clock(_ value: Double) -> String {
    let s = Int(max(0, value).rounded(.up))
    return String(format: "%02d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
}
private func input(_ value: Double) -> String {
    String(format: value.rounded() == value ? "%.0f" : "%.2f", value)
}
private func decimal(_ raw: String) -> Double? {
    let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: " ", with: "")
    let normalized: String
    if cleaned.contains(",") {
        normalized = cleaned.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
    } else if cleaned.split(separator: ".").count > 2 {
        normalized = cleaned.replacingOccurrences(of: ".", with: "")
    } else {
        normalized = cleaned
    }
    guard let value = Double(normalized), value.isFinite, value >= 0, value <= 1e15 else { return nil }
    return value
}

final class FarmStore: ObservableObject {
    @Published private(set) var data: FarmData
    private let key = "farm.data.v2"
    init() {
        if let saved = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode(FarmData.self, from: saved) {
            data = decoded
        } else {
            data = FarmData.initial()
        }
        checkpoint()
    }
    func checkpoint() {
        var next = data
        next.settle(Date())
        persist(next)
    }
    private func persist(_ next: FarmData) {
        data = next
        if let encoded = try? JSONEncoder().encode(next) {
            UserDefaults.standard.set(encoded, forKey: key)
        }
    }
    private func mutate(_ action: (inout FarmData) -> Void) {
        var next = data
        next.settle(Date())
        action(&next)
        persist(next)
    }
    func addAccount(name: String, gold: Double, gems: Double, hours: Double) {
        mutate { state in
            state.accounts.append(FarmAccount(name: name, goldPerHour: gold, gemsPer24h: gems, plannedHours: hours))
        }
    }
    func editAccount(id: UUID, name: String, gold: Double, gems: Double, hours: Double) {
        mutate { state in
            guard let index = state.accounts.firstIndex(where: { $0.id == id }) else { return }
            state.accounts[index].name = name
            state.accounts[index].goldPerHour = gold
            state.accounts[index].gemsPer24h = gems
            state.accounts[index].plannedHours = hours
        }
    }
    func deleteAccount(_ id: UUID) {
        mutate { $0.accounts.removeAll { $0.id == id } }
    }
    func toggleAccount(_ id: UUID) {
        mutate { state in
            guard let index = state.accounts.firstIndex(where: { $0.id == id }) else { return }
            state.accounts[index].running.toggle()
        }
    }
    func setArmor(_ id: UUID, minutes: Double) {
        mutate { state in
            guard let index = state.accounts.firstIndex(where: { $0.id == id }) else { return }
            state.accounts[index].armorSeconds = minutes * 60
            state.accounts[index].armorActive = minutes > 0
        }
    }
    func toggleArmor(_ id: UUID) {
        mutate { state in
            guard let index = state.accounts.firstIndex(where: { $0.id == id }) else { return }
            state.accounts[index].armorActive = !(state.accounts[index].armorActive ?? false)
        }
    }
    func resetProfit(_ id: UUID) {
        mutate { state in
            guard let index = state.accounts.firstIndex(where: { $0.id == id }) else { return }
            state.accounts[index].elapsed = 0
            state.accounts[index].revenue = 0
            state.accounts[index].gemCost = 0
            state.accounts[index].itemCost = 0
        }
    }
    func addItem(accountID: UUID, item: FarmItem) {
        mutate { state in
            guard let index = state.accounts.firstIndex(where: { $0.id == accountID }) else { return }
            state.accounts[index].items.append(item)
        }
    }
    func toggleItem(accountID: UUID, itemID: UUID) {
        mutate { state in
            guard let index = state.accounts.firstIndex(where: { $0.id == accountID }),
                  let itemIndex = state.accounts[index].items.firstIndex(where: { $0.id == itemID }) else { return }
            state.accounts[index].items[itemIndex].active.toggle()
        }
    }
    func deleteItem(accountID: UUID, itemID: UUID) {
        mutate { state in
            guard let index = state.accounts.firstIndex(where: { $0.id == accountID }) else { return }
            state.accounts[index].items.removeAll { $0.id == itemID }
        }
    }
    func updateRates(goldX: Double, gems: Double) {
        mutate { $0.rates = Rates(goldX: goldX, gemsPerTenThousand: gems) }
    }
}

@main struct NgocRongApp: App {
    @UIApplicationDelegateAdaptor(ItemNotificationDelegate.self) private var notificationDelegate
    @StateObject private var store = FarmStore()
    @Environment(\.scenePhase) private var scenePhase
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(.light)
                .onChange(of: scenePhase) { _ in store.checkpoint() }
        }
    }
}

struct RootView: View {
    @StateObject private var live = DotLiveStore()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("dot-live-ip-v1") private var ip = ""
    @State private var restored = false
    var body: some View {
        TabView {
            DotLiveScreen(live: live)
                .tabItem { Label("Tổng", systemImage: "server.rack") }
            LiveCompareScreen(live: live)
                .tabItem { Label("So sánh up", systemImage: "chart.bar.xaxis") }
            WarehouseScreen(live: live)
                .tabItem { Label("KHO", systemImage: "shippingbox.fill") }
            GoldSaleScreen()
                .tabItem { Label("Bán vàng", systemImage: "dollarsign.circle") }
            SettingsScreen()
                .tabItem { Label("Cài đặt", systemImage: "gearshape.fill") }
        }
        .tint(blue)
        .task { await ItemAlerts.shared.prepareOnLaunch() }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            if !restored {
                restored = true
                let code = DotSecrets.read()
                if !code.isEmpty { _ = live.configure(ip: ip, code: code) }
            }
            while !Task.isCancelled {
                await live.refresh()
                let seconds = live.pollSeconds
                do { try await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000) } catch { break }
            }
        }
    }
}

struct Card<Content: View>: View {
    var content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(paleBlue, lineWidth: 1))
    }
}

struct Metric: View {
    let label: String
    let value: String
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundColor(.secondary).font(.subheadline)
            Spacer(minLength: 10)
            Text(value).font(.subheadline.weight(.semibold)).foregroundColor(navy).multilineTextAlignment(.trailing)
        }
    }
}

struct AccountsScreen: View {
    @EnvironmentObject private var store: FarmStore
    @State private var editor: AccountDraft?
    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: Date(), by: 1)) { context in
                accountsList(now: context.date)
            }
            .navigationTitle("Ngọc Rồng")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { editor = AccountDraft(name: "Acc \(store.data.accounts.count + 1)") } label: {
                        Image(systemName: "plus.circle.fill").font(.title2)
                    }
                    .accessibilityLabel("Thêm tài khoản")
                }
            }
            .sheet(item: $editor) { draft in AccountEditor(draft: draft) }
        }
    }
    private func accountsList(now: Date) -> some View {
        let accounts = store.data.accounts.map { $0.projected(now, rates: store.data.rates) }
        let profit = accounts.reduce(0.0) { $0 + $1.profit }
        let running = accounts.filter { $0.running }.count
        return ScrollView {
            VStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Tổng lãi ròng thực tế").font(.subheadline.weight(.medium))
                    Text(money(profit)).font(.system(size: 32, weight: .bold, design: .rounded))
                        .minimumScaleFactor(0.55).lineLimit(1).monospacedDigit()
                    Text("\(running)/\(accounts.count) tài khoản đang up").font(.caption)
                }
                .foregroundColor(.white)
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LinearGradient(colors: [blue, navy], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 24))
                if accounts.isEmpty {
                    Text("Nhấn + để thêm tài khoản.").foregroundColor(.secondary).padding()
                }
                ForEach(accounts) { account in
                    AccountCard(account: account, rates: store.data.rates) {
                        editor = AccountDraft(account: account)
                    }
                }
            }.padding()
        }
        .background(canvas)
    }
}

struct AccountCard: View {
    @EnvironmentObject private var store: FarmStore
    let account: FarmAccount
    let rates: Rates
    let edit: () -> Void
    @State private var confirmDelete = false
    @State private var confirmReset = false
    var body: some View {
        Card {
            HStack {
                Text(account.name).font(.title3.bold()).foregroundColor(navy)
                Spacer()
                Label(account.running ? "Đang up" : "Đã dừng", systemImage: account.running ? "circle.fill" : "pause.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(account.running ? .green : .gray)
            }
            Text("Lãi ròng thực tế").font(.caption).foregroundColor(.secondary)
            Text(money(account.profit)).font(.title.bold()).monospacedDigit()
                .foregroundColor(account.profit >= 0 ? .green : .red)
            Metric(label: "Vàng / giờ", value: number(account.goldPerHour))
            Metric(label: "Vàng / \(hoursText(account.plannedHours))", value: number(account.goldPerHour * account.plannedHours))
            Metric(label: "Item còn lại", value: "\(account.remainingCount)")
            Metric(label: "Giá trị item còn lại", value: money(account.remainingValue(rates)))
            HStack {
                Button(account.running ? "Tạm dừng" : "Bắt đầu") { store.toggleAccount(account.id) }
                    .buttonStyle(.borderedProminent)
                Spacer()
                Button(action: edit) { Image(systemName: "pencil").padding(5) }.buttonStyle(.bordered)
                Menu {
                    Button("Đặt lại lãi") { confirmReset = true }
                    Button("Xóa tài khoản", role: .destructive) { confirmDelete = true }
                } label: { Image(systemName: "ellipsis.circle").font(.title3).padding(5) }
            }
        }
        .confirmationDialog("Xóa \(account.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Xóa tài khoản và item", role: .destructive) { store.deleteAccount(account.id) }
        }
        .alert("Đặt lại lãi về 0?", isPresented: $confirmReset) {
            Button("Đặt lại", role: .destructive) { store.resetProfit(account.id) }
            Button("Hủy", role: .cancel) {}
        } message: { Text("Không thay đổi số lượng item còn lại.") }
    }
}

struct AccountDraft: Identifiable {
    var id = UUID()
    var accountID: UUID?
    var name: String
    var gold = "1300000000"
    var gems = "13000"
    var hours = "24"
    init(name: String) { self.name = name }
    init(account: FarmAccount) {
        accountID = account.id
        name = account.name
        gold = input(account.goldPerHour)
        gems = input(account.gemsPer24h)
        hours = input(account.plannedHours)
    }
}
struct AccountEditor: View {
    @EnvironmentObject private var store: FarmStore
    @Environment(\.dismiss) private var dismiss
    @State var draft: AccountDraft
    var valid: Bool {
        guard let g = decimal(draft.gold), g > 0, decimal(draft.gems) != nil,
              let h = decimal(draft.hours), h > 0, h <= 24 else { return false }
        return !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Thông tin tài khoản") {
                    TextField("Tên tài khoản", text: $draft.name)
                    Text("Vàng / giờ").font(.caption).foregroundColor(.secondary)
                    TextField("1300000000", text: $draft.gold).keyboardType(.decimalPad)
                    Text("Ngọc / 24 giờ").font(.caption).foregroundColor(.secondary)
                    TextField("13000", text: $draft.gems).keyboardType(.decimalPad)
                    Text("Giờ up dự kiến / ngày (tối đa 24)").font(.caption).foregroundColor(.secondary)
                    TextField("22, 23 hoặc 24", text: $draft.hours).keyboardType(.decimalPad)
                }
                Section("Dự kiến") {
                    Metric(label: "Vàng / ngày", value: number((decimal(draft.gold) ?? 0) * (decimal(draft.hours) ?? 0)))
                }
            }
            .navigationTitle(draft.accountID == nil ? "Thêm tài khoản" : "Sửa tài khoản")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Hủy") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Lưu", action: save).disabled(!valid) }
            }
        }
    }
    private func save() {
        guard valid, let gold = decimal(draft.gold), let gems = decimal(draft.gems), let hours = decimal(draft.hours) else { return }
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = draft.accountID {
            store.editAccount(id: id, name: name, gold: gold, gems: gems, hours: hours)
        } else {
            store.addAccount(name: name, gold: gold, gems: gems, hours: hours)
        }
        dismiss()
    }
}

struct ItemsScreen: View {
    @EnvironmentObject private var store: FarmStore
    @State private var selected: UUID?
    @State private var adding: AccountSelection?
    private var selectedAccount: FarmAccount? {
        store.data.accounts.first { $0.id == selected } ?? store.data.accounts.first
    }
    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: Date(), by: 1)) { context in
                itemList(now: context.date)
            }
            .navigationTitle("Item còn lại")
            .sheet(item: $adding) { account in ItemEditor(accountID: account.id) }
        }
    }
    private func itemList(now: Date) -> some View {
        ScrollView {
            VStack(spacing: 14) {
                if let account = selectedAccount {
                    selector(account: account)
                    itemSummary(account.projected(now, rates: store.data.rates))
                    Button { adding = AccountSelection(id: account.id) } label: {
                        Label("Thêm item", systemImage: "plus.circle.fill")
                            .font(.headline).frame(maxWidth: .infinity).padding(6)
                    }
                    .buttonStyle(.borderedProminent)
                    let current = account.projected(now, rates: store.data.rates)
                    ForEach(current.items) { item in
                        ItemCard(account: current, item: item, rates: store.data.rates)
                    }
                    if current.items.isEmpty {
                        Text("Chưa có item. Nhấn Thêm item để theo dõi.").font(.subheadline).foregroundColor(.secondary)
                    }
                } else {
                    Text("Thêm tài khoản ở menu Tài khoản trước.").foregroundColor(.secondary)
                }
            }.padding()
        }.background(canvas)
    }
    private func selector(account: FarmAccount) -> some View {
        Card {
            Menu {
                ForEach(store.data.accounts) { a in
                    Button(a.name) { selected = a.id }
                }
            } label: {
                HStack {
                    Image(systemName: "person.crop.circle.fill")
                    Text(account.name).font(.headline)
                    Spacer()
                    Image(systemName: "chevron.down")
                }.foregroundColor(blue)
            }
            Button(account.running ? "Tạm dừng up" : "Bắt đầu up") { store.toggleAccount(account.id) }
                .buttonStyle(.borderedProminent)
        }
    }
    private func itemSummary(_ account: FarmAccount) -> some View {
        Card {
            Metric(label: "Tổng item còn", value: "\(account.remainingCount)")
            Metric(label: "Tổng thời lượng còn", value: clock(account.remainingSeconds))
            Metric(label: "Giá trị còn lại", value: money(account.remainingValue(store.data.rates)))
            Metric(label: "Chi phí item đã dùng", value: money(account.itemCost))
            Text("Tổng thời lượng là cộng thời gian của tất cả item; các item bật có thể đếm song song.")
                .font(.caption).foregroundColor(.secondary)
        }
    }
}
struct AccountSelection: Identifiable { let id: UUID }

struct ItemCard: View {
    @EnvironmentObject private var store: FarmStore
    let account: FarmAccount
    let item: FarmItem
    let rates: Rates
    @State private var confirmDelete = false
    var body: some View {
        Card {
            HStack {
                Text(item.name).font(.headline).foregroundColor(navy)
                Spacer()
                Text("×\(item.count)").font(.headline.weight(.bold)).foregroundColor(blue)
            }
            Text(clock(item.remaining)).font(.system(.title, design: .monospaced)).bold()
                .foregroundColor(blue).monospacedDigit()
            ProgressView(value: item.remaining, total: max(1, item.secondsPerItem * Double(item.quantity)))
                .tint(blue)
            Metric(label: "Phút / item", value: number(item.minutes, decimals: 2))
            Metric(label: "Giá / item (VNĐ)", value: money(item.priceVND(rates)))
            Metric(label: "Giá / item (vàng)", value: number(item.priceGold(rates)))
            Metric(label: "Giá trị còn lại", value: money(item.valueLeft(rates)))
            HStack {
                Text(item.remaining <= 0 ? "Đã hết" : (item.active && account.running ? "Đang đếm" : "Đã dừng"))
                    .font(.caption.weight(.medium)).foregroundColor(item.active && account.running && item.remaining > 0 ? .green : .secondary)
                Spacer()
                Button(item.active ? "Dừng item" : "Bật item") { store.toggleItem(accountID: account.id, itemID: item.id) }
                    .buttonStyle(.bordered).disabled(item.remaining <= 0)
                Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }
                    .buttonStyle(.bordered)
            }
        }
        .confirmationDialog("Xóa \(item.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Xóa item", role: .destructive) { store.deleteItem(accountID: account.id, itemID: item.id) }
        } message: { Text("Chi phí đã sử dụng vẫn được giữ trong lãi ròng.") }
    }
}

struct ItemEditor: View {
    @EnvironmentObject private var store: FarmStore
    @Environment(\.dismiss) private var dismiss
    let accountID: UUID
    @State private var name = ""
    @State private var count = "10"
    @State private var minutes = "10"
    @State private var price = ""
    @State private var unit: PriceUnit = .vnd
    @State private var active = true
    private var draft: FarmItem? {
        guard let quantity = Int(count), quantity > 0, quantity <= 1_000_000,
              let m = decimal(minutes), m > 0, m <= 1440,
              let p = decimal(price),
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return FarmItem(name: name.trimmingCharacters(in: .whitespacesAndNewlines), quantity: quantity, minutes: m, price: p, unit: unit, active: active)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Thông tin item") {
                    TextField("Tên item (Cuồng Nộ, Tà Ác...)", text: $name)
                    Text("Số lượng").font(.caption).foregroundColor(.secondary)
                    TextField("10", text: $count).keyboardType(.numberPad)
                    Text("Phút / item").font(.caption).foregroundColor(.secondary)
                    TextField("10", text: $minutes).keyboardType(.decimalPad)
                    Picker("Nhập giá theo", selection: $unit) {
                        ForEach(PriceUnit.allCases) { unit in Text(unit.rawValue).tag(unit) }
                    }.pickerStyle(.segmented)
                    Text(unit == .vnd ? "Giá / item (VNĐ)" : "Giá / item (số vàng trong game)")
                        .font(.caption).foregroundColor(.secondary)
                    TextField(unit == .vnd ? "3300" : "52800000", text: $price).keyboardType(.decimalPad)
                    Toggle("Bật đếm khi tài khoản đang up", isOn: $active)
                }
                Section("Quy đổi tự động") {
                    Metric(label: "Tỷ giá vàng", value: "x" + number(store.data.rates.goldX, decimals: 2))
                    Metric(label: "Giá / item (VNĐ)", value: money(draft?.priceVND(store.data.rates) ?? 0))
                    Metric(label: "Giá / item (vàng)", value: number(draft?.priceGold(store.data.rates) ?? 0))
                    Metric(label: "Tổng tiền", value: money(draft?.valueLeft(store.data.rates) ?? 0))
                    Metric(label: "Tổng thời gian", value: clock(draft?.remaining ?? 0))
                }
            }
            .navigationTitle("Thêm item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Hủy") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Thêm") {
                        guard let item = draft else { return }
                        store.addItem(accountID: accountID, item: item)
                        dismiss()
                    }.disabled(draft == nil)
                }
            }
        }
    }
}
struct CompareScreen: View {
    @EnvironmentObject private var store: FarmStore
    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: Date(), by: 1)) { context in
                comparison(now: context.date)
            }.navigationTitle("So sánh up")
        }
    }
    private func comparison(now: Date) -> some View {
        let rates = store.data.rates
        let accounts = store.data.accounts.map { $0.projected(now, rates: rates) }
        let total = accounts.reduce(0.0) { $0 + $1.estimate(rates) }
        let maxValue = max(1, accounts.map { max(0, $0.estimate(rates)) }.max() ?? 1)
        return ScrollView {
            VStack(spacing: 14) {
                Card {
                    Text("Tổng lãi dự kiến / ngày").font(.subheadline).foregroundColor(.secondary)
                    Text(money(total)).font(.largeTitle.bold()).foregroundColor(total >= 0 ? .green : .red)
                    Text("Theo số giờ bạn cài cho từng acc và lượng item đang bật còn lại.").font(.caption).foregroundColor(.secondary)
                }
                ForEach(accounts) { account in
                    Card {
                        Text(account.name).font(.headline).foregroundColor(navy)
                        Metric(label: "Giờ up dự kiến", value: hoursText(account.plannedHours))
                        Metric(label: "Doanh thu vàng", value: money(rates.goldValue(account.goldPerHour * account.plannedHours)))
                        Metric(label: "Chi phí ngọc", value: money(rates.gemValue(account.gemsPer24h * account.plannedHours / 24)))
                        Metric(label: "Lãi dự kiến", value: money(account.estimate(rates)))
                        ProgressView(value: max(0, account.estimate(rates)), total: maxValue).tint(blue)
                    }
                }
            }.padding()
        }.background(canvas)
    }
}
struct LiveComparePlan: Codable {
    var hours: Double = 24
    var gemsPer24h: Double = 13_000
    var itemCostPerDay: Double? = nil
    var includeExtraGems: Bool? = nil
}
struct LiveCompareScreen: View {
    @ObservedObject var live: DotLiveStore
    @EnvironmentObject private var store: FarmStore
    @AppStorage("dot-live-plans-v1") private var planData = Data()
    @AppStorage("dot-live-item-prices-v1") private var priceData = Data()
    private var prices: LiveItemPrices { (try? JSONDecoder().decode(LiveItemPrices.self, from: priceData)) ?? LiveItemPrices() }
    @State private var editingAccount: DotLiveAccount?
    private var plans: [String: LiveComparePlan] {
        (try? JSONDecoder().decode([String: LiveComparePlan].self, from: planData)) ?? [:]
    }
    private func profit(_ account: DotLiveAccount, generatedAt: Int64) -> Double? {
        guard ItemAlertPlanner.active(account, timestamp: generatedAt),
              account.freshSpeed(at: generatedAt),
              let speed = DotDisplay.goldValue(account.goldPerHour) else { return nil }
        let p = plan(account)
        let expenses = LiveItemExpenses.make(account: account, generatedAt: generatedAt, prices: prices, rates: store.data.rates)
        guard expenses.complete else { return nil }
        let extra = p.includeExtraGems == true ? store.data.rates.gemValue(p.gemsPer24h / 24) : 0
        return (store.data.rates.goldValue(speed) - expenses.hourly - extra) * p.hours
    }
    private func plan(_ account: DotLiveAccount) -> LiveComparePlan {
        plans[account.id] ?? LiveComparePlan()
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    Text(live.message).font(.caption).foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let snapshot = live.snapshot, snapshot.running {
                        if snapshot.accounts.isEmpty {
                            Text("Chưa có tài khoản trên VPS.").foregroundColor(.secondary)
                        }
                        let referenceTime = live.referenceTime(snapshot)
                        let ranked = snapshot.accounts.sorted { a, b in
                            let av = profit(a, generatedAt: referenceTime)
                            let bv = profit(b, generatedAt: referenceTime)
                            if let av = av, let bv = bv, av != bv { return av > bv }
                            if (av != nil) != (bv != nil) { return av != nil }
                            return a.name.localizedStandardCompare(b.name) == .orderedAscending
                        }
                        ForEach(ranked) { account in
                            LiveCompareCard(account: account, generatedAt: referenceTime,
                                            plan: plan(account), rates: store.data.rates, prices: prices) {
                                editingAccount = account
                            }
                        }
                    } else {
                        Text("Kết nối Dot Sync trong mục Tổng để nhận danh sách tài khoản.").foregroundColor(.secondary)
                    }
                }.padding(12)
            }
            .background(canvas)
            .navigationTitle("So sánh up")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await live.refresh() }
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) {
                Button("Làm mới") { Task { await live.refresh() } }.disabled(live.busy || !live.connected)
            } }
            .sheet(item: $editingAccount) { account in
                LiveCompareEditor(name: account.name, initial: plan(account)) { next in
                    var updated = plans
                    updated[account.id] = next
                    if let encoded = try? JSONEncoder().encode(updated) { planData = encoded }
                }
            }
        }
    }
}
struct LiveCompareCard: View {
    let account: DotLiveAccount
    let generatedAt: Int64
    let plan: LiveComparePlan
    let rates: Rates
    let prices: LiveItemPrices
    let edit: () -> Void
    private var speed: Double? {
        guard ItemAlertPlanner.active(account, timestamp: generatedAt),
              account.freshSpeed(at: generatedAt) else { return nil }
        return DotDisplay.goldValue(account.goldPerHour)
    }
    private var expenses: LiveItemExpenses {
        LiveItemExpenses.make(account: account, generatedAt: generatedAt, prices: prices, rates: rates)
    }
    var body: some View {
        Card {
            Text(account.name).font(.headline).foregroundColor(navy)
                .fixedSize(horizontal: false, vertical: true)
            Text(account.status).font(.caption).foregroundColor(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(DotDisplay.goldSpeedFull(account.goldPerHour) + " / 1 giờ")
                    .font(.title3.weight(.bold)).foregroundColor(navy).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                if speed == nil { Text("Chưa có tốc độ mới; không tính dự kiến.").font(.caption).foregroundColor(.orange) }
                else if DotDisplay.isCompactGold(account.goldPerHour) { Text("VPS chỉ gửi số rút gọn.").font(.caption).foregroundColor(.secondary) }
            }
            Metric(label: "Giờ up/ngày", value: hoursText(plan.hours))
            if let value = speed {
                let hourlyRevenue = rates.goldValue(value)
                let extra = plan.includeExtraGems == true ? rates.gemValue(plan.gemsPer24h / 24) : 0
                let e = expenses
                Metric(label: "Doanh thu / giờ", value: money(hourlyRevenue))
                Divider()
                Text("Item tự động dùng").font(.subheadline.bold()).foregroundColor(navy)
                ForEach(e.entries) { entry in
                    Metric(label: entry.kind.label, value: money(entry.hourly) + "/giờ")
                }
                if e.entries.isEmpty { Text(e.complete ? "Không có item tính phí." : "Chưa xác nhận item đang dùng.").font(.caption).foregroundColor(.secondary) }
                Metric(label: "Chi phí item đã biết / giờ", value: money(e.hourly))
                Metric(label: "Chi phí item đã biết / ngày", value: money(e.hourly * plan.hours))
                if extra > 0 { Metric(label: "Ngọc ngoài item / giờ", value: money(extra)) }
                if e.complete {
                    Metric(label: "Lãi dự kiến / giờ", value: money(hourlyRevenue - e.hourly - extra))
                    Text(money((hourlyRevenue - e.hourly - extra) * plan.hours) + " / ngày")
                        .font(.title3.bold()).foregroundColor(hourlyRevenue >= e.hourly + extra ? .green : .red)
                    Text("Ước tính nếu duy trì các item này trong số giờ up đã đặt.").font(.caption).foregroundColor(.secondary)
                } else {
                    if !e.confirmed { Text("VPS chưa xác nhận đầy đủ danh sách tự dùng.").font(.caption).foregroundColor(.orange) }
                    ForEach(e.missing, id: \.self) { name in
                        Text(name).font(.caption).foregroundColor(.orange)
                    }
                    if let manual = plan.itemCostPerDay {
                        Metric(label: "Lãi / ngày (chi phí nhập tay)", value: money((hourlyRevenue - extra) * plan.hours - manual))
                    } else {
                        Metric(label: "Lãi sau chi phí đã biết / giờ", value: money(hourlyRevenue - e.hourly - extra))
                        Metric(label: "Lãi sau chi phí đã biết / ngày", value: money((hourlyRevenue - e.hourly - extra) * plan.hours))
                        Text("Chưa trừ item thiếu dữ liệu; không phải lãi ròng.").font(.caption.weight(.semibold)).foregroundColor(.orange)
                    }
                }
            }
            Button("Chỉnh giờ up và chi phí") { edit() }.buttonStyle(.bordered).controlSize(.small)
        }
    }
}
struct LiveCompareEditor: View {
    let name: String
    let save: (LiveComparePlan) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var hours: String
    @State private var gems: String
    @State private var item: String
    @State private var includeExtraGems: Bool
    init(name: String, initial: LiveComparePlan, save: @escaping (LiveComparePlan) -> Void) {
        self.name = name
        self.save = save
        _hours = State(initialValue: input(initial.hours))
        _gems = State(initialValue: input(initial.gemsPer24h))
        _item = State(initialValue: initial.itemCostPerDay.map(input) ?? "")
        _includeExtraGems = State(initialValue: initial.includeExtraGems ?? false)
    }
    private var result: LiveComparePlan? {
        guard let h = decimal(hours), h <= 24, let g = decimal(gems), g <= 1e9 else { return nil }
        let expense = item.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : decimal(item)
        if !item.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && expense == nil { return nil }
        return LiveComparePlan(hours: h, gemsPer24h: g, itemCostPerDay: expense, includeExtraGems: includeExtraGems)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section(name) {
                    Text("Giờ up/ngày (0–24)").font(.caption)
                    TextField("24", text: $hours).keyboardType(.decimalPad)
                    Toggle("Tính thêm ngọc ngoài các item", isOn: $includeExtraGems)
                    if includeExtraGems {
                        Text("Ngọc ngoài item / 24 giờ").font(.caption)
                        TextField("0", text: $gems).keyboardType(.numberPad)
                    }
                    Text("Chỉ nhập ngọc cho chi phí khác, không nhập lại ngọc mua E10, khẩu trang, cỏ 4 lá.").font(.caption).foregroundColor(.secondary)
                    Text("Chi phí item/ngày nhập tay (dự phòng)").font(.caption)
                    TextField("Chưa nhập", text: $item).keyboardType(.numberPad)
                    Text("Chỉ dùng khi VPS chưa có đủ dữ liệu item; không cộng trùng với chi phí tự động.").font(.caption).foregroundColor(.secondary)
                }
            }.navigationTitle("Thiết lập dự kiến")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Hủy") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Lưu") { if let p = result { save(p); dismiss() } }.disabled(result == nil)
                    }
                }
        }
    }
}


struct GoldSaleScreen: View {
    @EnvironmentObject private var store: FarmStore
    @AppStorage("dot-gold-sale-notes-v1") private var notesData = Data()
    @State private var gold = ""
    @State private var targetVND = ""
    @State private var unit: SaleGoldUnit = .billion
    @State private var bars = ""
    @State private var nrj = ""
    @State private var note = ""
    @State private var feedback = ""
    @State private var deleteID: UUID?
    @State private var showDelete = false
    private enum SaleField: Hashable { case gold, bars, nrj, note, target }
    @FocusState private var focused: SaleField?

    private var notes: [GoldSaleNote] {
        (try? JSONDecoder().decode([GoldSaleNote].self, from: notesData)) ?? []
    }
    private var calculation: GoldSaleCalculation? {
        GoldSaleCalculation.make(cash: gold, unit: unit, bars: bars, nrj: nrj)
    }
    private var rates: Rates { store.data.rates }
    private var canSave: Bool { (calculation?.totalGold ?? 0) > 0 }
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    targetCard
                    calculatorCard
                    notesCard
                }.padding(12)
            }
            .background(canvas)
            .navigationTitle("Bán vàng")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Xong") { focused = nil }
                }
            }
            .alert("Xóa ghi chú này?", isPresented: $showDelete) {
                Button("Hủy", role: .cancel) { deleteID = nil }
                Button("Xóa", role: .destructive) {
                    if let id = deleteID { saveNotes(notes.filter { $0.id != id }) }
                    deleteID = nil
                }
            } message: { Text("Thao tác này chỉ xóa ghi chú bán vàng trên iPhone.") }
        }
    }
    private var targetCard: some View {
        Card {
            Text("Nhập tiền → NRJ / thỏi vàng").font(.headline).foregroundColor(navy)
            Text("Tỷ giá x" + number(rates.goldX, decimals: 2)).font(.caption).foregroundColor(.secondary)
            TextField("Ví dụ: 500000", text: $targetVND).keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder).focused($focused, equals: .target)
            if let target = GoldSaleTarget.make(vnd: targetVND, rate: rates) {
                Metric(label: "Vàng cần giao", value: DotDisplay.fullNumber(Double(target.targetGold)))
                targetOption("Chỉ NRJ", sale: target.onlyNRJ)
                targetOption("Chỉ thỏi vàng", sale: target.onlyBars)
                targetOption("Kết hợp NRJ + thỏi", sale: target.mixed)
                Text("Làm tròn số thỏi lên để giao đủ. Bấm Dùng để chuyển xuống máy tính và lưu ghi chú.").font(.caption).foregroundColor(.secondary)
            } else if !targetVND.isEmpty {
                Text("Nhập số tiền nguyên dương hợp lệ.").font(.caption).foregroundColor(.orange)
            }
        }
    }
    private func targetOption(_ label: String, sale: GoldSaleCalculation) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            Text(label).font(.caption.weight(.medium)).foregroundColor(.secondary)
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(sale.nrj) NRJ + \(sale.bars) thỏi").font(.headline).foregroundColor(navy)
                    Text("Giá trị: " + money(sale.vnd(rate: rates))).font(.caption).foregroundColor(.green)
                }
                Spacer()
                Button("Dùng") {
                    unit = .exact; gold = ""; nrj = String(sale.nrj); bars = String(sale.bars); focused = nil
                    feedback = "Đã chuyển số thỏi xuống máy tính."
                }.buttonStyle(.bordered).controlSize(.small)
            }
        }
    }
    private var calculatorCard: some View {
        Card {
            HStack {
                Text("Máy tính bán vàng").font(.headline).foregroundColor(navy)
                Spacer()
                Text("x" + number(rates.goldX, decimals: 2))
                    .font(.subheadline.weight(.semibold)).foregroundColor(blue)
            }
            Metric(label: "1 tỷ vàng", value: money(rates.goldValue(1_000_000_000)))
            Divider()
            Group {
                Text("Vàng lẻ").font(.subheadline.weight(.semibold)).foregroundColor(navy)
                Picker("Đơn vị vàng", selection: $unit) {
                    ForEach(SaleGoldUnit.allCases) { value in Text(value.rawValue).tag(value) }
                }.pickerStyle(.segmented)
                TextField(unit == .billion ? "Ví dụ: 1,5" : unit == .million ? "Ví dụ: 500" : "Ví dụ: 1000000000", text: $gold)
                    .keyboardType(unit == .exact ? .numberPad : .decimalPad)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused, equals: .gold)
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Thỏi NRJ").font(.subheadline.weight(.semibold)).foregroundColor(navy)
                        TextField("0", text: $nrj).keyboardType(.numberPad)
                            .textFieldStyle(.roundedBorder).focused($focused, equals: .nrj)
                        Text("195 triệu / thỏi").font(.caption).foregroundColor(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Thỏi vàng").font(.subheadline.weight(.semibold)).foregroundColor(navy)
                        TextField("0", text: $bars).keyboardType(.numberPad)
                            .textFieldStyle(.roundedBorder).focused($focused, equals: .bars)
                        Text("36,9 triệu / thỏi").font(.caption).foregroundColor(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Divider()
            if let sale = calculation {
                Metric(label: "Tổng vàng quy đổi", value: DotDisplay.fullNumber(Double(sale.totalGold)))
                Text("Số tiền bán được").font(.caption.weight(.semibold)).foregroundColor(.secondary)
                Text(money(sale.vnd(rate: rates)))
                    .font(.title.weight(.bold)).foregroundColor(.green)
                    .monospacedDigit().fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Kiểm tra lại số vàng và số thỏi. Số thỏi phải là số nguyên không âm.")
                    .font(.caption).foregroundColor(.orange)
            }
            Group {
                TextField("Ghi chú (khách, nội dung giao dịch…)", text: $note, axis: .vertical)
                    .lineLimit(2...4).textFieldStyle(.roundedBorder).focused($focused, equals: .note)
                HStack(spacing: 10) {
                    Button {
                        guard let sale = calculation else { return }
                        UIPasteboard.general.string = noteText(sale: sale, rateX: rates.goldX, amount: sale.vnd(rate: rates), note: note)
                        focused = nil
                        feedback = "Đã sao chép."
                    } label: {
                        Label("Sao chép", systemImage: "doc.on.doc").frame(maxWidth: .infinity)
                    }.buttonStyle(.bordered).disabled(!canSave)
                    Button {
                        guard let sale = calculation, sale.totalGold > 0 else { return }
                        let entry = GoldSaleNote(sale: sale, rate: rates, note: note.trimmingCharacters(in: .whitespacesAndNewlines))
                        if saveNotes([entry] + notes) {
                            resetForm()
                            feedback = "Đã lưu ghi chú."
                        }
                    } label: {
                        Label("Lưu ghi chú", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).disabled(!canSave)
                }
                Button("Xóa ô nhập") { resetForm(); feedback = "" }.font(.caption)
                if !feedback.isEmpty { Text(feedback).font(.caption).foregroundColor(.secondary) }
            }
        }
    }
    private var notesCard: some View {
        Card {
            HStack {
                Text("Ghi chú bán vàng").font(.headline).foregroundColor(navy)
                Spacer()
                Text("\(notes.count)").font(.caption).foregroundColor(.secondary)
            }
            if notes.isEmpty {
                Text("Chưa có ghi chú. Bấm Lưu ghi chú sau khi tính tiền bán.")
                    .font(.subheadline).foregroundColor(.secondary)
            } else {
                ForEach(notes) { entry in
                    VStack(alignment: .leading, spacing: 5) {
                        Divider()
                        HStack(alignment: .firstTextBaseline) {
                            Text(money(entry.amountVND)).font(.headline).foregroundColor(.green)
                            Spacer()
                            Text(entry.createdAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Metric(label: "Tổng vàng • x" + number(entry.rateX, decimals: 2), value: DotDisplay.fullNumber(Double(entry.sale.totalGold)))
                        Text("Vàng: \(DotDisplay.fullNumber(Double(entry.sale.cash))) • NRJ: \(entry.sale.nrj) • TV: \(entry.sale.bars)")
                            .font(.caption).foregroundColor(.secondary)
                        if !entry.note.isEmpty { Text(entry.note).font(.subheadline).foregroundColor(navy) }
                        HStack {
                            Button("Sao chép") {
                                UIPasteboard.general.string = noteText(sale: entry.sale, rateX: entry.rateX, amount: entry.amountVND, note: entry.note)
                            }.buttonStyle(.bordered)
                            Spacer()
                            Button("Xóa", role: .destructive) {
                                deleteID = entry.id
                                showDelete = true
                            }.buttonStyle(.bordered)
                        }.font(.caption)
                    }
                }
            }
        }
    }
    @discardableResult private func saveNotes(_ value: [GoldSaleNote]) -> Bool {
        guard let encoded = try? JSONEncoder().encode(value) else { feedback = "Không lưu được ghi chú."; return false }
        notesData = encoded
        return true
    }
    private func resetForm() {
        gold = ""; bars = ""; nrj = ""; note = ""; focused = nil
    }
    private func noteText(sale: GoldSaleCalculation, rateX: Double, amount: Double, note: String) -> String {
        var text = "Vàng: \(DotDisplay.fullNumber(Double(sale.cash))) | NRJ: \(sale.nrj) | Thỏi vàng: \(sale.bars)\nTổng: \(DotDisplay.fullNumber(Double(sale.totalGold))) vàng | x\(number(rateX, decimals: 2))\nTiền bán: \(money(amount))"
        if !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text += "\nGhi chú: " + note }
        return text
    }
}

struct LiveItemPriceSettings: View {
    @AppStorage("dot-live-item-prices-v1") private var priceData = Data()
    @State private var rage = ""
    @State private var mask = ""
    @State private var e10 = ""
    @State private var clover = ""
    @State private var evil = ""
    @State private var saved = false
    @FocusState private var focus: String?
    private var result: LiveItemPrices? {
        guard let r = decimal(rage), let m = decimal(mask), let e = decimal(e10),
              let c = decimal(clover), let t = decimal(evil),
              [r,m,e,c,t].allSatisfy({ $0 <= 1e9 }) else { return nil }
        return LiveItemPrices(ragePack: r, maskGems: m, e10Gems: e, cloverGems: c, evilVND: t)
    }
    var body: some View {
        Section("Giá item tự động") {
            field("Cuồng nộ (đ / 999 cái)", $rage)
            field("Khẩu trang (ngọc / 30 phút)", $mask)
            field("E10 (ngọc / 10 phút)", $e10)
            field("Cỏ 4 lá (ngọc / 30 phút)", $clover)
            field("Tà ác (đ / cái, 10 phút)", $evil)
            Button("Lưu giá item") {
                guard let value = result, let data = try? JSONEncoder().encode(value) else { return }
                priceData = data; focus = nil; saved = true
            }.disabled(result == nil)
            if saved { Text("Đã lưu giá item.").foregroundColor(.green) }
        }.onAppear {
            let p = (try? JSONDecoder().decode(LiveItemPrices.self, from: priceData)) ?? LiveItemPrices()
            rage = input(p.ragePack); mask = input(p.maskGems); e10 = input(p.e10Gems)
            clover = input(p.cloverGems); evil = input(p.evilVND)
        }
    }
    private func field(_ label: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundColor(.secondary)
            TextField(label, text: value).keyboardType(.decimalPad).focused($focus, equals: label)
                .onChange(of: value.wrappedValue) { _ in saved = false }
        }
    }
}

struct SettingsScreen: View {
    @EnvironmentObject private var store: FarmStore
    @State private var gold = ""
    @State private var gems = ""
    @State private var saved = false
    private enum RateField: Hashable { case gold, gems }
    @FocusState private var focusedRate: RateField?
    var body: some View {
        NavigationStack {
            Form {
                Section("Tỷ giá vàng và ngọc") {
                    Text("Giá vàng x").font(.caption).foregroundColor(.secondary)
                    TextField("16", text: $gold).keyboardType(.decimalPad).focused($focusedRate, equals: .gold)
                    Text("Số ngọc / 10.000 VNĐ").font(.caption).foregroundColor(.secondary)
                    TextField("150", text: $gems).keyboardType(.decimalPad).focused($focusedRate, equals: .gems)
                    Metric(label: "1 tỷ vàng", value: money((decimal(gold) ?? 0) > 0 ? 1_000_000 / (decimal(gold) ?? 1) : 0))
                    Button("Lưu tỷ giá") {
                        guard let x = decimal(gold), x >= 0.001, let g = decimal(gems), g >= 1 else { return }
                        store.updateRates(goldX: x, gems: g)
                        focusedRate = nil
                        saved = true
                    }.disabled((decimal(gold) ?? 0) < 0.001 || (decimal(gems) ?? 0) < 1)
                    if saved { Text("Đã lưu tỷ giá.").foregroundColor(.green) }
                }
                LiveItemPriceSettings()
                ItemNotificationSection()
                UpdateSection()
                Section("Cách tính") {
                    Text("So sánh up lấy tốc độ vàng, tên và danh sách tự dùng từ VPS. Chi phí tự động theo giá item và tỷ giá ngọc đã lưu.")
                    Text("Ngọc mua item đã nằm trong chi phí item. Chỉ bật tính thêm ngọc nếu có chi phí ngọc khác. Dữ liệu thiếu được đánh dấu, không coi là lãi ròng.")
                    Text("Dữ liệu thủ công ở các bản cũ được giữ nguyên, nhưng không xuất hiện ở menu mới.")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Xong") { focusedRate = nil }
                }
            }
            .navigationTitle("Cài đặt")
            .onAppear {
                gold = input(store.data.rates.goldX)
                gems = input(store.data.rates.gemsPerTenThousand)
            }
            .onChange(of: gold) { _ in saved = false }
            .onChange(of: gems) { _ in saved = false }
        }
    }
}
struct UpdateRelease: Decodable {
    struct Asset: Decodable {
        let name: String
        let browser_download_url: URL
    }
    let tag_name: String
    let body: String?
    let assets: [Asset]
}
@MainActor
final class UpdateChecker: ObservableObject {
    @Published var release: UpdateRelease?
    @Published var status = "Chưa kiểm tra"
    @Published var busy = false
    var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.1" }
    func check() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let url = URL(string: "https://api.github.com/repos/nguyenhuuphat150303-boop/gocRong-iOS/releases/latest")!
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 404 { release = nil; status = "Chưa có bản phát hành"; return }
            guard code == 200 else { throw URLError(.badServerResponse) }
            let candidate = try JSONDecoder().decode(UpdateRelease.self, from: data)
            let version = candidate.tag_name.hasPrefix("v") ? String(candidate.tag_name.dropFirst()) : candidate.tag_name
            if version.compare(current, options: .numeric) == .orderedDescending {
                release = candidate
                status = candidate.assets.contains { $0.name.lowercased().hasSuffix(".ipa") } ? "Có bản cập nhật mới" : "Bản mới chưa có IPA"
            } else { release = nil; status = "Đang dùng phiên bản mới nhất" }
        } catch { status = "Không kiểm tra được. Hãy thử lại." }
    }
}
struct UpdateSection: View {
    @StateObject private var checker = UpdateChecker()
    @EnvironmentObject private var store: FarmStore
    @Environment(\.openURL) private var openURL
    var body: some View {
        Section("Cập nhật ứng dụng") {
            Metric(label: "Phiên bản hiện tại", value: checker.current)
            Text(checker.status).font(.subheadline)
            if let release = checker.release {
                Metric(label: "Phiên bản mới", value: release.tag_name)
                if let notes = release.body, !notes.isEmpty { Text(notes).font(.caption) }
                if let asset = release.assets.first(where: { $0.name.lowercased().hasSuffix(".ipa") }) {
                    Button("Tải bản cập nhật IPA") {
                        store.checkpoint()
                        openURL(asset.browser_download_url)
                    }
                }
            }
            Button("Kiểm tra cập nhật") { Task { await checker.check() } }.disabled(checker.busy)
            Text("Tải IPA rồi ký và cài đè bằng ESign. Không xóa app cũ. iOS không cho app tự cài IPA chưa ký.").font(.caption).foregroundColor(.secondary)
        }.task { await checker.check() }
    }
}

// MARK: - Dot live monitor (read-only)
final class DotPinDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    let pin: String
    init(pin: String) { self.pin = pin }
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let cert = SecTrustGetCertificateAtIndex(trust, 0) else {
            completionHandler(.cancelAuthenticationChallenge, nil); return
        }
        let digest = SHA256.hash(data: SecCertificateCopyData(cert) as Data)
        let actual = digest.map { String(format: "%02x", Int($0)) }.joined()
        guard actual == pin else { completionHandler(.cancelAuthenticationChallenge, nil); return }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
enum DotSecrets {
    static let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.ngocrong.manager.dot-sync", kSecAttrAccount as String: "pair"]
    static func read() -> String {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
    static func save(_ val: String) -> Bool {
        let data = Data(val.utf8)
        let result = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if result == errSecSuccess { return true }
        guard result == errSecItemNotFound else { return false }
        var item = base
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
    static func clear() { SecItemDelete(base as CFDictionary) }
}
@MainActor final class DotLiveStore: ObservableObject {
    @Published var snapshot: DotLiveSnapshot?
    @Published var message = "Chưa kết nối"
    @Published var busy = false
    @Published var connected = false
    @Published private(set) var isLive = false
    @Published private(set) var lastSuccess: Date?
    @Published private(set) var lastHTTPAccepted = false
    private var failures = 0
    private var snapshotChangedAt: Date?
    var pollSeconds: Int { failures == 0 ? 15 : min(15, 3 * failures) }
    func referenceTime(_ last: DotLiveSnapshot) -> Int64 {
        guard !isLive else { return last.generatedAt }
        return last.generatedAt + max(70_000, Int64(max(0, Date().timeIntervalSince(lastSuccess ?? Date())) * 1000))
    }
    @Published private(set) var warehouse: [WarehouseAccount] = []
    private var warehouseKey = ""
    private static let lastWarehouseKey = "dot-warehouse-scope-v1"
    init() {
        if let key = UserDefaults.standard.string(forKey: Self.lastWarehouseKey) {
            loadWarehouse(key)
        }
    }
    private func loadWarehouse(_ key: String) {
        warehouseKey = key
        warehouse = UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode([WarehouseAccount].self, from: $0) } ?? []
        UserDefaults.standard.set(key, forKey: Self.lastWarehouseKey)
    }
    private func storeWarehouse(_ next: DotLiveSnapshot) {
        guard !warehouseKey.isEmpty else { return }
        let merged = WarehouseCache.merge(warehouse, next)
        guard merged != warehouse else { return }
        warehouse = merged
        if let data = try? JSONEncoder().encode(merged) {
            UserDefaults.standard.set(data, forKey: warehouseKey)
        }
    }
    private var revision = UUID()
    private var endpoint: URL?
    private var pin = ""
    private var token = ""
    static func validPair(_ code: String) -> [String]? {
        let parts = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().components(separatedBy: ".")
        let chars = CharacterSet(charactersIn: "abcdef0123456789")
        guard parts.count == 2, parts.allSatisfy({ $0.count == 64 && $0.unicodeScalars.allSatisfy { chars.contains($0) } }) else { return nil }
        return parts
    }
    func configure(ip: String, code: String) -> Bool {
        let clean = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        let octets = clean.components(separatedBy: ".")
        guard octets.count == 4, octets.allSatisfy({ part in
            guard let n = Int(part), n >= 0, n <= 255 else { return false }
            return String(n) == part
        }), let parts = Self.validPair(code),
              let url = URL(string: "https://" + clean + ":8443/snapshot") else {
            message = "IP hoặc mã ghép nối không hợp lệ."; return false
        }
        if connected, endpoint == url, pin == parts[0], token == parts[1] { return true }
        disconnect(cancelAlerts: false)
        let scope = SHA256.hash(data: Data((clean + ":" + parts[0]).utf8))
            .map { String(format: "%02x", Int($0)) }.joined()
        let key = "dot-warehouse-v1-" + scope
        if key != warehouseKey { loadWarehouse(key) }
        ItemAlerts.shared.changeScope(key)
        endpoint = url; pin = parts[0]; token = parts[1]; connected = true
        message = "Đang kết nối VPS…"
        return true
    }
    func disconnect(cancelAlerts: Bool = true) {
        if cancelAlerts { ItemAlerts.shared.disconnected() }
        revision = UUID(); endpoint = nil; pin = ""; token = ""; snapshot = nil; busy = false; connected = false
        isLive = false; lastSuccess = nil; lastHTTPAccepted = false; failures = 0; snapshotChangedAt = nil
        message = "Đã ngắt kết nối"
    }
    func refresh() async {
        guard !busy, let url = endpoint, connected else { return }
        let r = revision
        busy = true
        lastHTTPAccepted = false
        defer { if revision == r { busy = false } }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 18
        config.waitsForConnectivity = false
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config, delegate: DotPinDelegate(pin: pin), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await session.data(for: request)
            guard revision == r else { return }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            lastHTTPAccepted = status == 200 || status == 503
            guard status == 200 else {
                isLive = false; failures = min(failures + 1, 5)
                message = status == 401 ? "Mã ghép nối đã đổi. Hãy nhập mã mới." :
                    status == 503 ? "Đã kết nối VPS, đang chờ dữ liệu Dot. Tự thử lại…" : "Lỗi máy chủ (\(status)). Tự thử lại…"
                return
            }
            guard data.count <= 1_048_576 else { throw URLError(.dataLengthExceedsMaximum) }
            let next = try JSONDecoder().decode(DotLiveSnapshot.self, from: data)
            guard next.schema == 1 else { throw URLError(.cannotParseResponse) }
            // Bridge can be reachable while its writer is stalled. Don't
            // relabel an old snapshot as a new sync.
            let now = Date()
            if snapshot?.generatedAt != next.generatedAt || snapshotChangedAt == nil { snapshotChangedAt = now }
            guard next.generatedAt > 0, now.timeIntervalSince(snapshotChangedAt ?? now) <= 60 else {
                isLive = false; failures = min(failures + 1, 5)
                message = "VPS đã kết nối nhưng dữ liệu Dot chưa mới. Tự thử lại…"
                return
            }
            snapshot = next; lastSuccess = now; failures = 0; isLive = next.running
            storeWarehouse(next)
            ItemAlerts.shared.receive(next, scope: warehouseKey)
            message = next.running ? "Đã đồng bộ lúc " + Date().formatted(date: .omitted, time: .standard) : "Đã kết nối VPS • Dot đang dừng"
        } catch {
            guard revision == r, !Task.isCancelled else { return }
            isLive = false; failures = min(failures + 1, 5)
            let e = error as NSError
            if e.domain == NSURLErrorDomain && (e.code == NSURLErrorServerCertificateUntrusted || e.code == NSURLErrorSecureConnectionFailed || e.code == NSURLErrorServerCertificateHasBadDate) {
                message = "Không xác thực được chứng chỉ VPS. Kiểm tra mã ghép nối và TLS; tự thử lại."
            } else {
                message = "Mất kết nối tạm thời • tự thử lại sau \(pollSeconds) giây"
            }
        }
    }
}
struct DotStockLine: View {
    let title: String
    let quantity: Int64?
    let seconds: Double?
    var partial = false
    private var qtyText: String {
        guard let q = quantity, q >= 0 else { return "—" }
        return (partial ? "≥" : "") + number(Double(q))
    }
    private var timeText: String {
        guard let seconds = seconds else { return "—" }
        return (partial ? "≥" : "") + DotDisplay.duration(seconds)
    }
    private var quantityColor: Color {
        guard let q = quantity, q >= 0 else { return .secondary }
        return q == 0 ? .red : q <= 10 ? .orange : navy
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Text(qtyText).font(.subheadline.weight(.semibold)).monospacedDigit()
                .foregroundColor(quantityColor)
                .frame(minWidth: 34, alignment: .trailing)
            Text(timeText).font(.caption.weight(.medium)).monospacedDigit()
                .foregroundColor(.secondary)
                .frame(minWidth: 76, alignment: .trailing)
                .fixedSize(horizontal: true, vertical: false)
        }
        .accessibilityElement(children: .combine)
        .padding(.vertical, 4)
    }
}

struct DotLiveItemRow: View {
    let item: DotLiveItem
    let generatedAt: Int64
    @AppStorage("dot-vps-minutes-v1") private var saved = Data()
    @State private var minutesText = ""
    @FocusState private var editing: Bool
    private var values: [String: Double] {
        (try? JSONDecoder().decode([String: Double].self, from: saved)) ?? [:]
    }
    private var minutes: Double? { DotDisplay.minutes(item, saved: values) }
    private var age: Int64 { max(0, (generatedAt - item.readAt) / 1000) }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            DotStockLine(title: item.kind, quantity: item.quantity, seconds: DotDisplay.stockSeconds(item, saved: values))
            HStack(alignment: .firstTextBaseline) {
                if let minutes = minutes {
                    Text("\(input(minutes)) phút/item").font(.caption).foregroundColor(.secondary)
                } else {
                    Text("Chưa biết phút/item").font(.caption).foregroundColor(.orange)
                }
                Spacer()
                if let active = item.activeSeconds, active >= 0 {
                    Text("Hiệu lực lúc đọc: " + clock(Double(min(active, 100_000_000))))
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            // Preset items never require manual entry, even if an old override exists.
            if DotDisplay.preset(item) == nil && item.minutesPerItem <= 0 {
                HStack {
                    TextField("Phút/item", text: $minutesText).keyboardType(.decimalPad)
                        .focused($editing).textFieldStyle(.roundedBorder)
                    Button("Lưu") {
                        guard let value = decimal(minutesText), value > 0, value <= 1440 else { return }
                        var next = values
                        next[item.key] = value
                        if let data = try? JSONEncoder().encode(next) { saved = data; editing = false }
                    }.buttonStyle(.bordered).controlSize(.small)
                }
            }
            if age > 180 {
                Text("Item đọc \(age) giây trước").font(.caption).foregroundColor(.orange)
            }
        }
        .onAppear { minutesText = minutes.map(input) ?? "" }
    }
}

struct DotSummaryCard: View {
    let account: DotLiveAccount
    let index: Int
    let generatedAt: Int64
    let expanded: Bool
    let toggle: () -> Void
    @AppStorage("dot-vps-minutes-v1") private var saved = Data()
    private var storedMinutes: [String: Double] {
        (try? JSONDecoder().decode([String: Double].self, from: saved)) ?? [:]
    }
    private var items: [DotLiveItem] { account.visibleItems }
    private var foods: [DotLiveItem] { items.filter(DotDisplay.isFood) }
    private var others: [DotLiveItem] { items.filter { !DotDisplay.isFood($0) } }
    private var stale: Bool { generatedAt - account.updatedAt > 60_000 }
    private var itemStale: Bool { items.contains { generatedAt - $0.readAt > 180_000 } }
    var body: some View {
        Card {
            Button(action: toggle) { header }
                .buttonStyle(.plain)
                .accessibilityLabel(expanded ? "Thu gọn " + account.name : "Mở rộng " + account.name)
            Divider()
            if expanded { details }
            if account.autoVerified == false {
                Text("Chưa đọc được DS tự động dùng của tài khoản này.").font(.caption).foregroundColor(.orange)
            } else if items.isEmpty {
                Text("Chưa nhận được item.").font(.caption).foregroundColor(.secondary)
            } else {
                stockHeader
                if expanded {
                    expandedStock
                } else {
                    compactStock
                }
            }
            if account.autoLimited == true || itemStale {
                Text(account.autoLimited == true ? "Danh sách chưa xác nhận đầy đủ." : "Dữ liệu item đã cũ.")
                    .font(.caption).foregroundColor(.orange)
            }
        }
    }
    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Tài khoản \(index)").font(.caption.weight(.semibold)).foregroundColor(blue)
                    Text(account.name).font(.headline).foregroundColor(navy)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.subheadline.weight(.semibold)).foregroundColor(blue).padding(.top, 4)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(DotDisplay.goldSpeedFull(account.goldPerHour) + " / 1 giờ")
                    .font(.title3.weight(.bold)).monospacedDigit().foregroundColor(navy)
                    .fixedSize(horizontal: false, vertical: true)
                Text(stale || !account.freshSpeed(at: generatedAt) ? "Vàng/giờ chưa có số liệu mới" : account.status)
                    .font(.caption).foregroundColor(stale ? .orange : .secondary)
            }
        }
        .contentShape(Rectangle())
    }
    private var stockHeader: some View {
        HStack(spacing: 8) {
            Text("Item").frame(maxWidth: .infinity, alignment: .leading)
            Text("SL").frame(minWidth: 34, alignment: .trailing)
            Text("Còn lại").frame(minWidth: 76, alignment: .trailing)
        }.font(.caption.weight(.semibold)).foregroundColor(.secondary)
    }
    private var foodLine: some View {
        let sum = DotDisplay.foodSummary(foods, limited: account.autoLimited == true)
        return DotStockLine(title: "Thức ăn", quantity: sum.quantity, seconds: sum.seconds, partial: sum.partial)
    }
    private var compactStock: some View {
        VStack(spacing: 3) {
            ForEach(others, id: \.key) { item in
                DotStockLine(title: item.kind, quantity: item.quantity, seconds: DotDisplay.stockSeconds(item, saved: storedMinutes))
            }
            if !foods.isEmpty { foodLine }
        }
    }
    private var expandedStock: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !foods.isEmpty {
                foodLine
                ForEach(foods, id: \.key) { item in
                    DotLiveItemRow(item: item, generatedAt: generatedAt).padding(.leading, 8)
                }
                if !others.isEmpty { Divider() }
            }
            ForEach(others, id: \.key) { item in
                DotLiveItemRow(item: item, generatedAt: generatedAt)
            }
        }
    }
    private var details: some View {
        VStack(alignment: .leading, spacing: 7) {
            Metric(label: "Vàng/giờ", value: DotDisplay.goldSpeedFull(account.goldPerHour))
            Metric(label: "Ngọc xanh", value: account.gems ?? "—")
            Metric(label: "Ngọc hồng", value: account.pink ?? "—")
            if let earned = account.goldEarned, !earned.isEmpty { Metric(label: "Vàng đã up", value: DotDisplay.goldFull(earned)) }
            if let cash = account.goldCash, cash >= 0 {
                Metric(label: "Vàng hiện có", value: DotDisplay.fullNumber(Double(cash)))
            } else if let gold = account.gold, !gold.isEmpty {
                Metric(label: "Vàng hiện có", value: DotDisplay.goldFull(gold))
            }
            if let bars = account.goldBars, bars >= 0 { Metric(label: "Thỏi vàng", value: DotDisplay.fullNumber(Double(bars))) }
            if let nrj = account.nrjBars, nrj >= 0 { Metric(label: "Thỏi NRJ", value: DotDisplay.fullNumber(Double(nrj))) }
            if let total = account.totalGold, total >= 0 { Metric(label: "Tổng quy đổi", value: DotDisplay.fullNumber(Double(total))) }
            if let readAt = account.goldReadAt, generatedAt - readAt > 180_000 {
                Text("Số vàng/thỏi đã cũ.").font(.caption).foregroundColor(.orange)
            }
            if let train = account.train, !train.isEmpty { Metric(label: "Đã train", value: train) }
            Divider()
        }
    }
}

struct DotIndexedAccount: Identifiable {
    let index: Int
    let account: DotLiveAccount
    var id: String { account.id }
}

enum DotPage: String, CaseIterable, Identifiable {
    case summary = "Tổng"
    case detail = "Chi tiết"
    case connect = "Kết nối"
    var id: String { rawValue }
}

struct WarehouseScreen: View {
    @ObservedObject var live: DotLiveStore
    @State private var expanded: Set<String> = []
    private var totalRows: [WarehouseTotal] { WarehouseCache.totals(live.warehouse) }
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    if live.warehouse.isEmpty {
                        Card {
                            Text("Kho chưa có dữ liệu").font(.headline).foregroundColor(navy)
                            Text("Dot sẽ tự lưu số lượng khi đọc thành công D/s vật phẩm tự động dùng trên VPS.")
                                .font(.subheadline).foregroundColor(.secondary)
                        }
                    } else {
                        totalsCard
                        accountHeader
                        ForEach(live.warehouse) { acc in
                            accountCard(acc)
                        }
                    }
                }.padding(12)
            }
            .background(canvas)
            .navigationTitle("KHO")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Làm mới") { Task { await live.refresh() } }
                        .disabled(live.busy || !live.connected)
                }
            }
            .refreshable { await live.refresh() }
        }
    }
    private var totalsCard: some View {
        Card {
            HStack {
                Label("Tổng vật phẩm", systemImage: "shippingbox.fill")
                    .font(.headline).foregroundColor(navy)
                Spacer()
                Text("\(live.warehouse.count) acc").font(.caption.weight(.medium)).foregroundColor(.secondary)
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 7) {
                ForEach(totalRows) { row in
                    WarehouseCell(key: row.id, name: row.kind, count: row.quantity)
                }
            }
            Text(live.snapshot?.running == true ? "Số lượng đã đọc gần nhất, không phải thời gian thực từng giây." : "Ngoại tuyến · đang xem số lượng đã lưu.")
                .font(.caption).foregroundColor(.secondary)
            if live.warehouse.contains(where: { $0.partial }) {
                Text("Một số acc đọc chưa đầy đủ; kho giữ số lượng đã biết.")
                    .font(.caption).foregroundColor(.orange)
            }
        }
    }
    private var accountHeader: some View {
        HStack {
            Text("Theo tài khoản").font(.headline).foregroundColor(navy)
            Spacer()
            Button("Mở tất cả") { expanded = Set(live.warehouse.map(\.id)) }
            Button("Thu gọn") { expanded.removeAll() }
        }.font(.caption.weight(.semibold)).padding(.horizontal, 3)
    }
    private func accountCard(_ acc: WarehouseAccount) -> some View {
        Card {
            Button {
                if expanded.contains(acc.id) { expanded.remove(acc.id) }
                else { expanded.insert(acc.id) }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(acc.name).font(.subheadline.weight(.semibold))
                            .foregroundColor(navy).fixedSize(horizontal: false, vertical: true)
                        Text("Đọc " + Date(timeIntervalSince1970: Double(acc.readAt) / 1000)
                            .formatted(date: .abbreviated, time: .shortened))
                            .font(.caption2).foregroundColor(.secondary)
                        if acc.partial {
                            Text("Chưa đọc đủ").font(.caption2).foregroundColor(.orange)
                        }
                    }
                    Spacer(minLength: 4)
                    Text("\(acc.items.count) loại").font(.caption).foregroundColor(.secondary)
                    Image(systemName: expanded.contains(acc.id) ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold)).foregroundColor(blue)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if expanded.contains(acc.id) {
                Divider()
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 7) {
                    ForEach(acc.items, id: \.key) { item in
                        WarehouseCell(key: item.key, name: item.kind, count: item.quantity ?? 0)
                    }
                }
            }
        }
    }
}
struct WarehouseCell: View {
    let key: String
    let name: String
    let count: Int64
    var body: some View {
        HStack(alignment: .center, spacing: 7) {
            Image(systemName: WarehouseCache.icon(key, name))
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(blue).frame(width: 25)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.caption).foregroundColor(navy)
                    .fixedSize(horizontal: false, vertical: true)
                Text(DotDisplay.fullNumber(Double(count)))
                    .font(.subheadline.weight(.bold)).monospacedDigit()
                    .foregroundColor(count == 0 ? .red : count <= 10 ? .orange : navy)
            }
            Spacer(minLength: 0)
        }
        .padding(9).frame(maxWidth: .infinity, alignment: .leading)
        .background(paleBlue, in: RoundedRectangle(cornerRadius: 11))
        .accessibilityElement(children: .combine)
    }
}

struct DotLiveScreen: View {
    @EnvironmentObject private var store: FarmStore
    @AppStorage("dot-live-ip-v1") private var ip = ""
    @State private var draftIP = ""
    @State private var code = ""
    @State private var showPairEditor = false
    @State private var testingPair = false
    @State private var pairMessage = ""
    @FocusState private var editing: Bool
    @ObservedObject var live: DotLiveStore
    @State private var page: DotPage = .summary
    @State private var expanded: Set<String> = []
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 11) {
                    Picker("Chế độ xem", selection: $page) {
                        ForEach(DotPage.allCases) { option in Text(option.rawValue).tag(option) }
                    }.pickerStyle(.segmented)
                    if page == .connect {
                        connection
                    } else {
                        status
                        if let snapshot = live.snapshot, snapshot.running {
                            if page == .summary { goldTotal(snapshot) }
                            if snapshot.accounts.isEmpty {
                                Text("Chưa có tài khoản trong RuntimeStats.").font(.subheadline).foregroundColor(.secondary)
                            } else {
                                accounts(snapshot)
                            }
                        } else if !live.connected {
                            Button("Thiết lập kết nối VPS") { page = .connect }.buttonStyle(.borderedProminent)
                        }
                    }
                }.padding(12)
            }
            .background(canvas)
            .navigationTitle("VPS trực tiếp")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("Làm mới") { Task { await live.refresh() } }.disabled(live.busy || !live.connected) } }
            .refreshable { await live.refresh() }
            .onAppear { if draftIP.isEmpty { draftIP = ip }; if ip.isEmpty || DotSecrets.read().isEmpty { showPairEditor = true } }
        }
    }
    private var status: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Circle().fill(live.isLive ? Color.green : Color.orange).frame(width: 8, height: 8)
                Text(live.message).font(.caption)
                Spacer()
                if live.busy { ProgressView().controlSize(.small) }
            }
            if !live.isLive, let previous = live.lastSuccess {
                Text("Đang hiển thị dữ liệu lần cuối: " + previous.formatted(date: .omitted, time: .standard))
                    .font(.caption.weight(.semibold)).foregroundColor(.orange)
            }
            Text("Thời gian kho = số lượng × phút/item • n = ngày, g = giờ, p = phút.")
                .font(.caption2).foregroundColor(.secondary)
        }.padding(.horizontal, 3)
    }
    private func goldTotal(_ snapshot: DotLiveSnapshot) -> some View {
        let fresh = snapshot.accounts.filter { $0.freshSpeed(at: snapshot.generatedAt) }
        let rates = fresh.compactMap { DotDisplay.goldValue($0.goldPerHour) }
        let approximate = fresh.contains { DotDisplay.isCompactGold($0.goldPerHour) }
        let totalText = rates.isEmpty ? "—" : (approximate ? "~" : "") + DotDisplay.fullNumber(rates.reduce(0, +))
        return Card {
            Text(live.isLive ? "Tổng vàng / 1 giờ" : "Tổng vàng / 1 giờ (lần cuối)").font(.caption.weight(.semibold)).foregroundColor(.secondary)
            Text(totalText).font(.title2.weight(.bold)).foregroundColor(navy).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
            Text("\(rates.count)/\(snapshot.accounts.count) acc có số liệu" + (live.isLive ? " mới" : " lần cuối"))
                .font(.caption).foregroundColor(rates.count == snapshot.accounts.count ? .secondary : .orange)
            Divider()
            Text("Tổng vàng hiện có").font(.caption.weight(.semibold)).foregroundColor(.secondary)
            if let holding = snapshot.currentGoldHolding {
                Text((holding.estimate ? "~" : "") + DotDisplay.fullNumber(Double(holding.amount)))
                    .font(.title2.weight(.bold)).foregroundColor(navy).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                Text("Giá trị bán hiện tại • x" + number(store.data.rates.goldX, decimals: 2))
                    .font(.caption.weight(.medium)).foregroundColor(.secondary)
                Text(money(store.data.rates.goldValue(Double(holding.amount))))
                    .font(.title2.weight(.bold)).foregroundColor(.green).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                if holding.estimate {
                    Text("Ước tính, chưa đọc được tổng chính thức.").font(.caption).foregroundColor(.orange)
                } else if let readAt = holding.readAt, readAt > 0 {
                    let age = max(0, (snapshot.generatedAt - readAt) / 1000)
                    Text(age > 180 ? "Dữ liệu cũ: đọc \(age)s trước" : "Đọc \(age)s trước")
                        .font(.caption).foregroundColor(age > 180 ? .orange : .secondary)
                } else {
                    Text("Chưa xác định thời điểm đọc.").font(.caption).foregroundColor(.secondary)
                }
            } else {
                Text("—").font(.title2.weight(.bold)).foregroundColor(.secondary)
                Text("Đang chờ tổng vàng từ VPS.").font(.caption).foregroundColor(.orange)
            }
            if let cash = snapshot.statsCashGold, cash >= 0,
               let bars = snapshot.statsGoldBars, bars >= 0,
               let nrj = snapshot.statsNrjBars, nrj >= 0 {
                Divider()
                Metric(label: "Vàng hiện có", value: DotDisplay.fullNumber(Double(cash)))
                Metric(label: "Thỏi vàng", value: DotDisplay.fullNumber(Double(bars)))
                Metric(label: "Thỏi NRJ", value: DotDisplay.fullNumber(Double(nrj)))
                if let total = snapshot.statsRowsGold, total >= 0 {
                    Metric(label: "Tổng quy đổi các dòng", value: DotDisplay.fullNumber(Double(total)))
                }
                let age = max(0, (snapshot.generatedAt - (snapshot.statsRowsReadAt ?? 0)) / 1000)
                Text("\(snapshot.statsRowsRead ?? 0) dòng đã đọc" + (snapshot.statsRowsComplete == true ? "" : " • chưa đủ") + (age > 180 ? " • dữ liệu cũ" : ""))
                    .font(.caption).foregroundColor(age > 180 || snapshot.statsRowsComplete != true ? .orange : .secondary)
            }
        }
    }
    private func accounts(_ snapshot: DotLiveSnapshot) -> some View {
        VStack(spacing: 10) {
            HStack {
                Text("\(snapshot.accounts.count) tài khoản").font(.subheadline.weight(.semibold)).foregroundColor(navy)
                Spacer()
                if page == .summary {
                    Button("Mở tất cả") { expanded = Set(snapshot.accounts.map(\.id)) }
                    Button("Thu gọn") { expanded.removeAll() }
                }
            }.font(.caption.weight(.semibold)).padding(.horizontal, 3)
            ForEach(snapshot.accounts.enumerated().map { DotIndexedAccount(index: $0.offset + 1, account: $0.element) }) { row in
                let account = row.account
                DotSummaryCard(account: account, index: row.index, generatedAt: live.referenceTime(snapshot),
                               expanded: page == .detail || expanded.contains(account.id)) {
                    if page == .detail { page = .summary; expanded.remove(account.id) }
                    else if expanded.contains(account.id) { expanded.remove(account.id) }
                    else { expanded.insert(account.id) }
                }
            }
        }
    }
    private var connection: some View {
        Card {
            Text("Kết nối VPS").font(.headline)
            if !ip.isEmpty && !DotSecrets.read().isEmpty {
                Metric(label: "VPS đã lưu", value: ip)
                Label(live.isLive ? "Đã kết nối" : "Tự kết nối lại", systemImage: live.isLive ? "checkmark.circle.fill" : "arrow.clockwise.circle")
                    .foregroundColor(live.isLive ? .green : .orange)
                Button("Kết nối lại bằng mã đã lưu") {
                    editing = false
                    if live.configure(ip: ip, code: DotSecrets.read()) {
                        Task { await live.refresh() }
                        page = .summary
                    }
                }.buttonStyle(.borderedProminent).disabled(testingPair)
                Button(showPairEditor ? "Ẩn thay đổi kết nối" : "Đổi IP hoặc mã ghép nối") {
                    showPairEditor.toggle(); draftIP = ip; code = ""; pairMessage = ""
                }.buttonStyle(.bordered)
            }
            if showPairEditor || ip.isEmpty || DotSecrets.read().isEmpty {
                TextField("IP VPS", text: $draftIP).keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().focused($editing)
                    .textFieldStyle(.roundedBorder)
                SecureField("Dán mã ghép nối từ Dot Agent", text: $code)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().focused($editing)
                    .textFieldStyle(.roundedBorder)
                Button(testingPair ? "Đang xác thực…" : "Kết nối và lưu") {
                    editing = false; pairMessage = ""; testingPair = true
                    let newIP = draftIP.trimmingCharacters(in: .whitespacesAndNewlines)
                    let newCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
                    let oldIP = ip, oldCode = DotSecrets.read()
                    Task {
                        defer { testingPair = false }
                        guard live.configure(ip: newIP, code: newCode) else { pairMessage = live.message; return }
                        await live.refresh()
                        if live.lastHTTPAccepted {
                            if DotSecrets.save(newCode) {
                                ip = newIP; showPairEditor = false; code = ""; page = .summary
                            } else {
                                pairMessage = "Đã xác thực nhưng không lưu được mã vào Keychain."
                            }
                        } else {
                            pairMessage = live.message
                            if !oldIP.isEmpty && !oldCode.isEmpty { _ = live.configure(ip: oldIP, code: oldCode) }
                            else { live.disconnect() }
                        }
                    }
                }.buttonStyle(.borderedProminent).disabled(testingPair || live.busy || draftIP.isEmpty || code.isEmpty)
                if !pairMessage.isEmpty { Text(pairMessage).font(.caption).foregroundColor(.orange) }
            }
            if !ip.isEmpty {
                Button("Ngắt và quên mã", role: .destructive) {
                    live.disconnect(); DotSecrets.clear(); ip = ""; draftIP = ""; code = ""; showPairEditor = true
                }.buttonStyle(.bordered).disabled(testingPair)
            }
            Text(live.message).font(.subheadline)
            Text("Tự đồng bộ mỗi 15 giây khi đang mở app, thử lại nhanh khi mất mạng. Khi mở lại app, dùng mã đã lưu; không cần nhập lại.").font(.caption).foregroundColor(.secondary)
        }
    }
}

#endif

