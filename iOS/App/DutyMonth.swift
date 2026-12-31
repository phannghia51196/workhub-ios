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

private struct DutyGroup<Element>: Identifiable {
    let id: String
    let items: [Element]
}
private func dutyGroups<Element>(_ input:[Element],by field:(Element)->String) -> [DutyGroup<Element>] {
    var seen = Set<String>()
    let groups = Dictionary(grouping:input,by:field)
    return input.map(field).filter { seen.insert($0).inserted }.map { DutyGroup(id:$0,items:groups[$0] ?? []) }
}
private func dutyDepartment(_ name:String) -> String {
    let names = ["DM":"Duty Manager","HDQ":"DSP HDQ","ASST":"DSP ASST HDQ","SGN":"DSP SGN","PQC":"DSP PQC"]
    return names[name] ?? (name.isEmpty ? "Chưa có bộ phận" : name)
}

private struct ShiftSummary: View {
    let roster: Roster
    let rows: [Person]
    let now: Date
    let adjacent:Roster?
    let adjacentRows:[Person]
    let note:String
    let side:Int
    private struct Slot {
        let name, code, dept, position: String
        let start, end: Date
    }
    private var slots: [Slot] {
        let cal = DutyPeriod.calendar
        let midnight = cal.startOfDay(for:now)
        let days = [-1,0,1].compactMap { cal.date(byAdding:.day,value:$0,to:midnight) }
        var result: [Slot] = []
        for day in days {
            let key=day.vn("yyyy-MM-dd")
            let local=roster.dates.contains(key)
            let source:Roster? = local ? roster : adjacent
            guard let source,let i=source.dates.firstIndex(of:key) else{continue}
            let people=local ? rows : adjacentRows
            for p in people {
                let code = p.code(i).uppercased()
                let custom = (source.shiftDefs?[code]).map { $0.start+"–"+$0.end }
                guard let hours = custom ?? DutyCode.hours[code] else { continue }
                let times = hours.split(separator:"–").compactMap { part -> Int? in
                    let fields = part.split(separator:":").compactMap { Int($0) }
                    return fields.count == 2 ? fields[0]*60 + fields[1] : nil
                }
                guard times.count == 2 else { continue }
                let start = day.addingTimeInterval(Double(times[0]*60))
                let end = day.addingTimeInterval(Double((times[1] + (times[1] <= times[0] ? 1440 : 0))*60))
                if end > now && start <= now.addingTimeInterval(86400) {
                    result.append(Slot(name:p.name.isEmpty ? p.id : p.name,code:code,dept:p.dept,position:p.position ?? "",start:start,end:end))
                }
            }
        }
        return result.sorted { $0.start < $1.start }
    }
    private enum Panel: String, Identifiable {
        case active = "Đang trực", next = "Sắp vào ca"
        var id: String { rawValue }
    }
    @State private var panel:Panel?
    private func tile(_ mode:Panel,_ items:[Slot],_ tint:Color) -> some View {
        let count = Set(items.map(\.dept)).count
        let incomplete = !note.isEmpty && (mode == .active ? side <= 0 : side >= 0)
        let hint = items.first.map { item in
            (mode == .active ? "Đến " : "Từ ") + time(mode == .active ? item.end : item.start)
        } ?? (mode == .active ? "Hiện không có ai trực" : "Không có ca mới trong 24 giờ tới")
        return Button { panel = mode } label: {
            VStack(alignment:.leading,spacing:5) {
                HStack(spacing:5) {
                    Circle().fill(tint).frame(width:7,height:7)
                    Text(mode.rawValue).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.76)
                    Spacer(minLength:2)
                    Text(incomplete && items.isEmpty ? "–" : String(items.count)).font(.headline.monospacedDigit()).foregroundStyle(tint)
                }
                Text(count > 0 ? "\(count) bộ phận" : "Trong kỳ đã tải").font(.caption).foregroundStyle(.secondary)
                HStack(spacing:2) {
                    Text(incomplete ? note : hint).font(.caption.monospacedDigit()).lineLimit(2).minimumScaleFactor(0.8)
                    Spacer(minLength:0)
                    if count > 0 { Image(systemName:"chevron.right").font(.caption2).foregroundStyle(tint) }
                }
            }.padding(10).frame(maxWidth:.infinity,alignment:.leading)
             .background(tint.opacity(0.09),in:RoundedRectangle(cornerRadius:13))
        }.buttonStyle(.plain).disabled(items.isEmpty)
    }
    private func time(_ t:Date) -> String {
        t.vn(DutyPeriod.calendar.isDate(t,inSameDayAs:now) ? "HH:mm" : "dd/MM HH:mm")
    }
    private func detail(_ mode:Panel,_ items:[Slot]) -> some View {
        NavigationStack {
            List {
                ForEach(dutyGroups(items,by:{ $0.dept })) { unit in
                    Section {
                        ForEach(dutyGroups(unit.items,by:{ $0.position })) { job in
                            VStack(alignment:.leading,spacing:9) {
                                Text(job.id.isEmpty ? "Chưa phân vị trí" : job.id)
                                    .font(.caption.bold()).foregroundStyle(.secondary)
                                ForEach(job.items.indices,id:\.self) { idx in
                                    let slot = job.items[idx]
                                    HStack {
                                        VStack(alignment:.leading,spacing:4) {
                                            Text(slot.name).font(.subheadline.weight(.medium))
                                            Text(time(slot.start)+" – "+time(slot.end))
                                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text(slot.code).font(.caption.bold()).padding(7)
                                            .background(DutyCode.color(slot.code).opacity(0.16),in:RoundedRectangle(cornerRadius:8))
                                    }
                                }
                            }
                        }
                    } header: {
                        HStack {
                            Text(dutyDepartment(unit.id)).bold()
                            Spacer()
                            Text("\(unit.items.count) ca")
                        }.textCase(nil).foregroundStyle(.primary)
                    }
                }
            }
            .navigationTitle(mode.rawValue+" · "+String(items.count))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Đóng"){panel=nil} } }
        }
    }
    var body: some View {
        let all = slots
        let current = all.filter { $0.start <= now }.sorted { $0.end < $1.end }
        let upcoming = all.filter { $0.start > now }
        HStack(alignment:.top,spacing:8) {
            tile(.active,current,.teal)
            tile(.next,upcoming,.orange)
        }.sheet(item:$panel) { mode in detail(mode,mode == .active ? current : upcoming) }
    }
}

