import AVFoundation
import Foundation

enum PlaybackAudioSession {
    static func activate() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
        } catch {
            NSLog("TunerGrid audio session activation failed: %@", String(describing: error))
        }
    }

    static func deactivate() {
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        } catch {
            NSLog("TunerGrid audio session deactivation failed: %@", String(describing: error))
        }
    }

    static func startMonitoring(onResume: @escaping @Sendable @MainActor () -> Void) {
        let center = NotificationCenter.default
        center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { note in
            guard
                let typeValue = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                typeValue == AVAudioSession.InterruptionType.ended.rawValue,
                let optsValue = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt,
                AVAudioSession.InterruptionOptions(rawValue: optsValue).contains(.shouldResume)
            else { return }
            activate()
            Task { @MainActor in onResume() }
        }
        center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { _ in
            // Accept new route silently; VLC handles re-render
        }
    }
}
