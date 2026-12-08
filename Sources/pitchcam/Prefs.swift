import AVFoundation
import Foundation

/// Menu bar choices, remembered between launches.
enum Prefs {
    private static let d = UserDefaults.standard
    static let none = "none"

    /// nil = automatic (best camera / system default mic), "none", or a device uniqueID.
    static var cameraID: String? {
        get { d.string(forKey: "camera") }
        set { d.set(newValue, forKey: "camera") }
    }
    static var micID: String? {
        get { d.string(forKey: "mic") }
        set { d.set(newValue, forKey: "mic") }
    }
    static var bubble: CGFloat {
        get { let v = d.double(forKey: "bubble"); return v >= 80 ? v : 220 }
        set { d.set(Double(newValue), forKey: "bubble") }
    }
    static var corner: Corner {
        get { Corner(rawValue: d.string(forKey: "corner") ?? "") ?? .bl }
        set { d.set(newValue.rawValue, forKey: "corner") }
    }
    static var systemAudio: Bool {
        get { d.bool(forKey: "systemAudio") }
        set { d.set(newValue, forKey: "systemAudio") }
    }
    static var countdown: Bool {
        get { d.object(forKey: "countdown") as? Bool ?? true }
        set { d.set(newValue, forKey: "countdown") }
    }

    /// The welcome window was finished or dismissed.
    static var onboarded: Bool {
        get { d.bool(forKey: "onboarded") }
        set { d.set(newValue, forKey: "onboarded") }
    }
    /// Screen Recording was requested; until a restart macOS still reports it as off.
    static var screenRequested: Bool {
        get { d.bool(forKey: "screenRequested") }
        set { d.set(newValue, forKey: "screenRequested") }
    }
    /// Reopen the welcome window on the permissions page after a restart it asked for.
    static var resumeOnboarding: Bool {
        get { d.bool(forKey: "resumeOnboarding") }
        set { d.set(newValue, forKey: "resumeOnboarding") }
    }

    static var settings: RecordSettings {
        var s = RecordSettings()
        s.bubble = bubble
        s.corner = corner
        s.systemAudio = systemAudio
        s.countdown = countdown ? 3 : 0
        return s
    }

    static func camera() -> AVCaptureDevice? {
        let cams = Devices.cameras()
        switch cameraID {
        case none: return nil
        case let id?: return cams.first { $0.uniqueID == id } ?? Devices.bestCamera(cams)
        case nil: return Devices.bestCamera(cams)
        }
    }

    static func microphone() -> AVCaptureDevice? {
        let mics = Devices.microphones()
        switch micID {
        case none: return nil
        case let id?: return mics.first { $0.uniqueID == id } ?? AVCaptureDevice.default(for: .audio)
        case nil: return AVCaptureDevice.default(for: .audio) ?? mics.first
        }
    }
}
