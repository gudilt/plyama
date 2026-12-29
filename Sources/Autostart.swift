import AppKit
import ServiceManagement

/// Запуск вместе с маком. Видно и в системных настройках: Основные → Объекты входа.
enum Autostart {
    static var on: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ want: Bool) {
        do { if want { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { NSLog("Monobrow: автозапуск не переключился: \(error)") }
        if want, SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }     // мак просит подтвердить руками
    }

    /// Включаем сами один раз, при первом запуске из «Программ». Дальше решает переключатель.
    static func firstRun() {
        guard Bundle.main.bundlePath.hasPrefix("/Applications/"), !UserDefaults.standard.bool(forKey: "autostartSet") else { return }
        UserDefaults.standard.set(true, forKey: "autostartSet")
        set(true)
        NSLog("Monobrow: автозапуск %@", on ? "включён" : "не включился")
    }

    /// Нас запустил сам мак при входе, а не человек.
    static var byLogin: Bool { NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem }
}
