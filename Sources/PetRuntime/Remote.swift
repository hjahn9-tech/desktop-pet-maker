// 리모컨: 이름·마리 수·크기·움직임을 바꾸는 작은 창. 같은 폴더에 있는 다마고치를 한 창에서 모두 조절한다.
// 바탕화면 리모컨 앱(tools/make_remote.sh)이나 메뉴바에서 연다. 값은 각 다마고치 앱의 UserDefaults 에 바로 쓴다.
import AppKit
import SwiftUI

/// 리모컨이 조절하는 다마고치 하나 (이 앱 자신이거나 같은 폴더의 다른 다마고치 앱)
struct Member: Identifiable {
    let id: String               // 번들 ID
    let app: URL
    let cfg: PetConfig
    let face: NSImage
    var store: UserDefaults { Self.store(id) }

    static func store(_ id: String) -> UserDefaults {
        id == Bundle.main.bundleIdentifier ? .standard : UserDefaults(suiteName: id) ?? .standard
    }

    init?(app: URL) {
        guard let b = Bundle(url: app), let id = b.bundleIdentifier, id.hasPrefix("local.desktoppet."),
              let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Resources/pet.json")),
              let cfg = try? JSONDecoder().decode(PetConfig.self, from: data),
              let sheet = NSImage(contentsOf: app.appendingPathComponent("Contents/Resources/sheet.png"))?
                .cgImage(forProposedRect: nil, context: nil, hints: nil),
              let face = sheet.cropping(to: CGRect(x: 0, y: 0, width: cfg.cell, height: cfg.cell)) else { return nil }
        self.id = id; self.app = app; self.cfg = cfg
        self.face = NSImage(cgImage: face, size: NSSize(width: 64, height: 64))
    }

    static let folder = Bundle.main.bundleURL.deletingLastPathComponent()
    static func all() -> [Member] {
        let apps = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return apps.filter { $0.pathExtension == "app" }.compactMap(Member.init).sorted { $0.cfg.name < $1.cfg.name }
    }
}

struct RemoteView: View {
    let members: [Member]
    @State var selected: String

    var body: some View {
        VStack(spacing: 0) {
            if members.count > 1 {
                HStack(spacing: 6) {
                    ForEach(members) { m in MemberTab(m: m, on: m.id == selected) { selected = m.id } }
                }
                .padding([.horizontal, .top], 14)
            }
            if let m = members.first(where: { $0.id == selected }) { PetControls(m: m).id(m.id) }
        }
        .frame(width: 340)
    }
}

struct MemberTab: View {
    @AppStorage var name: String
    let m: Member
    let on: Bool
    let pick: () -> Void

    init(m: Member, on: Bool, pick: @escaping () -> Void) {
        self.m = m; self.on = on; self.pick = pick
        _name = AppStorage(wrappedValue: "", "name", store: m.store)
    }

    var body: some View {
        Button(action: pick) {
            VStack(spacing: 2) {
                Image(nsImage: m.face).resizable().interpolation(.high).frame(width: 40, height: 40)
                Text(name.isEmpty ? m.cfg.name : name).font(.caption).lineLimit(1)
            }
            .padding(6).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.05)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct PetControls: View {
    let m: Member
    @AppStorage var name: String           // 비우면 만들 때 지은 이름
    @AppStorage var count: Int
    @AppStorage var size: Double
    @AppStorage var speed: Double
    @AppStorage var walk: Bool
    @AppStorage var sleepWhileWorking: Bool

    init(m: Member) {
        self.m = m
        let d = m.store
        _name = AppStorage(wrappedValue: "", "name", store: d)
        _count = AppStorage(wrappedValue: 1, "count", store: d)
        _size = AppStorage(wrappedValue: 1, "size", store: d)
        _speed = AppStorage(wrappedValue: 1, "speed", store: d)
        _walk = AppStorage(wrappedValue: true, "walk", store: d)
        _sleepWhileWorking = AppStorage(wrappedValue: true, "sleepWhileWorking", store: d)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: m.face).resizable().interpolation(.high).frame(width: 64, height: 64)
                TextField(m.cfg.name, text: $name).font(.title2.bold()).textFieldStyle(.roundedBorder).accessibilityLabel("이름")
                Button("부르기") { Remote.post(Remote.poke, m.id) }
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
        .onChange(of: size) { v in if let f = m.cfg.friend { Member.store(f).set(v, forKey: "size") } }   // 친구끼리는 늘 같은 크기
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
    static let poke = Notification.Name("desktoppet.poke")      // object = 부를 다마고치의 번들 ID
    static let awake = Notification.Name("desktoppet.awake")    // object = 폴더. 리모컨이 열려 있는 동안 1초마다 보낸다
    private let window = NSWindow()
    private var timer: Timer?

    static func post(_ name: Notification.Name, _ object: String) {
        DistributedNotificationCenter.default().postNotificationName(name, object: object, userInfo: nil, deliverImmediately: true)
    }

    init() {
        window.title = "다마고치 리모컨"
        window.styleMask = [.titled, .closable]
        window.level = .floating
        window.isReleasedWhenClosed = false
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.keepAwake() }
    }

    private func keepAwake() { if window.isVisible { Self.post(Self.awake, Member.folder.path) } }

    /// 창을 열면서 꺼져 있는 다마고치도 모두 켠다
    func show() {
        let members = Member.all()
        for m in members {
            if (m.store.string(forKey: "name") ?? "").isEmpty { m.store.set(m.cfg.name, forKey: "name") }   // 이름 칸을 빈칸으로 두지 않기
            if NSRunningApplication.runningApplications(withBundleIdentifier: m.id).isEmpty {
                let c = NSWorkspace.OpenConfiguration()
                c.activates = false
                NSWorkspace.shared.openApplication(at: m.app, configuration: c)
            }
        }
        if !window.isVisible {
            window.contentViewController = NSHostingController(
                rootView: RemoteView(members: members, selected: Bundle.main.bundleIdentifier ?? ""))
            window.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        keepAwake()
    }
}