// Present from the schedule screen, never from a List row or a conditional Group.
// The identifier and the selected data stay fixed for the entire presentation.
struct DutySheet: Identifiable {
    enum Destination {
        case edit(ShiftSelection)
        case request(ShiftSelection, Roster)
        case scoped(ShiftSelection, Roster)
        case employee(Person)
        case scopedEmployee(Person, Roster)
    }
    let id = UUID()
    let destination: Destination

    @MainActor @ViewBuilder
    func content() -> some View {
        switch destination {
        case .edit(let cell): ShiftEditor(cell:cell)
        case .request(let cell,let roster): StaffRequestCell(cell:cell,roster:roster)
        case .scoped(let cell,let roster): ScopedCell(cell:cell,roster:roster)
        case .employee(let person): PersonEditor(existing:person)
        case .scopedEmployee(let person,let roster): ScopedPerson(person:person,roster:roster)
        }
    }
}

struct DutyTable: View {
    @EnvironmentObject private var hub:Hub
    // Summary-only data. Never append other months to the editable table.
    @Environment(\.scenePhase) private var phase
    @State private var referenceDay = Date()
    @State private var neighbor:Roster?
    @State private var unavailable = false
    private var windowDays:[Date] {
        let cal=DutyPeriod.calendar
        let start=cal.startOfDay(for:referenceDay)
        return [-1,0,1].compactMap{cal.date(byAdding:.day,value:$0,to:start)}
    }
    private var inWindow:Bool {
        windowDays.contains { roster.dates.contains($0.vn("yyyy-MM-dd")) }
    }
    private var missingDay:Date? {
        guard inWindow else{return nil}
        return windowDays.first { !roster.dates.contains($0.vn("yyyy-MM-dd")) }
    }
    private var adjacentKey:String {
        guard let day=missingDay else{return ""}
        return DutyPeriod(now:day).date.vn("yyyy-MM")
    }
    private var extra:Roster? {
        guard let day=missingDay,let data=neighbor,data.dates.contains(day.vn("yyyy-MM-dd")) else{return nil}
        return data
    }
    private var summaryNote:String {
        if !inWindow {return "Chọn kỳ hiện tại để xem ca trực"}
        guard let day=missingDay,extra==nil else{return ""}
        return unavailable ? "Thiếu lịch "+DutyPeriod(now:day).date.vn("MM/yyyy")+" · Thử tải lại" : "Đang tải lịch liền kề…"
    }
    private var warningSide:Int {
        guard let day=missingDay,roster.dates.contains(referenceDay.vn("yyyy-MM-dd")) else{return 0}
        return day < DutyPeriod.calendar.startOfDay(for:referenceDay) ? -1 : 1
    }
    @MainActor private func loadNeighbor() async {
        let key=adjacentKey
        neighbor=nil
        unavailable=false
        guard !key.isEmpty,let day=missingDay else{return}
        do {
            let data=try await hub.inbox.schedule(key,guest:hub.guest || (hub.admin && !hub.inbox.ready))
            guard !Task.isCancelled,adjacentKey==key else{return}
            guard data.dates.contains(day.vn("yyyy-MM-dd")) else{throw Issue("Sai kỳ lịch")}
            neighbor=data
        } catch {
            if !Task.isCancelled && adjacentKey==key {unavailable=true}
        }
    }
    let roster: Roster
    let wide:Bool
    @Binding var query:String
    @ScaledMetric(relativeTo:.caption) private var height: CGFloat = 38
    @Binding var selection:String
    @Binding var job:String
    @Binding var searching:Bool
    @Binding var dutySheet:DutySheet?
    private let labels = ["DM":"Duty Manager","HDQ":"DSP HDQ","ASST":"DSP ASST HDQ","SGN":"DSP SGN","PQC":"DSP PQC"]
    private var departments: [String] {
        Array(Set(roster.employees.map { $0.dept })).sorted()
    }
    private var department: String {
        if departments.contains(selection) { return selection }
        return ""
    }
    private var members: [Person] {
        let current = department
        return roster.employees.filter { current.isEmpty || $0.dept == current }
    }
    private var jobs: [String] {
        Array(Set(members.compactMap { $0.position }.filter { !$0.isEmpty })).sorted()
    }
    private var people: [Person] { matching(members) }
    private func matching(_ source:[Person])->[Person] {
        let selected = jobs.contains(job) ? job : ""
        let unit=department
        return source.filter { p in
            if !unit.isEmpty && p.dept != unit {return false}
            let match = selected.isEmpty || p.position == selected
            let text = [p.name,p.id,p.position ?? ""].joined(separator:" ")
            return match && (query.isEmpty || text.localizedStandardContains(query))
        }
    }
    private func canRequest(_ person:Person)->Bool {
        !hub.guest && !hub.admin && !hub.editorUser.isEmpty && !hub.inbox.canEditRoster && person.mine==true && roster.employees.filter{$0.mine==true}.count==1
    }
    private func openShift(_ person:Person, index:Int, date:String) {
        guard dutySheet == nil, person.shifts.indices.contains(index) else { return }
        let cell = ShiftSelection(person:person,index:index,date:date)
        if hub.editable {
            dutySheet = DutySheet(destination:.edit(cell))
        } else if canRequest(person) {
            dutySheet = DutySheet(destination:.request(cell,roster))
        } else if !hub.guest && hub.inbox.canEditRoster && !hub.editorUser.isEmpty && person.canEdit == true {
            dutySheet = DutySheet(destination:.scoped(cell,roster))
        }
    }
    private func openEmployee(_ person:Person) {
        guard dutySheet == nil else { return }
        if hub.editable {
            dutySheet = DutySheet(destination:.employee(person))
        } else if !hub.guest && hub.inbox.canEditRoster && person.canEdit == true {
            dutySheet = DutySheet(destination:.scopedEmployee(person,roster))
        }
    }
    private func column(_ i: Int, _ units: [DutyGroup<Person>], _ today: String, rowHeight:CGFloat) -> some View {
        let date = roster.dates[i]
        let active = date == today
        let label = String(date.suffix(2)) + "/" + String(date.dropFirst(5).prefix(2))
        return VStack(spacing:2) {
            Text(label).bold().frame(width:54,height:height)
                .background(active ? Color.teal : Color.secondary.opacity(0.12))
                .foregroundStyle(active ? Color.white : Color.primary)
            ForEach(units) { unit in
                Color.blue.opacity(0.12).frame(width:54,height:band).accessibilityHidden(true)
                ForEach(unit.items,id:\.key) { p in
                let code = p.code(i)
                let value = Text(code.isEmpty ? "–" : code)
                    .fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.6)
                    .frame(width:54,height:rowHeight)
                    .background(DutyCode.color(code).opacity(code.isEmpty ? 0.04 : 0.18))
                    .opacity(!hub.inbox.canEditRoster || p.canEdit == true ? 1 : 0.55)
                    .accessibilityLabel(Text(p.name + ", " + date + ", " + DutyCode.detail(code)))
                if hub.editable || canRequest(p) || (!hub.guest && hub.inbox.canEditRoster && !hub.editorUser.isEmpty && p.canEdit == true) {
                    Button { openShift(p,index:i,date:date) } label: { value.contentShape(Rectangle()) }.buttonStyle(.plain)
                } else { value }
                }
            }
        }.overlay(Rectangle().stroke(active ? Color.teal : Color.clear)).id(i)
    }
    private var band:CGFloat { max(30,height * 0.8) }
    private func grid(_ rows:[Person], _ today:String, rowHeight:CGFloat) -> some View {
        let units = dutyGroups(rows,by:{ $0.dept }).map { group in
            DutyGroup(id:group.id,items:dutyGroups(group.items,by:{ $0.position ?? "" }).flatMap { $0.items })
        }
        return HStack(alignment:.top,spacing:4) {
            VStack(alignment:.leading,spacing:2) {
                Text("Nhân viên").bold().frame(height:height)
                ForEach(units) { unit in
                    HStack(spacing:3) {
                        Text(dutyDepartment(unit.id)).bold().lineLimit(2).minimumScaleFactor(0.7)
                        Spacer(minLength:0)
                        Text(String(unit.items.count)).font(.caption2.monospacedDigit())
                    }.padding(.horizontal,5).frame(width:112,height:band)
                        .background(Color.blue.opacity(0.12))
                        .accessibilityAddTraits(.isHeader)
                    ForEach(unit.items,id:\.key) { p in
                    let label = VStack(alignment:.leading,spacing:1) {
                        Text((canRequest(p) ? "Bạn · " : "") + (p.name.isEmpty ? p.id : p.name)).fontWeight(.medium).lineLimit(2).minimumScaleFactor(0.7)
                        Text((p.position ?? "").isEmpty ? "Chưa phân vị trí" : (p.position ?? ""))
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                    }
                        .frame(width:112,height:rowHeight,alignment:.leading)
                        .background(Color.secondary.opacity(0.065))
                    if hub.editable || (!hub.guest && hub.inbox.canEditRoster && p.canEdit == true) {
                        Button { openEmployee(p) } label: { label.contentShape(Rectangle()) }.buttonStyle(.plain)
                    } else { label }
                    }
                }
            }.frame(width:112,alignment:.leading)
            ScrollView(.horizontal) {
                LazyHStack(alignment:.top,spacing:2) {
                    ForEach(roster.dates.indices,id:\.self) { i in
                        column(i,units,today,rowHeight:rowHeight)
                    }
                }
            }
        }.font(.caption).monospacedDigit()
            .frame(height:height + CGFloat(rows.count) * (rowHeight + 2) + CGFloat(units.count) * (band + 2))
    }
    private func landscape(_ rows:[Person], _ today:String) -> some View {
        GeometryReader { geo in
            let count = CGFloat(max(1,rows.count))
            let available = geo.size.height - height - 2 * count - CGFloat(Set(rows.map(\.dept)).count) * (band + 2)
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
        let today = referenceDay.vn("yyyy-MM-dd")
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
                Text("Tất cả bộ phận").tag("")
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
            Group {
                Picker("Vị trí",selection:$job) {
                    Text("Tất cả vị trí").tag("")
                    ForEach(jobs,id:\.self) { title in Text(title).tag(title) }
                }.pickerStyle(.menu)
            }
            if searching {
                TextField(hub.guest ? "Tìm tên trong nhóm" : "Tìm tên hoặc mã trong nhóm", text:$query).autocorrectionDisabled()
            }
            if !rows.isEmpty {
                TimelineView(.everyMinute) { tick in
                    VStack(alignment:.leading,spacing:8) {
                        ShiftSummary(roster:roster,rows:rows,now:tick.date,
                            adjacent:extra,adjacentRows:matching(extra?.employees ?? []),
                            note:summaryNote,side:warningSide)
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
                            let detail = rows.contains(where:canRequest) ? "Yêu cầu ca" : (hub.editorUser.isEmpty || !hub.inbox.canEditRoster) ? (hub.editable ? "Chỉnh sửa" : "Chỉ xem") : "Sửa "+String(count)
                            Label(String(rows.count)+" người · "+detail,systemImage:hub.editable || count>0 ? "pencil" : "lock")
                            Spacer()
                            if let idx = roster.dates.firstIndex(of:today) {
                                Button("Hôm nay") { proxy.scrollTo(idx,anchor:.leading) }.buttonStyle(.borderless)
                            }
                        }
                        grid(rows,today,rowHeight:max(48,height))
                        Text(rows.contains(where:canRequest) ? "Chạm vào ca trên dòng của bạn để gửi hoặc hủy yêu cầu." : hub.inbox.canEditRoster && !hub.editorUser.isEmpty ? "Chạm ô để sửa. Các ô mờ chỉ được xem." : hub.editable ? "Chạm tên để sửa nhân viên, chạm ô để đổi ca. Bấm Lưu lịch để gửi lên GitHub." : "Giờ Việt Nam · Chỉ tính ca có giờ trong kỳ đã tải.")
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
        .task(id:phase) {
            guard phase == .active else{return}
            referenceDay=Date()
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds:30_000_000_000) } catch { return }
                let date=Date()
                if !DutyPeriod.calendar.isDate(referenceDay,inSameDayAs:date) { referenceDay=date }
            }
        }
        .task(id:adjacentKey) { await loadNeighbor() }
    }
}

