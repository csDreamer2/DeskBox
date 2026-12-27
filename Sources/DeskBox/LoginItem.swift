import AppKit
import DeskBoxCore
import ServiceManagement

/// Consult macOS when the menu opens so changes in System Settings are reflected immediately.
@MainActor
final class LoginItem: NSObject, NSMenuDelegate {
    static let title = "登录时自动启动"
    let item = NSMenuItem(title: LoginItem.title, action: nil, keyEquivalent: "")
    private let isolated: Bool

    init(isolated: Bool) {
        self.isolated = isolated
        super.init()
        item.target = self
        item.action = #selector(toggle)
    }

    static func isLoginLaunch(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
            == keyAELaunchedAsLogInItem
            || event.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem)) != nil
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard !isolated else { return }
        refresh(SMAppService.mainApp.status)
    }

    func refresh(_ status: SMAppService.Status) {
        let approval = status == .requiresApproval
        item.state = approval ? .mixed : (status == .enabled ? .on : .off)
        item.title = approval ? Self.title + "（待允许）…" : Self.title
        item.toolTip = approval ? "在系统设置的登录项中允许 DeskBox。" : "登录 Mac 时恢复桌面盒子，不弹出启动面板。"
    }

    @objc private func toggle() {
        guard !isolated else { return }
        let service = SMAppService.mainApp
        defer { refresh(service.status) }
        do {
            switch service.status {
            case .enabled:
                try service.unregister()
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            default:
                let url = Bundle.main.bundleURL
                guard url.pathExtension == "app",
                    try url.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly == false
                else { throw BoxError("请先把 DeskBox 拖入「应用程序」，再打开安装后的应用设置登录启动。") }
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "无法更改登录启动设置"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "好")
            alert.addButton(withTitle: "打开登录项")
            if alert.runModal() == .alertSecondButtonReturn { SMAppService.openSystemSettingsLoginItems() }
        }
    }
}
