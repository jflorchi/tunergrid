import CoreGraphics
import Foundation

#if os(iOS)
import MobileVLCKit
#elseif os(tvOS)
import TVVLCKit
#endif

enum StreamMetadataFormatter {
    static func resolutionLabel(for size: CGSize) -> String {
        switch Int(size.height) {
        case 2000...: return "4K"
        case 1060...: return "1080p"
        case 700...: return "720p"
        case 460...: return "480p"
        default: return "\(Int(size.width))x\(Int(size.height))"
        }
    }

    static func fpsString(from media: VLCMedia?) -> String? {
        guard let tracks = media?.tracksInformation else { return nil }
        for item in tracks {
            guard let dict = item as? [AnyHashable: Any] else { continue }

            let isVideo: Bool
            if let value = dict["type"] as? String {
                isVideo = value == "video"
            } else if let value = dict["type"] as? Int {
                isVideo = value == 1
            } else {
                isVideo = false
            }
            guard isVideo else { continue }

            guard let numerator = (dict["video_frame_rate_num"] as? NSNumber)?.intValue,
                  let denominator = (dict["video_frame_rate_den"] as? NSNumber)?.intValue,
                  denominator > 0,
                  numerator > 0 else { continue }

            let fps = Double(numerator) / Double(denominator)
            let rounded = [24.0, 25.0, 30.0, 50.0, 60.0]
                .min(by: { abs($0 - fps) < abs($1 - fps) }) ?? fps.rounded()
            return "\(Int(rounded))fps"
        }
        return nil
    }
}