struct EditorChange:Decodable {
    let staff,day,oldShift,shift,name,dept:String
    let add:Bool
    let newDept:Bool?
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
        struct Input:Encodable {let employees:[Person];let dates,codes,addDepts,knownDepartments:[String];let canAddDepartments:Bool}
        let codes=["M","E","HC","C9","NC","HS","HT","SS","ST","PS","PT","PN","PS1","PT1","P","NL","SN","OFF"]+(r.shiftDefs ?? [:]).keys.sorted()
        let data=try JSONEncoder().encode(Input(employees:r.employees,dates:r.dates,codes:codes,addDepts:r.addDepts ?? [],knownDepartments:r.knownDepartments ?? [],canAddDepartments:r.canAddDepartments == true))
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
    private var departments:[String] {Set(changes.filter{$0.newDept == true}.map{$0.dept}).sorted()}
    private var start:String {month.split(separator:"-").reversed().joined(separator:"/")}
    private var stats:String {
        let added=changes.filter{$0.oldShift.isEmpty}.count
        let removed=changes.filter{$0.shift.isEmpty}.count
        let totals=[("Thêm",added),("Đổi",changes.count-added-removed),("Xóa",removed)]
        return totals.filter{$0.1>0}.map{"\($0.0) \($0.1) ca"}.joined(separator:" · ")
    }
    private func detail(_ c:EditorChange)->String {
        let day=c.day.dropFirst(5).split(separator:"-").reversed().joined(separator:"/")
        let action=c.shift.isEmpty ? "Xóa ca "+c.oldShift : c.oldShift.isEmpty ? "Thêm ca "+c.shift : c.oldShift+" → "+c.shift
        return day+" · "+action
    }
    private func saveImport(){
        confirm=false
        run {
            try await hub.inbox.upload(changes,month:month,user:hub.editorUser,activate:activate)
            retry += 1
            hub.message="Đã lưu \(changes.count) thay đổi vào lịch chung."
        }
    }
    private var review:some View {
        let groups=Dictionary(grouping:changes,by:{$0.person})
        return NavigationStack {
            List {
                if !departments.isEmpty {
                    Section("Thêm các bộ phận sau vào lịch?") {
                        Text(departments.joined(separator:", ")).bold()
                        Text("Sau khi lưu, bạn có quyền sửa lịch từ tháng \(start) trở đi.")
                    }
                }
                Section {
                    Text(stats).bold()
                    ForEach(groups.keys.sorted(),id:\.self){ person in
                        DisclosureGroup(person) {
                            ForEach(groups[person] ?? [],id:\.day){ change in
                                Text(detail(change)).monospacedDigit()
                            }
                        }
                    }
                } header: {Text("Thay đổi của \(groups.count) nhân viên")}
                if !joining.isEmpty {
                    Section("Thêm nhân viên chưa có mã") {
                        ForEach(joining,id:\.self){name in Text(name)}
                    }
                }
                Section {
                    Text("Ô trống giữ nguyên ca cũ.")
                    if activate {Text("WorkHub sẽ lưu mã truy cập của tài khoản này trong Chuỗi khóa trên iPhone để bạn nạp lịch lần sau.")}
                    Button(departments.isEmpty ? "Lưu vào lịch chung":"Thêm bộ phận và lưu lịch"){saveImport()}
                        .frame(minHeight:44).disabled(working)
                }
            }
            .navigationTitle("Kiểm tra lịch tháng "+start)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("Hủy"){confirm=false}}}
        }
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
            Text("Điền đúng bộ phận và họ tên. Có thể để trống mã nhân viên. Để giữ ca cũ, bỏ trống ô. Để xóa ca, nhập dấu -.")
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
        .sheet(isPresented:$confirm){review}
    }
}
struct ScopedSchedule:View {
    @State private var dutySheet:DutySheet?
    @EnvironmentObject private var hub:Hub
    @Environment(\.verticalSizeClass) private var size
    @State private var period=DutyPeriod()
    @State private var query=""
    @State private var selectedDepartment=""
    @State private var job=""
    @State private var searching=false
    @State private var retry=0
    @State private var problem=""
    private var month:String { period.date.vn("yyyy-MM") }
    private func table(_ r:Roster,_ wide:Bool)->some View {
        DutyTable(roster:r,wide:wide,query:$query,selection:$selectedDepartment,job:$job,searching:$searching,dutySheet:$dutySheet).id(month)
    }
    var body:some View {
        ZStack {
            if size == .compact,let r=hub.scopedRoster {
                table(r,true).toolbar(.hidden,for:.tabBar)
            } else {
                List {
                    SectionScene()
                    PeriodPicker(value:$period,title:hub.guest ? "Lịch trực":hub.editorUser)
                    if hub.guest || !hub.inbox.canEditRoster {
                        Button { retry += 1 } label:{ Label("Tải lại lịch",systemImage:"arrow.clockwise") }
                    } else {
                        EditorTools(month:month,retry:$retry).id(month)
                    }
                    if let r=hub.scopedRoster {
                        table(r,false)
                    } else if !problem.isEmpty {
                        Text(problem).foregroundStyle(.secondary)
                    } else {ProgressView("Đang tải lịch…")}
                }.modifier(SeasonalScreen())
            }
        }
        .sheet(item:$dutySheet) { sheet in sheet.content() }
        .task(id:month+String(retry)){
            problem="";hub.scopedRoster=nil
            do {
                let roster=try await hub.inbox.schedule(month,guest:hub.guest)
                if !Task.isCancelled && !hub.needsLogin && !hub.admin { hub.scopedRoster=roster }
            }catch{ if !Task.isCancelled {problem=error.localizedDescription} }
        }
    }
}

