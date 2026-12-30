import Vision
import SwiftUI
import VisionKit
import AVFoundation

enum LeaveLink {
    static let prefix = "https://workhub-spa.pages.dev/off/#"
    private static let legacy = "https://workhub-off-pqc.pages.dev/off/#"
    static func valid(_ text:String) -> URL? {
        guard let source = [prefix, legacy, "https://workhub.phannghia51196.workers.dev/off/#", "https://workhub-iphone.feycob64.chatgpt.site/off/#"].first(where: { text.hasPrefix($0) }) else {return nil}
        let period = String(text.dropFirst(source.count))
        guard period.utf8.count == 7,period.range(of:"^20[0-9]{2}-(0[1-9]|1[0-2])$",options:.regularExpression) != nil else {return nil}
        return URL(string:prefix+period)
    }
}
struct LeaveActions: View {
    @Binding var period: DutyPeriod
    @State private var scan = false
    @State private var error = false
    @Environment(\.openURL) private var openURL
    var body: some View {
        Section("DSP PQC") {
            PeriodPicker(value:$period, title:"Kỳ OFF")
            if let url = LeaveLink.valid(LeaveLink.prefix+period.date.vn("yyyy-MM")) {
                Link(destination:url) { Label("Đăng ký OFF kỳ "+period.date.vn("MM/yyyy"),systemImage:"calendar.badge.plus") }
            }
        }.modifier(SeasonalRows())
        Section("Hoặc quét mã theo kỳ trên PC") {
            Button {
                Task {
                    guard DataScannerViewController.isSupported,
                          await AVCaptureDevice.requestAccess(for:.video),
                          DataScannerViewController.isAvailable else {error=true;return}
                    scan=true
                }
            } label: { Label("Quét QR trên WorkHub PC",systemImage:"qrcode.viewfinder") }
        }.modifier(SeasonalRows())
        .sheet(isPresented:$scan) {
            NavigationStack {
                LeaveScanner { value in
                    scan=false
                    if let url=LeaveLink.valid(value) {openURL(url)} else {error=true}
                }.navigationTitle("Quét mã OFF").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Đóng"){scan=false} }
            }
        }
        .alert("Không quét được mã OFF",isPresented:$error) {
            Button("Đóng",role:.cancel){}
        } message:{Text("Kiểm tra quyền Camera và mã WorkHub, hoặc chọn Đăng ký OFF để mở trực tiếp.")}
    }
}
struct LeaveScanner: UIViewControllerRepresentable {
    let result:(String)->Void
    final class Coordinator:NSObject, DataScannerViewControllerDelegate {
        let deliver:(String)->Void
        var done=false
        init(_ deliver:@escaping (String)->Void){self.deliver=deliver}
        func dataScanner(_ dataScanner:DataScannerViewController,didAdd addedItems:[RecognizedItem],allItems:[RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let barcode) = item, let text=barcode.payloadStringValue,!done {
                    done=true
                    dataScanner.stopScanning()
                    deliver(text)
                    return
                }
            }
        }
    }
    func makeCoordinator()->Coordinator { Coordinator(result) }
    func makeUIViewController(context:Context)->DataScannerViewController {
        let scanner=DataScannerViewController(recognizedDataTypes:[.barcode(symbologies:[.qr])],qualityLevel:.balanced,recognizesMultipleItems:false,isHighlightingEnabled:true)
        scanner.delegate=context.coordinator
        do {try scanner.startScanning()} catch {DispatchQueue.main.async {result("")}}
        return scanner
    }
    func updateUIViewController(_ controller:DataScannerViewController,context:Context){}
    static func dismantleUIViewController(_ scanner:DataScannerViewController,coordinator:Coordinator){scanner.stopScanning()}
}
