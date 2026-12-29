import SwiftUI
import UniformTypeIdentifiers

struct DutyPeriod: Equatable {
    var year: Int
    var month: Int

    static var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")!
        return cal
    }

    init(now: Date = Date()) {
        let cal = Self.calendar
        let d = cal.component(.day, from: now) >= 26 ? cal.date(byAdding: .day, value: 7, to: now)! : now
        year = cal.component(.year, from: d)
        month = cal.component(.month, from: d)
    }

    var date: Date {
        Self.calendar.date(from: DateComponents(year: year, month: month, day: 1, hour: 12))!
    }
    var range: String {
        let start = Self.calendar.date(byAdding: .month, value: -1, to: date)!
        return "26/" + start.vn("MM/yyyy") + " – 25/" + date.vn("MM/yyyy")
    }
}

struct PeriodPicker: View {
    @Binding var value: DutyPeriod
    let title: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline.bold())
                Spacer()
                Picker("Tháng", selection: $value.month) {
                    ForEach(1...12, id: \.self) { m in Text("Tháng " + String(m)).tag(m) }
                }
                Picker("Năm", selection: $value.year) {
                    ForEach(2000...2099, id: \.self) { y in Text(String(y)).tag(y) }
                }
            }.pickerStyle(.menu).labelsHidden().buttonStyle(.borderless)
            Text(value.range).font(.caption).foregroundStyle(.secondary)
        }
    }
}

enum DutyCode {
    static let hours = [
        "M":"07:30–19:30", "E":"19:30–07:30", "HC":"08:30–17:30", "C9":"09:00–21:00",
        "NC":"08:30–12:30", "HS":"07:30–19:30", "HT":"19:30–07:30", "SS":"07:30–19:30",
        "ST":"19:30–07:30", "PS":"07:30–19:30", "PT":"19:30–07:30", "PN":"22:00–06:00",
        "PS1":"08:00–18:00", "PT1":"18:00–04:00"
    ]
    static func color(_ code: String) -> Color {
        switch code {
        case "M","HS","SS","PS","PS1": return .teal
        case "E","HT","ST","PT","PT1","PN": return .indigo
        case "OFF","P","NL": return .orange
        case "": return .secondary
        default: return .blue
        }
    }
    static func detail(_ code: String) -> String {
        if let time = hours[code] {
            return code + " · " + time + (["E","HT","ST","PT","PT1","PN"].contains(code) ? " (+1 ngày)" : "")
        }
        return ["OFF":"Nghỉ OFF","P":"Nghỉ phép","NL":"Nghỉ lễ","SN":"SN / Đào tạo","":"Trống"][code] ?? code
    }
}

private extension Person {
    func code(_ index: Int) -> String { shifts.indices.contains(index) ? shifts[index] : "" }
}

