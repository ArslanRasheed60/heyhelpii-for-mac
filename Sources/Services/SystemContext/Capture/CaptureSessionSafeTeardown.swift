import Foundation

/// The session operations teardown needs. `AVCaptureSession` conforms in `Live/LiveMicrophoneTest.swift`.
public protocol TeardownCaptureSession: AnyObject {
    var teardownConnections: [AnyObject] { get }
    var teardownInputs: [AnyObject] { get }
    var teardownOutputs: [AnyObject] { get }
    func teardownRemoveInput(_ input: AnyObject)
    func teardownRemoveOutput(_ output: AnyObject)
}

/// Call inside begin/commitConfiguration. Connections, inputs and outputs outlive the change by 3.0 s.
public enum CaptureSessionSafeTeardown {
    public static let deferredReleaseSeconds = 3.0
    public static let queueLabel = "com.devfamz.helpii.CaptureSessionSafeTeardown.deferredRelease"
    private static let queue = DispatchQueue(label: queueLabel)

    public static func teardown(_ session: TeardownCaptureSession,
                                deferRelease: (([AnyObject]) -> Void)? = nil) {
        let inputs = session.teardownInputs, outputs = session.teardownOutputs
        let retained = session.teardownConnections + inputs + outputs
        inputs.forEach(session.teardownRemoveInput)
        outputs.forEach(session.teardownRemoveOutput)
        guard !retained.isEmpty else { return }
        if let deferRelease { deferRelease(retained); return }
        let held = NSMutableArray(array: retained)
        queue.asyncAfter(deadline: .now() + deferredReleaseSeconds) { held.removeAllObjects() }
    }
}
