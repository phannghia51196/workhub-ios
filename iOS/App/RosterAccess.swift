import SwiftUI
import Security

enum AdminPassword {
    private static var query: [String: Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"WorkHub.DutyAdmin.v1", kSecAttrAccount as String:"admin"]
    }
    static func verify(_ password:String) throws -> Bool {
        var q = query
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        let result = SecItemCopyMatching(q as CFDictionary,&item)
        let initial = result == errSecItemNotFound
        guard initial || result == errSecSuccess else { throw Issue("Không đọc được Keychain.") }
        let expected = initial ? Data("admin".utf8) : (item as? Data)
        guard !password.isEmpty, let expected, expected == Data(password.utf8) else {
            throw Issue("Sai tài khoản hoặc mật khẩu.")
        }
        return initial
    }
    static func change(_ current:String, _ new:String, _ repeatValue:String) throws {
        let initial = try verify(current)
        guard new.trimmingCharacters(in:.whitespacesAndNewlines).count >= 10, new != current, new == repeatValue else {
            throw Issue("Dùng ít nhất 10 ký tự, khác mật khẩu cũ và nhập lại trùng khớp.")
        }
        let values:[String:Any] = [kSecValueData as String:Data(new.utf8),
            kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let result = initial ? SecItemAdd(query.merging(values) { _,v in v } as CFDictionary,nil)
                             : SecItemUpdate(query as CFDictionary,values as CFDictionary)
        guard result == errSecSuccess else { throw Issue("Không lưu được mật khẩu vào Keychain.") }
    }
}

private enum RosterKeychain {
    static var query:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"WorkHub.GitHub.Roster.v1",
         kSecAttrAccount as String:"phannghia51196/workhub-data"]
    }
    static func read() throws -> String? {
        var q = query
        q[kSecReturnData as String] = true
        var item:CFTypeRef?
        let result = SecItemCopyMatching(q as CFDictionary,&item)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let bytes = item as? Data,
              let key = String(data:bytes,encoding:.utf8), !key.isEmpty else {
            throw Issue("Không đọc được mã GitHub trong Keychain. Hãy mở khóa iPhone và thử lại.")
        }
        return key
    }
    static func save(_ key:String) throws {
        let attributes:[String:Any] = [kSecValueData as String:Data(key.utf8),
            kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var rc = SecItemUpdate(query as CFDictionary,attributes as CFDictionary)
        if rc == errSecItemNotFound {
            rc = SecItemAdd(query.merging(attributes) { _,new in new } as CFDictionary,nil)
        }
        guard rc == errSecSuccess else { throw Issue("Không lưu được mã GitHub vào Keychain.") }
    }
    static func remove() throws {
        let rc = SecItemDelete(query as CFDictionary)
        guard rc == errSecSuccess || rc == errSecItemNotFound else { throw Issue("Không xóa được mã GitHub.") }
    }
}