private struct ShiftSummary: View {
    let roster: Roster
    let rows: [Person]
    let now: Date
    private struct Slot {
        let name, code: String
        let start, end: Date
    }
    private var slots: [Slot] {
        let cal = DutyPeriod.calendar
        let midnight = cal.startOfDay(for:now)
        let days = [-1,0,1].compactMap { cal.date(byAdding:.day,value:$0,to:midnight) }
        var result: [Slot] = []
        for day in days {
            guard let i = roster.dates.firstIndex(of:day.vn("yyyy-MM-dd")) else { continue }
            for p in rows {
                let code = p.code(i).uppercased()
                let custom = (roster.shiftDefs?[code]).map { $0.start+"–"+$0.end }
                guard let hours = DutyCode.hours[code] ?? custom else { continue }
                let times = hours.split(separator:"–").compactMap { part -> Int? in
                    let fields = part.split(separator:":").compactMap { Int($0) }
                    return fields.count == 2 ? fields[0]*60 + fields[1] : nil
                }
                guard times.count == 2 else { continue }
                let start = day.addingTimeInterval(Double(times[0]*60))
                let end = day.addingTimeInterval(Double((times[1] + (times[1] <= times[0] ? 1440 : 0))*60))
                if end > now && start <= now.addingTimeInterval(86400) {
                    result.append(Slot(name:p.name.isEmpty ? p.id : p.name,code:code,start:start,end:end))
                }
            }
        }
        return result.sorted { $0.start < $1.start }
    }
    private func timing(_ list:[Slot]) -> String {
        guard let item = list.first else { return "" }
        if item.start > now { return item.start.vn("dd/MM HH:mm") }
        return list.allSatisfy { $0.end == item.end } ? "đến " + item.end.vn("HH:mm") : "Nhiều ca"
    }
    private func line(_ title:String, _ list:[Slot], _ tint:Color, _ empty:String) -> some View {
        DisclosureGroup {
            ForEach(list.indices,id:\.self) { index in
                let item = list[index]
                HStack {
                    Text(item.name)
                    Spacer()
                    Text(item.code + " · " + item.start.vn("HH:mm") + "–" + item.end.vn("HH:mm"))
                        .monospacedDigit().foregroundStyle(.secondary)
                }.font(.caption)
            }
            if list.isEmpty { Text(empty).font(.caption).foregroundStyle(.secondary) }
        } label: {
            VStack(alignment:.leading,spacing:3) {
                HStack {
                    Circle().fill(tint).frame(width:7,height:7)
                    Text(title + " · " + String(list.count)).font(.subheadline.bold())
                    Spacer()
                    Text(timing(list)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Text(list.isEmpty ? empty : list.map { $0.name }.joined(separator:" · "))
                    .font(.caption).lineLimit(1).foregroundStyle(.secondary)
            }
        }
    }
    var body: some View {
        let all = slots
        let current = all.filter { $0.start <= now }.sorted { $0.end < $1.end }
        let next = all.first { $0.start > now }?.start
        let upcoming = all.filter { $0.start == (next ?? .distantFuture) }
        line("Đang trực",current,.teal,"Không có ca trong dữ liệu đã tải")
        line("Sắp vào ca",upcoming,.orange,"Không có giờ vào ca trong 24 giờ tới ở kỳ này")
    }
}

struct DutyTable: View {
    @EnvironmentObject private var hub:Hub
    @State private var cell:ShiftSelection?
    @State private var person:Person?
    let roster: Roster
    let wide:Bool
    @Binding var query:String
    @ScaledMetric(relativeTo:.caption) private var height: CGFloat = 38
    @AppStorage("schedule.department") private var selection = ""
    @Binding var job:String
    @Binding var searching:Bool
    private let labels = ["DM":"Duty Manager","HDQ":"DSP HDQ","ASST":"DSP ASST HDQ","SGN":"DSP SGN","PQC":"DSP PQC"]
    private var departments: [String] {
        Array(Set(roster.employees.map { $0.dept })).sorted()
    }
    private var department: String {
        if departments.contains(selection) { return selection }
        return departments.first { $0 == "PQC" || $0 == "DSP PQC" } ?? departments.first ?? ""
    }
    private var members: [Person] {
        let current = department
        return roster.employees.filter { $0.dept == current }
    }
    private var jobs: [String] {
        Array(Set(members.compactMap { $0.position }.filter { !$0.isEmpty })).sorted()
    }
    private var people: [Person] {
        let selected = jobs.contains(job) ? job : ""
        return members.filter { p in
            let match = selected.isEmpty || p.position == selected
            let text = [p.name,p.id,p.position ?? ""].joined(separator:" ")
            return match && (query.isEmpty || text.localizedStandardContains(query))
        }
    }
    private func column(_ i: Int, _ rows: [Person], _ today: String, rowHeight:CGFloat) -> some View {
        let date = roster.dates[i]
        let active = date == today
        let label = String(date.suffix(2)) + "/" + String(date.dropFirst(5).prefix(2))
        return VStack(spacing:2) {
            Text(label).bold().frame(width:54,height:height)
                .background(active ? Color.teal : Color.secondary.opacity(0.12))
                .foregroundStyle(active ? Color.white : Color.primary)
            ForEach(rows,id:\.key) { p in
                let code = p.code(i)
                let value = Text(code.isEmpty ? "–" : code)
                    .fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.6)
                    .frame(width:54,height:rowHeight)
                    .background(DutyCode.color(code).opacity(code.isEmpty ? 0.04 : 0.18))
                    .opacity(hub.editorUser.isEmpty || p.canEdit == true ? 1 : 0.55)
                    .accessibilityLabel(Text(p.name + ", " + date + ", " + DutyCode.detail(code)))
                if hub.editable || (!hub.editorUser.isEmpty && p.canEdit == true) {
                    Button { cell = ShiftSelection(person:p,index:i,date:date) } label: { value.contentShape(Rectangle()) }.buttonStyle(.plain)
                } else { value }
            }
        }.overlay(Rectangle().stroke(active ? Color.teal : Color.clear)).id(i)
    }
    private func grid(_ rows:[Person], _ today:String, rowHeight:CGFloat) -> some View {
        HStack(alignment:.top,spacing:4) {
            VStack(alignment:.leading,spacing:2) {
                Text("Nhân viên").bold().frame(height:height)
                ForEach(rows,id:\.key) { p in
                    let label = Text(p.name.isEmpty ? p.id : p.name)
                        .fontWeight(.medium).lineLimit(3).minimumScaleFactor(0.7)
                        .frame(width:104,height:rowHeight,alignment:.leading)
                        .background(Color.secondary.opacity(0.065))
                    if hub.editable {
                        Button { person = p } label: { label.contentShape(Rectangle()) }.buttonStyle(.plain)
                    } else { label }
                }
            }.frame(width:104,alignment:.leading)
            ScrollView(.horizontal) {
                LazyHStack(alignment:.top,spacing:2) {
                    ForEach(roster.dates.indices,id:\.self) { i in
                        column(i,rows,today,rowHeight:rowHeight)
                    }
                }
            }
        }.font(.caption).monospacedDigit()
            .frame(height:height + CGFloat(rows.count) * (rowHeight + 2))
    }
    private func landscape(_ rows:[Person], _ today:String) -> some View {
        GeometryReader { geo in
            let count = CGFloat(max(1,rows.count))
            let available = geo.size.height - height - 2 * count
            let rowHeight = max(max(44, height), available / count)
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    grid(rows,today,rowHeight:rowHeight)
                }.scrollBounceBehavior(.basedOnSize,axes:.vertical)
                .onAppear {
                    if let idx = roster.dates.firstIndex(of:today) { proxy.scrollTo(idx,anchor:.leading) }
                }
            }
        }
    }
    var body: some View {
        let rows = people
        let today = Date().vn("yyyy-MM-dd")
        Group {
            if wide {
                if rows.isEmpty || roster.dates.isEmpty {
                    Text("Không có dữ liệu phù hợp")
                } else {
                    landscape(rows,today)
                }
            } else {
            Section {
            HStack {
                Picker("Phòng ban / vị trí",selection:Binding(get:{ department },set:{ value in
                selection=value
                job=""
                query=""
            })) {
                ForEach(departments,id:\.self) { d in
                    Text(labels[d] ?? d).tag(d)
                }
                }.pickerStyle(.menu).labelsHidden()
                Spacer()
                Button {
                    searching.toggle()
                    if !searching { query = "" }
                } label: { Image(systemName:searching ? "xmark.circle" : "magnifyingglass").frame(width:44,height:44) }
                    .buttonStyle(.borderless).accessibilityLabel(searching ? "Đóng tìm kiếm" : "Tìm nhân viên")
            }
            if !jobs.isEmpty {
                Picker("Chức vụ",selection:$job) {
                    Text("Tất cả").tag("")
                    ForEach(jobs,id:\.self) { title in Text(title).tag(title) }
                }.pickerStyle(.menu)
            }
            if searching {
                TextField("Tìm tên hoặc mã trong nhóm", text:$query).autocorrectionDisabled()
            }
            if !rows.isEmpty {
                TimelineView(.everyMinute) { tick in
                    VStack(alignment:.leading,spacing:8) {
                        ShiftSummary(roster:roster,rows:rows,now:tick.date)
                    }
                }
            }
            if rows.isEmpty || roster.dates.isEmpty {
                Text("Không có dữ liệu phù hợp").foregroundStyle(.secondary)
            } else {
                ScrollViewReader { proxy in
                    VStack(alignment:.leading,spacing:8) {
                        HStack {
                            let count = rows.filter { $0.canEdit == true }.count
                            let detail = hub.editorUser.isEmpty ? (hub.editable ? "Chỉnh sửa" : "Chỉ xem") : "Sửa "+String(count)
                            Label(String(rows.count)+" người · "+detail,systemImage:hub.editable || count>0 ? "pencil" : "lock")
                            Spacer()
                            if let idx = roster.dates.firstIndex(of:today) {
                                Button("Hôm nay") { proxy.scrollTo(idx,anchor:.leading) }.buttonStyle(.borderless)
                            }
                        }
                        grid(rows,today,rowHeight:height)
                        Text(!hub.editorUser.isEmpty ? "Chạm ô để sửa. Các ô mờ chỉ được xem." : hub.editable ? "Chạm tên để sửa nhân viên, chạm ô để đổi ca. Bấm Lưu lịch để gửi lên GitHub." : "Giờ Việt Nam · Chỉ tính ca có giờ trong kỳ đã tải.")
                            .font(.caption).foregroundStyle(.secondary)
                    }.onAppear {
                        if let idx = roster.dates.firstIndex(of:today) { proxy.scrollTo(idx,anchor:.leading) }
                    }
                }
            }
        }.modifier(SeasonalRows())
        .listRowInsets(EdgeInsets(top:6,leading:12,bottom:6,trailing:12))
            }
        }
        .sheet(item:$cell) { selection in
            if hub.editorUser.isEmpty { ShiftEditor(cell:selection) }
            else { ScopedCell(cell:selection,roster:roster) }
        }
        .sheet(item:$person) { PersonEditor(existing:$0) }
    }
}

