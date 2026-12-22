// 리모컨: 마리 수·크기·움직임을 바꾸는 작은 창.
// 바탕화면 리모컨 앱(tools/make_remote.sh)이나 메뉴바에서 연다. 값은 Prefs 와 같은 UserDefaults 키를 쓴다.
import AppKit
import SwiftUI

struct RemoteView: View {
    @AppStorage("count") var count = 1
    @AppStorage("size") var size = 1.0
    @AppStorage("speed") var speed = 1.0
    @AppStorage("walk") var walk = true
    @AppStorage("sleepWhileWorking") var sleepWhileWorking = true
    let face: NSImage
    let name: String
    let onResize: () -> Void
    let onPoke: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: face).resizable().interpolation(.high).frame(width: 64, height: 64)
                Text(name).font(.title2.bold())
                Spacer()
                Button("부르기", action: onPoke)
            }
            Divider()
            Stepper(value: $count, in: 1...10) {
                HStack { Text("마리 수").frame(width: 62, alignment: .leading); Text("\(count)마리").monospacedDigit() }
            }
            row("크기", $size, 0.5...2.5)
            Toggle("돌아다니기", isOn: $walk)
            row("걷는 속도", $speed, 0.2...3).disabled(!walk)
            Toggle("키보드·마우스 쓰는 동안 잠자기", isOn: $sleepWhileWorking)
            HStack {
                Text("리모컨이 열려 있는 동안에는 깨어 있어요").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("기본값") { count = 1; size = 1; speed = 1; walk = true; sleepWhileWorking = true }
            }
        }
        .toggleStyle(.switch)
        .padding(18)
        .frame(width: 340)
        .onChange(of: size) { _ in onResize() }
    }

    func row(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(title).frame(width: 62, alignment: .leading)
            Slider(value: value, in: range).accessibilityLabel(title)
            Text("\(Int((value.wrappedValue * 100).rounded()))%").monospacedDigit().frame(width: 46, alignment: .trailing)
        }
    }
}

final class Remote {
    private let window: NSWindow
    var isOpen: Bool { window.isVisible }

    init(face: CGImage, name: String, onResize: @escaping () -> Void, onPoke: @escaping () -> Void) {
        let view = RemoteView(face: NSImage(cgImage: face, size: NSSize(width: 64, height: 64)), name: name,
                              onResize: onResize, onPoke: onPoke)
        window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "\(name) 리모컨"
        window.styleMask = [.titled, .closable]
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.center()
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