struct RosterAccess {
    private let token:String
    private static let root = "https://api.github.com/repos/phannghia51196/workhub-data"
    static func path(_ period:Date) -> String { "data/" + period.vn("yyyy/MM") + ".json" }
    static func cleanKey(_ input:String) -> String {
        var key = input.trimmingCharacters(in:.whitespacesAndNewlines)
        if key.lowercased().hasPrefix("bearer ") { key = String(key.dropFirst(7)) }
        return key.trimmingCharacters(in:.whitespacesAndNewlines)
    }
    static func login(_ input:String) async throws -> RosterAccess {
        let key = cleanKey(input)
        guard !key.isEmpty else { throw Issue("Cần mã GitHub có quyền ghi kho lịch.") }
        let account = RosterAccess(token:key)
        let data = try await account.request("")
        struct Repo:Decodable { struct Rights:Decodable { let push:Bool }; let permissions:Rights? }
        guard try JSONDecoder().decode(Repo.self,from:data).permissions?.push == true else {
            throw Issue("Tài khoản GitHub chưa có quyền ghi phannghia51196/workhub-data.")
        }
        return account
    }
    private enum Missing: Error { case file }
    private func request(_ path:String, body:Data? = nil) async throws -> Data {
        var req = URLRequest(url:URL(string:Self.root+path)!,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:25)
        if !token.isEmpty { req.setValue("Bearer "+token,forHTTPHeaderField:"Authorization") }
        req.setValue("application/vnd.github+json",forHTTPHeaderField:"Accept")
        if let body {
            req.httpMethod = "PUT"
            req.httpBody = body
            req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        }
        let (data,res) = try await URLSession.ephemeralRoster.data(for:req)
        switch (res as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200,201: return data
        case 401: throw Issue("GitHub không nhận mã (401). Kiểm tra mã đã dán hoặc tạo mã mới nếu đã hết hạn.")
        case 403,429:
            if (res as? HTTPURLResponse)?.value(forHTTPHeaderField:"X-RateLimit-Remaining") == "0" {
                throw Issue("Đã hết lượt truy cập GitHub. Vui lòng thử lại sau.")
            }
            throw Issue("GitHub từ chối (403). Kiểm tra quyền Contents của mã cho phannghia51196/workhub-data.")
        case 409,422: throw Issue("Lịch có thể đã đổi trên GitHub. Bản sửa vẫn còn trên máy. Hãy đối chiếu trước khi tải lại.")
        case 404 where body == nil && path.hasSuffix(".json?ref=main"): throw Missing.file
        case 404: throw Issue("Không tìm thấy kho phannghia51196/workhub-data hoặc mã chưa có quyền truy cập (404).")
        default: throw Issue("Không kết nối được kho lịch.")
        }
    }
    static func read(_ period:Date, token:String) async throws -> (Data,String) {
        struct File:Decodable { let content,sha:String }
        let key = cleanKey(token)
        guard !key.isEmpty else { throw Issue("Nhập mã GitHub có quyền đọc kho riêng trước khi tải lịch.") }
        guard !key.contains(where: { $0.isWhitespace }) else { throw Issue("Mã có khoảng trắng. Hãy dán lại toàn bộ mã GitHub.") }
        let account = RosterAccess(token:key)
        let data:Data
        do {
            data = try await account.request("/contents/"+path(period)+"?ref=main")
        } catch Missing.file {
            _ = try await account.request("/contents/data?ref=main")
            throw Issue("Kho có thể đọc được nhưng chưa có tệp "+path(period)+". Hãy chọn kỳ khác.")
        }
        let file = try JSONDecoder().decode(File.self,from:data)
        guard let bytes = Data(base64Encoded:file.content,options:.ignoreUnknownCharacters) else { throw Issue("Sai dữ liệu lịch.") }
        return (bytes,file.sha)
    }
    func write(_ roster:Roster, sha:String) async throws -> String {
        struct Commit:Decodable { struct File:Decodable { let sha:String }; let content:File }
        guard !sha.isEmpty, !roster.employees.isEmpty,
              Set(roster.employees.map(\.key)).count == roster.employees.count,
              roster.employees.allSatisfy({ $0.shifts.count == roster.dates.count }) else { throw Issue("Kiểm tra lại dữ liệu lịch.") }
        let path = String(format:"data/%04d/%02d.json",roster.year,roster.month)
        let encoded = try JSONEncoder().encode(roster).base64EncodedString()
        let payload = ["message":"Update roster "+path,"branch":"main","sha":sha,"content":encoded]
        let result = try await request("/contents/"+path,body:JSONEncoder().encode(payload))
        return try JSONDecoder().decode(Commit.self,from:result).content.sha
    }
}

