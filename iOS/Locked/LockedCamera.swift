import ExtensionKit
import Foundation
import LockedCameraCapture
import SwiftUI

/// A separate process with no app group, network, archive or PhotoKit access.
/// iOS hands the session directory to the app when this extension suspends.
@main
struct ObotokLockedCamera: LockedCameraCaptureExtension {
    var body: some LockedCameraCaptureExtensionScene {
        LockedCameraCaptureUIScene { session in
            NativeCamera(enabled: true, accessory: EmptyView()) { data in
                let directory = session.sessionContentURL
                let milliseconds = Int64(Date().timeIntervalSince1970 * 1_000)
                let name = "\(milliseconds)-\(UUID().uuidString).capture"
                try await Task.detached(priority: .userInitiated) {
                    try data.write(
                        to: directory.appendingPathComponent(name),
                        options: [.atomic, .completeFileProtectionUnlessOpen]
                    )
                }.value
            }
            .preferredColorScheme(.dark)
        }
    }
}
