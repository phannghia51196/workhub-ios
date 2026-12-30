import SwiftUI

struct PersonEditor: View {
    let existing:Person?
    @EnvironmentObject private var hub:Hub
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var number = ""
    @State private var department = ""
    @State private var job = ""
    @State private var confirm = false
    @State private var error = ""
    var body: some View {
        NavigationStack {
            Form {
                Section("Nhân viên") {
                    TextField("Họ tên",text:$name)
                    TextField("Mã nhân viên",text:$number)
                    TextField("Phòng ban",text:$department)
                    TextField("Chức vụ",text:$job)
                    if !error.isEmpty { Text(error).foregroundStyle(.red) }
                }
                if existing != nil {
                    Button("Xóa nhân viên",role:.destructive) { confirm = true }
                }
            }.modifier(SeasonalScreen()).navigationTitle(existing == nil ? "Thêm nhân viên" : "Sửa nhân viên")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Đóng") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) { Button("Xong") { apply() }.disabled(!hub.editable) }
            }
            .confirmationDialog("Xóa \(existing?.name ?? "") · \(existing?.dept ?? "") và các ca trong kỳ \(hub.roster?.month ?? 0)/\(hub.roster?.year ?? 0)?",isPresented:$confirm,titleVisibility:.visible) {
                Button("Xóa",role:.destructive) {
                    if let key = existing?.key { hub.edit { $0.employees.removeAll { $0.key == key } } }
                    dismiss()
                }.disabled((hub.roster?.employees.count ?? 0) <= 1)
            }
            .onAppear {
                name = existing?.name ?? ""
                number = existing?.id ?? ""
                department = existing?.dept ?? hub.roster?.employees.first?.dept ?? ""
                job = existing?.position ?? ""
            }
        }
    }
    private func apply() {
        let fields = [name,number,department,job].map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }
        guard let r = hub.roster, !fields.prefix(3).contains(""),
              !r.employees.contains(where:{ $0.id == fields[1] && $0.key != existing?.key }) else {
            error = "Nhập họ tên, phòng ban và mã nhân viên không trùng."
            return
        }
        let key = existing?.key ?? ((r.employees.map(\.key).max() ?? 0) + 1)
        let row = Person(key:key,name:fields[0],id:fields[1],dept:fields[2],position:fields[3].isEmpty ? nil : fields[3],
                         shifts:existing?.shifts ?? Array(repeating:"",count:r.dates.count))
        hub.edit { draft in
            if let i = draft.employees.firstIndex(where:{ $0.key == key }) { draft.employees[i] = row }
            else { draft.employees.append(row) }
        }
        dismiss()
    }
}

struct ShiftSelection: Identifiable {
    let id = UUID()
    let person:Person
    let index:Int
    let date:String
}
struct ShiftEditor: View {
    let cell:ShiftSelection
    @EnvironmentObject private var hub:Hub
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    var body: some View {
        NavigationStack {
            Form {
                Section(cell.person.name + " · " + cell.date) {
                    TextField("Mã ca",text:$code).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:60))],spacing:8) {
                        ForEach(["M","E","HC","C9","NC","HS","HT","SS","ST","PS","PT","PN","PS1","PT1","OFF","P","NL","SN"],id:\.self) { value in
                            Button { code = value } label: {
                                Text(value).bold().frame(maxWidth:.infinity,minHeight:40)
                                    .background(DutyCode.color(value).opacity(value == code ? 0.4 : 0.1),in:RoundedRectangle(cornerRadius:9))
                            }.buttonStyle(.plain)
                        }
                    }
                    Text(DutyCode.detail(code)).font(.caption)
                    Button("Để trống ca",role:.destructive) { code = "" }
                }
            }.modifier(SeasonalScreen()).navigationTitle("Chỉnh ca").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Hủy") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("Xong") {
                        hub.edit { r in
                            if let i = r.employees.firstIndex(where:{ $0.key == cell.person.key }),
                               r.dates.indices.contains(cell.index), r.dates[cell.index] == cell.date {
                                r.employees[i].shifts[cell.index] = code.trimmingCharacters(in:.whitespacesAndNewlines).uppercased()
                            }
                        }
                        dismiss()
                    }.disabled(!hub.editable || code.count > 16)
                }
            }.onAppear { code = cell.person.shifts[cell.index] }
        }
    }
}
