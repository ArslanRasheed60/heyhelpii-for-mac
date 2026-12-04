import ApplicationServices
import Contacts
import EventKit
import Foundation
import Photos

/// Read-only status queries; none of these prompts (`askUserIfNeeded` false). Not run by any test, because the status
/// calls touch the real system.
public struct SystemAgentPermissionProbe: AgentPermissionProbing {
    public init() {}

    public func dataStatus(id: String) async -> AgentPermissionStatus {
        switch id {
        case "contacts":
            switch CNContactStore.authorizationStatus(for: .contacts) {
            case .authorized: return .granted
            case .denied, .restricted: return .denied
            case .notDetermined: return .notDetermined
            default: return .unknown
            }
        case "calendar": return Self.map(EKEventStore.authorizationStatus(for: .event))
        case "reminders": return Self.map(EKEventStore.authorizationStatus(for: .reminder))
        case "photos":
            switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
            case .authorized, .limited: return .granted
            case .denied, .restricted: return .denied
            case .notDetermined: return .notDetermined
            @unknown default: return .unknown
            }
        default: return .unknown
        }
    }

    public func automationStatus(bundleID: String) async -> AgentPermissionStatus {
        guard let descriptor = NSAppleEventDescriptor(bundleIdentifier: bundleID).aeDesc else { return .unknown }
        let status = AEDeterminePermissionToAutomateTarget(descriptor, typeWildCard, typeWildCard, false)
        switch Int(status) {
        case Int(noErr): return .granted
        case Int(errAEEventNotPermitted): return .denied
        case Int(errAEEventWouldRequireUserConsent): return .notDetermined
        default: return .unknown
        }
    }

    private static func map(_ status: EKAuthorizationStatus) -> AgentPermissionStatus {
        switch status {
        case .fullAccess, .writeOnly: return .granted
        case .denied, .restricted: return .denied
        case .notDetermined: return .notDetermined
        @unknown default: return .unknown
        }
    }
}