struct EditorLogin:View {
    @EnvironmentObject private var hub:Hub
    @ObservedObject var inbox:DutyInbox
    @State private var user=""
    @State private var pass=""
    var body:some View {
        Form {
            TextField("Tên đăng nhập",text:$user).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Mật khẩu",text:$pass).textContentType(.password)
            if !inbox.error.isEmpty {Text(inbox.error).foregroundStyle(.red)}
            Button("Đăng nhập") {
                let name=user.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
                guard !name.isEmpty,name != "admin",!inbox.working else{return}
                inbox.working=true
                Task { @MainActor in
                    defer {inbox.working=false;pass=""}
                    await inbox.connect(pass,user:name)
                    guard inbox.ready,!hub.admin,!hub.locked else{return}
                    hub.scopedRoster=nil
                    hub.editorUser=name
                    hub.tab=2
                }
            }.disabled(pass.isEmpty || user.isEmpty || inbox.working)
        }.navigationTitle("Tài khoản sửa lịch").navigationBarBackButtonHidden(inbox.working)
    }
}

struct EditorChange:Decodable {
    let staff,day,oldShift,shift,name,dept:String
    let add:Bool
    var person:String {dept+" · "+name}
}
private struct EditorWorkbook:FileDocument {
    static let type=UTType(filenameExtension:"xlsx") ?? .spreadsheet
    static var readableContentTypes:[UTType]{[type]}
    let data:Data
    init(data:Data){self.data=data}
    init(configuration:ReadConfiguration)throws{data=configuration.file.regularFileContents ?? Data()}
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{FileWrapper(regularFileWithContents:data)}
}
private struct EditorTools:View {
    @EnvironmentObject private var hub:Hub
    let month:String
    @Binding var retry:Int
    @State private var importing=false
    @State private var exporting=false
    @State private var file:EditorWorkbook?
    @State private var changes:[EditorChange]=[]
    @State private var confirm=false
    @State private var activate=false
    @State private var working=false
    private func source() throws -> String {
        guard let r=hub.scopedRoster,month==String(format:"%04d-%02d",r.year,r.month) else{throw Issue("Tải lịch trước.")}
        struct Input:Encodable {let employees:[Person];let dates,codes,addDepts:[String]}
        let codes=["M","E","HC","C9","NC","HS","HT","SS","ST","PS","PT","PN","PS1","PT1","P","NL","SN","OFF"]+(r.shiftDefs ?? [:]).keys.sorted()
        let data=try JSONEncoder().encode(Input(employees:r.employees,dates:r.dates,codes:codes,addDepts:r.addDepts ?? []))
        return String(decoding:data,as:UTF8.self)
    }
    private func run(_ work:@escaping @MainActor () async throws -> Void){
        guard !working else{return}
        working=true
        Task { @MainActor in
            defer{working=false}
            do{try await work()}catch{hub.message=error.localizedDescription}
        }
    }
    private func makeTemplate(){
        run {
            let json=try source()
            let bytes=try await hub.engine.call("scopedExcel",[json,""],as:String.self)
            guard let data=Data(base64Encoded:bytes) else{throw Issue("Không tạo được lịch mẫu.")}
            file=EditorWorkbook(data:data)
            exporting=true
        }
    }
    private func readFile(_ url:URL){
        run {
            let json=try source()
            let data=try await hub.engine.open(url)
            changes=try await hub.engine.call("scopedExcel",[json,data.base64EncodedString()],as:[EditorChange].self)
            activate=try RosterKeychain.read(editor:hub.editorUser)==nil
            confirm=true
        }
    }
    private var joining:[String] {Set(changes.filter{$0.add}.map{$0.person}).sorted()}
    private var summary:String {
        let n=Set(changes.map{$0.person}).count
        let cleared=changes.filter{$0.shift.isEmpty}.count
        let prompt=activate ? " Tạo và lưu token WorkHub cho tài khoản này trong Keychain trên iPhone?":""
        let note=joining.isEmpty ? "" : "\nThêm nhân viên chưa có mã\n"+joining.joined(separator:"\n")
        let count=String(changes.count)+" ô · "+String(n)+" nhân viên"
        return count+" · Xóa "+String(cleared)+" ca."+note+prompt
    }
    var body:some View {
        Section {
            HStack {
                Button("Tải lịch"){retry += 1}
                Spacer()
                Button("Lịch mẫu"){makeTemplate()}.disabled(hub.scopedRoster==nil)
                Spacer()
                Button("Nạp lịch"){importing=true}.disabled(hub.scopedRoster==nil)
            }.buttonStyle(.borderless).frame(minHeight:44).disabled(working)
            if working {ProgressView()}
        } footer: {
            Text("Đối chiếu theo bộ phận và họ tên. Có thể để trống mã nhân viên. Ô trống giữ nguyên. Nhập dấu - để xóa ca.")
        }
        .fileExporter(isPresented:$exporting,document:file,contentType:EditorWorkbook.type,defaultFilename:"Lich-mau-"+month){ result in
            if case let .failure(err)=result {hub.message=err.localizedDescription}
        }
        .fileImporter(isPresented:$importing,allowedContentTypes:[EditorWorkbook.type]){result in
            switch result {
            case .success(let url):readFile(url)
            case .failure(let err):hub.message=err.localizedDescription
            }
        }
        .alert("Lưu trực tiếp · "+month,isPresented:$confirm){
            Button("Hủy",role:.cancel){}
            Button(!joining.isEmpty ? "Xác nhận thêm và lưu" : activate ? "Lưu token và lịch":"Lưu lịch"){
                run {
                    try await hub.inbox.upload(changes,month:month,user:hub.editorUser,activate:activate)
                    retry += 1
                    hub.message="Đã lưu "+String(changes.count)+" ô vào lịch chung."
                }
            }
        }message:{Text(summary)}
    }
}
struct ScopedSchedule:View {
    @EnvironmentObject private var hub:Hub
    @Environment(\.verticalSizeClass) private var size
    @State private var period=DutyPeriod()
    @State private var query=""
    @State private var job=""
    @State private var searching=false
    @State private var retry=0
    @State private var problem=""
    private var month:String { period.date.vn("yyyy-MM") }
    private func table(_ r:Roster,_ wide:Bool)->some View {
        DutyTable(roster:r,wide:wide,query:$query,job:$job,searching:$searching).id(month)
    }
    var body:some View {
        Group {
            if size == .compact,let r=hub.scopedRoster {
                table(r,true).toolbar(.hidden,for:.tabBar)
            } else {
                List {
                    PeriodPicker(value:$period,title:hub.editorUser)
                    EditorTools(month:month,retry:$retry).id(month)
                    if let r=hub.scopedRoster {
                        table(r,false)
                    } else if !problem.isEmpty {
                        Text(problem).foregroundStyle(.secondary)
                    } else {ProgressView("Đang tải lịch…")}
                }
            }
        }.task(id:month+String(retry)){
            problem="";hub.scopedRoster=nil
            do {
                let roster=try await hub.inbox.schedule(month)
                if !Task.isCancelled { hub.scopedRoster=roster }
            }catch{ if !Task.isCancelled {problem=error.localizedDescription} }
        }
    }
}

