import CloudKit
import SwiftUI
import UIKit

/// SwiftUI scenes receive invitations in connection options on launch, or on
/// their existing window scene after launch. Neither path turns on photo upload.
@MainActor
final class FamilyAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        configurationForConnecting session: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = FamilyWindowSceneDelegate.self
        return configuration
    }
}

@MainActor
final class FamilyWindowSceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        if let invitation = connectionOptions.cloudKitShareMetadata {
            FamilyStore.shared.receive(invitation)
        } else if let shortcut = connectionOptions.shortcutItem {
            _ = route(shortcut)
        }
    }

    func windowScene(
        _ windowScene: UIWindowScene,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(route(shortcutItem))
    }

    private func route(_ shortcut: UIApplicationShortcutItem) -> Bool {
        guard let action = shortcut.type.components(separatedBy: ".").last,
              ["capture", "search", "due", "family"].contains(action) else { return false }
        ObotokEntry.request(action)
        return true
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        FamilyStore.shared.receive(metadata)
    }
}

struct FamilyParticipants: UIViewControllerRepresentable {
    let share: CKShare
    let container: CKContainer
    let complete: (Error?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(complete: complete) }

    func makeUIViewController(context: Context) -> UICloudSharingController {
        let controller = UICloudSharingController(share: share, container: container)
        controller.availablePermissions = [.allowPrivate, .allowReadOnly, .allowReadWrite]
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: UICloudSharingController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, UICloudSharingControllerDelegate {
        private let complete: (Error?) -> Void

        init(complete: @escaping (Error?) -> Void) { self.complete = complete }

        func itemTitle(for csc: UICloudSharingController) -> String? { "Obotokの家族" }
        func cloudSharingControllerDidSaveShare(_ csc: UICloudSharingController) { complete(nil) }
        func cloudSharingControllerDidStopSharing(_ csc: UICloudSharingController) { complete(nil) }
        func cloudSharingController(_ csc: UICloudSharingController, failedToSaveShareWithError error: Error) {
            complete(error)
        }
    }
}

struct FamilyExport: UIViewControllerRepresentable {
    let photo: UIImage

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [photo], applicationActivities: nil)
        controller.excludedActivityTypes = [.saveToCameraRoll]
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
