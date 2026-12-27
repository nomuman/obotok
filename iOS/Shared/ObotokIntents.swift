import AppIntents

/// This exact type belongs to all three targets. iOS chooses the secure capture
/// extension while locked. Only the unlocked app navigates its existing window.
struct ObotokCaptureIntent: CameraCaptureIntent {
    static let title: LocalizedStringResource = "カメラを開く"

    @MainActor
    func perform() async throws -> some IntentResult {
        ObotokEntry.request("capture")
        return .result()
    }
}

#if OBOTOK_APP
struct ObotokSearchIntent: AppIntent {
    static let title: LocalizedStringResource = "撮ったものを探す"
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @MainActor
    func perform() async throws -> some IntentResult {
        ObotokEntry.request("search")
        return .result()
    }
}

struct ObotokDueIntent: AppIntent {
    static let title: LocalizedStringResource = "期限を確認"
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @MainActor
    func perform() async throws -> some IntentResult {
        ObotokEntry.request("due")
        return .result()
    }
}

struct ObotokFamilyIntent: AppIntent {
    static let title: LocalizedStringResource = "共有を開く"
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @MainActor
    func perform() async throws -> some IntentResult {
        ObotokEntry.request("family")
        return .result()
    }
}

struct ObotokShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ObotokCaptureIntent(),
            phrases: ["\(.applicationName)で撮る", "\(.applicationName)のカメラを開く"],
            shortTitle: "撮る",
            systemImageName: "camera.fill"
        )
        AppShortcut(
            intent: ObotokSearchIntent(),
            phrases: ["\(.applicationName)で探す"],
            shortTitle: "探す",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: ObotokDueIntent(),
            phrases: ["\(.applicationName)で期限を確認"],
            shortTitle: "期限を確認",
            systemImageName: "calendar"
        )
        AppShortcut(
            intent: ObotokFamilyIntent(),
            phrases: ["\(.applicationName)で共有を開く", "\(.applicationName)で家族の共有を開く"],
            shortTitle: "共有",
            systemImageName: "person.2"
        )
    }
}
#endif
