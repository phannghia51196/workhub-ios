import SwiftUI
import Security

import CommonCrypto

private struct SharedAdmin:Codable {
    let account:String
    let scheme:String
    let rounds:Int
    let salt:Data
    let verifier:Data

    static func derive(_ password:String,_ salt:Data) throws -> Data {
        var result = [UInt8](repeating:0,count:32)
        let bytes = [UInt8](salt)
        let rc = password.withCString { text in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),text,password.utf8.count,bytes,bytes.count,
                                  CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),600000,&result,32)
        }
        guard rc == kCCSuccess else { throw Issue("Không xác minh được mật khẩu.") }
        return Data(result)
    }

    static func make(_ password:String) throws -> SharedAdmin {
        guard password.trimmingCharacters(in:.whitespacesAndNewlines).unicodeScalars.count >= 12,
              password.utf8.count <= 256 else { throw Issue("Mật khẩu cần ít nhất 12 ký tự và tối đa 256 byte.") }
        var salt = [UInt8](repeating:0,count:32)
        guard SecRandomCopyBytes(kSecRandomDefault,32,&salt) == errSecSuccess else { throw Issue("Không tạo được mật khẩu.") }
        return SharedAdmin(account:"admin",scheme:"pbkdf2-sha256-v1",rounds:600000,salt:Data(salt),
                           verifier:try derive(password,Data(salt)))
    }

    func verify(_ password:String) throws {
        guard account == "admin", scheme == "pbkdf2-sha256-v1", rounds == 600000, salt.count == 32,
              verifier.count == 32 else { throw Issue("Tệp tài khoản không đúng định dạng.") }
        let candidate = try Self.derive(password,salt)
        var diff:UInt8 = 0
        for (a,b) in zip(verifier,candidate) { diff |= a ^ b }
        guard diff == 0 else { throw Issue("Mật khẩu admin không đúng.") }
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
        struct Repo:Decodable { struct Rights:Decodable { let push:Bool }; let permissions:Rights?; let `private`:Bool }
        let repo = try JSONDecoder().decode(Repo.self,from:data)
        guard repo.private else { throw Issue("Chỉ dùng tài khoản chung khi workhub-data là kho riêng tư.") }
        guard repo.permissions?.push == true else {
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
    func authenticate(_ current:String, new:String?) async throws {
        struct File:Decodable { let content,sha:String }
        let path = "/contents/auth/admin.json"
        var sha:String?
        do {
            let data = try await request(path+"?ref=main")
            let file = try JSONDecoder().decode(File.self,from:data)
            guard let bytes = Data(base64Encoded:file.content,options:.ignoreUnknownCharacters) else { throw Issue("Không đọc được tài khoản.") }
            try JSONDecoder().decode(SharedAdmin.self,from:bytes).verify(current)
            sha = file.sha
        } catch Missing.file {
            _ = try await request("/contents/data?ref=main")
            guard new != nil, current.isEmpty else {
                throw Issue("Chưa có tài khoản chung. Chọn Tạo mật khẩu và để trống mật khẩu hiện tại.")
            }
        }
        guard let next = new else { return }
        let record = try SharedAdmin.make(next)
        let encoded = try JSONEncoder().encode(record).base64EncodedString()
        var body = ["branch":"main","message":"WorkHub: update shared admin credentials","content":encoded]
        if let sha { body["sha"] = sha }
        do {
            _ = try await request(path,body:JSONEncoder().encode(body))
        } catch {
            throw Issue("Không xác nhận được thay đổi mật khẩu. Thử đăng nhập lại và kiểm tra quyền ghi GitHub.")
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
    @State private var setup = false
    @State private var password = ""
    @State private var fresh = ""
    @State private var again = ""
    @State private var token = ""
    @State private var stored = false
    @State private var waiting = false
    @State private var problem = ""
    private var change:Bool { changing || setup }
    var body:some View {
        NavigationStack {
            Form {
                Section {
                    Label("admin",systemImage:"person.crop.circle.badge.checkmark")
                        .font(.title2.bold()).foregroundStyle(.teal)
                    Text("Tài khoản chung cho PC và iPhone").foregroundStyle(.secondary).font(.subheadline)
                }.modifier(SeasonalRows())
                Section {
                    SecureField(change ? "Mật khẩu hiện tại" : "Mật khẩu admin",text:$password).textContentType(.password)
                    if change {
                        SecureField("Mật khẩu mới · ít nhất 12 ký tự",text:$fresh).textContentType(.newPassword)
                        SecureField("Nhập lại mật khẩu mới",text:$again).textContentType(.newPassword)
                    }
                } footer: {
                    if change { Text("Chỉ để trống mật khẩu hiện tại khi tạo lần đầu. Mật khẩu mới áp dụng từ lần đăng nhập tiếp theo trên cả hai thiết bị.") }
                }
                Section {
                    SecureField(stored ? "Để trống để dùng mã đã lưu" : "Mã GitHub cho workhub-data",text:$token)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: { Text("GitHub · phannghia51196") }
                footer: { Text("Mã cần quyền Contents đọc và ghi. Sau khi đăng nhập, mã được lưu trong Keychain trên iPhone này.") }
                if !problem.isEmpty { Text(problem).foregroundStyle(.red).font(.subheadline) }
                Section {
                    Button { Task { await submit() } } label: {
                        HStack {
                            Spacer()
                            if waiting { ProgressView() } else { Text(change ? "Lưu mật khẩu chung" : "Đăng nhập").bold() }
                            Spacer()
                        }
                    }.buttonStyle(.borderedProminent).tint(.teal)
                    if !changing {
                        Button(setup ? "Quay lại đăng nhập" : "Tạo / đổi mật khẩu") {
                            setup.toggle(); fresh = ""; again = ""; problem = ""
                        }
                        Button("Tiếp tục xem với tư cách khách") { dismiss() }
                    }
                }
            }.disabled(waiting).modifier(SeasonalScreen())
            .navigationTitle(change ? "Mật khẩu chung" : "Đăng nhập").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Đóng") { dismiss() }.disabled(waiting) } }
            .onAppear { stored = (try? RosterKeychain.read()) != nil }
        }.interactiveDismissDisabled(waiting)
    }
    @MainActor private func submit() async {
        guard !waiting, !hub.locked else { return }
        waiting = true
        defer { waiting = false }
        problem = ""
        do {
            if change && (fresh != again || fresh == password || fresh.isEmpty) {
                throw Issue("Mật khẩu mới phải khác mật khẩu cũ và khớp với lần nhập lại.")
            }
            var key = RosterAccess.cleanKey(token)
            if key.isEmpty { key = try RosterKeychain.read() ?? "" }
            let access = try await RosterAccess.login(key)
            try await access.authenticate(password,new:change ? fresh : nil)
            guard !hub.locked else { return }
            hub.admin = true
            do {
                try RosterKeychain.save(key)
                if change { hub.message = "Đã lưu mật khẩu chung cho PC và iPhone." }
            } catch { hub.message = "Đăng nhập thành công nhưng chưa lưu được mã GitHub." }
            hub.refreshKeyStatus()
            dismiss()
        } catch { problem = error.localizedDescription }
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