extension Hub {
    var editable:Bool { admin && rosterSHA != nil && !busy && !locked }
    func edit(_ action:(inout Roster)->Void) {
        guard editable, var draft = roster else { return }
        action(&draft)
        roster = draft
        dirty = true
    }
    func discard() {
        if dirty { roster = originalRoster }
        dirty = false
    }
    func savedRosterKey() throws -> String? {
        guard admin, !locked else { return nil }
        return try RosterKeychain.read()
    }
    func refreshKeyStatus() {
        hasRosterKey = (try? savedRosterKey()) != nil
    }
    func forgetRosterKey() throws {
        try RosterKeychain.remove()
        hasRosterKey = false
    }
    func saveRoster(token:String, remember:Bool, useSaved:Bool) async {
        guard editable, dirty, let roster, let rosterSHA else { return }
        busy = true
        defer { busy = false }
        do {
            let key = useSaved ? (try savedRosterKey() ?? "") : RosterAccess.cleanKey(token)
            let access = try await RosterAccess.login(key)
            guard admin, !locked else { return }
            let sha = try await access.write(roster,sha:rosterSHA)
            self.rosterSHA = sha
            originalRoster = roster
            dirty = false
            if remember && !useSaved && admin {
                do {
                    try RosterKeychain.save(key)
                    hasRosterKey = true
                    message = "Đã lưu lịch và ghi nhớ mã GitHub trên iPhone này."
                } catch { message = "Đã lưu lịch lên GitHub. " + error.localizedDescription }
            } else { message = "Đã lưu lịch lên GitHub." }
        } catch { message = error.localizedDescription }
    }
}

struct AdminForm: View {
    @EnvironmentObject private var hub:Hub
    @Environment(\.dismiss) private var dismiss
    let changing:Bool
    @State private var name = "admin"
    @State private var password = ""
    @State private var fresh = ""
    @State private var again = ""
    @State private var errorText = ""
    @State private var waiting = false
    @State private var verified = false
    private var reset:Bool { changing || verified }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing:8) {
                        Image(systemName:reset ? "key.fill" : "person.crop.circle.badge.checkmark")
                            .font(.largeTitle).foregroundStyle(.teal)
                        Text(reset ? "Đổi mật khẩu admin" : "Quản trị lịch trực").font(.title2.bold())
                        Text(reset ? "Mật khẩu chỉ áp dụng trên iPhone này." : "WorkHub · Điều phối ca trực")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }.frame(maxWidth:.infinity).padding(.vertical,12)
                }.listRowBackground(Color.clear)
                Section {
                    if !reset {
                        TextField("Tài khoản",text:$name).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    if !verified {
                        SecureField(reset ? "Mật khẩu hiện tại" : "Mật khẩu",text:$password).textContentType(.password)
                    }
                    if reset {
                        SecureField("Mật khẩu mới · ít nhất 10 ký tự",text:$fresh).textContentType(.newPassword)
                        SecureField("Nhập lại mật khẩu",text:$again).textContentType(.newPassword)

                    }
                } footer: {
                    if !reset { Text("Đăng nhập để chỉnh bản nháp. Khi lưu, GitHub sẽ xác minh quyền ghi riêng.") }
                }.modifier(SeasonalRows())
                if !errorText.isEmpty { Text(errorText).foregroundStyle(.red).font(.subheadline) }
                Section {
                    Button { Task { await submit() } } label: {
                        HStack { Spacer(); if waiting { ProgressView() } else { Text(reset ? "Lưu mật khẩu" : "Đăng nhập").bold() }; Spacer() }
                    }.buttonStyle(.borderedProminent).tint(.teal)
                    if !changing { Button("Tiếp tục xem với tư cách khách") { dismiss() }.frame(maxWidth:.infinity) }
                }.listRowBackground(Color.clear)
            }.disabled(waiting).modifier(SeasonalScreen())
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Đóng") { dismiss() }.disabled(waiting) } }
        }.interactiveDismissDisabled(waiting)
    }
    @MainActor private func submit() async {
        waiting = true
        defer { waiting = false }
        errorText = ""
        do {
            if reset {
                try AdminPassword.change(password,fresh,again)
                if verified { hub.admin = true; hub.refreshKeyStatus() }
                hub.message = "Đã đổi mật khẩu quản trị trên iPhone này."
            } else {
                guard name == "admin" else { throw Issue("Sai tài khoản hoặc mật khẩu.") }
                let first = try AdminPassword.verify(password)
                if first { verified = true; return }
                hub.admin = true; hub.refreshKeyStatus()
            }
            dismiss()
        } catch { errorText = error.localizedDescription }
    }
}

