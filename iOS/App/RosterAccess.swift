import SwiftUI
import UIKit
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

enum RosterKeychain {
    static func lookup(_ editor:String?) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:(editor == nil ? "WorkHub.GitHub.Roster.v1":"WorkHub.Editor.Upload.v1"),
         kSecAttrAccount as String:(editor ?? "phannghia51196/workhub-data")]
    }
    static func read(editor:String?=nil) throws -> String? {
        var q = lookup(editor)
        q[kSecReturnData as String] = true
        var item:CFTypeRef?
        let result = SecItemCopyMatching(q as CFDictionary,&item)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let bytes = item as? Data,
              let key = String(data:bytes,encoding:.utf8), !key.isEmpty else {
            throw Issue("Không đọc được token trong Keychain. Hãy mở khóa iPhone và thử lại.")
        }
        return key
    }
    static func save(_ key:String,editor:String?=nil) throws {
        let query=lookup(editor)
        let attributes:[String:Any] = [kSecValueData as String:Data(key.utf8),
            kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var rc = SecItemUpdate(query as CFDictionary,attributes as CFDictionary)
        if rc == errSecItemNotFound {
            rc = SecItemAdd(query.merging(attributes) { _,new in new } as CFDictionary,nil)
        }
        guard rc == errSecSuccess else { throw Issue("Không lưu được token vào Keychain.") }
    }
    static func remove(editor:String?=nil) throws {
        let query=lookup(editor)
        let rc = SecItemDelete(query as CFDictionary)
        guard rc == errSecSuccess || rc == errSecItemNotFound else { throw Issue("Không xóa được token.") }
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

struct AirlineLogo: View {
    private static let artwork: UIImage? = {
        if let url = Bundle.main.url(forResource:"Logo",withExtension:"png"),
           let image = UIImage(contentsOfFile:url.path) { return image }
        return UIImage(named:"Icon-60") ?? UIImage(named:"Logo")
    }()
    var body: some View {
        Group {
            if let artwork = Self.artwork {
                Image(uiImage:artwork).renderingMode(.original).resizable().scaledToFit()
            } else {
                VStack(spacing:2) {
                    Image(systemName:"sun.max.fill").font(.title).foregroundStyle(.orange)
                    Text("SUN PHUQUOC").font(.system(size:11,weight:.heavy)).foregroundStyle(.red)
                    Text("AIRWAYS").font(.system(size:9,weight:.bold)).foregroundStyle(.red)
                }
            }
        }
        .frame(width:102,height:102)
        .background(Color.white,in:RoundedRectangle(cornerRadius:22))
        .clipShape(RoundedRectangle(cornerRadius:22))
        .shadow(color:.black.opacity(0.08),radius:10,y:4)
        .accessibilityLabel("Sun PhuQuoc Airways")
    }
}

struct AdminForm: View {
    @EnvironmentObject private var hub:Hub
    @Environment(\.dismiss) private var dismiss
    let changing:Bool
    @State private var username = ""
    private var user:String { changing ? "admin":username.trimmingCharacters(in:.whitespacesAndNewlines).lowercased() }
    private var isAdmin:Bool { user=="admin" || user=="backup" }
    @State private var setup = false
    @State private var password = ""
    @State private var fresh = ""
    @State private var again = ""
    @State private var token = ""
    @State private var stored = false
    @State private var waiting = false
    @State private var problem = ""
    @State private var askTransfer=false
    private var change:Bool { changing || setup }
    var body:some View {
        NavigationStack {
            Form {
                if !changing {
                    VStack(spacing:8) {
                        AirlineLogo()
                        Text("WorkHub").font(.largeTitle.bold())
                        Text("Sun PhuQuoc Airways").font(.subheadline).foregroundStyle(.secondary)
                    }.frame(maxWidth:.infinity).listRowBackground(Color.clear)
                }
                Section {
                    if !changing {
                        HStack {
                            Image(systemName:"person").foregroundStyle(.secondary)
                            TextField("Tên đăng nhập",text:$username)
                                .textContentType(.username).textInputAutocapitalization(.never)
                                .autocorrectionDisabled().disabled(setup || waiting)
                        }
                    }
                    HStack {
                        Image(systemName:"lock").foregroundStyle(.secondary)
                        SecureField(change ? "Mật khẩu hiện tại" : "Mật khẩu",text:$password).textContentType(.password)
                    }
                    if change {
                        SecureField("Mật khẩu mới · ít nhất 12 ký tự",text:$fresh).textContentType(.newPassword)
                        SecureField("Nhập lại mật khẩu mới",text:$again).textContentType(.newPassword)
                    }
                } footer: {
                    if change { Text("Chỉ để trống mật khẩu hiện tại khi tạo lần đầu. Mật khẩu mới áp dụng từ lần đăng nhập tiếp theo trên cả hai thiết bị.") }
                }
                if isAdmin && (!stored || change || !problem.isEmpty) {
                Section {
                    SecureField(stored ? "Để trống để dùng mã đã lưu" : "Mã GitHub cho workhub-data",text:$token)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: { Text("GitHub · phannghia51196") }
                footer: { Text("Mã cần quyền Contents đọc và ghi. Sau khi đăng nhập, mã được lưu trong Keychain trên iPhone này.") }
                }
                if !problem.isEmpty { Text(problem).foregroundStyle(.red).font(.subheadline) }
                Section {
                    Button { Task { await submit() } } label: {
                        HStack {
                            Spacer()
                            if waiting { ProgressView() } else { Text(change ? "Lưu mật khẩu chung" : "Đăng nhập").bold() }
                            Spacer()
                        }
                    }.buttonStyle(.borderedProminent).tint(.teal)
                    .disabled(user.isEmpty || (!change && password.isEmpty))
                    if !changing && user=="admin" {
                        Button(setup ? "Quay lại đăng nhập" : "Tạo / đổi mật khẩu") {
                            setup.toggle(); fresh = ""; again = ""; problem = ""
                        }
                    }
                }.modifier(SeasonalRows())
                if !changing && !setup {
                    Button {
                        guard !waiting,!hub.locked else{return}
                        hub.inbox.reset()
                        hub.scopedRoster=nil
                        hub.tab=2
                        hub.guest=true
                    } label:{
                        Label("Xem lịch không cần đăng nhập",systemImage:"calendar")
                            .font(.headline).frame(maxWidth:.infinity,minHeight:44)
                    }.buttonStyle(.bordered).listRowBackground(Color.clear)
                }
            }.disabled(waiting).modifier(SeasonalScreen())
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(change ? "Mật khẩu chung" : "Đăng nhập").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if changing {
                    ToolbarItem(placement:.cancellationAction) { Button("Đóng") { dismiss() }.disabled(waiting) }
                }
            }
            .alert("Đã đăng nhập trên iPhone khác",isPresented:$askTransfer) {
                Button("Hủy",role:.cancel){}
                Button("Đăng xuất máy cũ và tiếp tục",role:.destructive){
                    let previous=hub.inbox.otherSession
                    Task { await submit(replace:previous) }
                }
            } message: {
                Text("Chỉ phiên iOS cũ sẽ bị đăng xuất. PC, Android và Web vẫn được giữ.")
            }
            .onChange(of:username){_,_ in problem="";token=""}
            .onAppear {
                stored = (try? RosterKeychain.read()) != nil
                if !hub.inbox.signOutNotice.isEmpty {
                    problem=hub.inbox.signOutNotice
                    hub.inbox.signOutNotice=""
                }
            }
        }.interactiveDismissDisabled(waiting)
    }
    @MainActor private func submit(replace:String = "") async {
        guard !waiting, !hub.locked else { return }
        waiting = true
        defer { waiting = false }
        problem = ""
        do {
            let name = user
            let change = self.change
            if !isAdmin {
                guard !name.isEmpty,!change else{return}
                await hub.inbox.connect(password,user:name,replace:replace)
                if !hub.locked && replace.isEmpty && !hub.inbox.otherSession.isEmpty { askTransfer=true;return }
                guard !hub.locked else{hub.inbox.reset();return}
                guard hub.inbox.ready else{problem=hub.inbox.error;return}
                hub.scopedRoster=nil
                hub.tab=2
                hub.editorUser=name
                return
            }
            if change && (fresh != again || fresh == password || fresh.isEmpty) {
                throw Issue("Mật khẩu mới phải khác mật khẩu cũ và khớp với lần nhập lại.")
            }
            var key = RosterAccess.cleanKey(token)
            if key.isEmpty { key = try RosterKeychain.read() ?? "" }
            let access = try await RosterAccess.login(key)
            if name=="backup" {
                guard !change else { throw Issue("Hãy đăng nhập lại.") }
                await hub.inbox.connect(password,user:name)
                guard hub.inbox.ready,hub.inbox.verifiedAdmin else {
                    problem=hub.inbox.error.isEmpty ? "Tài khoản chưa được cấp quyền quản trị." : hub.inbox.error
                    return
                }
            } else {
                try await access.authenticate(password,new:change ? fresh : nil)
            }
            guard !hub.locked else { hub.inbox.reset();return }
            if name=="admin" { await hub.inbox.connect(change ? fresh : password) }
            guard !hub.locked else{hub.inbox.reset();return}
            if !changing {hub.tab=0}
            hub.adminName = name
            hub.admin = true
            do {
                try RosterKeychain.save(key)
                if change { hub.message = "Đã lưu mật khẩu chung cho PC và iPhone." }
            } catch { hub.message = "Đăng nhập thành công nhưng chưa lưu được mã GitHub." }
            hub.refreshKeyStatus()
            if changing {dismiss()}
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

import CryptoKit
import UserNotifications

struct DutyRequest:Decodable,Identifiable {
    let id,user,staff,day,shift,oldShift,status,note:String
}
struct StaffLogin:Decodable,Identifiable {
    let user,staff:String
    let scope:String?
    let active:Int
    var id:String { user }
}
@MainActor final class DutyInbox:ObservableObject {
    @Published var pending:[DutyRequest] = []
    @Published var accounts:[StaffLogin] = []
    @Published var error = ""
    @Published var working = false
    @Published var ready = false
    private(set) var verifiedAdmin=false
    private(set) var canEditRoster=false
    private(set) var otherSession=""
    var signOutNotice=""
    private struct SignedOut:Error {}
    func sessionEnded() async -> Bool {
        guard ready,!cookie.isEmpty else {return false}
        do { _=try await call("me");return false }
        catch is SignedOut {return true}
        catch {return false}
    }
    private var cookie = ""
    private let base = "https://workhub-shifts.phannghia51196.workers.dev"
    private let session = URLSession(configuration:.ephemeral)
    func reset(){
        if !cookie.isEmpty {
            var request=URLRequest(url:URL(string:base+"/api")!)
            request.httpMethod="POST"
            request.httpShouldHandleCookies=false
            request.setValue(base,forHTTPHeaderField:"Origin")
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            request.setValue(cookie,forHTTPHeaderField:"Cookie")
            request.httpBody=try? JSONSerialization.data(withJSONObject:["action":"logout"])
            session.dataTask(with:request){_,_,_ in }.resume()
        }
        ready=false
        verifiedAdmin=false
        canEditRoster=false
        cookie=""
        accounts=[]
        pending=[]
        error=""
    }
    private func call(_ action:String,_ fields:[String:Any]=[:]) async throws -> Data {
        let startCookie=cookie
        var req=URLRequest(url:URL(string:base+"/api")!)
        req.httpMethod="POST"
        req.httpShouldHandleCookies=false
        req.setValue("WorkHub-iOS/1.5.32",forHTTPHeaderField:"User-Agent")
        req.setValue(base,forHTTPHeaderField:"Origin")
        req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        if !cookie.isEmpty { req.setValue(cookie,forHTTPHeaderField:"Cookie") }
        var payload=fields
        payload["action"]=action
        req.httpBody=try JSONSerialization.data(withJSONObject:payload)
        let (data,response)=try await session.data(for:req)
        guard let http=response as? HTTPURLResponse,startCookie==cookie else { throw Issue("Phiên đã thay đổi.") }
        guard http.statusCode==200 else {
            struct ServerIssue:Decodable { let error:String?;let replace:String? }
            let issue=try? JSONDecoder().decode(ServerIssue.self,from:data)
            if http.statusCode==423 && action=="login" {
                otherSession=issue?.replace ?? ""
            }
            if http.statusCode==401 && action=="me" && ready {
                signOutNotice=issue?.error ?? ""
                throw SignedOut()
            }
            if http.statusCode==428 && action=="uploadShifts" { throw UploadError.renew }
            let message=issue?.error
            throw Issue(message?.isEmpty == false ? message! : "Đăng nhập lại để xem yêu cầu.")
        }
        if action=="login" {
            guard let value=http.value(forHTTPHeaderField:"Set-Cookie")?.components(separatedBy:";").first,
                  value.hasPrefix("__Host-wh=") else { throw Issue("Không nhận được phiên yêu cầu.") }
            cookie=value
        }
        return data
    }
    func connect(_ password:String,user:String = "admin",replace:String = "") async {
        reset()
        otherSession=""
        do{
            struct Challenge:Decodable { let nonce:String;let salt:Data }
            let data=try await call("challenge",["user":user])
            let ch=try JSONDecoder().decode(Challenge.self,from:data)
            let key=try SharedAdmin.derive(password,ch.salt)
            let msg=Data(("workhub-login:"+user+":"+ch.nonce).utf8)
            let mac=HMAC<SHA256>.authenticationCode(for:msg,using:SymmetricKey(data:key))
            _=try await call("login",["user":user,"replace":replace,"nonce":ch.nonce,"proof":Data(mac).base64EncodedString()])
            if user != "admin" {
                struct Identity:Decodable { let user:String;let editor:Bool;let admin:Bool }
                let me=try JSONDecoder().decode(Identity.self,from:try await call("me"))
                guard me.user==user else { reset(); throw Issue("Phiên đăng nhập không hợp lệ.") }
                verifiedAdmin=me.admin
                canEditRoster=me.editor
            }
            ready=true
        }catch{ self.error=error.localizedDescription }
    }
    func schedule(_ month:String,guest:Bool = false) async throws -> Roster {
        let data=try await call(guest ? "guestSchedule":"schedule",["month":month])
        let r=try JSONDecoder().decode(Roster.self,from:data)
        guard !r.dates.isEmpty,r.employees.allSatisfy({$0.shifts.count==r.dates.count}) else {throw Issue("Lịch thiếu dữ liệu.")}
        return r
    }
    enum UploadError:Error { case renew }
    func upload(_ changes:[EditorChange],month:String,user:String,activate:Bool) async throws {
        guard ready,!user.isEmpty else{throw Issue("Hãy đăng nhập lại.")}
        let token:String
        if let saved=try RosterKeychain.read(editor:user){token=saved}
        else{
            guard activate else{throw Issue("Hãy lưu token thiết bị trước.")}
            struct Device:Decodable {let token:String}
            let data=try await call("deviceToken")
            token=try JSONDecoder().decode(Device.self,from:data).token
            try RosterKeychain.save(token,editor:user)
        }
        do {
            let rows:[[String:Any]]=changes.map { ["day":$0.day,"staff":$0.staff,"dept":$0.dept,"name":$0.name,"add":$0.add,"shift":$0.shift,"oldShift":$0.oldShift] }
            _=try await call("uploadShifts",["changes":rows,"newDepartments":Array(Set(changes.filter{$0.newDept == true}.map{$0.dept})),"month":month,"token":token])
        }catch UploadError.renew {
            try RosterKeychain.remove(editor:user)
            throw Issue("Token đã hết hiệu lực. Hãy nạp lại file để tạo token mới.")
        }
    }
    func removeEmployee(_ person:Person,month:String) async throws {
        guard ready,canEditRoster,person.canEdit == true else {throw Issue("Ngoài phạm vi được cấp.")}
        _=try await call("removeEmployee",["month":month,"staff":person.id,"name":person.name,"dept":person.dept,"position":person.position ?? "","oldShifts":person.shifts])
    }
    func myPending(_ day:String) async throws -> DutyRequest? {
        let data=try await call("list")
        return try JSONDecoder().decode([DutyRequest].self,from:data).first{$0.day==day && $0.status=="Chờ xử lý"}
    }
    func withdraw(_ id:String) async throws {
        _=try await call("cancel",["id":id])
    }
    func requestShift(_ cell:ShiftSelection,_ period:String,_ shift:String) async throws {
        guard cell.person.mine==true,!canEditRoster,ready,!shift.isEmpty,shift != "OFF" else {throw Issue("Chỉ yêu cầu ca của bạn.")}
        guard cell.person.shifts.indices.contains(cell.index) else {throw Issue("Hãy tải lại lịch.")}
        let old=cell.person.shifts[cell.index]
        _=try await call("submit",["month":period,"kind":old.isEmpty ? "Đăng ký ca":"Đổi ca","day":cell.date,"shift":shift,"oldShift":old,"note":""])
    }
    func changeStaffPassword(user:String,current:String,fresh:String) async throws {
        guard ready,!verifiedAdmin,!current.isEmpty,current != fresh,fresh.trimmingCharacters(in:.whitespacesAndNewlines).unicodeScalars.count>=15 else {throw Issue("Nhập mật khẩu hiện tại và mật khẩu mới khác, ít nhất 15 ký tự.")}
        struct Nonce:Decodable {let salt:Data;let nonce:String}
        let data=try await call("challenge",["user":user])
        let ch=try JSONDecoder().decode(Nonce.self,from:data)
        let key=try SharedAdmin.derive(current,ch.salt)
        let record=try SharedAdmin.make(fresh)
        let salt=record.salt.base64EncodedString(),verifier=record.verifier.base64EncodedString()
        let msg=Data("workhub-change:\(user):\(ch.nonce):\(salt):\(verifier)".utf8)
        let proof=Data(HMAC<SHA256>.authenticationCode(for:msg,using:SymmetricKey(data:key))).base64EncodedString()
        _=try await call("changeStaffPassword",["user":user,"nonce":ch.nonce,"proof":proof,"salt":salt,"verifier":verifier])
    }
    func change(_ cell:ShiftSelection,_ month:String,_ code:String) async throws {
        _=try await call("editShift",["month":month,"staff":cell.person.id,"dept":cell.person.dept,"name":cell.person.name,"day":cell.date,"oldShift":cell.person.shifts[cell.index],"shift":code])
    }
    func refresh() async {
        guard ready else{return}
        do{
            let data=try await call("list")
            let rows=try JSONDecoder().decode([DutyRequest].self,from:data).filter{$0.status=="Chờ xử lý"}
            guard ready,!Task.isCancelled else{return}
            pending=rows
            let defaults=UserDefaults.standard
            let seen=Set(defaults.stringArray(forKey:"requests.notified") ?? [])
            let fresh=rows.filter{!seen.contains($0.id)}
            if let item=fresh.first {
                let center=UNUserNotificationCenter.current()
                if (try? await center.requestAuthorization(options:[.alert,.sound]))==true && ready {
                    let content=UNMutableNotificationContent()
                    content.title="WorkHub · \(fresh.count) yêu cầu mới"
                    content.body="\(item.user) · \(item.day) · \(item.oldShift.isEmpty ? "Trống" : item.oldShift) → \(item.shift)"
                    content.sound = .default
                    try await center.add(UNNotificationRequest(identifier:"duty-"+item.id,content:content,trigger:nil))
                }
            }
            defaults.set(rows.map(\.id),forKey:"requests.notified")
        }catch{if ready && !Task.isCancelled {self.error=error.localizedDescription}}
    }
    func users() async throws {
        let data=try await call("users")
        accounts=try JSONDecoder().decode([StaffLogin].self,from:data)
    }
    func create(_ user:String,_ staff:String,_ pass:String,_ scope:[DutyRule]) async throws {
        let record=try SharedAdmin.make(pass)
        _=try await call("create",["user":user,"staff":staff,"editor":!scope.isEmpty,"scope":scope.map{["dept":$0.dept,"position":$0.position]},"salt":record.salt.base64EncodedString(),"verifier":record.verifier.base64EncodedString()])
        try await users()
    }
    func toggle(_ account:StaffLogin) async throws {
        _=try await call("toggle",["user":account.user,"active":account.active==0])
        try await users()
    }
    func review(_ row:DutyRequest,_ accept:Bool,_ hub:Hub) async throws {
        guard hub.admin,!hub.locked,!hub.dirty,!hub.busy else{throw Issue("Lưu hoặc hủy sửa lịch trước khi duyệt.")}
        hub.busy=true
        defer { hub.busy=false }
        _=try await call("claim",["id":row.id])
        do{
            if accept{
                let fmt=DateFormatter()
                fmt.locale=Locale(identifier:"en_US_POSIX")
                fmt.timeZone=TimeZone(identifier:"Asia/Ho_Chi_Minh")
                fmt.dateFormat="yyyy-MM-dd"
                guard let day=fmt.date(from:row.day),let token=try hub.savedRosterKey() else{throw Issue("Kiểm tra ngày và mã GitHub.")}
                let period=day.addingTimeInterval((Int(day.vn("dd")) ?? 0) >= 26 ? 7*86400 : 0)
                let (bytes,sha)=try await RosterAccess.read(period,token:token)
                var r=try JSONDecoder().decode(Roster.self,from:bytes)
                let matches=r.employees.indices.filter{r.employees[$0].id.trimmingCharacters(in:.whitespaces)==row.staff}
                guard matches.count==1,let i=matches.first,let j=r.dates.firstIndex(of:row.day),
                      r.employees[i].shifts.indices.contains(j),
                      [row.shift,row.oldShift].contains(r.employees[i].shifts[j]),
                      String(format:"%04d/%02d",r.year,r.month)==period.vn("yyyy/MM") else{throw Issue("Ca đã thay đổi hoặc sai mã nhân viên. Hãy kiểm tra lại lịch.")}
                var revision=sha
                if r.employees[i].shifts[j] != row.shift {
                    r.employees[i].shifts[j]=row.shift
                    let access=try await RosterAccess.login(token)
                    guard hub.admin,!hub.locked else{throw Issue("Phiên đã khóa.")}
                    revision=try await access.write(r,sha:sha)
                }
                if hub.roster?.year==r.year && hub.roster?.month==r.month {
                    hub.roster=r;hub.originalRoster=r;hub.rosterSHA=revision
                }
            }
            _=try await call("resolve",["id":row.id,"status":accept ? "Đã xử lý":"Từ chối"])
        }catch{
            _=try? await call("release",["id":row.id])
            throw error
        }
        _=try? await call("release",["id":row.id])
        await refresh()
    }
}

struct DutyRule:Hashable,Decodable {
    let dept,position:String
    var title:String { dept+" · "+(position.isEmpty ? "Mọi vị trí":position) }
}
struct RequestPanel:View {
    @State private var restricted=false
    @State private var selectedRules=Set<DutyRule>()
    private var rules:[DutyRule] {
        var result=Set<DutyRule>()
        for p in hub.roster?.employees ?? [] {
            result.insert(DutyRule(dept:p.dept,position:""))
            result.insert(DutyRule(dept:p.dept,position:p.position ?? ""))
        }
        return result.sorted{$0.title<$1.title}
    }
    @EnvironmentObject var hub:Hub
    @ObservedObject var inbox:DutyInbox
    var settings=false
    @State private var user=""
    @State private var staff=""
    @State private var pass=""
    @State private var selected:DutyRequest?
    @State private var accept=false
    private func run(_ block:@escaping @MainActor () async throws -> Void){
        Task { @MainActor in
            guard !inbox.working else{return}
            inbox.working=true
            defer{inbox.working=false}
            inbox.error=""
            do{try await block()}catch{inbox.error=error.localizedDescription}
        }
    }
    var body:some View{
        Form {
            if !inbox.error.isEmpty {Text(inbox.error).foregroundStyle(.red)}
            if settings {
                Section("Tạo tài khoản con"){
                    TextField("Tên đăng nhập",text:$user).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Mã nhân viên",text:$staff)
                    SecureField("Mật khẩu từ 12 ký tự",text:$pass)
                    Toggle("Chỉ lịch trực · được sửa ca",isOn:$restricted)
                    if restricted {
                        if rules.isEmpty { Text("Tải lịch để chọn phạm vi.").foregroundStyle(.secondary) }
                        ForEach(rules,id:\.self){ rule in
                            Toggle(rule.title,isOn:Binding(get:{selectedRules.contains(rule)},set:{ on in
                                if on {selectedRules.insert(rule)} else {selectedRules.remove(rule)}
                            }))
                        }
                    }
                    Button("Tạo tài khoản"){run{
                        try await inbox.create(user.lowercased(),staff,pass,restricted ? Array(selectedRules) : [])
                        user="";staff="";pass="";restricted=false;selectedRules.removeAll()
                    }}.disabled(restricted && selectedRules.isEmpty)
                }
                ForEach(inbox.accounts){a in
                    HStack{
                        VStack(alignment:.leading) {
                            Text(a.user+" · "+a.staff)
                            if let raw=a.scope,let rules=try? JSONDecoder().decode([DutyRule].self,from:Data(raw.utf8)) {
                                Text(rules.map { $0.title }.joined(separator:", ")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button(a.active==1 ? "Khóa":"Mở khóa"){run{try await inbox.toggle(a)}}
                    }
                }
            }else{
                if inbox.pending.isEmpty && inbox.ready {Text("Chưa có yêu cầu chờ duyệt.")}
                ForEach(inbox.pending){row in
                    Section(row.user+" · "+row.staff){
                        Text(row.day+" · "+(row.oldShift.isEmpty ? "Trống":row.oldShift)+" → "+row.shift)
                        if !row.note.isEmpty {Text(row.note)}
                        HStack{
                            Button("Duyệt"){accept=true;selected=row}
                            Spacer()
                            Button("Từ chối",role:.destructive){accept=false;selected=row}
                        }.buttonStyle(.borderless)
                    }
                }
            }
        }.disabled(inbox.working)
        .navigationTitle(settings ? "Tài khoản con":"Thông báo")
        .task{if settings{run{try await inbox.users()}}else{await inbox.refresh()}}
        .alert(item:$selected){row in
            Alert(title:Text(accept ? "Duyệt và lưu lịch?":"Từ chối yêu cầu?"),message:Text(row.user+" · "+row.day+" → "+row.shift),primaryButton:.default(Text("Xác nhận")){run{try await inbox.review(row,accept,hub)}},secondaryButton:.cancel(Text("Hủy")))
        }
    }
}
