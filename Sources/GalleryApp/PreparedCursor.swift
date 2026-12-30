import AppKit
import GalleryCore

struct PreparedFrame {
    let image: CGImage
    let data: Data
}
struct PreparedClip {
    let clip: CursorClip
    let frames: [PreparedFrame]
    let schedule: FrameRunSchedule
    let uniqueImages: Set<ObjectIdentifier>
    let feedbackIndex: Int
    init(clip: CursorClip, frames: [PreparedFrame], motion: Motion = .normal) {
        self.clip = clip; self.frames = frames
        let identities = frames.map { ObjectIdentifier($0.image) }
        schedule = FrameRunSchedule(identities); uniqueImages = Set(identities)
        if motion != .press && motion != .release {
            feedbackIndex = 0
        } else if clip.frameDuration <= 1.0 / 60 {
            feedbackIndex = Self.firstFeedback(in: frames)
        } else {
            // At 30–59 fps only omit an identical resting pose for a
            // one-shot click. Never skip a repeated hold or a distinct pose.
            feedbackIndex = clip.frameDuration <= 1.0 / 30 && !clip.loops(in: motion)
                && frames.count > 1 && frames[0].image !== frames[1].image ? 1 : 0
        }
    }

    // Called at preparation only. A click can start with the resting image
    // followed by a very faint fade. Limit lookahead to three ticks (50 ms),
    // and leave deliberately held openings and slower clips alone.
    private static func firstFeedback(in frames: [PreparedFrame]) -> Int {
        guard frames.count > 1, frames[0].image !== frames[1].image else { return 0 }
        let first = frames[0].image
        // PreparedCursors decodes to tightly packed premultiplied RGBA8.
        guard first.width <= 256, first.height <= 256, first.bytesPerRow == first.width * 4,
              let data = first.dataProvider?.data, let base = CFDataGetBytePtr(data) else { return 1 }
        return withExtendedLifetime(data) {
            for i in 1...min(3, frames.count - 1) {
                let image = frames[i].image
                guard image.width == first.width, image.height == first.height, image.bytesPerRow == first.bytesPerRow,
                      let other = image.dataProvider?.data, CFDataGetLength(other) == CFDataGetLength(data),
                      let bytes = CFDataGetBytePtr(other) else { return i }
                let changed = withExtendedLifetime(other) {
                    for j in 0..<CFDataGetLength(data) where abs(Int(bytes[j]) - Int(base[j])) > 8 { return true }
                    return false
                }
                if changed { return i }
            }
            return 1
        }
    }
}

@MainActor
final class PreparedCursors {
    private var clips: [String: [Motion: PreparedClip]] = [:]
    init(roles: [CursorRole]) throws {
        // Retain decoded images through the frames only. The deduplication
        // table and its keys can go away after preparation.
        var decoded: [Data: CGImage] = [:]
        for role in roles where !role.usesNative {
            var prepared: [Motion: PreparedClip] = [:]
            for motion in Motion.allCases {
                guard let clip = role.clip(motion) else { continue }
                let frames = try clip.frames.map { data -> PreparedFrame in
                    if let cached = decoded[data] { return PreparedFrame(image: cached, data: data) }
                    return try autoreleasepool {
                        let image = try CursorImages.bitmap(data)
                        // Decode before the first click rather than in NSImage's
                        // lazy drawing path on the event delivery thread.
                        guard let context = CGContext(data: nil, width: image.width, height: image.height,
                            bitsPerComponent: 8, bytesPerRow: image.width * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                            throw ThemeError.invalid(L("图像无法解码或像素过大。"))
                        }
                        context.setBlendMode(.copy)
                        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                        guard let raster = context.makeImage() else { throw ThemeError.invalid(L("图像无法解码或像素过大。")) }
                        decoded[data] = raster
                        return PreparedFrame(image: raster, data: data)
                    }
                }
                prepared[motion] = PreparedClip(clip: clip, frames: frames, motion: motion)
            }
            clips[role.id] = prepared
        }
    }
    func clip(role: String, motion: Motion) -> PreparedClip? { clips[role]?[motion] }
}
