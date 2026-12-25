// PetRuntime — 다마고치 메이커가 만든 앱 안에서 실제로 화면에 다마고치를 띄우는 실행 파일.
// 같은 앱 번들의 Resources/sheet.png(스프라이트 시트)와 pet.json(설정)을 읽는다.
import AppKit
import SwiftUI

// MARK: - 설정 파일

struct PetConfig: Decodable {
    var name: String
    var cell: Int                // 스프라이트 한 칸 크기(px)
    var smooth: Bool             // true = 부드럽게 확대, false = 도트(픽셀) 그대로
    var facing: String           // 원본 그림이 보는 방향: right / left / front
    var displaySize: Double      // 화면에 보일 기본 크기(pt)
    var messages: [String]       // 클릭했을 때 말풍선 문구
    var features: [String]?      // 켤 기능 이름들 (Features/Feature.swift 의 featureRegistry)
    var friend: String?          // 만나면 반가워할 다마고치의 번들 ID (Friend.swift)
    var friendMessages: [String]?   // 친구를 만났을 때 말풍선
    var home: String?            // 주로 머무는 쪽: left / right / center (없으면 화면 전체). 작업 중엔 그 자리에서 잔다

    var centered: Bool { home == "center" }
}

enum Anim: Int, CaseIterable {
    case idle, walk, happy, sleep
    var frames: Int { [4, 4, 4, 4][rawValue] }
    var interval: Double { [0.40, 0.13, 0.14, 0.70][rawValue] }
}

// MARK: - 사용자 설정 (메뉴바에서 바꿈)

final class Prefs {
    static let d = UserDefaults.standard
    static var sizeFactor: Double {
        get { d.object(forKey: "size") as? Double ?? 1.0 }
        set { d.set(newValue, forKey: "size") }
    }
    static var speed: Double {
        get { d.object(forKey: "speed") as? Double ?? 1.0 }
        set { d.set(newValue, forKey: "speed") }
    }
    static var walk: Bool { d.object(forKey: "walk") as? Bool ?? true }   // 리모컨에서 바꿈
    /// 리모컨에서 바꾼 이름 (없거나 비었으면 nil)
    static var name: String? {
        let n = (d.string(forKey: "name") ?? "").trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? nil : n
    }
    static var count: Int { min(max(d.object(forKey: "count") as? Int ?? 1, 1), 10) }   // 마리 수
    static var sleepWhileWorking: Bool {
        get { d.object(forKey: "sleepWhileWorking") as? Bool ?? true }
        set { d.set(newValue, forKey: "sleepWhileWorking") }
    }
}

// MARK: - 로그인 시 자동 실행 (LaunchAgent)

enum LoginItem {
    static var label: String { Bundle.main.bundleIdentifier ?? "local.desktoppet" }
    static var plist: String { NSHomeDirectory() + "/Library/LaunchAgents/\(label).plist" }
    static var enabled: Bool { FileManager.default.fileExists(atPath: plist) }

    static func launchctl(_ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = Pipe(); p.standardError = Pipe()
        try? p.run(); p.waitUntilExit()
    }

