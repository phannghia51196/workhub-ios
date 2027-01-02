import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

private final class BRFPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = BRFPresenter()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner,.sound,.list])
    }
}

private let amber = Color(red:1,green:0.72,blue:0.29)
private let navy = Color(red:0.05,green:0.12,blue:0.23)
private let paper = Color(uiColor:.secondarySystemGroupedBackground)
private let canvas = Color(uiColor:.systemGroupedBackground)
private let formats = ["xlsx","xls","csv"].compactMap { UTType(filenameExtension:$0) }
private let accent = Color(red:0.84,green:0.22,blue:0.17)
extension View {
    func panel() -> some View {
        self.modifier(SeasonalPanel())
    }
}
final class RotationPolicy: NSObject, UIApplicationDelegate {
    static var allowWide = false
    func application(_ application:UIApplication, supportedInterfaceOrientationsFor window:UIWindow?) -> UIInterfaceOrientationMask {
        Self.allowWide ? .allButUpsideDown : .portrait
    }
}
@main struct WorkHubApp: App {
    @UIApplicationDelegateAdaptor(RotationPolicy.self) private var rotation
    init() { UNUserNotificationCenter.current().delegate = BRFPresenter.shared }
    @StateObject private var hub = Hub()
    @StateObject private var updates = WorkHubUpdates()
    @AppStorage("updates.auto") private var autoCheck = false
    @AppStorage("updates.sideStore") private var handoff = false
    @Environment(\.scenePhase) private var phase
    @AppStorage("palette") private var palette = 0
    @State private var day = Festival.today
    var holiday: Festival? { Festival.active(day) }
    @State private var pending: URL?
    var body: some Scene {
        WindowGroup {
            ZStack {
                SeasonalSurface()
                if hub.locked {
                    if let event = holiday {
                        PaintedSky(event:event,motion:true).ignoresSafeArea()
                    }
                    VStack(spacing:20) {
                        AirlineLogo()
                        Text("WorkHub").font(.largeTitle.bold())
                        Button("Mở khóa") { Task { await hub.unlock() } }.buttonStyle(.borderedProminent)
                    }.panel().padding(32)
                } else if hub.needsLogin {
                    AdminForm(changing:false)
                } else if hub.admin {
                    TabView(selection:$hub.tab) {
                        Dashboard().tabItem { Label("Tổng quan",systemImage:"square.grid.2x2.fill") }.tag(0)
                        Schedule().tabItem { Label("Lịch trực",systemImage:"calendar") }.tag(2)
                        Preferences().tabItem { Label("Cài đặt",systemImage:"gearshape.fill") }.tag(3)
                    }
                } else {
                    TabView(selection:$hub.tab) {
                        ScopedSchedule().tabItem { Label("Lịch trực",systemImage:"calendar") }.tag(2)
                        ScheduleSettings().tabItem { Label("Cài đặt",systemImage:"gearshape.fill") }.tag(3)
                    }
                }
                if hub.busy { ProgressView("Đang đọc dữ liệu…").padding(24).background(.regularMaterial,in:RoundedRectangle(cornerRadius:18)) }
                if phase != .active { SeasonalSurface().overlay(Image(systemName:"airplane").font(.largeTitle)) }
            }
            .onChange(of:hub.tab,initial:true) { _,tab in
                RotationPolicy.allowWide = tab == 2
                for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                    scene.windows.first(where:{ $0.isKeyWindow })?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
                }
            }
            .environmentObject(updates)
            .task(id:"staff-session-\(phase)-\(hub.editorUser)-\(hub.locked)") {
                guard phase == .active,!hub.locked,!hub.editorUser.isEmpty,!hub.inbox.canEditRoster else{return}
                while !Task.isCancelled {
                    if await hub.inbox.sessionEnded(), !Task.isCancelled { hub.showLogin();return }
                    do { try await Task.sleep(nanoseconds:30_000_000_000) } catch { return }
                }
            }
            .task(id:"requests-\(phase)-\(hub.admin)-\(hub.locked)") {
                guard phase == .active, hub.admin, !hub.locked else{return}
                while !Task.isCancelled {
                    await hub.inbox.refresh()
                    do { try await Task.sleep(nanoseconds:30_000_000_000) } catch { return }
                }
            }
            .task(id:"\(hub.admin)-\(phase)-\(hub.locked)-\(autoCheck)-\(handoff)") {
                guard hub.admin, phase == .active, !hub.locked, autoCheck else { return }
                await updates.check()
                guard !Task.isCancelled, autoCheck, handoff, !hub.locked, !hub.busy, !hub.dirty,
                      phase == .active, let latest = updates.available,
                      UserDefaults.standard.string(forKey:"updates.sent") != latest else { return }
                await updates.install(latest)
            }
            .environmentObject(hub).environment(\.holidayDay,day).tint(holiday?.tint ?? accent)
            .onReceive(Timer.publish(every:15,on:.main,in:.common).autoconnect()) { _ in if phase == .active { day = Festival.today } }
            .preferredColorScheme(palette==1 ? .light : palette==2 ? .dark : nil)
            .alert("WorkHub", isPresented:Binding(get:{hub.message != nil},set:{if !$0 {hub.message=nil}})) {
                Button("Đóng",role:.cancel) {}
            } message:{Text(hub.message ?? "")}
            .onChange(of:hub.admin) { _,signedIn in if !signedIn { pending=nil } }
            .onOpenURL { url in if hub.admin && url.isFileURL { pending=url } }
            .onChange(of:phase) { _,p in
                if p == .active { day = Festival.today }
                if p == .background && UserDefaults.standard.bool(forKey:"lock") { hub.locked=true }
            }
            .task(id:"\(hub.admin)-\(phase)-\(hub.locked)-\(pending?.absoluteString ?? "")") {
                guard phase == .active, !hub.locked,hub.admin else { return }
                if let url=pending {
                    await hub.load(url)
                    pending=nil
                    return
                }
                #if targetEnvironment(simulator)
                if ProcessInfo.processInfo.environment["WH_DEMO"] == "1" && hub.sheet == nil {
                    await hub.load(nil)
                }
                #endif
                if hub.sheet == nil { await hub.restore() }
                else { await hub.syncBRF() }
                await hub.updateAlerts()
                while !Task.isCancelled {
                    let cycleStart = Date()
                    await hub.refresh()
                    if hub.tab < 2 { await hub.updateLive() }
                    let delay = min(30.0, max(1.0, 30.0 + cycleStart.timeIntervalSinceNow))
                    try? await Task.sleep(nanoseconds:UInt64(delay * 1_000_000_000))
                }
            }
        }
    }
}
struct ImportButton: View {
    @EnvironmentObject var hub: Hub
    @State private var choosing=false
    var compact=false
    var body: some View {
        Button { choosing=true } label:{
            if compact { Image(systemName:"square.and.arrow.down").frame(width:44,height:44).contentShape(Rectangle()).accessibilityLabel("Nhập CREWLIST") }
            else { Label("Mở CREWLIST",systemImage:"folder.fill").font(.headline).frame(maxWidth:.infinity).padding(.vertical,7) }
        }
        .disabled(hub.busy)
        .fileImporter(isPresented:$choosing,allowedContentTypes:formats) { result in
            if case let .success(url)=result { Task { await hub.load(url) } }
        }
    }
}
struct RouteTrack: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var active=false
    var body: some View {
        GeometryReader { geo in
            ZStack {
                Path { path in
                    path.move(to:CGPoint(x:4,y:29))
                    path.addQuadCurve(to:CGPoint(x:geo.size.width-4,y:29),control:CGPoint(x:geo.size.width/2,y:-12))
                }.stroke(.white.opacity(0.6),style:StrokeStyle(lineWidth:1.4,lineCap:.round,dash:[3,5]))
                HStack { Circle().frame(width:7,height:7);Spacer();Circle().frame(width:7,height:7) }.offset(y:10)
                Image(systemName:"airplane").foregroundStyle(amber).font(.title3.bold())
                    .offset(x:active || reduce ? 0 : -geo.size.width * 0.3,y:active || reduce ? -10 : 0)
            }.frame(height:38)
        }.frame(height:38).onAppear { withAnimation(reduce ? nil : .easeOut(duration:0.45)) {active=true} }
        .accessibilityHidden(true)
    }
}
struct FlightHero: View {
    @Environment(\.holidayDay) private var day
    var flight: Flight?
    var demo: Bool
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack {
                Label(demo ? "MINH HỌA" : "BRIEFING",systemImage:"airplane.departure")
                    .font(.caption.bold()).tracking(1.3).foregroundStyle(Festival.active(day)?.highlight ?? amber)
                Spacer()
                Text(Date().vn("dd/MM/yyyy")).font(.caption.monospacedDigit())
            }
            if let f=flight,let brief=f.brief {
                HStack {
                    Text(f.from).lineLimit(1).fixedSize()
                    RouteTrack()
                    Text(f.to).lineLimit(1).fixedSize()
                }.font(.system(size:32,weight:.bold,design:.rounded))
                HStack {
                    Text("9G"+f.number).fontWeight(.bold)
                    Text(f.reg).foregroundStyle(.white.opacity(0.76))
                    Spacer()
                    Text("STD " + f.start.vn("HH:mm")).monospacedDigit()
                }.font(.subheadline)
                Divider().overlay(.white.opacity(0.3))
                HStack(alignment:.bottom) {
                    VStack(alignment:.leading,spacing:4) {
                        Text("Briefing · giờ VN").font(.caption)
                        Text(brief.vn("HH:mm")).font(.title.bold())
                    }
                    Spacer()
                    if brief > Date() {
                        Text(timerInterval:Date.distantPast...brief,countsDown:true)
                            .font(.title2.bold().monospacedDigit()).multilineTextAlignment(.trailing).foregroundStyle(Festival.active(day)?.highlight ?? amber)
                    } else { Text("Đã đến giờ").font(.headline).foregroundStyle(Festival.active(day)?.highlight ?? amber) }
                }
            } else {
                Text("Sẵn sàng cho ca trực").font(.title.bold())
                Text("Mở lịch bay từ Tệp trên iPhone hoặc chọn OneDrive trong trình chọn tệp.").font(.subheadline).foregroundStyle(.white.opacity(0.85))
            }
        }.padding(20).foregroundStyle(.white).background(
            LinearGradient(colors:[Festival.active(day)?.base ?? navy, Festival.active(day) == nil ? Color(red:0.10,green:0.25,blue:0.41) : Color.black.opacity(0.84)],startPoint:.topLeading,endPoint:.bottomTrailing),
            in:RoundedRectangle(cornerRadius:Festival.active(day)?.radius ?? 25,style:.continuous))
    }
}
struct Dashboard: View {
    @Environment(\.holidayDay) private var day
    private var festival: Festival? { Festival.active(day) }
    @EnvironmentObject var hub: Hub
    @State private var query = ""
    private var visible: [Flight] {
        let all = hub.role == "ALL"
        let index = Dictionary(uniqueKeysWithValues: hub.flights.map { ($0.id,$0) })
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        return hub.flights.filter { first in
            guard all || first.brief != nil else { return false }
            let legs = (first.chain ?? [first.id]).compactMap { index[$0] }
            if hub.showWaiting && !legs.contains(where: { $0.waiting }) { return false }
            return term.isEmpty || legs.contains { leg in
                let fields = ["9G"+leg.number,"SPQ"+leg.number,leg.reg,leg.from,leg.to] + leg.crew
                return fields.joined(separator:" ").localizedCaseInsensitiveContains(term)
            }
        }.sorted { ($0.brief ?? $0.start) < ($1.brief ?? $1.start) }
    }
    private var controls: some View {
        VStack(spacing:10) {
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("Chuyến, tàu, sân bay, tổ bay",text:$query).autocorrectionDisabled()
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName:"xmark.circle.fill") }.accessibilityLabel("Xóa tìm kiếm")
                }
            }
            Divider()
            HStack {
                Picker("Vai trò",selection:$hub.role) {
                    Text("CP+ / FO").tag("CP")
                    Text("CM / CA").tag("CM")
                    Text("Mọi chặng").tag("ALL")
                }.labelsHidden().pickerStyle(.menu)
                if hub.role != "ALL" {
                    Menu {
                        ForEach(hub.sheet?.stations ?? [],id:\.self) { st in Button(st) { hub.station=st } }
                    } label: { Label(hub.station,systemImage:"mappin") }
                }
                Spacer()
                Button { hub.showWaiting.toggle() } label: {
                    Label("Chờ tàu",systemImage:hub.showWaiting ? "checkmark.circle.fill" : "circle")
                }
            }.font(.subheadline)
        }.panel()
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    VStack(alignment:.leading,spacing:26) {
                        HStack {
                            Image(systemName:"airplane.departure").font(.headline).foregroundStyle(festival?.highlight ?? amber).frame(width:36,height:36).background(navy.opacity(0.76),in:RoundedRectangle(cornerRadius:10))
                            Text("WorkHub").font(.title.bold())
                            Spacer()
                            Text(hub.station).font(.caption.bold()).padding(9).background(festival == nil ? accent.opacity(0.12) : navy.opacity(0.68),in:Capsule())
                            ImportButton(compact:true).tint(festival == nil ? accent : Color.white).background(festival == nil ? Color.clear : navy.opacity(0.68),in:Circle())
                        }
                        InteractiveSeason()
                    }.foregroundStyle(festival == nil ? Color.primary : Color.white)
                        .padding(.horizontal,16).padding(.top,14).padding(.bottom,festival == nil ? 0 : 48)
                        .background { if let event = festival { PaintedSky(event:event,motion:true).ignoresSafeArea(edges:.top) } }
                        .padding(.horizontal,-16).padding(.top,-16).padding(.bottom,festival == nil ? 0 : -42)
                    if hub.sheet != nil {
                        #if targetEnvironment(simulator)
                        if hub.demo {
                            Color.clear.frame(height:0).onAppear {
                                try? Data((festival?.key ?? "normal").utf8).write(to:FileManager.default.temporaryDirectory.appendingPathComponent("dashboard-ready"))
                            }
                        }
                        #endif
                        controls
                        if !hub.demo {
                            Toggle(isOn:$hub.tracking) {
                                Text("Tra cứu ADS-B").font(.subheadline.bold())
                                Text(hub.tracking ? (hub.network.isEmpty ? "Đang chờ dữ liệu" : hub.network) : "Đang tắt · Chỉ dùng lịch bay. Bật để tra số tàu hoặc số chuyến.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }.onChange(of:hub.tracking) { _,enabled in
                                if enabled { Task { await hub.updateLive() } }
                            }
                        }
                        let cards = visible
                        Text((hub.role == "ALL" ? "Mọi chặng" : "Chặng đầu · BRF") + " (" + String(cards.count) + ")").font(.headline)
                        if cards.isEmpty {
                            ContentUnavailableView("Không có chuyến phù hợp",systemImage:"airplane")
                        }
                        LazyVStack(spacing:12) {
                            ForEach(cards) { f in FlightCell(f:f) }
                        }
                    } else {
                        FlightHero(flight:nil,demo:false)
                        ImportButton().buttonStyle(.borderedProminent)
                        Button("Xem dữ liệu minh họa") { Task { await hub.load(nil) } }.frame(maxWidth:.infinity)
                        VStack(alignment:.leading,spacing:12) {
                            Label("Excel và CSV",systemImage:"doc.text").font(.headline)
                            Text("Trong Outlook, lưu tệp đính kèm vào Tệp rồi mở tại đây. WorkHub chọn giờ Local khi có hai bộ giờ và ngày Loc Bs tương ứng.")
                            Text("Tệp được xử lý trên iPhone.").foregroundStyle(.secondary)
                        }.font(.subheadline).panel()
                    }
                }.padding(16)
            }.modifier(SeasonalScreen()).toolbar(.hidden,for:.navigationBar)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of:hub.role) { _,_ in Task { await hub.refresh() } }
            .onChange(of:hub.station) { _,_ in Task { await hub.refresh() } }
            .refreshable { await hub.refresh(); await hub.updateLive() }
        }
    }
}
struct FlightCell: View {
    @Environment(\.dynamicTypeSize) private var textSize
    let f: Flight
    var body: some View {
        NavigationLink { FlightInfo(id:f.id) } label:{
            VStack(alignment:.leading,spacing:10) {
                HStack {
                    Text("9G"+f.number).font(.headline.bold())
                    Text(f.reg).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(f.start.vn("dd/MM · HH:mm")).font(.subheadline.bold().monospacedDigit())
                    Image(systemName:"chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary)
                }
                let statusLayout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading)) : AnyLayout(HStackLayout())
                statusLayout {
                    VStack(alignment:.leading,spacing:5) {
                        Text(f.from+" → "+f.to).font(.system(size:17,weight:.bold,design:.rounded))
                        Text(f.brief.map{"BRF "+$0.vn("HH:mm")} ?? "STD "+f.start.vn("HH:mm")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength:4)
                    VStack(alignment:.leading,spacing:3) {
                        Label(f.status,systemImage:f.estimate ? "circle" : "circle.fill")
                            .foregroundStyle(f.color).font(.caption.bold())
                        Text(f.detail).font(.caption2).foregroundStyle(.secondary)
                    }.lineLimit(textSize.isAccessibilitySize ? nil : 2).minimumScaleFactor(0.83).padding(.horizontal,9).padding(.vertical,5).frame(width:textSize.isAccessibilitySize ? nil : 158,alignment:.leading).frame(minHeight:49,alignment:.leading)
                        .background(f.color.opacity(0.10),in:RoundedRectangle(cornerRadius:12))
                }
            }.panel()
        }.buttonStyle(.plain)
    }
}
struct FlightInfo: View {
    @EnvironmentObject var hub: Hub
    let id: String
    var body: some View {
        if let f=hub.flights.first(where:{$0.id==id}) {
            List {
                SectionScene()
                Section("9G"+f.number+"  ·  "+f.reg) {
                    Text(f.from+"  →  "+f.to).font(.title.bold())
                    LabeledContent("STD",value:f.start.vn("dd/MM HH:mm"))
                    LabeledContent("STA",value:f.end.vn("dd/MM HH:mm"))
                    if let b=f.brief {
                        LabeledContent("Briefing",value:b.vn("dd/MM HH:mm"))
                        if !hub.demo && (hub.alerts.contains(id) || (!hub.automatic && b.timeIntervalSinceNow>600)) {
                            Button(hub.alerts.contains(id) ? "Hủy nhắc" : "Nhắc trước briefing 10 phút") { Task{await hub.remind(f)} }
                        }
                    }
                }.modifier(SeasonalRows())
                Section("Trạng thái") {
                    Text(f.status).foregroundStyle(f.color).bold()
                    Text(f.detail)
                    if let date=f.checked { Text("Tra ADS-B lúc "+date.vn("HH:mm:ss")).font(.caption) }
                    if let url=f.radar { Link("Xem "+f.target+" trên Flightradar24",destination:url) }
                    Text("Giờ Việt Nam. Chỉ hiện “Đã đáp” khi ADS-B ghi nhận đúng chuyến trên mặt đất gần sân bay đến.").font(.caption).foregroundStyle(.secondary)
                }.modifier(SeasonalRows())
                Section("Các chặng trước · "+f.reg) {
                    if f.route.isEmpty { Text("Không tìm thấy chặng nối").foregroundStyle(.secondary) }
                    ForEach(f.route,id:\.start){ leg in
                        HStack { Text(leg.number).bold(); Text(leg.from+" → "+leg.to); Spacer(); Text(leg.start.vn("dd/MM HH:mm")).font(.caption.monospacedDigit()) }
                    }
                }.modifier(SeasonalRows())
                let onward = (f.chain ?? []).dropFirst().compactMap { key in
                    hub.flights.first { $0.id == key }
                }
                if !onward.isEmpty {
                    Section("Các chặng tiếp theo") {
                        ForEach(onward) { leg in
                            NavigationLink { FlightInfo(id:leg.id) } label: {
                                VStack(alignment:.leading,spacing:5) {
                                    Text("9G" + leg.number + " · " + leg.from + " → " + leg.to).bold()
                                    Text(leg.reg + " · STD " + leg.start.vn("dd/MM HH:mm")).font(.subheadline)
                                    Text(leg.status).font(.caption.bold()).foregroundStyle(leg.color)
                                    if leg.crew == f.crew && !leg.crew.isEmpty {
                                        Text("Cùng tổ bay với " + f.number).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }.modifier(SeasonalRows())
                }
                Section("Tổ bay · " + f.number + " (" + String(f.crew.count) + ")") {
                    if f.crew.isEmpty { Text("Chưa có danh sách tổ bay").foregroundStyle(.secondary) }
                    ForEach(f.crew.indices,id:\.self) { i in Text(f.crew[i]).font(.subheadline) }
                }.modifier(SeasonalRows())
            }.modifier(SeasonalScreen()).navigationTitle("Chi tiết chuyến").navigationBarTitleDisplayMode(.inline)
        } else { ContentUnavailableView("Đã đổi bảng chuyến",systemImage:"arrow.clockwise") }
    }
}

struct Schedule: View {
    @State private var dutySheet:DutySheet?
    @Environment(\.verticalSizeClass) private var size
    @State private var login = false
    @State private var saving = false
    @State private var cancelEdits = false
    @State private var add = false
    private var wide:Bool { size == .compact && hub.roster?.month == period.month && hub.roster?.year == period.year }
    @Environment(\.holidayDay) private var day
    @State private var showPeriod = false
    @State private var readKey = ""
    @State private var showKey = false
    @FocusState private var editingKey:Bool
    @EnvironmentObject var hub: Hub
    @State private var period = DutyPeriod()
    @State private var picking = false
    @State private var importing = Date()
    @State private var leave = false
    @State private var offPeriod = DutyPeriod()
    @State private var query = ""
    @State private var selectedDepartment = ""
    @State private var job = ""
    @State private var searching = false
    private func table(_ roster:Roster) -> some View {
        DutyTable(roster:roster,wide:wide,query:$query,selection:$selectedDepartment,job:$job,searching:$searching,dutySheet:$dutySheet).id(period.date)
    }
    private var wideActions: some View {
        HStack(spacing:16) {
            Label(hub.dirty ? "Chưa lưu" : "Lịch trực",systemImage:hub.dirty ? "pencil" : "calendar")
                .font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Button("Hủy thay đổi",role:.destructive) { cancelEdits = true }
                .frame(minHeight:44)
            Button { saving = true } label: { Label("Lưu lịch",systemImage:"checkmark") }
                .buttonStyle(.borderedProminent).tint(.teal)
        }.padding(.horizontal,12).background(.regularMaterial)
        .disabled(!hub.dirty || !hub.editable)
    }
    private var portrait: some View {
            List {
                Section {
                    HStack {
                        Button { showPeriod.toggle() } label: {
                            Label(period.date.vn("MM/yyyy"),systemImage:"calendar")
                        }.disabled(hub.dirty || hub.busy).accessibilityLabel("Chọn kỳ trực")
                        Spacer()
                        Button("Lấy lịch") {
                            let date = period.date
                            var key = RosterAccess.cleanKey(readKey)
                            if hub.admin && (key.isEmpty || (hub.hasRosterKey && !showKey)) {
                                do { key = try hub.savedRosterKey() ?? "" }
                                catch { hub.message = error.localizedDescription; return }
                            }
                            if key.isEmpty {
                                showKey = true
                                editingKey = true
                                return
                            }
                            editingKey = false
                            Task {
                                let ok = await hub.fetchRoster(date, token:key)
                                showKey = !ok
                                if ok { showPeriod = false; if hub.hasRosterKey { readKey = "" } }
                            }
                        }.disabled(hub.busy || hub.dirty)
                        Spacer()
                        Button("OFF") { leave = true }.fontWeight(.semibold).accessibilityLabel("Đăng ký OFF")
                        Spacer()
                        Button { importing = period.date; picking = true } label: {
                            Image(systemName:"folder").frame(width:36,height:44)
                        }.disabled(hub.busy || hub.dirty).accessibilityLabel("Mở tệp lịch trực")
                    }.buttonStyle(.borderless).font(.subheadline)
                    if showPeriod && !hub.dirty {
                        PeriodPicker(value:$period, title:"Kỳ trực").disabled(hub.busy)
                    }
                    if hub.admin && hub.hasRosterKey && !showKey && !hub.dirty {
                        Label("Dùng mã GitHub đã lưu",systemImage:"lock.fill").font(.caption).foregroundStyle(.secondary)
                    } else if !hub.dirty && (showKey || showPeriod || hub.roster == nil) {
                        Label("Kho riêng · phannghia51196/workhub-data",systemImage:"lock.fill").font(.caption)
                        SecureField("Dán mã GitHub rồi bấm Lấy lịch",text:$readKey)
                            .focused($editingKey).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .submitLabel(.done)
                        Text("Cần quyền Contents đọc cho workhub-data. Mật khẩu admin không phải mã GitHub. Mã chỉ giữ trong phiên này.").font(.caption).foregroundStyle(.secondary)
                    }
                }.modifier(SeasonalRows())
                    if hub.admin, let loaded = hub.roster, loaded.month == period.month, loaded.year == period.year {
                        if hub.rosterSHA != nil {
                            HStack {
                                Button { add = true } label: { Label("Thêm",systemImage:"person.badge.plus") }
                                Spacer()
                                Button("Hủy sửa") { cancelEdits = true }.disabled(!hub.dirty)
                                Spacer()
                                Button("Lưu lịch") { saving = true }.bold().disabled(!hub.dirty)
                            }.font(.subheadline).buttonStyle(.borderless).disabled(hub.busy)
                        } else { Text("Tệp cục bộ chỉ để xem. Chọn Lấy lịch để sửa bản trên GitHub.").font(.caption) }
                    }
                if let r = hub.roster, r.month == period.month, r.year == period.year {
                    table(r)
                } else if hub.busy {
                    ProgressView("Đang tải lịch…")
                } else {
                    Text("Chọn Lấy lịch để xem lịch chung hoặc chạm vào thư mục để mở tệp trên máy.").foregroundStyle(.secondary)
                }
            }.listSectionSpacing(8).environment(\.defaultMinListRowHeight,40)
    }
    var body: some View {
        NavigationStack {
            Group {
                if wide, let roster = hub.roster {
                    VStack(spacing:0) {
                        table(roster)
                        if hub.admin && hub.rosterSHA != nil { wideActions }
                    }
                } else {
                    portrait
                }
            }
            .onChange(of:hub.admin) { _,_ in readKey = ""; showKey = false }
            .onChange(of:hub.hasRosterKey) { _,_ in readKey = ""; showKey = false }
            .onChange(of:period) { _,_ in query = ""; job = ""; searching = false }
            .modifier(SeasonalScreen()).navigationTitle("Lịch trực").navigationBarTitleDisplayMode(.inline)
            .toolbar(wide ? .hidden : .visible,for:.navigationBar,.tabBar)
            .toolbar {
                ToolbarItem(placement:.topBarTrailing) {
                    if !hub.admin {
                        Button { login = true } label: { Label("Đăng nhập",systemImage:"person.crop.circle") }
                    } else { InboxLink(inbox:hub.inbox) }
                }
                if let event = Festival.active(day) {
                    ToolbarItem(placement:.principal) {
                        HStack(spacing:8) {
                            PaintedSky(event:event).frame(width:48,height:30).clipShape(RoundedRectangle(cornerRadius:7))
                            Text("Lịch trực").font(.headline)
                            Text(event.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
            .onAppear {
                if hub.dirty, let loaded = hub.roster {
                    period.year = loaded.year
                    period.month = loaded.month
                }
            }
            .sheet(isPresented:$login) { AdminForm(changing:false) }
            .sheet(isPresented:$add) { PersonEditor(existing:nil) }
            .confirmationDialog("Hủy toàn bộ thay đổi chưa lưu?",isPresented:$cancelEdits,titleVisibility:.visible) {
                Button("Hủy thay đổi",role:.destructive) { hub.discard() }
            }
            .sheet(isPresented:$saving) { SaveRosterForm(period:period.date) }
            .sheet(isPresented:$leave) {
                NavigationStack {
                    List { if hub.admin { LeaveActions(period:$offPeriod) } else { ShiftPortal(admin:false) } }
                        .navigationTitle("Đăng ký OFF").navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("Đóng") { leave = false } }
                }
            }
            .fileImporter(isPresented:$picking,allowedContentTypes:formats) { result in
                do { let file = try result.get(); Task { await hub.load(file,rosterPeriod:importing) } }
                catch { hub.message = error.localizedDescription }
            }
        }
        .sheet(item:$dutySheet) { sheet in sheet.content() }
    }
}

private struct AppearanceOptions:View {
    @State private var showGallery=false
    @AppStorage("palette") private var palette=0
    var body:some View {
                Section("Giao diện") {
                    Picker("Chủ đề",selection:$palette) {
                        Text("Tự động").tag(0)
                        Text("Sáng").tag(1)
                        Text("Tối").tag(2)
                    }.pickerStyle(.segmented)
                    Button("Xem bộ sưu tập chủ đề") { showGallery=true }
                        .sheet(isPresented:$showGallery) { HolidayGallery() }
                }.modifier(SeasonalRows())
    }
}
private struct ScheduleSettings:View {
    @EnvironmentObject private var hub:Hub
    var body:some View {
        NavigationStack {
            Form {
                SectionScene()
                Section {
                    if hub.guest {
                        Button {hub.showLogin()} label:{Label("Đăng nhập",systemImage:"person.crop.circle")}
                    } else {
                        Label(hub.editorUser,systemImage:"person.crop.circle")
                        NavigationLink("Đổi mật khẩu"){StaffPasswordView()}
                        Button("Đăng xuất",role:.destructive){hub.showLogin()}
                    }
                }.modifier(SeasonalRows())
                AppearanceOptions()
            }.navigationTitle("Cài đặt").modifier(SeasonalScreen())
        }
    }
}
struct Preferences: View {
    @State private var password = false
    @EnvironmentObject var hub: Hub
    @AppStorage("lock") var lock = false
    @State private var confirm = false
    var body: some View {
        NavigationStack {
            Form {
                SectionScene()
                Section("Tài khoản lịch trực") {
                        Label(hub.adminName,systemImage:"person.crop.circle.badge.checkmark")
                        Button("Đổi mật khẩu admin") { password = true }
                        Button("Đăng xuất",role:.destructive) { hub.showLogin() }.disabled(hub.dirty || hub.busy)
                        if hub.dirty { Text("Lưu hoặc hủy thay đổi trước khi đăng xuất.").font(.caption) }
                }.modifier(SeasonalRows())
                if hub.admin {
                    Section("Quản trị") {
                        NavigationLink("Tài khoản con"){RequestPanel(inbox:hub.inbox,settings:true)}
                        NavigationLink("Thông báo yêu cầu"){RequestPanel(inbox:hub.inbox)}
                    }
                } else {ShiftPortal(admin:false)}
                if hub.admin { GitHubKeySettings() }
                Section("Thông báo BRF") {
                    Toggle("Tự động nhắc trước BRF",isOn:Binding(get:{ hub.automatic },set:{ value in
                        Task { await hub.configure(value) }
                    })).disabled(hub.configuring)
                    Picker("Nhắc trước",selection:$hub.lead) {
                        ForEach([5,10,15,20,30,60],id:\.self) { m in Text(String(m)+" phút").tag(m) }
                    }.onChange(of:hub.lead) { _,_ in Task { await hub.syncBRF() } }
                    if hub.automatic {
                        Text(hub.reminderBase + " · " + (hub.reminderMode == "CP" ? "CP / FO" : "CM / CA") + " · " + String(hub.autoCount) + " nhắc tự động")
                        if hub.station != hub.reminderBase || (hub.role != "ALL" && hub.role != hub.reminderMode) {
                            Button("Dùng bộ lọc Tổng quan") { Task { await hub.configure(true) } }
                        }
                    }
                    Text("Nhắc chặng đầu theo sân bay và nhóm đã chọn khi bật. Mọi chặng dùng CP / FO. Nhắc riêng đã đặt được giữ nguyên.").font(.caption).foregroundStyle(.secondary)
                    Link("Cài đặt thông báo iPhone",destination:URL(string:UIApplication.openNotificationSettingsURLString)!)
                }.modifier(SeasonalRows())
                AppearanceOptions()
                Section {
                    Toggle("Tra cứu ADS-B",isOn:$hub.tracking)
                    if !hub.network.isEmpty { Text(hub.network).font(.caption) }
                    Link("adsb.lol · ODbL",destination:URL(string:"https://www.adsb.lol/")!)
                } footer: {
                    Text("Khi mở Tổng quan, ứng dụng có thể gửi số đăng ký tàu hoặc số hiệu chuyến để tra cứu. Dữ liệu có thể chậm hoặc thiếu. Giờ đến dự kiến không xác nhận tàu đã đáp.")
                }.modifier(SeasonalRows())
                Section {
                    Toggle("Khóa khi rời ứng dụng",isOn:Binding(get:{lock},set:{ enabled in
                        if enabled { Task { await hub.unlock(enable:true) } } else { lock = false }
                    }))
                    Button("Xóa dữ liệu trên máy",role:.destructive) { confirm = true }.disabled(hub.busy)
                } footer: { Text("CREWLIST được lưu trên iPhone. Xóa dữ liệu sẽ xóa mã GitHub đã lưu và hủy các nhắc briefing trong WorkHub.") }.modifier(SeasonalRows())
                UpdateSettings()
            }.modifier(SeasonalScreen()).navigationTitle("Cài đặt")
            .sheet(isPresented:$password) { AdminForm(changing:true) }
            .confirmationDialog("Xóa dữ liệu WorkHub?",isPresented:$confirm,titleVisibility:.visible) {
                Button("Xóa dữ liệu",role:.destructive) { hub.clear() }
            }
        }
    }
}


private struct UpdateSettings: View {
    @EnvironmentObject private var updates: WorkHubUpdates
    @AppStorage("updates.auto") private var automatic = false
    @AppStorage("updates.sideStore") private var handoff = false
    var body: some View {
        Section {
            LabeledContent("WorkHub",value:updates.version + " (" + updates.build + ")")
            Toggle("Kiểm tra khi mở WorkHub",isOn:$automatic)
            if automatic {
                Toggle("Tự mở SideStore khi có bản mới",isOn:$handoff)
            }
            Button(updates.checking ? "Đang kiểm tra…" : "Kiểm tra cập nhật") {
                Task { await updates.check() }
            }.disabled(updates.checking)
            if let latest = updates.available {
                Button("Cài " + latest + " qua SideStore") { Task { await updates.install(latest) } }
                Link("Tải IPA cho iLoader",destination:updates.download(latest))
            }
            if !updates.status.isEmpty { Text(updates.status).font(.caption).foregroundStyle(.secondary) }
        } header: {
            Text("Phiên bản và cập nhật")
        } footer: {
            Text("Kiểm tra trang tải WorkHub. SideStore tải và ký IPA, có thể yêu cầu xác nhận. Dùng cùng tài khoản Apple và giữ ứng dụng cũ.")
        }.modifier(SeasonalRows())
    }
}

@MainActor private final class WorkHubUpdates: ObservableObject {
    let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "—"
    let build = Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "—"
    private let site = URL(string:"https://workhub-spa.pages.dev/")!
    @Published var checking = false
    @Published var status = ""
    @Published var available: String?
    func download(_ latest:String) -> URL {
        site.appendingPathComponent("WorkHub-iOS-" + latest + ".ipa")
    }
    func install(_ latest:String) async {
        guard latest == available, UIApplication.shared.applicationState == .active else { return }
        var link = URLComponents()
        link.scheme = "sidestore"
        link.host = "install"
        link.queryItems = [URLQueryItem(name:"url",value:download(latest).absoluteString)]
        guard let url = link.url else { return }
        UserDefaults.standard.set(latest,forKey:"updates.sent")
        let opened = await UIApplication.shared.open(url,options:[:])
        status = opened ? "Đã gửi yêu cầu sang SideStore. Kiểm tra kết quả cài đặt trong SideStore." : "Không mở được SideStore. Hãy cài SideStore hoặc dùng iLoader."
    }
    func check() async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        available = nil
        status = ""
        do {
            let request = URLRequest(url:site,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:12)
            let (data,response) = try await URLSession.ephemeralRoster.data(for:request)
            guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.host == site.host else { throw URLError(.badServerResponse) }
            let html = String(decoding:data,as:UTF8.self)
            let pattern = try NSRegularExpression(pattern:#"href=["'](?:\./|/)?WorkHub-iOS-([0-9]+\.[0-9]+\.[0-9]+)\.ipa["']"#)
            let matches = pattern.matches(in:html,range:NSRange(html.startIndex...,in:html))
            let versions = matches.compactMap { match -> String? in
                guard let range = Range(match.range(at:1),in:html) else { return nil }
                return String(html[range])
            }
            guard let latest = versions.max(by:{ $0.compare($1,options:.numeric) == .orderedAscending }) else {
                status = "Trang tải chưa có tệp IPA ghi rõ phiên bản."
                return
            }
            try Task.checkCancellation()
            if latest.compare(version,options:.numeric) == .orderedDescending { available = latest }
            else { status = "Chưa có bản IPA mới hơn trên trang tải." }
        } catch {
            if !Task.isCancelled { status = "Không kiểm tra được phiên bản. Hãy thử lại khi có mạng." }
        }
    }
}

private struct ShiftPortal: View {
    let admin: Bool
    @AppStorage("workhubPortal") private var address = ""
    @State private var editing = false
    private var endpoint: URL? {
        guard let url = URL(string:address.trimmingCharacters(in:.whitespacesAndNewlines)),
              url.scheme=="https", url.host?.contains(".")==true,
              url.user==nil, url.password==nil, url.port==nil, url.query==nil,
              url.fragment==nil, ["","/"].contains(url.path) else { return nil }
        return url
    }
    var body: some View {
        Section {
            if let url = endpoint {
                Link(destination:url) {
                    Label(admin ? "Yêu cầu và tài khoản con" : "Lịch trực · OFF · Đổi ca",systemImage:"calendar.badge.clock")
                }
                Button(editing ? "Xong" : "Đổi địa chỉ") { editing.toggle() }
            }
            if editing || endpoint == nil {
                TextField("https://…",text:$address)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
        } header: { Text("Cổng ca trực") }
          footer: { Text("Chỉ dùng địa chỉ do quản trị viên cung cấp. Đăng nhập trong trình duyệt bằng tài khoản ca trực, không nhập mã GitHub.") }
          .modifier(SeasonalRows())
    }
}

private struct InboxLink: View {
    @ObservedObject var inbox:DutyInbox
    var body:some View{
        NavigationLink {RequestPanel(inbox:inbox)} label:{
            HStack(spacing:4){
                Image(systemName:inbox.pending.isEmpty ? "bell":"bell.badge.fill")
                Text(inbox.pending.isEmpty ? "Admin":String(inbox.pending.count)).font(.caption.bold())
            }
        }.accessibilityLabel("Thông báo yêu cầu")
    }
}

private struct StaffPasswordView:View {
    @EnvironmentObject private var hub:Hub
    @State private var current=""
    @State private var fresh=""
    @State private var repeatPass=""
    @State private var waiting=false
    @State private var problem=""
    var body:some View {
        Form {
            SecureField("Mật khẩu hiện tại",text:$current).textContentType(.password)
            SecureField("Mật khẩu mới",text:$fresh).textContentType(.newPassword)
            SecureField("Nhập lại mật khẩu mới",text:$repeatPass).textContentType(.newPassword)
            Text("Dùng ít nhất 15 ký tự. Sau khi đổi, bạn cần đăng nhập lại trên mọi thiết bị.").font(.footnote)
            if !problem.isEmpty {Text(problem).foregroundStyle(.red)}
            Button("Đổi mật khẩu"){
                guard fresh==repeatPass else {problem="Mật khẩu nhập lại chưa khớp.";return}
                waiting=true
                Task {
                    defer { waiting=false }
                    do {
                        try await hub.inbox.changeStaffPassword(user:hub.editorUser,current:current,fresh:fresh)
                        hub.showLogin()
                    }catch{ problem=error.localizedDescription }
                }
            }
        }.disabled(waiting).navigationTitle("Đổi mật khẩu")
    }
}
