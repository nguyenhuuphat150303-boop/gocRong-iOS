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
        if armorActive == true, let left = armorSeconds {
            armorSeconds = max(0, left - seconds)
        }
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

#if SELF_TEST
@main struct FarmSelfTests {
    static func near(_ a: Double, _ b: Double) {
        precondition(abs(a - b) < 0.0001, "\(a) != \(b)")
    }
    static func main() throws {
        let r = Rates()
        near(r.goldValue(1_000_000_000), 62_500)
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
        near(armor.armorSeconds ?? -1, 480)
        armor.running = false
        armor.settle(start.addingTimeInterval(240), rates: r)
        near(armor.armorSeconds ?? -1, 480)
        armor.running = true
        armor.armorActive = false
        armor.settle(start.addingTimeInterval(360), rates: r)
        near(armor.armorSeconds ?? -1, 480)
        armor.armorActive = true
        armor.settle(start.addingTimeInterval(1000), rates: r)
        near(armor.armorSeconds ?? -1, 0)
        print("PASS: gold, gems, both item currencies, separate accounts, pause, persistence, planned hours and historical costs")
    }
}
#else
import SwiftUI
import CryptoKit
import Security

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
    var body: some View {
        TabView {
            AccountsScreen()
                .tabItem { Label("Tài khoản", systemImage: "person.2.fill") }
            ItemsScreen()
                .tabItem { Label("Item còn lại", systemImage: "shippingbox.fill") }
            CompareScreen()
                .tabItem { Label("So sánh up", systemImage: "chart.bar.xaxis") }
            DotLiveScreen()
                .tabItem { Label("VPS", systemImage: "server.rack") }
            SettingsScreen()
                .tabItem { Label("Cài đặt", systemImage: "gearshape.fill") }
        }
        .tint(blue)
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
            ArmorPanel(account: account)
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

struct ArmorPanel: View {
    @EnvironmentObject private var store: FarmStore
    let account: FarmAccount
    @State private var editing = false
    @State private var minutes = ""
    private var left: Double { account.armorSeconds ?? 0 }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Label("Giáp luyện tập", systemImage: "shield.fill").font(.subheadline.bold()).foregroundColor(navy)
            HStack {
                Text(account.armorSeconds == nil ? "Chưa cài" : clock(left))
                    .font(.system(.title3, design: .monospaced).bold())
                    .foregroundColor(left <= 0 ? .red : blue)
                Spacer()
                Text(left <= 0 ? (account.armorSeconds == nil ? "" : "Đã hết") : (account.running && account.armorActive == true ? "Đang đếm" : "Đã dừng"))
                    .font(.caption).foregroundColor(.secondary)
            }
            HStack {
                Button("Nhập phút") {
                    minutes = input(left / 60)
                    editing = true
                }.buttonStyle(.bordered)
                Button(account.armorActive == true ? "Dừng giáp" : "Bật giáp") {
                    store.toggleArmor(account.id)
                }.buttonStyle(.bordered).disabled(left <= 0)
            }
        }
        .alert("Thời gian giáp luyện tập", isPresented: $editing) {
            TextField("Số phút còn lại", text: $minutes).keyboardType(.decimalPad)
            Button("Lưu") {
                if let value = decimal(minutes), value <= 1_000_000 {
                    store.setArmor(account.id, minutes: value)
                }
            }.disabled(decimal(minutes) == nil || (decimal(minutes) ?? 0) > 1_000_000)
            Button("Hủy", role: .cancel) {}
        } message: { Text("Nhập số phút còn lại. Giáp chỉ đếm khi tài khoản đang up và giáp được bật.") }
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
                    Card { ArmorPanel(account: account.projected(now, rates: store.data.rates)) }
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
                UpdateSection()
                Section("Cách tính") {
                    Text("Lãi ròng = tiền vàng − tiền ngọc − chi phí item đã dùng.")
                    Text("Giá item nhập bằng vàng sẽ đổi sang VNĐ theo tỷ giá. Khi thay đổi tỷ giá, các khoản đã ghi nhận trước đó được giữ nguyên.")
                    Text("Giờ up/ngày chỉ dùng để dự kiến. Bấm Bắt đầu hoặc Tạm dừng để ghi nhận thời gian thực. Các item bật chỉ đếm khi tài khoản đang up, kể cả lúc đóng app. Các bộ đếm là ước tính và không kết nối trực tiếp với game.")
                    Text("Bộ đếm lãi lưu riêng trên iPhone. Mục VPS hiển thị dữ liệu đọc trực tiếp từ Dot Sync.")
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
struct DotLiveItem: Decodable {
    let id: Int?
    let kind: String
    let quantity: Int64?
    let activeSeconds: Int64?
    let minutesPerItem: Int64
    let readAt: Int64
    var key: String { id.map { String($0) } ?? kind }
    var estimated: Double? {
        guard let q = quantity, q >= 0, minutesPerItem > 0 else { return nil }
        return Double(q) * Double(minutesPerItem) * 60 + Double(activeSeconds ?? 0)
    }
}
struct DotLiveAccount: Decodable, Identifiable {
    let name: String
    let status: String
    let goldPerHour: String
    let updatedAt: Int64
    let armorSeconds: Int64?
    let armorReadAt: Int64
    let items: [DotLiveItem]
    let autoItems: [DotLiveItem]?
    let autoVerified: Bool?
    let autoLimited: Bool?
    var id: String { name }
}
struct DotLiveSnapshot: Decodable {
    let schema: Int
    let running: Bool
    let generatedAt: Int64
    let accounts: [DotLiveAccount]
}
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
        disconnect()
        let clean = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        let octets = clean.components(separatedBy: ".")
        guard octets.count == 4, octets.allSatisfy({ part in
            guard let n = Int(part), n >= 0, n <= 255 else { return false }
            return String(n) == part
        }), let parts = Self.validPair(code),
              let url = URL(string: "https://" + clean + ":8443/snapshot") else {
            message = "IP hoặc mã ghép nối không hợp lệ."; return false
        }
        endpoint = url; pin = parts[0]; token = parts[1]; connected = true
        return true
    }
    func disconnect() {
        revision = UUID(); endpoint = nil; pin = ""; token = ""; snapshot = nil; busy = false; connected = false
        message = "Đã ngắt kết nối"
    }
    func refresh() async {
        guard !busy, let url = endpoint, connected else { return }
        let r = revision
        busy = true
        defer { if revision == r { busy = false } }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config, delegate: DotPinDelegate(pin: pin), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await session.data(for: request)
            guard revision == r else { return }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                snapshot = nil
                message = status == 401 ? "Mã ghép nối đã đổi." : status == 503 ? "Dot đang dừng hoặc không có dữ liệu mới." : "Lỗi máy chủ (\(status))."
                return
            }
            guard data.count <= 1_048_576 else { throw URLError(.dataLengthExceedsMaximum) }
            let next = try JSONDecoder().decode(DotLiveSnapshot.self, from: data)
            guard next.schema == 1 else { throw URLError(.cannotParseResponse) }
            snapshot = next
            message = next.running ? "Đã đồng bộ lúc " + Date().formatted(date: .omitted, time: .shortened) : "Dot đang dừng"
        } catch {
            guard revision == r else { return }
            snapshot = nil; message = "Không kết nối được. Kiểm tra Dot Sync, port 8443 và mã ghép nối."
        }
    }
}
struct DotLiveItemRow: View {
    let item: DotLiveItem
    let generatedAt: Int64
    @AppStorage("dot-vps-minutes-v1") private var saved = Data()
    @State private var minutesText = ""
    @FocusState private var editing: Bool
    private var minutes: Double {
        let values = (try? JSONDecoder().decode([String: Double].self, from: saved)) ?? [:]
        return values[item.key] ?? Double(item.minutesPerItem)
    }
    private var age: Int64 { max(0, (generatedAt - item.readAt) / 1000) }
    private var countText: String { item.quantity.map { String($0) + " item" } ?? "Chưa đọc được" }
    private var color: Color { guard let count = item.quantity else { return .secondary }; return count == 0 ? .red : count <= 10 ? .orange : .green }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(item.id.map { "[\($0)] " + item.kind } ?? item.kind).font(.subheadline.weight(.semibold))
                Spacer()
                Text(countText).font(.subheadline.weight(.bold)).foregroundColor(color)
            }
            if let count = item.quantity, count >= 0, minutes > 0 {
                Metric(label: "Thời gian kho ước tính", value: clock(min(Double(count)*minutes*60, 100_000_000)))
            }
            if let active = item.activeSeconds, active >= 0 {
                Metric(label: "Hiệu lực lúc đọc", value: clock(Double(min(active, 100_000_000))))
            }
            HStack {
                Text("Phút/item").font(.caption).foregroundColor(.secondary)
                TextField("Chưa đặt", text: $minutesText).keyboardType(.decimalPad).focused($editing).textFieldStyle(.roundedBorder)
                Button("Lưu") {
                    guard let value = decimal(minutesText), value <= 1440 else { return }
                    var values = (try? JSONDecoder().decode([String: Double].self, from: saved)) ?? [:]
                    values[item.key] = value
                    if let data = try? JSONEncoder().encode(values) { saved = data; editing = false }
                }.buttonStyle(.bordered).controlSize(.small)
            }
            Text(age > 180 ? "Dữ liệu cũ • \(age) giây trước" : "Đọc item \(age) giây trước").font(.caption).foregroundColor(age > 180 ? .orange : .secondary)
        }.onAppear { minutesText = minutes > 0 ? input(minutes) : "" }
    }
}
struct DotLiveAccountCard: View {
    let account: DotLiveAccount
    let generatedAt: Int64
    private func seconds(_ n: Int64?) -> String { guard let n = n, n >= 0 else { return "Chưa đọc được" }; return clock(Double(min(n, 100_000_000))) }
    var body: some View {
        Card {
            HStack {
                Text(account.name).font(.headline).foregroundColor(navy)
                Spacer()
                Text(generatedAt - account.updatedAt > 60_000 ? "Dữ liệu cũ" : "Mới").font(.caption).foregroundColor(generatedAt - account.updatedAt > 60_000 ? .orange : .green)
            }
            Metric(label: "Trạng thái", value: account.status)
            Metric(label: "Vàng/giờ", value: account.goldPerHour)
            Metric(label: "Giáp luyện tập", value: seconds(account.armorSeconds))
            if account.autoVerified == true {
                Text("Vật phẩm tự động dùng").font(.subheadline.weight(.semibold)).foregroundColor(navy)
                if account.autoLimited == true { Text("Chưa xác nhận đã đọc hết danh sách.").font(.caption).foregroundColor(.orange) }
                ForEach(account.autoItems ?? [], id: \.key) { item in
                    Divider()
                    DotLiveItemRow(item: item, generatedAt: generatedAt)
                }
                if (account.autoItems ?? []).isEmpty { Text("Chưa nhận được dòng item.").font(.caption).foregroundColor(.secondary) }
            } else if account.autoVerified == false {
                Text("Chưa đọc được tab tự động dùng hoặc chưa khớp tài khoản.").font(.caption).foregroundColor(.orange)
            } else {
                Text("Dot phiên bản cũ").font(.caption).foregroundColor(.orange)
                ForEach(account.items, id: \.key) { item in
                    Divider()
                    DotLiveItemRow(item: item, generatedAt: generatedAt)
                }
            }
        }
    }
}
struct DotLiveScreen: View {
    @AppStorage("dot-live-ip-v1") private var ip = ""
    @State private var code = ""
    @FocusState private var editing: Bool
    @StateObject private var live = DotLiveStore()
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Card {
                        Text("Kết nối VPS").font(.headline)
                        TextField("IP VPS", text: $ip).keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).autocorrectionDisabled().focused($editing)
                        SecureField("Dán mã ghép nối từ Dot Sync", text: $code).textInputAutocapitalization(.never).autocorrectionDisabled().focused($editing)
                        Button("Kết nối / lưu mã") {
                            editing = false
                            if live.configure(ip: ip, code: code) {
                                if !DotSecrets.save(code) { live.message = "Không lưu được mã vào Keychain." }
                                Task { await live.refresh() }
                            }
                        }.buttonStyle(.borderedProminent)
                        Button("Ngắt và quên mã") { live.disconnect(); DotSecrets.clear(); code = "" }.buttonStyle(.bordered)
                        Text(live.message).font(.subheadline)
                        Text("Tự làm mới mỗi 15 giây khi mở mục VPS. Dot quét lần lượt từng tài khoản; số lượng hiển thị theo lần đọc gần nhất. Không thay đổi bộ đếm lãi thủ công.").font(.caption).foregroundColor(.secondary)
                    }
                    if let snapshot = live.snapshot, snapshot.running {
                        ForEach(snapshot.accounts) { account in
                            DotLiveAccountCard(account: account, generatedAt: snapshot.generatedAt)
                        }
                        if snapshot.accounts.isEmpty { Text("Chưa có tài khoản trong RuntimeStats.") }
                    }
                }.padding(16)
            }
            .background(canvas)
            .navigationTitle("VPS trực tiếp")
            .scrollDismissesKeyboard(.interactively)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("Làm mới") { Task { await live.refresh() } }.disabled(live.busy || !live.connected) } }
            .task {
                if code.isEmpty {
                    code = DotSecrets.read()
                    if !code.isEmpty { _ = live.configure(ip: ip, code: code) }
                }
                while !Task.isCancelled {
                    await live.refresh()
                    do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { break }
                }
            }
        }
    }
}

#endif


