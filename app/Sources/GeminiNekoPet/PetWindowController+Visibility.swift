import AppKit
import NekoCore

// 双源显隐状态机、全屏覆盖策略与 WebGL 挂起统一收口
extension PetWindowController {
    func show() {
        syncPanelAndDockVisibility(notifyVisibilityChanged: false)
    }

    /// 切换用户手动隐藏态（由菜单栏或 Carbon 老板键触发）
    func toggleHiddenByUser() {
        let changed = visibilityState.toggleUserHidden()
        applyEffectiveVisibility(changed: changed)
    }

    /// 显式设置用户手动隐藏态
    func setHiddenByUser(_ hidden: Bool) {
        let changed = visibilityState.setUserHidden(hidden)
        applyEffectiveVisibility(changed: changed)
    }

    /// 显式设置全屏自动隐藏态（批次 2.2 全屏检测接入）
    func setHiddenByFullscreen(_ hidden: Bool) {
        let changed = visibilityState.setFullscreenHidden(hidden)
        applyEffectiveVisibility(changed: changed)
    }

    func applyFullscreenOverlayBehavior(autoHideInFullscreen: Bool) {
        let allowOverlay = !autoHideInFullscreen
        petPanel.setAllowFullscreenOverlay(allowOverlay)
        bubblePanel.setAllowFullscreenOverlay(allowOverlay)
        roomEdgeDockController.setAllowFullscreenOverlay(allowOverlay)
    }

    /// 二次启动或主动互动时解除用户手动隐藏（并自动展开贴边耳签，但不破坏全屏自动隐藏）
    func wakeFromUser() {
        let changed = visibilityState.wakeFromUser()
        if isRoomEdgeDocked {
            expandRoomFromEdgeDock()
        }
        applyEffectiveVisibility(changed: changed)
        if isPetPanelShouldBeVisible {
            petPanel.orderFrontRegardless()
            syncBubbleVisibility()
        }
    }

    private func applyEffectiveVisibility(changed: Bool) {
        guard changed else { return }
        syncPanelAndDockVisibility(notifyVisibilityChanged: true)
    }

    /// 统一显隐与 WebGL 挂起收口：严禁绕过此方法单独 orderFront/setSuspendReason，彻底杜绝全屏/老板键/耳签双窗重叠
    func syncPanelAndDockVisibility(notifyVisibilityChanged: Bool, dropIfAirborne: Bool = true) {
        trackingCoordinator.setSuspendReason(.userOrFullscreenHidden, active: visibilityState.isEffectivelyHidden)
        trackingCoordinator.setSuspendReason(.edgeDocked, active: isRoomEdgeDocked)

        if isPetPanelShouldBeVisible {
            petPanel.orderFrontRegardless()
            motionController.setPaused(false, dropIfAirborne: dropIfAirborne)
            startRoomTimerIfNeeded()
            if isCozyRoomActive {
                pushRoomSnapshot()
            }
            syncBubbleVisibility()
        } else {
            toyController.stop()
            roomTimer?.invalidate()
            roomTimer = nil
            motionController.setPaused(true)
            if bubblePanel.parent === petPanel {
                petPanel.removeChildWindow(bubblePanel)
            }
            bubblePanel.orderOut(nil)
            petPanel.orderOut(nil)
        }

        roomEdgeDockController.setVisible(isEdgeDockShouldBeVisible)

        if notifyVisibilityChanged {
            onEffectiveVisibilityChanged?(visibilityState.isEffectivelyHidden)
        }
    }
}
