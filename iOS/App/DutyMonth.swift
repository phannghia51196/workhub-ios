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

private enum DutyCode {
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

struct DutyMonth: View {
    let roster: Roster
    @State private var selected = ""
    @State private var personKey: Int?
    @State private var choosing = false
    @State private var search = ""
    private var person: Person? { roster.employees.first { $0.key == personKey } }
    private let days = ["T2","T3","T4","T5","T6","T7","CN"]
    private let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 4), count: 7)
    private func offset(for first: String) -> Int {
        let parts = first.split(separator:"-").compactMap { Int($0) }
        let cal = DutyPeriod.calendar
        guard parts.count == 3, let d = cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return 0 }
        return (cal.component(.weekday, from: d) + 5) % 7
    }
    private func count(_ index: Int) -> Int {
        roster.employees.reduce(0) { $0 + (DutyCode.hours[$1.code(index)] == nil ? 0 : 1) }
    }
    private func dayCell(_ index: Int, current: Int, today: String) -> some View {
        let date = roster.dates[index]
        let day = String(date.suffix(2))
        let month = String(date.dropFirst(5).prefix(2))
        let label = index == 0 || day == "01" ? day + "/" + month : day
        let code = person?.code(index) ?? ""
        let value = person == nil ? String(count(index)) : (code.isEmpty ? "–" : code)
        let tint = person == nil ? Color.teal : DutyCode.color(code)
        let active = current == index
        return Button { selected = date } label: {
            VStack(spacing: 4) {
                Text(label).font(.caption2.weight(.semibold))
                    .foregroundStyle(date == today ? Color.red : Color.primary)
                Text(value).font(.system(.caption, design:.rounded, weight:.bold))
                    .foregroundStyle(Color.primary)
                Capsule().fill(tint).frame(width: 15, height: 3)
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            .frame(maxWidth:.infinity, minHeight:54)
            .background(tint.opacity(active ? 0.24 : 0.1), in: RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).stroke(active ? Color.primary : Color.clear, lineWidth:1.5))
        }.buttonStyle(.plain)
        .accessibilityLabel(Text(date + ", " + (person == nil ? value + " người trực" : DutyCode.detail(code))))
        .accessibilityAddTraits(active ? .isSelected : [])
    }
    private var chooser: some View {
        NavigationStack {
            List {
                Button("Toàn đội") { personKey = nil; choosing = false }
                ForEach(roster.employees.filter { p in
                    search.isEmpty || (p.name + " " + p.id + " " + p.dept).localizedStandardContains(search)
                }, id: \.key) { p in
                    Button { personKey = p.key; choosing = false } label: {
                        VStack(alignment:.leading) {
                            Text(p.name).foregroundStyle(.primary)
                            Text(p.id + " · " + p.dept).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }.navigationTitle("Xem lịch của").navigationBarTitleDisplayMode(.inline)
            .searchable(text:$search, prompt:"Tên, mã hoặc bộ phận")
            .toolbar { Button("Đóng") { choosing = false } }
        }
    }
    var body: some View {
        let today = Date().vn("yyyy-MM-dd")
        let dates = roster.dates
        let current = dates.firstIndex(of:selected) ?? dates.firstIndex(of:today) ?? 0
        let padding = offset(for:dates.first ?? "")
        if dates.indices.contains(current) {
            Section {
                VStack(spacing:12) {
                    HStack {
                        Button { search = ""; choosing = true } label: {
                            Label(person?.name ?? "Toàn đội", systemImage:"person.crop.circle")
                            Image(systemName:"chevron.down").font(.caption)
                        }.buttonStyle(.borderless)
                        Spacer()
                        if dates.contains(today) {
                            Button("Hôm nay") { selected = today }.buttonStyle(.borderless)
                        }
                    }
                    LazyVGrid(columns:columns, spacing:5) {
                        ForEach(days, id:\.self) { day in
                            Text(day).font(.caption.bold()).foregroundStyle(day == "CN" ? Color.red : Color.secondary)
                        }
                        ForEach((-padding)..<0, id:\.self) { _ in Color.clear.frame(height:1) }
                        ForEach(Array(dates.enumerated()), id:\.element) { entry in
                            dayCell(entry.offset, current:current, today:today)
                        }
                    }
                    if person == nil {
                        Text("Số người có ca theo giờ mỗi ngày").font(.caption).foregroundStyle(.secondary)
                    } else {
                        HStack(spacing:10) {
                            Label("Sáng", systemImage:"circle.fill").foregroundStyle(.teal)
                            Label("Tối", systemImage:"circle.fill").foregroundStyle(.indigo)
                            Label("Nghỉ", systemImage:"circle.fill").foregroundStyle(.orange)
                            Label("Khác", systemImage:"circle.fill").foregroundStyle(.blue)
                        }.font(.caption2)
                    }
                }.listRowInsets(EdgeInsets(top:12, leading:8, bottom:12, trailing:8))
                .sheet(isPresented:$choosing) { chooser }
            }.modifier(SeasonalRows())
            Section("Ngày " + dates[current].split(separator:"-").reversed().joined(separator:"/")) {
                if let p = person {
                    Text(DutyCode.detail(p.code(current))).font(.headline)
                    Button("Xem toàn đội") { personKey = nil }
                } else {
                    ForEach(roster.employees, id:\.key) { p in
                        Button { personKey = p.key } label: {
                            HStack {
                                VStack(alignment:.leading) {
                                    Text(p.name).foregroundStyle(.primary)
                                    Text(p.id + " · " + p.dept).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                let code = p.code(current)
                                Text(code.isEmpty ? "–" : code).bold().padding(8)
                                    .background(DutyCode.color(code).opacity(0.16), in:RoundedRectangle(cornerRadius:8))
                            }
                        }.buttonStyle(.plain)
                    }
                }
            }.modifier(SeasonalRows())
        }
    }
}


struct DutyTable: View {
    let roster: Roster
    @State private var query = ""
    @ScaledMetric(relativeTo:.caption) private var height: CGFloat = 46
    @AppStorage("schedule.department") private var selection = ""
    @State private var job = ""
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
    private func column(_ i: Int, _ rows: [Person], _ today: String) -> some View {
        let date = roster.dates[i]
        let active = date == today
        let label = String(date.suffix(2)) + "/" + String(date.dropFirst(5).prefix(2))
        return VStack(spacing:2) {
            Text(label).bold().frame(width:54,height:height)
                .background(active ? Color.teal : Color.secondary.opacity(0.12))
                .foregroundStyle(active ? Color.white : Color.primary)
            ForEach(rows,id:\.key) { p in
                let code = p.code(i)
                Text(code.isEmpty ? "–" : code)
                    .fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.6)
                    .frame(width:54,height:height)
                    .background(DutyCode.color(code).opacity(code.isEmpty ? 0.04 : 0.18))
                    .accessibilityLabel(Text(p.name + ", " + date + ", " + DutyCode.detail(code)))
            }
        }.overlay(Rectangle().stroke(active ? Color.teal : Color.clear)).id(i)
    }
    var body: some View {
        let rows = people
        let today = Date().vn("yyyy-MM-dd")
        Section {
            Picker("Phòng ban / vị trí",selection:Binding(get:{ department },set:{ value in
                selection=value
                job=""
                query=""
            })) {
                ForEach(departments,id:\.self) { d in
                    Text(labels[d] ?? d).tag(d)
                }
            }.pickerStyle(.menu)
            if !jobs.isEmpty {
                Picker("Chức vụ",selection:$job) {
                    Text("Tất cả").tag("")
                    ForEach(jobs,id:\.self) { title in Text(title).tag(title) }
                }.pickerStyle(.menu)
            }
            TextField("Tìm tên hoặc mã trong nhóm", text:$query)
                .autocorrectionDisabled()
            if rows.isEmpty || roster.dates.isEmpty {
                Text("Không có dữ liệu phù hợp").foregroundStyle(.secondary)
            } else {
                ScrollViewReader { proxy in
                    VStack(alignment:.leading,spacing:8) {
                        HStack {
                            Label(String(rows.count) + " người · Chỉ xem",systemImage:"lock")
                            Spacer()
                            if let idx = roster.dates.firstIndex(of:today) {
                                Button("Hôm nay") { proxy.scrollTo(idx,anchor:.leading) }.buttonStyle(.borderless)
                            }
                        }
                        HStack(alignment:.top,spacing:4) {
                            VStack(alignment:.leading,spacing:2) {
                                Text("Nhân viên").bold().frame(height:height)
                                ForEach(rows,id:\.key) { p in
                                    Text(p.name.isEmpty ? p.id : p.name)
                                        .fontWeight(.medium).lineLimit(3).minimumScaleFactor(0.7)
                                        .frame(width:116,height:height,alignment:.leading)
                                        .background(Color.secondary.opacity(0.065))
                                }
                            }.frame(width:116,alignment:.leading)
                            ScrollView(.horizontal) {
                                LazyHStack(alignment:.top,spacing:2) {
                                    ForEach(roster.dates.indices,id:\.self) { i in
                                        column(i,rows,today)
                                    }
                                }
                            }
                        }.font(.caption).monospacedDigit()
                        Text("Vuốt ngang để xem ngày khác. Chỉnh sửa ca trên WorkHub PC.")
                            .font(.caption).foregroundStyle(.secondary)
                    }.onAppear {
                        if let idx = roster.dates.firstIndex(of:today) { proxy.scrollTo(idx,anchor:.leading) }
                    }
                }
            }
        }.modifier(SeasonalRows())
    }
}
