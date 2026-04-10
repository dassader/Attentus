import AVFAudio
import CoreGraphics

enum RecordingPermissionValidator {
    static func validateCapturePermissions() throws {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            break
        case .denied:
            throw RecordingControllerError.microphoneAccessDenied
        case .undetermined:
            throw RecordingControllerError.microphoneAccessMissing
        @unknown default:
            throw RecordingControllerError.microphoneAccessMissing
        }

        guard CGPreflightScreenCaptureAccess() else {
            throw RecordingControllerError.screenRecordingAccessMissing
        }
    }
}
