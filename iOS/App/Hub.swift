import SwiftUI
import JavaScriptCore
import UserNotifications
import LocalAuthentication

struct Leg: Codable {
    let number, from, to: String
    let start: Date
}
struct PilotDuty: Codable, Identifiable {
    let id, cpID, foID, cp, fo: String
}
struct Flight: Codable, Identifiable {
    let chain: [String]?
    let duty: PilotDuty?
    let id, number, reg, from, to, status, kind, detail, query, target: String
    let estimate, waiting, eligible, live: Bool
    let refreshSeconds: Double
    let start, end: Date
    let brief, checked: Date?
    let crew: [String]
    let route: [Leg]
    var color: Color {
        switch kind {
        case "air": return .blue
        case "ready","done": return .green
        case "wait": return .orange
        default: return .secondary
        }
    }
    var radar: URL? {
        let code = target.filter { $0.isLetter || $0.isNumber }
        return URL(string: "https://www.flightradar24.com/" + (live ? "SPQ" : "data/flights/9g") + code)
    }
}
struct Sheet: Codable {
    let count, removed: Int
    let stations: [String]
}
struct Person: Codable, Identifiable {
    let key: Int
    let name, id, dept: String
    let position: String?
    var mine:Bool? = nil
    var canEdit:Bool? = nil
    var shifts: [String]
}
struct ShiftDefinition: Codable {
    let label,start,end:String
    let hours:Double
}
struct Roster: Codable {
    var codes:[String]? = nil
    var addDepts:[String]? = nil
    var canAddDepartments:Bool? = nil
    var knownDepartments:[String]? = nil
    var shiftDefs:[String:ShiftDefinition]? = nil
    let year, month: Int
    var employees: [Person]
    let dates: [String]
}
struct Issue: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}
extension Date {
    var ms: Double { timeIntervalSince1970 * 1000 }
    func vn(_ pattern: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "vi_VN")
        f.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")
        f.dateFormat = pattern
        return f.string(from: self)
    }
}
actor Engine {
    private let js = JSContext()!
    private var loaded = false
    func call<T: Decodable>(_ name: String, _ args: [Any], as: T.Type) throws -> T {
        if !loaded {
            for file in ["xlsx.full.min","Engine","Bridge"] {
                guard let url = Bundle.main.url(forResource: file, withExtension: "js") else { throw Issue("Thiếu mô-đun " + file) }
                js.evaluateScript(try String(contentsOf: url, encoding: .utf8))
                if let err = js.exception { throw Issue(err.toString()) }
            }
            loaded = true
        }
        js.exception = nil
        let result = js.objectForKeyedSubscript(name)?.call(withArguments: args)
        if let err = js.exception { throw Issue(err.toString()) }
        guard let text = result?.toString() else { throw Issue("Không đọc được dữ liệu.") }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return try decoder.decode(T.self, from: Data(text.utf8))
    }
    func open(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let limit = 6 * 1024 * 1024
        if (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > limit { throw Issue("Tệp vượt quá 6 MB.") }
        let data = try Data(contentsOf: url)
        guard data.count <= limit else { throw Issue("Tệp vượt quá 6 MB.") }
        return data
    }
}
@MainActor final class Hub: ObservableObject {
    let engine = Engine()
    @Published var flights: [Flight] = []
    @Published var sheet: Sheet?
    @Published var filename = ""
    @Published var role = "CP"
    @Published var station = "PQC"
    @Published var demo = false
    @Published var busy = false
    @Published var message: String?
    @Published var showWaiting=false
    @Published var roster: Roster?
    let inbox = DutyInbox()
    @Published var guest = false
    var needsLogin:Bool { !admin && !guest && editorUser.isEmpty }
    func showLogin() {
        guard !dirty,!busy else{return}
        admin=false
        guest=false
        editorUser=""
        scopedRoster=nil
        roster=nil
        originalRoster=nil
        rosterSHA=nil
        hasRosterKey=false
        message=nil
        tab=0
    }
    @Published var editorUser = ""
    @Published var scopedRoster:Roster?
    @Published var adminName = "admin"
    @Published var admin = false { didSet { if !admin {inbox.reset()} } }
    @Published var hasRosterKey = false
    @Published var dirty = false
    var originalRoster: Roster?
    var rosterSHA: String?
    @Published var alerts = Set<String>()
    @Published var automatic = UserDefaults.standard.bool(forKey:"brf.enabled") {
        didSet { UserDefaults.standard.set(automatic,forKey:"brf.enabled") }
    }
    @Published var lead = UserDefaults.standard.integer(forKey:"brf.minutes") == 0 ? 10 : UserDefaults.standard.integer(forKey:"brf.minutes") {
        didSet { UserDefaults.standard.set(lead,forKey:"brf.minutes") }
    }
    @Published var autoCount = 0
    @Published var configuring = false
    @Published var reminderBase = UserDefaults.standard.string(forKey:"brf.station") ?? "PQC"
    @Published var reminderMode = UserDefaults.standard.string(forKey:"brf.role") ?? "CP"
    private var generation = 0
    private let autoPrefix = "brf.auto."
    func configure(_ enabled: Bool) async {
        guard !configuring else { return }
        configuring = true
        defer { configuring = false }
        if enabled {
            do {
                guard try await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound]) else {
                    throw Issue("Hãy bật thông báo cho WorkHub trong Cài đặt iPhone.")
                }
            } catch { message = error.localizedDescription; return }
            reminderBase = station
            reminderMode = role == "CM" ? "CM" : "CP"
            UserDefaults.standard.set(reminderBase,forKey:"brf.station")
            UserDefaults.standard.set(reminderMode,forKey:"brf.role")
        }
        automatic = enabled
        await syncBRF()
    }
    func syncBRF() async {
        generation += 1
        let token = generation
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        guard token == generation else { return }
        let old = pending.filter { $0.identifier.hasPrefix(autoPrefix) }.map { $0.identifier }
        let manual = Set(pending.map { $0.identifier }.filter { !$0.hasPrefix(autoPrefix) })
        if !automatic || demo {
            center.removePendingNotificationRequests(withIdentifiers:old)
            autoCount = 0
            return
        }
        guard !locked, sheet != nil else { return }
        let settings = await center.notificationSettings()
        guard token == generation else { return }
        if settings.authorizationStatus == .denied {
            automatic = false
            autoCount = 0
            center.removePendingNotificationRequests(withIdentifiers:old)
            message = "Thông báo BRF đã tắt. Hãy cấp quyền trong Cài đặt iPhone rồi bật lại."
            return
        }
        do {
            let rows = try await engine.call("flightsJSON",[reminderMode,reminderBase,Date().ms],as:[Flight].self)
            guard token == generation else { return }
            let minutes = lead
            let upcoming = rows.filter { ($0.brief ?? .distantPast).timeIntervalSinceNow > Double(minutes*60) && !manual.contains($0.id) }
                .sorted { ($0.brief ?? $0.start) < ($1.brief ?? $1.start) }
            let batch = upcoming.prefix(max(0,60-manual.count))
            let wanted = Set(batch.map { autoPrefix + $0.id })
            center.removePendingNotificationRequests(withIdentifiers:old.filter { !wanted.contains($0) })
            for f in batch {
                guard token == generation else { return }
                guard let time = f.brief else { continue }
                let note = UNMutableNotificationContent()
                note.title = "BRF " + time.vn("HH:mm") + " · 9G" + f.number
                note.body = f.from + " → " + f.to + " · " + f.reg + " · STD " + f.start.vn("dd/MM HH:mm") + " (VN)"
                note.sound = .default
                let date = time.addingTimeInterval(-Double(minutes*60))
                let parts = DutyPeriod.calendar.dateComponents([.timeZone,.year,.month,.day,.hour,.minute,.second],from:date)
                let trigger = UNCalendarNotificationTrigger(dateMatching:parts,repeats:false)
                let request = UNNotificationRequest(identifier:autoPrefix+f.id,content:note,trigger:trigger)
                try await center.add(request)
            }
        } catch { message = error.localizedDescription }
        await updateAlerts()
    }
    @Published var network = ""
    @Published var tab = 0
    @Published var locked = UserDefaults.standard.bool(forKey: "lock")
    @Published var tracking = UserDefaults.standard.bool(forKey: "tracking") {
        didSet { UserDefaults.standard.set(tracking, forKey:"tracking") }
    }
    var revision = 0
    private var syncing = false
    private var pauseUntil = Date.distantPast
    private var authenticating = false
    private var stored: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Crew")
    }
    func unlock(enable: Bool = false) async {
        guard !authenticating else { return }
        authenticating = true
        defer { authenticating = false }
        do {
            let ctx = LAContext()
            if try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Mở dữ liệu điều phối WorkHub") {
                if enable { UserDefaults.standard.set(true, forKey:"lock") }
                locked = false
            }
        } catch { message = "Không thể xác thực. Hãy thử lại bằng Face ID hoặc mật mã iPhone." }
    }
    func restore() async {
        guard sheet == nil, !locked, !busy, FileManager.default.fileExists(atPath: stored.path) else { return }
        await load(stored, restoring: true)
    }
    func load(_ url: URL?, restoring: Bool = false, rosterPeriod: Date? = nil) async {
        guard !busy, !locked else { return }
        busy = true
        defer { busy = false }
        do {
            let bytes = try await read(url)
            if let period = rosterPeriod, let data = bytes {
                try await setRoster(data, period)
                return
            }
            let info: Sheet
            if let data = bytes {
                info = try await engine.call("loadCrew",[data.base64EncodedString()],as: Sheet.self)
            } else {
                info = try await engine.call("demoCrew",[Date().ms],as: Sheet.self)
            }
            generation += 1
            revision += 1
            demo = url == nil
            sheet = info
            network = ""
            filename = restoring ? "CREWLIST đã lưu" : url?.lastPathComponent ?? "Dữ liệu minh họa"
            if !info.stations.contains(station) { station = info.stations.contains("PQC") ? "PQC" : info.stations.first ?? "PQC" }
            flights = []
            await refresh()
            if !restoring {
                UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
                alerts.removeAll()
                if let data = bytes {
                    try FileManager.default.createDirectory(at: stored.deletingLastPathComponent(),withIntermediateDirectories:true)
                    try data.write(to: stored,options:[.atomic,.completeFileProtection])
                    var link = stored
                    var values = URLResourceValues()
                    values.isExcludedFromBackup = true
                    try link.setResourceValues(values)
                }
            }
            await updateAlerts()
            await syncBRF()
        } catch { message = error.localizedDescription }
    }
    private func read(_ url: URL?) async throws -> Data? {
        guard let url else { return nil }
        return try await engine.open(url)
    }
    func refresh() async {
        guard sheet != nil, !locked else { return }
        let rev = revision, mode = role, base = station
        do {
            let rows = try await engine.call("flightsJSON",[mode,base,Date().ms],as:[Flight].self)
            if revision == rev && mode == role && base == station { flights = rows }
        } catch { message = error.localizedDescription }
    }
    func updateLive() async {
        guard tracking, !demo, !locked, !syncing, !busy, Date() > pauseUntil else { return }
        syncing = true
        defer { syncing = false }
        let rev = revision
        var seen = Set<String>()
        let due = flights.filter { $0.eligible && Date().timeIntervalSince($0.checked ?? .distantPast) >= $0.refreshSeconds }
            .sorted { ($0.checked ?? .distantPast) < ($1.checked ?? .distantPast) }
        for f in due {
            guard !Task.isCancelled, !locked, tracking, revision == rev, !busy, seen.count < 20 else { break }
            guard seen.insert(f.query).inserted else { continue }
            let path = f.query.hasPrefix("reg/") ? f.query : "callsign/" + f.query
            guard let url = URL(string:"https://api.adsb.lol/v2/" + path) else { continue }
            do {
                var req = URLRequest(url:url, cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:10)
                req.httpShouldHandleCookies = false
                let (data,response) = try await URLSession.shared.data(for:req)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw Issue("ADS-B gián đoạn") }
                guard revision == rev, !busy, !locked, tracking else { break }
                let _: Bool = try await engine.call("signal",[f.query,String(decoding:data,as:UTF8.self),Date().ms],as:Bool.self)
                network = "Tra ADS-B lúc " + Date().vn("HH:mm:ss")
                await refresh()
                try await Task.sleep(nanoseconds: 1_200_000_000)
            } catch {
                if !Task.isCancelled {
                    pauseUntil = Date().addingTimeInterval(300)
                    network = "ADS-B gián đoạn · thử lại " + pauseUntil.vn("HH:mm")
                }
                break
            }
        }
    }
    func updateAlerts() async {
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        alerts = Set(pending.map { $0.identifier }.filter { !$0.hasPrefix(autoPrefix) })
        autoCount = pending.filter { $0.identifier.hasPrefix(autoPrefix) }.count
    }
    func remind(_ flight: Flight) async {
        let center = UNUserNotificationCenter.current()
        if alerts.contains(flight.id) {
            center.removePendingNotificationRequests(withIdentifiers:[flight.id])
            alerts.remove(flight.id)
            await syncBRF()
            return
        }
        guard let time = flight.brief, time.timeIntervalSinceNow > 600, !demo else { return }
        do {
            guard try await center.requestAuthorization(options:[.alert,.sound]) else { throw Issue("Hãy cho phép thông báo trong Cài đặt iPhone.") }
            let content = UNMutableNotificationContent()
            content.title = "Briefing • 9G" + flight.number
            content.body = flight.from + " → " + flight.to + " lúc " + time.vn("HH:mm") + " (VN)"
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval:max(1,time.timeIntervalSinceNow-600), repeats:false)
            try await center.add(UNNotificationRequest(identifier:flight.id,content:content,trigger:trigger))
            await updateAlerts()
        } catch { message = error.localizedDescription }
    }
    func setRoster(_ data: Data, _ period: Date) async throws {
        guard data.count <= 6*1024*1024 else { throw Issue("Lịch quá lớn.") }
        let y = Int(period.vn("yyyy"))!, m = Int(period.vn("MM"))!
        guard !dirty else { throw Issue("Lưu hoặc hủy thay đổi trước.") }
        roster = try await engine.call("loadRoster",[data.base64EncodedString(),y,m],as:Roster.self)
        rosterSHA = nil
        originalRoster = nil
    }
    func fetchRoster(_ period: Date, token:String) async -> Bool {
        guard !busy, !dirty else { return false }
        busy = true
        defer { busy = false }
        do {
            let (data,sha) = try await RosterAccess.read(period,token:token)
            let r = try JSONDecoder().decode(Roster.self,from:data)
            var cal = Calendar(identifier:.gregorian)
            cal.timeZone = TimeZone(identifier:"Asia/Ho_Chi_Minh")!
            guard String(r.year)==period.vn("yyyy"), r.month==Int(period.vn("M")),
                  let end = cal.date(from:DateComponents(year:r.year,month:r.month,day:26)),
                  let start = cal.date(byAdding:.month,value:-1,to:end),
                  r.dates == stride(from:start.timeIntervalSince1970,to:end.timeIntervalSince1970,by:86400).map({Date(timeIntervalSince1970:$0).vn("yyyy-MM-dd")}),
                  !r.employees.isEmpty, Set(r.employees.map(\.key)).count == r.employees.count, r.employees.allSatisfy({$0.shifts.count==r.dates.count}) else { throw Issue("Sai kỳ") }
            rosterSHA = sha
            originalRoster = r
            roster = r
            message = "Đã tải lịch "+period.vn("MM/yyyy")
            return true
        } catch is DecodingError {
            message = "Dữ liệu lịch không đúng định dạng cho kỳ "+period.vn("MM/yyyy")
        } catch let error as URLError {
            message = "Lỗi mạng khi kết nối GitHub ("+String(error.errorCode)+"). Kiểm tra Wi-Fi hoặc thử mạng di động."
        } catch { message = error.localizedDescription }
        return false
    }
    func clear() {
        guard !busy, !dirty else { message = "Hãy lưu hoặc hủy thay đổi trước."; return }
        do {
            try forgetRosterKey()
            admin = false; originalRoster = nil; rosterSHA = nil
            if FileManager.default.fileExists(atPath:stored.path) { try FileManager.default.removeItem(at:stored) }
            revision += 1
            generation += 1
            autoCount = 0
            sheet=nil; flights=[]; roster=nil; demo=false; alerts=[]; filename=""; network=""
            UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        } catch { message=error.localizedDescription }
    }
}
extension URLSession {
    static let ephemeralRoster = URLSession(configuration:.ephemeral)
}
