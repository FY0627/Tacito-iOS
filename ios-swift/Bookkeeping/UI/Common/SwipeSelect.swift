import SwiftUI
import UIKit

/// 勾选列表的划选（和「照片」里划着选一样）：手指按着勾那一列上下划，划过的几行一起勾上；
/// 从勾着的那行开始划就是一起取消。往回划，退出来的行变回原样。
struct SwipeSelection<ID: Hashable> {
    /// 每一行在屏幕上的位置
    var frames: [ID: CGRect] = [:]
    private var start: ID?
    /// 开始划之前勾着的
    private var base: Set<ID> = []

    /// 手指从 `from` 划到 `to`（屏幕上的高度），返回现在该勾着的
    mutating func drag(from: CGFloat, to: CGFloat, ids: [ID], selected: Set<ID>) -> Set<ID> {
        if start == nil {
            start = row(at: from, ids: ids)
            base = selected
        }
        guard let start, let first = ids.firstIndex(of: start),
              let end = row(at: to, ids: ids), let last = ids.firstIndex(of: end) else { return selected }
        let crossed = Set(ids[min(first, last)...max(first, last)])
        return base.contains(start) ? base.subtracting(crossed) : base.union(crossed)
    }

    mutating func end() {
        start = nil
        base = []
    }

    /// 那个高度上的行；划出列表算最上面或最下面那行
    private func row(at y: CGFloat, ids: [ID]) -> ID? {
        let shown = ids.filter { frames[$0] != nil }
        return shown.last { frames[$0]!.minY <= y } ?? shown.first
    }
}

/// 勾那一列上的手势：只认上下划，横着划留给系统的返回；在这一列上划时列表不跟着滚
struct SwipeSelectGesture: UIGestureRecognizerRepresentable {
    /// 起点和现在的高度（屏幕坐标）
    let changed: (_ from: CGFloat, _ to: CGFloat) -> Void
    let ended: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: nil)
            return abs(velocity.y) > abs(velocity.x)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            otherGestureRecognizer.view is UIScrollView && otherGestureRecognizer is UIPanGestureRecognizer
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            let y = context.converter.location(in: .global).y
            changed(y - recognizer.translation(in: nil).y, y)
        case .ended, .cancelled, .failed:
            ended()
        default:
            break
        }
    }
}