    static func set(_ on: Bool) {
        let domain = "gui/\(getuid())"
        if on {
            let xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0"><dict>
              <key>Label</key><string>\(label)</string>
              <key>ProgramArguments</key>
              <array><string>/usr/bin/open</string><string>-a</string><string>\(Bundle.main.bundlePath)</string></array>
              <key>RunAtLoad</key><true/>
            </dict></plist>
            """
            try? FileManager.default.createDirectory(atPath: (plist as NSString).deletingLastPathComponent,
                                                     withIntermediateDirectories: true)
            try? xml.write(toFile: plist, atomically: true, encoding: .utf8)
            launchctl(["bootstrap", domain, plist])
        } else {
            launchctl(["bootout", "\(domain)/\(label)"])
            try? FileManager.default.removeItem(atPath: plist)
        }
    }
}

// MARK: - 펫 그리는 뷰 (클릭·드래그)

final class PetView: NSView {
    let sprite = CALayer()
    var onClick: (() -> Void)?
    var onDrag: ((CGFloat) -> Void)?
    var onDragEnd: (() -> Void)?
    private var downAt = NSPoint.zero
    private var grab: CGFloat = 0
    private var dragged = false

    init(frame: NSRect, smooth: Bool) {
        super.init(frame: frame)
        wantsLayer = true
        sprite.magnificationFilter = smooth ? .linear : .nearest
        sprite.minificationFilter = smooth ? .linear : .nearest
        layer?.addSublayer(sprite)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        sprite.frame = bounds
        CATransaction.commit()
    }

    func show(_ img: CGImage, flipped: Bool) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        sprite.contents = img
        sprite.transform = flipped ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity
        CATransaction.commit()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) {
        downAt = NSEvent.mouseLocation
        grab = downAt.x - (window?.frame.minX ?? 0)
        dragged = false
    }
    override func mouseDragged(with e: NSEvent) {
        let p = NSEvent.mouseLocation
        if abs(p.x - downAt.x) > 4 { dragged = true }
        if dragged { onDrag?(p.x - grab) }
    }
    override func mouseUp(with e: NSEvent) {
        if dragged { onDragEnd?() } else { onClick?() }
    }
}

// MARK: - 말풍선

final class Bubble {
    let window: NSPanel
    private var hideAt = Date.distantPast

    init() {
        window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .statusBar
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
    }

    func say(_ text: String, above petFrame: NSRect) {
        let view = NSHostingView(rootView:
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.black.opacity(0.85))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.black.opacity(0.15)))
                .fixedSize()
                .padding(4))
        let size = view.fittingSize
        window.contentView = view
        window.setContentSize(size)
        follow(petFrame)
        window.orderFrontRegardless()
        hideAt = Date().addingTimeInterval(3)
    }

    func follow(_ petFrame: NSRect) {
        guard window.isVisible else { return }
        let s = window.frame.size
        var x = petFrame.midX - s.width / 2
        if let scr = NSScreen.main?.visibleFrame { x = min(max(x, scr.minX), scr.maxX - s.width) }
        window.setFrameOrigin(NSPoint(x: x.rounded(), y: petFrame.maxY - 4))
    }

    func tick() {
        if window.isVisible && Date() > hideAt { window.orderOut(nil) }
    }
}

// MARK: - 알림 말풍선 (❗ + 숫자)

struct BadgeView: View {
    let text: String
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text("!")
                    .font(.system(size: 12, weight: .black))
                    .foregroundStyle(.white)
                    .frame(width: 17, height: 17)
                    .background(Circle().fill(Color(red: 0.93, green: 0.23, blue: 0.27)))
                Text(text)
                    .font(.system(size: 13, weight: .heavy).monospacedDigit())
                    .foregroundStyle(Color.black.opacity(0.85))
            }
            .padding(.leading, 5).padding(.trailing, 8).padding(.vertical, 4)
            .background(Capsule().fill(Color.white))
            .overlay(Capsule().stroke(Color.black.opacity(0.25), lineWidth: 1))
            Triangle().fill(Color.white).frame(width: 10, height: 6).offset(y: -1)   // 말풍선 꼬리
        }
        .padding(2)
        .fixedSize()
    }
}

struct Triangle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

final class BadgeHost: NSHostingView<BadgeView> {
    var onClick: () -> Void = {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseUp(with event: NSEvent) { onClick() }
}

/// 머리 위에 떠 있는 알림 말풍선. 누르면 다마고치를 누른 것과 같다.
final class Badge {
    let window: NSPanel
    private(set) var text: String?
    var onClick: () -> Void = {}

    init() {
        window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        window.hidesOnDeactivate = false
    }

    /// text 가 nil 이면 숨김. anchor = 말풍선 꼬리가 가리킬 지점
    func update(_ t: String?, anchor: NSPoint) {
        guard let t = t else {
            if window.isVisible { window.orderOut(nil) }
            text = nil
            return
        }
        if t != text {
            text = t
            let host = BadgeHost(rootView: BadgeView(text: t))
            host.onClick = { [weak self] in self?.onClick() }
            window.contentView = host
            window.setContentSize(host.fittingSize)
        }
        let s = window.frame.size
        window.setFrameOrigin(NSPoint(x: (anchor.x - s.width / 2).rounded(), y: anchor.y.rounded()))
        if !window.isVisible { window.orderFrontRegardless() }
    }
}

// MARK: - 다마고치

final class Pet {
    let cfg: PetConfig
    let rows: [[CGImage]]
    let window: NSPanel
    let view: PetView
    let bubble = Bubble()
    var x: CGFloat = 0
    var dir: CGFloat = 1
    var anim = Anim.idle
    var frame = 0
    var clock = 0.0
    var until = Date()
    var dragging = false
    var features: [PetFeature] = []
    var showsBadge = true         // ❗ 알림은 첫째만 띄운다
    let popover = NSPopover()
    let badge = Badge()
    private var lastBadge: String?
    var friend: Friend?           // 첫째만 가진다
    var slot: CGFloat = 0         // center 일 때 여러 마리를 나란히 세우는 자리 (가운데가 0)
    var hidden = false {          // 전체화면 동영상을 볼 때
        didSet {
            guard hidden != oldValue else { return }
            if hidden { popover.performClose(nil) }
            for w in [window, bubble.window, badge.window] { w.alphaValue = hidden ? 0 : 1 }
            for w in [window, badge.window] { w.ignoresMouseEvents = hidden }
        }
    }
    var resting = false           // 작업 중이라 제자리(home)로 가서 자는 중

    var size: CGFloat { CGFloat((cfg.displaySize * Prefs.sizeFactor).rounded()) }
    var screen: NSRect { (window.screen ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame }

    init(cfg: PetConfig, rows: [[CGImage]]) {
        self.cfg = cfg
        self.rows = rows
        let sz = CGFloat((cfg.displaySize * Prefs.sizeFactor).rounded())
        window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: sz, height: sz),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        window.hidesOnDeactivate = false
        view = PetView(frame: NSRect(x: 0, y: 0, width: sz, height: sz), smooth: cfg.smooth)
        window.contentView = view
        view.onClick = { [weak self] in self?.clicked() }
        badge.onClick = { [weak self] in self?.clicked() }
        view.onDrag = { [weak self] nx in self?.dragging = true; self?.x = nx; self?.place() }
        view.onDragEnd = { [weak self] in self?.dragging = false; self?.set(.idle, 0.6) }
        x = screen.minX + screen.width * CGFloat.random(in: 0.2...0.8)
        if cfg.centered { x = screen.midX - size / 2 }
        else if cfg.home != nil { x = cfg.home == "left" ? screen.minX : screen.maxX }   // place() 가 화면 안으로 맞춘다
        place()
        window.orderFrontRegardless()
    }

    /// 걸어 다닐 범위(x). 친구와 만날 시간이면 화면 가운데 한 점.
    var range: ClosedRange<CGFloat> {
        let s = screen, end = max(s.minX, s.maxX - size)
        guard let home = cfg.home else { return s.minX...end }
        if cfg.centered {
            let spot = min(max(s.midX - size / 2 + slot * size, s.minX), end)
            let room = resting ? 0 : s.width * 0.25          // 평소엔 화면 가운데 절반을 돌아다닌다
            return max(spot - room, s.minX)...min(spot + room, end)
        }
        let left = home == "left"
        if resting { return left ? s.minX...s.minX : end...end }
        if meeting {
            // 정중앙에 있는 다마고치와 겹치지 않게 그 옆에서
            let spot = s.midX - size / 2 + (Friend.meetingSide * 1.7 + (left ? -0.45 : 0.45)) * size
            return spot...spot
        }
        let room = min(s.width * 0.25, end - s.minX)
        return left ? s.minX...(s.minX + room) : (end - room)...end
    }
    var meeting: Bool { !resting && friend?.isHere == true && Friend.meetingTime }

    func place() {
        let s = screen
        x = min(max(x, s.minX), s.maxX - window.frame.width)
        window.setFrameOrigin(NSPoint(x: x.rounded(), y: s.minY))
        bubble.follow(window.frame)
    }

    func resize() {
        window.setContentSize(NSSize(width: size, height: size))
        place()
    }

    /// 화면에서 치우기 (마리 수를 줄일 때)
    func remove() {
        popover.performClose(nil)
        bubble.window.orderOut(nil)
        window.orderOut(nil)
    }

    func set(_ a: Anim, _ seconds: Double) {
        anim = a; frame = 0; clock = 0
        until = Date().addingTimeInterval(seconds)
    }

    /// 원본 그림의 방향을 고려해, 지금 걷는 방향으로 보이게 뒤집을지
    var flipped: Bool {
        if anim == .sleep { return false }     // Zzz 글자가 뒤집히지 않게
        switch cfg.facing {
        case "left": return dir > 0
        case "front": return false
        default: return dir < 0
        }
    }

    func clicked() {
        if popover.isShown { popover.performClose(nil); return }
        if features.isEmpty { greet(); return }
        set(.happy, 1.4)
        // 기능이 있으면 패널을 연다 (열면 「확인했음」 → ❗ 말풍선 지움)
        features.forEach { $0.refresh(); $0.markSeen() }
        if popover.contentViewController == nil {
            popover.behavior = .transient
            popover.contentSize = NSSize(width: 340, height: 480)
            popover.contentViewController = NSHostingController(rootView: FeaturesPanel(features: features))
        }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
    }

    /// 폴짝 뛰며 인사말
    func greet() {
        set(.happy, 1.4)
        if let m = cfg.messages.filter({ !$0.isEmpty }).randomElement() { bubble.say(m, above: window.frame) }
    }

    /// 친구를 만났을 때: 마주 보고 폴짝
    func meet(toward d: CGFloat) {
        dir = d
        set(.happy, 3)
        if let m = cfg.friendMessages?.randomElement() { bubble.say(m, above: window.frame) }
    }

    /// 기능이 알려 줄 게 있으면 폴짝 뛰며 말풍선
    func notify(_ text: String) {
        set(.happy, 1.4)
        bubble.say(text, above: window.frame)
    }

    /// 기능들의 ❗ 알림을 모아 머리 위에 띄운다. 새로 뜨거나 바뀌면 폴짝 뛴다.
    func updateBadge() {
        guard showsBadge else { return }
        let parts = features.compactMap { $0.badge }
        let t = parts.isEmpty ? nil : parts.joined(separator: " · ")
        if let t = t, t != lastBadge, !dragging { set(.happy, 1.4) }
        lastBadge = t
        let head: CGFloat = anim == .sleep ? 0.62 : 0.82     // 잘 때는 납작해서 낮게
        badge.update(t, anchor: NSPoint(x: x + size / 2, y: screen.minY + size * head))
    }

    func tick(dt: Double, working: Bool) {
        if window.frame.width != size { resize() }     // 리모컨은 다른 앱일 수도 있어 설정값을 보고 맞춘다
        bubble.tick()
        updateBadge()
        if let f = friend {
            f.tellPosition(mid: window.frame.midX, width: size)
            if !dragging, !popover.isShown, let d = f.justMet(mid: window.frame.midX, width: size) { meet(toward: d) }
        }
        resting = working && cfg.home != nil
        let r = range
        let away = x < r.lowerBound || x > r.upperBound
        let reacting = anim == .happy && Date() < until
        if dragging || reacting || popover.isShown {
            // 반응·드래그 중에는 그대로
        } else if working && !away {
            if anim != .sleep { set(.sleep, 1e9) }
        } else if anim == .sleep {   // 작업이 끝났거나 리모컨이 열려서 깨어남
            set(.idle, 1.0)
        } else if !Prefs.walk && !resting {
            if anim != .idle { set(.idle, 1.0) }
        } else if away {   // 집이나 만날 곳으로 가는 중
            dir = x < r.lowerBound ? 1 : -1
            if anim != .walk { set(.walk, 1) }
        } else if meeting {                                // 도착해서 친구 쪽을 보고 기다림
            dir = cfg.home == "left" ? 1 : -1
            if anim != .idle { set(.idle, 1.0) }
        } else if Date() > until {
            if anim == .walk && Double.random(in: 0...1) < 0.35 {
                set(.idle, Double.random(in: 1.5...4))
            } else {
                if anim != .walk && Double.random(in: 0...1) < 0.35 { dir = -dir }
                set(.walk, Double.random(in: 4...10))
            }
        }
        if anim == .walk && !dragging {
            let old = x
            x += dir * 0.35 * size * CGFloat(Prefs.speed) * CGFloat(dt) * (resting ? 4 : 1)   // 작업을 시작하면 얼른 비켜 준다
            if old <= r.upperBound && x >= r.upperBound { x = r.upperBound; dir = -1 }
            else if old >= r.lowerBound && x <= r.lowerBound { x = r.lowerBound; dir = 1 }
            place()
        }
        clock += dt
        if clock >= anim.interval { clock = 0; frame = (frame + 1) % anim.frames }
        let row = rows[anim.rawValue]
        view.show(row[min(frame, row.count - 1)], flipped: flipped)
    }
}

// MARK: - 앱

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var pet: Pet!                 // 첫째: 알림·메뉴를 맡는다
    var extras: [Pet] = []        // 리모컨에서 늘린 나머지
    var pets: [Pet] { [pet] + extras }
    var status: NSStatusItem!
    lazy var remote = Remote()
    var awakeUntil = Date.distantPast     // 리모컨이 열려 있는 동안엔 깨어 있기
    var last = CACurrentMediaTime()
    var working = true

    func applicationDidFinishLaunching(_ n: Notification) {
        guard let cu = Bundle.main.url(forResource: "pet", withExtension: "json"),
              let data = try? Data(contentsOf: cu),
              let cfg = try? JSONDecoder().decode(PetConfig.self, from: data),
              let su = Bundle.main.url(forResource: "sheet", withExtension: "png"),
              let src = CGImageSourceCreateWithURL(su as CFURL, nil),
              let sheet = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            let a = NSAlert()
            a.messageText = "다마고치 파일(sheet.png, pet.json)을 찾지 못했습니다"
            a.runModal()
            NSApp.terminate(nil)
            return
        }
        let c = cfg.cell
        let rows: [[CGImage]] = Anim.allCases.map { a in
            (0..<a.frames).compactMap { sheet.cropping(to: CGRect(x: $0 * c, y: a.rawValue * c, width: c, height: c)) }
        }
        pet = Pet(cfg: cfg, rows: rows)
        // 기능 켜기: 각자 주기마다 새로 고침, 15초마다 알릴 거리 확인
        pet.features = (cfg.features ?? []).compactMap { featureRegistry[$0]?() }
        for f in pet.features {
            Timer.scheduledTimer(withTimeInterval: f.refreshInterval, repeats: true) { _ in f.refresh() }
        }
        if !pet.features.isEmpty {
            Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
                guard let p = self?.pet else { return }
                for f in p.features { if let msg = f.takeAttention() { p.notify(msg); break } }
            }
        }
        if let id = cfg.friend {
            pet.friend = Friend(id: id)
        }
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: Remote.poke, object: Friend.me, queue: .main) { [weak self] _ in self?.pets.forEach { $0.greet() } }
        center.addObserver(forName: Remote.awake, object: Member.folder.path, queue: .main) { [weak self] _ in
            self?.awakeUntil = Date().addingTimeInterval(3)
        }
        buildMenu()
        if CommandLine.arguments.contains("--badge-demo") {   // 확인용: ❗ 말풍선 모양 미리보기
            pet.features.append(DemoBadgeFeature())
        }
        if CommandLine.arguments.contains("--open-panel") {   // 확인용: 시작 3초 뒤 클릭한 것처럼
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.pet.clicked() }
        }
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let s = self, let screen = s.pet.window.screen ?? NSScreen.main else { return }
            // 한 번 숨으면 영상을 멈춰도 전체화면이 끝날 때까지 숨어 있는다
            let hide = (s.pet.hidden || Fullscreen.videoPlaying) && Fullscreen.covers(screen)
            s.pets.forEach { $0.hidden = hide }
        }
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
    }

    /// 마지막 키보드·마우스 입력 뒤로 흐른 초 (권한 필요 없음)
    var idleSeconds: Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    func tick() {
        let now = CACurrentMediaTime()
        let dt = min(0.1, now - last)
        last = now
        let idle = idleSeconds
        if working, idle >= 5 { working = false } else if !working, idle < 1 { working = true }
        let sleepy = Prefs.sleepWhileWorking && Date() > awakeUntil
        syncCount()
        for p in pets { p.tick(dt: dt, working: sleepy && working) }
    }

    /// 설정한 마리 수에 맞춰 늘리거나 줄인다
    func syncCount() {
        while pets.count < Prefs.count {
            let p = Pet(cfg: pet.cfg, rows: pet.rows)
            p.features = pet.features
            p.showsBadge = false
            p.dir = Bool.random() ? 1 : -1
            extras.append(p)
        }
        while pets.count > Prefs.count { extras.removeLast().remove() }
        for (i, p) in pets.enumerated() { p.slot = CGFloat(i) - CGFloat(pets.count - 1) / 2 }
    }

    func buildMenu() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let f = pet.rows.first?.first {
            status.button?.image = NSImage(cgImage: f, size: NSSize(width: 20, height: 20))
        } else {
            status.button?.title = "🐾"
        }
        let m = NSMenu()
        m.addItem(withTitle: pet.features.isEmpty ? "\(pet.cfg.name)에게 말 걸기" : "패널 열기 (\(pet.features.map { $0.title }.joined(separator: "·")))",
                  action: #selector(poke), keyEquivalent: "")
        m.addItem(withTitle: "리모컨 열기", action: #selector(openRemote), keyEquivalent: "")
        m.addItem(.separator())
        for (t, v) in [("작게", 0.7), ("보통", 1.0), ("크게", 1.4)] {
            let i = NSMenuItem(title: "크기: \(t)", action: #selector(pickSize(_:)), keyEquivalent: "")
            i.representedObject = v
            i.state = abs(Prefs.sizeFactor - v) < 0.01 ? .on : .off
            m.addItem(i)
        }
        m.addItem(.separator())
        for (t, v) in [("느리게", 0.6), ("보통", 1.0), ("빠르게", 1.6)] {
            let i = NSMenuItem(title: "걷는 속도: \(t)", action: #selector(pickSpeed(_:)), keyEquivalent: "")
            i.representedObject = v
            i.state = abs(Prefs.speed - v) < 0.01 ? .on : .off
            m.addItem(i)
        }
        m.addItem(.separator())
        let s = NSMenuItem(title: "키보드·마우스 쓰는 동안 잠자기", action: #selector(toggleSleep(_:)), keyEquivalent: "")
        s.state = Prefs.sleepWhileWorking ? .on : .off
        m.addItem(s)
        let l = NSMenuItem(title: "로그인할 때 자동으로 켜기", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        l.state = LoginItem.enabled ? .on : .off
        m.addItem(l)
        m.addItem(.separator())
        m.addItem(withTitle: "\(pet.cfg.name) 종료", action: #selector(quit), keyEquivalent: "q")
        for i in m.items { i.target = self }
        m.delegate = self
        status.menu = m
    }

    /// 리모컨에서 바꾼 값도 메뉴 체크 표시에 맞춘다
    func menuWillOpen(_ m: NSMenu) {
        let name = Prefs.name ?? pet.cfg.name
        for i in m.items {
            if i.action == #selector(poke), pet.features.isEmpty { i.title = "\(name)에게 말 걸기" }
            if i.action == #selector(quit) { i.title = "\(name) 종료" }
            if i.action == #selector(pickSize(_:)) { i.state = abs(Prefs.sizeFactor - (i.representedObject as! Double)) < 0.01 ? .on : .off }
            if i.action == #selector(pickSpeed(_:)) { i.state = abs(Prefs.speed - (i.representedObject as! Double)) < 0.01 ? .on : .off }
            if i.action == #selector(toggleSleep(_:)) { i.state = Prefs.sleepWhileWorking ? .on : .off }
        }
    }

    /// 바탕화면 리모컨이 여는 desktoppet://remote
    func application(_ application: NSApplication, open urls: [URL]) { DispatchQueue.main.async { self.openRemote() } }

    private func check(_ sender: NSMenuItem, group: Selector) {
        sender.menu?.items.filter { $0.action == group }.forEach { $0.state = $0 == sender ? .on : .off }
    }

    @objc func openRemote() { remote.show() }
    @objc func poke() { pet.clicked() }
    @objc func pickSize(_ s: NSMenuItem) {
        Prefs.sizeFactor = s.representedObject as? Double ?? 1
        check(s, group: #selector(pickSize(_:)))
        if let f = pet.cfg.friend { Member.store(f).set(Prefs.sizeFactor, forKey: "size") }   // 친구끼리는 늘 같은 크기
    }
    @objc func pickSpeed(_ s: NSMenuItem) {
        Prefs.speed = s.representedObject as? Double ?? 1
        check(s, group: #selector(pickSpeed(_:)))
    }
    @objc func toggleSleep(_ s: NSMenuItem) {
        Prefs.sleepWhileWorking.toggle()
        s.state = Prefs.sleepWhileWorking ? .on : .off
    }
    @objc func toggleLogin(_ s: NSMenuItem) {
        LoginItem.set(!LoginItem.enabled)
        s.state = LoginItem.enabled ? .on : .off
    }
    @objc func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

/// 확인용(--badge-demo): 항상 ❗ 3 을 띄우는 가짜 기능
final class DemoBadgeFeature: PetFeature {
    static let id = "demo-badge"
    let title = "데모"
    let refreshInterval: TimeInterval = 3600
    func refresh() {}
    func takeAttention() -> String? { nil }
    func makePanel() -> AnyView { AnyView(Text("❗ 말풍선 데모").padding()) }
    var badge: String? { "3" }
}