struct SaveRosterForm: View {
    @EnvironmentObject private var hub:Hub
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""
    @State private var replace = false
    @State private var remember = true
    private var useSaved:Bool { hub.hasRosterKey && !replace }
    let period:Date
    var body:some View {
        NavigationStack {
            Form {
                Section("phannghia51196/workhub-data") {
                    Label(RosterAccess.path(period),systemImage:"doc.text").monospacedDigit()
                    Text("Kiểm tra kỳ trước khi lưu. Người có quyền đọc kho sẽ thấy tên, mã nhân viên và ca trực.").font(.subheadline)
                }
                if useSaved {
                    Section {
                        Label("Dùng mã đã lưu trên iPhone",systemImage:"key.fill").foregroundStyle(.teal)
                        Button("Dùng mã khác") { replace = true }
                    }
                } else {
                    Section {
                        SecureField("Mã truy cập GitHub",text:$token)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Toggle("Ghi nhớ mã trên iPhone",isOn:$remember)
                    } footer: {
                        Text("Chỉ lưu mã vào Keychain sau khi ghi lịch thành công. Mã cần quyền Contents đọc và ghi cho workhub-data.")
                    }
                }
                Button("Xác nhận lưu lịch") {
                    let key = token, saved = useSaved, keep = remember
                    token = ""
                    dismiss()
                    Task { await hub.saveRoster(token:key,remember:keep,useSaved:saved) }
                }.disabled((!useSaved && token.isEmpty) || !hub.editable || !hub.dirty)
            }.modifier(SeasonalScreen()).navigationTitle("Lưu lịch").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Hủy") { dismiss() } } }
        }
    }
}

struct GitHubKeySettings: View {
    @EnvironmentObject private var hub:Hub
    @State private var input = ""
    @State private var editing = false
    @State private var deleting = false
    @State private var checking = false
    @State private var problem = ""
    var body:some View {
        Section {
            Label(hub.hasRosterKey ? "Đã lưu trên iPhone" : "Chưa lưu mã",systemImage:hub.hasRosterKey ? "lock.fill" : "key")
            if editing {
                SecureField("Mã GitHub mới",text:$input).textInputAutocapitalization(.never).autocorrectionDisabled()
                if !problem.isEmpty { Text(problem).font(.caption).foregroundStyle(.red) }
                Button(checking ? "Đang kiểm tra…" : "Kiểm tra và lưu") { Task { await store() } }
                    .disabled(input.isEmpty || checking)
                Button("Hủy",role:.cancel) { input = ""; editing = false; problem = "" }.disabled(checking)
            } else {
                Button(hub.hasRosterKey ? "Thay mã GitHub" : "Lưu mã GitHub") { editing = true }
                if hub.hasRosterKey {
                    Button("Xóa mã khỏi iPhone",role:.destructive) { deleting = true }
                }
            }
        } header: { Text("GitHub · workhub-data") }
        footer: { Text("Chỉ admin dùng mã đã lưu để tải và ghi lịch. Đăng xuất giữ mã trong Keychain. Khi mã hết hạn, hãy thay mã tại đây.") }
        .modifier(SeasonalRows())
        .onDisappear { input = ""; editing = false; problem = "" }
        .confirmationDialog("Xóa mã GitHub trên iPhone này?",isPresented:$deleting,titleVisibility:.visible) {
            Button("Xóa mã",role:.destructive) {
                do { try hub.forgetRosterKey() } catch { hub.message = error.localizedDescription }
            }
        }
    }
    @MainActor private func store() async {
        guard hub.admin, !hub.locked, !checking else { return }
        checking = true
        defer { checking = false }
        let key = RosterAccess.cleanKey(input)
        do {
            _ = try await RosterAccess.login(key)
            guard editing, hub.admin, !hub.locked, key == RosterAccess.cleanKey(input) else { return }
            try RosterKeychain.save(key)
            hub.hasRosterKey = true
            input = ""
            editing = false
            problem = ""
        } catch { problem = error.localizedDescription }
    }
}
