// A SwiftUI window behind the others, as many of today's Mac apps are made. Every effect goes to the log.   usage: swiftui <log>
import SwiftUI
import AppKit
let log = FileHandle(forWritingAtPath: CommandLine.arguments[1])!
func L(_ s: String) { log.write((s + "\n").data(using: .utf8)!) }
struct Main: View {
    @State var name = ""
    @State var note = "เดิม"
    @State var on = false
    @State var size = "เล็ก"
    @State var kind = "ก"
    @State var volume = 20.0
    @State var count = 1
    @State var sheet = false
    @State var alert = false
    @State var open = false
    @State var search = ""
    let fruit = (1...80).map { "ผลไม้ \($0)" }
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                TextField("ชื่อ", text: $name).onChange(of: name) { L("name \(name)") }
                TextEditor(text: $note).frame(height: 50).accessibilityLabel("โน้ต").onChange(of: note) { L("note \(note)") }
                Toggle("แจ้งเตือน", isOn: $on).toggleStyle(.switch).onChange(of: on) { L("toggle \(on)") }
                Picker("ขนาด", selection: $size) { ForEach(["เล็ก", "กลาง", "ใหญ่"], id: \.self) { Text($0) } }.onChange(of: size) { L("size \(size)") }
                Picker("แบบ", selection: $kind) { ForEach(["ก", "ข", "ค"], id: \.self) { Text($0) } }.pickerStyle(.segmented).onChange(of: kind) { L("kind \(kind)") }
                Slider(value: $volume, in: 0...100) { Text("ความดัง") }.onChange(of: volume) { L("volume \(Int(volume.rounded()))") }
                Stepper("จำนวน \(count)", value: $count).onChange(of: count) { L("count \(count)") }
                DisclosureGroup("ขั้นสูง", isExpanded: $open) { Button("ล้างแคช") { L("cache") } }
                HStack { Button("เปิดชีต") { sheet = true; L("sheet") }; Button("เตือน") { alert = true; L("alert") }; Menu("เพิ่มเติม") { Button("ส่งออก") { L("export") }; Button("พิมพ์") { L("print") } } }
                Text("แตะข้อความนี้").onTapGesture { L("tapped") }
                Spacer()
            }.frame(width: 330)
            VStack { TextField("ค้นหา", text: $search)
                List(fruit.filter { search.isEmpty || $0.contains(search) }, id: \.self) { f in HStack { Text(f); Spacer(); Button("ใส่ตะกร้า") { L("add \(f)") }.accessibilityLabel("ใส่ \(f)") }.contextMenu { Button("ปักหมุด") { L("pin \(f)") }; Button("ซ่อน") { L("hide \(f)") } } } }
        }.padding(16).frame(width: 760, height: 560)
        .sheet(isPresented: $sheet) { VStack { Text("ชีตนี้"); Button("เสร็จ") { sheet = false; L("sheet done") } }.padding(40) }
        .alert("แน่ใจไหม", isPresented: $alert) { Button("ใช่") { L("yes") }; Button("ไม่", role: .cancel) { L("no") } }
    }
}
final class D: NSObject, NSApplicationDelegate { var w: NSWindow!
    func applicationDidFinishLaunching(_ n: Notification) { w = NSWindow(contentRect: NSRect(x: 140, y: 140, width: 760, height: 560), styleMask: [.titled, .closable], backing: .buffered, defer: false); w.title = "SwiftUI Stage"; w.contentView = NSHostingView(rootView: Main()); w.orderBack(nil); L("ready"); DispatchQueue.main.asyncAfter(deadline: .now() + 60) { exit(0) } }
}
let a = NSApplication.shared; a.setActivationPolicy(.accessory); let d = D(); a.delegate = d; a.run()
