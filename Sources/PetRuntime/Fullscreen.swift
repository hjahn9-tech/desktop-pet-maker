// 동영상을 전체화면으로 볼 때 다마고치를 숨기기 위한 확인 (창 위치와 전원 상태만 보므로 권한 필요 없음)
import AppKit
import IOKit.pwr_mgt

enum Fullscreen {
    /// 동영상 재생 중인지: 플레이어와 브라우저는 재생하는 동안 화면이 꺼지지 않게 macOS 에 요청한다
    static var videoPlaying: Bool {
        var out: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsStatus(&out) == kIOReturnSuccess, let d = out?.takeRetainedValue() as? [String: Int] else { return false }
        return (d["PreventUserIdleDisplaySleep"] ?? 0) > 0 || (d["NoDisplaySleepAssertion"] ?? 0) > 0
    }

    /// 이 화면을 꽉 채운 전체화면 창이 있는지. 메뉴바 아래를 채운 최대화 창은 아니다.
    static func covers(_ screen: NSScreen) -> Bool {
        let f = screen.frame
        let top = (NSScreen.screens.first?.frame.maxY ?? f.maxY) - f.maxY      // 창 목록은 왼쪽 위가 원점
        let area = CGRect(x: f.minX, y: top, width: f.width, height: f.height)
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let windows: [(layer: Int, box: CGRect)] = list.compactMap { w in
            guard let layer = w[kCGWindowLayer as String] as? Int, (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let d = w[kCGWindowBounds as String] as? NSDictionary, let b = CGRect(dictionaryRepresentation: d) else { return nil }
            return (layer, b)
        }
        // macOS 전체화면은 메뉴바 자리를 비워 둘 수 있어 크기로는 최대화와 구분이 안 된다. 대신 바탕화면(Finder) 창이 없다.
        let desktop = Int(CGWindowLevelForKey(.desktopIconWindow))
        let onDesktop = windows.contains { $0.layer == desktop && $0.box.intersects(area) }
        let menuBar = f.maxY - screen.visibleFrame.maxY
        return windows.contains { w in
            (0..<20).contains(w.layer)                                         // 20 부터는 Dock·메뉴바
                && w.box.minX <= area.minX && w.box.maxX >= area.maxX && w.box.maxY >= area.maxY
                && w.box.minY <= area.minY + (onDesktop ? 0 : max(menuBar, screen.safeAreaInsets.top))
        }
    }
}
