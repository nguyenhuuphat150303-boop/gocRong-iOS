import SwiftUI
import Foundation

struct Item: Codable, Identifiable {
 var id = UUID()
 var name = "Tà Ác"
 var quantity = 10
 var minutes = 10.0
 var price = 3300.0
 var offset = 0.0
 func used(_ elapsed: Double) -> Double { min(Double(quantity)*minutes*60,max(0,elapsed-offset)) }
 func remaining(_ elapsed: Double) -> Double { max(0,Double(quantity)*minutes*60-used(elapsed)) }
 func count(_ elapsed: Double) -> Int { Int(ceil(remaining(elapsed)/max(1,minutes*60))) }
}
struct Account: Codable, Identifiable {
 var id = UUID()
 var name = "Acc"
 var gold = 1300000000.0
 var gems = 13000.0
 var hours = 24.0
 var seconds = 0.0
 var started: Date? = nil
 var items: [Item] = []
 func elapsed(_ now: Date) -> Double { seconds + max(0,started.map{now.timeIntervalSince($0)} ?? 0) }
 func profit(_ now: Date, _ rate: Double, _ gemRate: Double) -> Double {
 let e = elapsed(now)
 return (gold/max(1,rate)/1000-gems*10000/max(1,gemRate)/24)*e/3600-items.reduce(0){$0+$1.used(e)/max(1,$1.minutes*60)*$1.price}
 }
}
@main struct NgocRongApp: App {
 var body: some Scene { WindowGroup { Home() } }
}
struct Home: View {
 @AppStorage("accounts") var stored = Data()
 @AppStorage("goldRate") var rate = 16.0
 @AppStorage("gemRate") var gemRate = 150.0
 @State var accounts: [Account] = []
 @State var editing: UUID? = nil
 @State var loaded = false
 func save(){ if let data = try? JSONEncoder().encode(accounts){stored=data} }
 func money(_ x: Double) -> String { x.formatted(.number.precision(.fractionLength(0)))+" đ" }
 func time(_ x: Double) -> String { let s=Int(max(0,x)); return String(format:"%02d:%02d:%02d",s/3600,s/60%60,s%60) }
 var body: some View {
 TabView {
 NavigationStack {
 TimelineView(.periodic(from: .now, by: 1)) { context in
 ScrollView {
 VStack(spacing: 16) {
 Text("TỔNG LÃI RÒNG").font(.caption)
 Text(money(accounts.reduce(0){$0+$1.profit(context.date,rate,gemRate)})).font(.largeTitle.bold()).foregroundStyle(.green)
 ForEach($accounts) { $a in
 VStack(alignment:.leading,spacing:12) {
 HStack { Text(a.name).font(.headline); Spacer(); Text(a.started == nil ? "Đang dừng":"Đang up").foregroundStyle(a.started == nil ? Color.gray:Color.green) }
 Text("Vàng/giờ: "+a.gold.formatted(.number.precision(.fractionLength(0))))
 Text("Vàng/ngày ("+a.hours.formatted()+"h): "+(a.gold*a.hours).formatted(.number.precision(.fractionLength(0))))
 Text("LÃI RÒNG").font(.caption)
 Text(money(a.profit(context.date,rate,gemRate))).font(.title.bold()).foregroundStyle(a.profit(context.date,rate,gemRate)>=0 ? Color.green:Color.red)
 Text("Item còn lại: "+String(a.items.reduce(0){$0+$1.count(a.elapsed(context.date))})).font(.headline)
 ForEach(a.items) { item in HStack { Text(item.name+" × "+String(item.count(a.elapsed(context.date)))); Spacer(); Text(time(item.remaining(a.elapsed(context.date)))).monospacedDigit() } }
 HStack {
 Button(a.started == nil ? "Bắt đầu":"Tạm dừng") { if a.started == nil {a.started=Date()} else {a.seconds=a.elapsed(Date());a.started=nil} }.buttonStyle(.borderedProminent)
 Button("Chỉnh sửa"){editing=a.id}.buttonStyle(.bordered)
 }
 }.padding().background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:20))
 }
 }.padding()
 }.background(Color(uiColor:.systemGroupedBackground))
 }.navigationTitle("Ngọc Rồng").toolbar { Button { var a=Account();a.name="Acc "+String(accounts.count+1);accounts.append(a);editing=a.id } label:{Image(systemName:"plus")} }
 }.tabItem{Label("Tài khoản",systemImage:"person.2")}
 NavigationStack {
 List {
 ForEach($accounts){$a in
 Section(a.name){
 ForEach($a.items){$item in
 VStack(alignment:.leading){
 TextField("Tên item",text:$item.name)
 Text("Số lượng: "+String(item.quantity))
 Stepper("Số lượng",value:$item.quantity,in:1...100000)
 HStack{Text("Phút/item");TextField("Phút",value:$item.minutes,format:.number).keyboardType(.decimalPad)}
 HStack{Text("Giá/item");TextField("Giá",value:$item.price,format:.number).keyboardType(.decimalPad)}
 }.disabled(a.elapsed(Date())>item.offset)
 }
 Button("Thêm item"){var item=Item();item.offset=a.elapsed(Date());a.items.append(item)}
 Button(a.started == nil ? "Bắt đầu up":"Tạm dừng up"){if a.started == nil {a.started=Date()}else{a.seconds=a.elapsed(Date());a.started=nil}}
 }
 }
 }.navigationTitle("Item còn lại")
 }.tabItem{Label("Item",systemImage:"shippingbox")}
 NavigationStack { Form {
 HStack{Text("Tỷ giá vàng x");TextField("16",value:$rate,format:.number).keyboardType(.decimalPad)}
 HStack{Text("Ngọc / 10.000đ");TextField("150",value:$gemRate,format:.number).keyboardType(.decimalPad)}
 Text("Giờ up/ngày là dự kiến. Lãi và item tính theo thời gian thực tế. Dữ liệu lưu trên iPhone.")
 }.navigationTitle("Cài đặt") }.tabItem{Label("Cài đặt",systemImage:"gear")}
 }.tint(.blue)
 .onAppear{if !loaded {accounts=(try? JSONDecoder().decode([Account].self,from:stored)) ?? [];loaded=true}}
 .onChange(of:accounts.map{(try? JSONEncoder().encode($0)) ?? Data()}){_ in save()}
 .sheet(isPresented:Binding(get:{editing != nil},set:{if !$0 {editing=nil}})){
 NavigationStack{
 if let id=editing, let index=accounts.firstIndex(where:{$0.id==id}){
 Form{
 TextField("Tên",text:$accounts[index].name)
 HStack{Text("Vàng/giờ");TextField("Vàng",value:$accounts[index].gold,format:.number).keyboardType(.decimalPad)}
 HStack{Text("Ngọc/24h");TextField("Ngọc",value:$accounts[index].gems,format:.number).keyboardType(.decimalPad)}
 Stepper("Giờ up/ngày: "+accounts[index].hours.formatted(),value:$accounts[index].hours,in:1...24)
 Button("Xóa tài khoản",role:.destructive){editing=nil;accounts.removeAll{$0.id==id}}
 }.navigationTitle("Chỉnh sửa").toolbar{Button("Xong"){editing=nil}}
 }
 }
 }
 }
}
