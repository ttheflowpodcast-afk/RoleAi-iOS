import Foundation

// A pure policy that is tested without invoking iOS permission dialogs.
enum CallPermissionPreflight: Equatable {
    case ignore, inactive, missingPurpose, openSettings, request

    static func decide(isActive: Bool, isRequesting: Bool, isGranted: Bool,
                       isUndetermined: Bool, purpose: String?) -> Self {
        guard !isRequesting, !isGranted else { return .ignore }
        guard isActive else { return .inactive }
        guard isUndetermined else { return .openSettings }
        guard let purpose, !purpose.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .missingPurpose
        }
        return .request
    }
}
