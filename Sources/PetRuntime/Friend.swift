// 친구 다마고치: 서로 다른 앱인 두 마리가 위치를 주고받고, 만나면 반가워한다.
// pet.json 의 friend(상대 앱의 번들 ID)가 서로를 가리킬 때만 동작한다.
import AppKit

final class Friend {
    static let position = Notification.Name("desktoppet.position")
    static let me = Bundle.main.bundleIdentifier ?? ""
    private let center = DistributedNotificationCenter.default()
    private var mid: CGFloat = 0
    private var width: CGFloat = 0
    private var heard = Date.distantPast
    private var sent = Date.distantPast
    private var near = false

    /// 상대가 지금 켜져 있는지
    var isHere: Bool { Date().timeIntervalSince(heard) < 6 }

    init(id: String) {
        center.addObserver(forName: Self.position, object: id, queue: .main) { [weak self] n in
            guard let s = self, let x = n.userInfo?["mid"] as? Double, let w = n.userInfo?["width"] as? Double else { return }
            s.mid = x; s.width = w; s.heard = Date()
        }
    }

    func tellPosition(mid: CGFloat, width: CGFloat) {
        guard Date().timeIntervalSince(sent) > 0.25 else { return }
        sent = Date()
        center.postNotificationName(Self.position, object: Self.me,
                                    userInfo: ["mid": Double(mid), "width": Double(width)], deliverImmediately: true)
    }

    /// 방금 만났으면 상대가 있는 방향(-1·1), 아니면 nil. 한 번 만나면 멀어졌다 다시 와야 또 반가워한다.
    func justMet(mid m: CGFloat, width w: CGFloat) -> CGFloat? {
        let gap = abs(mid - m) / ((width + w) / 2)
        if gap > 1.6 { near = false }
        if near || !isHere || gap > 1.1 { return nil }
        near = true
        return mid >= m ? 1 : -1
    }

    /// 1분 30초마다 45초 동안은 가운데 근처로 만나러 가는 시간 (시계 기준이라 둘이 저절로 맞는다)
    static var meetingTime: Bool { Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 90) < 45 }
    /// 가운데의 왼쪽(-1)·오른쪽(1) 옆에서 번갈아 만난다
    static var meetingSide: CGFloat { Int(Date().timeIntervalSince1970 / 90) % 2 == 0 ? -1 : 1 }
}