private struct ScopedPerson:View {
    @EnvironmentObject private var hub:Hub
    @Environment(\.dismiss) private var dismiss
    let person:Person
    let roster:Roster
    @State private var confirm=false
    @State private var saving=false
    @State private var problem=""
    private var period:String { String(format:"%02d/%04d",roster.month,roster.year) }
    var body:some View {
        NavigationStack {
            Form {
                Section {
                    Text(person.name).font(.headline)
                    LabeledContent("Bộ phận",value:dutyDepartment(person.dept))
                    if let job=person.position,!job.isEmpty { LabeledContent("Vị trí",value:job) }
                    LabeledContent("Kỳ trực",value:period)
                }
                Section {
                    Button("Xóa nhân viên",role:.destructive){confirm=true}
                        .disabled(roster.employees.count<=1 || saving)
                    if !problem.isEmpty {Text(problem).foregroundStyle(.red)}
                } footer: {
                    Text(roster.employees.count<=1 ? "Không thể xóa người cuối cùng của kỳ trực." : "Chỉ xóa khỏi lịch tháng này. Tài khoản và các tháng khác được giữ nguyên.")
                }
            }.navigationTitle("Nhân viên").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction){ Button("Đóng"){dismiss()}.disabled(saving) } }
            .interactiveDismissDisabled(saving)
            .confirmationDialog("Xóa \(person.name) · \(person.dept) và toàn bộ ca trong kỳ \(period)?",isPresented:$confirm,titleVisibility:.visible){
                Button("Xóa khỏi kỳ này",role:.destructive){ Task {await remove()} }
            }
        }
    }
    @MainActor private func remove() async {
        guard !saving,!hub.guest,hub.scopedRoster?.dates==roster.dates else{return}
        saving=true
        defer {saving=false}
        do {
            try await hub.inbox.removeEmployee(person,month:String(format:"%04d-%02d",roster.year,roster.month))
            if hub.scopedRoster?.dates==roster.dates {
                hub.scopedRoster?.employees.removeAll { $0.key==person.key && $0.name==person.name && $0.id==person.id && $0.dept==person.dept }
            }
            dismiss()
        }catch{problem=error.localizedDescription}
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

private struct StaffRequestCell:View {
    @EnvironmentObject private var hub:Hub
    @Environment(\.dismiss) private var dismiss
    let cell:ShiftSelection
    let roster:Roster
    @State private var chosen=""
    @State private var pending:DutyRequest?
    @State private var problem=""
    @State private var busy=true
    @State private var loaded=false
    @State private var asking=false
    @State private var note=""
    private var old:String { cell.person.code(cell.index) }
    private var period:String { String(format:"%04d-%02d",roster.year,roster.month) }
    private var options:[String] { (roster.codes ?? []).filter{!$0.isEmpty && $0 != old && $0 != "OFF"} }
    private func refresh() async {
        defer { busy=false }
        do {
            pending=try await hub.inbox.myPending(cell.date)
            loaded=true
        } catch { problem=error.localizedDescription }
    }
    private func send() async {
        busy=true
        problem=""
        do {
            if let row=pending {
                try await hub.inbox.withdraw(row.id)
                pending=nil
                note="Đã hủy yêu cầu."
            } else {
                try await hub.inbox.requestShift(cell,period,chosen)
                note="Đã gửi yêu cầu, đang chờ quản trị viên duyệt."
            }
            await refresh()
        } catch { problem=error.localizedDescription;await refresh() }
    }
    var body:some View {
        NavigationStack {
            Form {
                Section {
                    Text(cell.person.name).font(.headline)
                    LabeledContent("Ngày",value:cell.date)
                    LabeledContent("Ca hiện tại",value:old.isEmpty ? "Trống" : old)
                }
                if busy { ProgressView() }
                if !note.isEmpty { Text(note).foregroundStyle(.teal) }
                if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
                if let row=pending {
                    Section("Đang chờ duyệt") {
                        LabeledContent("Ca yêu cầu",value:row.shift)
                        Button("Hủy yêu cầu",role:.destructive){asking=true}
                    }
                } else if loaded && note.isEmpty {
                    Section("Yêu cầu ca làm") {
                        Picker("Ca mong muốn",selection:$chosen){
                            Text("Chọn ca").tag("")
                            ForEach(options,id:\.self){ code in Text(code).tag(code) }
                        }
                        Button("Gửi yêu cầu"){asking=true}.disabled(chosen.isEmpty)
                    }
                }
            }
            .disabled(busy)
            .navigationTitle("Ca của tôi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Đóng"){dismiss()} }
            .confirmationDialog(pending == nil ? "Yêu cầu đổi từ \(old.isEmpty ? "trống" : old) sang \(chosen)?" : "Hủy yêu cầu đang chờ?",isPresented:$asking,titleVisibility:.visible){
                Button("Xác nhận"){ Task { await send() } }
                Button("Quay lại",role:.cancel){}
            }
            .task { await refresh() }
        }
    }
}