private struct ScopedCell:View {
    @EnvironmentObject private var hub:Hub
    @Environment(\.dismiss) private var dismiss
    let cell:ShiftSelection
    let roster:Roster
    @State private var code=""
    @State private var problem=""
    @State private var saving=false
    private var choices:[String] {
        ["M","E","HC","C9","NC","HS","HT","SS","ST","PS","PT","PN","PS1","PT1","OFF","P","NL","SN"] + (roster.shiftDefs ?? [:]).keys.sorted()
    }
    var body:some View {
        NavigationStack {
            Form {
                Section(cell.person.name+" · "+cell.date) {
                    Picker("Ca mới",selection:$code) {
                        Text("Trống").tag("")
                        ForEach(choices,id:\.self){ v in Text(v+" · "+(roster.shiftDefs?[v]?.label ?? DutyCode.detail(v))).tag(v) }
                    }
                    if !problem.isEmpty {Text(problem).foregroundStyle(.red)}
                    Button("Lưu thay đổi") {
                        saving=true
                        Task { @MainActor in
                            defer {saving=false}
                            do {
                                let month=String(format:"%04d-%02d",roster.year,roster.month)
                                try await hub.inbox.change(cell,month,code)
                                if hub.scopedRoster?.dates == roster.dates, let i=hub.scopedRoster?.employees.firstIndex(where:{$0.key==cell.person.key && $0.id==cell.person.id}) {
                                    hub.scopedRoster?.employees[i].shifts[cell.index]=code
                                }
                                dismiss()
                            } catch {problem=error.localizedDescription}
                        }
                    }.disabled(code==cell.person.shifts[cell.index] || cell.person.canEdit != true)
                }
            }.disabled(saving).interactiveDismissDisabled(saving)
            .navigationTitle("Chỉnh ca").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("Hủy"){dismiss()}.disabled(saving)}}
            .onAppear{code=cell.person.shifts[cell.index]}
        }
    }
}
