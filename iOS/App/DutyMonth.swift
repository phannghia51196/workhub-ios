import SwiftUI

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
                guard let hours = DutyCode.hours[code] else { continue }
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
                    .accessibilityLabel(Text(p.name + ", " + date + ", " + DutyCode.detail(code)))
                if hub.editable {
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
                            Label(String(rows.count) + (hub.editable ? " người · Chỉnh sửa" : " người · Chỉ xem"),systemImage:hub.editable ? "pencil" : "lock")
                            Spacer()
                            if let idx = roster.dates.firstIndex(of:today) {
                                Button("Hôm nay") { proxy.scrollTo(idx,anchor:.leading) }.buttonStyle(.borderless)
                            }
                        }
                        grid(rows,today,rowHeight:height)
                        Text(hub.editable ? "Chạm tên để sửa nhân viên, chạm ô để đổi ca. Bấm Lưu lịch để gửi lên GitHub." : "Giờ Việt Nam · Chỉ tính ca có giờ trong kỳ đã tải.")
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
        .sheet(item:$cell) { ShiftEditor(cell:$0) }
        .sheet(item:$person) { PersonEditor(existing:$0) }
    }
}
