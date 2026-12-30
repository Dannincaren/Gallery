import Foundation
import AppKit
import GalleryCore

final class RegressionTests {
    func testPixelArtOverridesSmoothingAcrossPreviewsAndExport() throws {
        let bytes: [UInt8] = [0, 0, 0, 255, 255, 255, 255, 255, 255, 255, 255, 255, 0, 0, 0, 255]
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let bitmap = CGImage(width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let data = try CursorImages.png(bitmap)
        let clip = CursorClip(frames: [data, data], frameDuration: 0.12, width: 17, height: 17, hotX: 3, hotY: 4)
        var theme = GalleryTheme(name: "Pixel", roles: [CursorRole(id: "com.apple.coregraphics.Arrow", name: "Arrow", clips: ["normal": clip])])
        let id = UUID().uuidString, smooth = ThemeLibrary.thumbnails(id: id, theme: theme, previous: nil)
        theme.appearance.pixelArt = true
        expectEqual(theme.appearance.smoothEdges, true)
        expectEqual(theme.appearance.effectiveSmoothEdges, false)
        let pixel = ThemeLibrary.thumbnails(id: id, theme: theme, previous: smooth)
        expectFalse(pixel.coverKey == smooth.coverKey)
        expectFalse(pixel.roles[0].thumbnailKey == smooth.roles[0].thumbnailKey)
        expectEqual(ThemeLibrary.thumbnails(id: id, theme: theme, previous: pixel), pixel)
        var sharp = theme; sharp.appearance = CursorAppearance(smoothEdges: false)
        let sharpPreview = ThemeLibrary.thumbnails(id: id, theme: sharp, previous: nil)
        expectEqual(pixel.cover, sharpPreview.cover); expectEqual(pixel.roles[0].thumbnail, sharpPreview.roles[0].thumbnail)
        let aligned = clip.scaled(by: 1.85).alignedToPixels()
        expectFalse(try CursorImages.capeDictionary(aligned, smoothEdges: true)["Representations"] as! [Data] ==
                    CursorImages.capeDictionary(aligned, smoothEdges: false)["Representations"] as! [Data])
        expectEqual(try CursorImages.capeDictionary(aligned, smoothEdges: theme.appearance.effectiveSmoothEdges)["Representations"] as! [Data],
                    try CursorImages.capeDictionary(aligned, smoothEdges: false)["Representations"] as! [Data])
        var pixelShadow = CursorAppearanceRenderer(CursorAppearance(shadow: true, pixelArt: true))
        var sharpShadow = CursorAppearanceRenderer(CursorAppearance(smoothEdges: false, shadow: true))
        expectEqual(try pixelShadow.render(clip), try sharpShadow.render(clip))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = root.appendingPathComponent("pixel.gallery"), cape = root.appendingPathComponent("pixel.cape")
        try ThemeFiles.save(theme, to: archive); expectEqual(try ThemeFiles.load(archive), theme)
        try ThemeFiles.exportCape(theme, to: cape); try ThemeFiles.exportCape(sharp, to: archive.appendingPathExtension("cape"))
        expectEqual(try ThemeFiles.load(cape).roles, try ThemeFiles.load(archive.appendingPathExtension("cape")).roles)
        let legacy = try JSONDecoder().decode(CursorAppearance.self, from: Data(#"{"smoothEdges":false,"shadow":true}"#.utf8))
        expectEqual(legacy, CursorAppearance(smoothEdges: false, shadow: true))
        expectEqual(theme.roles[0].clip(.normal), clip)
        theme.appearance.pixelArt = false
        expectEqual(theme.appearance.effectiveSmoothEdges, true)
    }
    func testAppearanceInvalidatesPersistedPreviews() throws {
        let context = CGContext(data: nil, width: 97, height: 97, bitsPerComponent: 8, bytesPerRow: 388,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.white.cgColor); context.fill(CGRect(x: 0, y: 0, width: 97, height: 97))
        context.setFillColor(NSColor.black.cgColor); context.fill(CGRect(x: 0, y: 0, width: 49, height: 97))
        let data = try CursorImages.png(context.makeImage()!)
        let clip = CursorClip(frames: [data, data], width: 32, height: 32, hotX: 4, hotY: 4)
        var theme = GalleryTheme(name: "Preview", roles: [CursorRole(id: "com.apple.coregraphics.Arrow", name: "Arrow", clips: ["normal": clip])])
        theme.coverFrame = data
        let id = UUID().uuidString, plain = ThemeLibrary.thumbnails(id: id, theme: theme, previous: nil)
        expectFalse(ThemeLibrary.needsThumbnails(plain))
        theme.appearance.shadow = true
        let shadow = ThemeLibrary.thumbnails(id: id, theme: theme, previous: plain)
        expectFalse(shadow.coverKey == plain.coverKey); expectFalse(shadow.cover == plain.cover)
        expectFalse(shadow.roles[0].thumbnailKey == plain.roles[0].thumbnailKey)
        expectFalse(shadow.roles[0].thumbnail == plain.roles[0].thumbnail)
        expectEqual(ThemeLibrary.thumbnails(id: id, theme: theme, previous: shadow), shadow)
        expectFalse(try CursorImages.bitmap(require(shadow.cover)).width > 192)
        expectFalse(try CursorImages.bitmap(require(shadow.roles[0].thumbnail)).width > 64)
        theme.appearance.shadow = false; theme.appearance.smoothEdges = false
        let sharp = ThemeLibrary.thumbnails(id: id, theme: theme, previous: plain)
        expectFalse(sharp.roles[0].thumbnailKey == plain.roles[0].thumbnailKey)
        expectFalse(sharp.roles[0].thumbnail == plain.roles[0].thumbnail)
        expectEqual(theme.roles[0].clip(.normal), clip); expectEqual(theme.coverFrame, data)
        var legacy = plain; legacy.coverKey = "old"; legacy.roles[0].thumbnailKey = "old"
        expectEqual(ThemeLibrary.needsThumbnails(legacy), true)
        expectFalse(ThemeLibrary.needsThumbnails(ThemeLibrary.thumbnails(id: id, theme: theme, previous: legacy)))
    }
    func testFingerprintThresholdBoundariesAndObservationReuse() throws {
        var values: [CursorFingerprint] = [], observations: [(CGImage, CursorClip)] = []
        var matcher = CursorMatcher()
        for i in 0..<32 {
            let data = try ImportTests().frame(NSColor(calibratedRed: Double(i % 8) / 7,
                green: Double((i * 7) % 17) / 16, blue: Double((i * 11) % 19) / 18, alpha: 1))
            let clip = CursorClip(frames: [data], width: 24, height: 24, hotX: Double(i % 3) * 6, hotY: 2)
            let image = try CursorImages.bitmap(data)
            values.append(try require(CursorFingerprint(image: image, width: clip.width, height: clip.height, hotX: clip.hotX, hotY: clip.hotY)))
            observations.append((image, clip)); matcher.add(clip, role: "fixture.\(i)", applied: i % 2 == 0)
        }
        for lhs in values { for rhs in values {
            let distance = lhs.distance(to: rhs)
            var thresholds = [0.0, 0.012, 0.075, 1.0]
            if distance.isFinite {
                thresholds += [distance, distance.nextUp]
                if distance > 0 { thresholds.append(distance.nextDown) }
            }
            for threshold in thresholds {
                expectEqual(lhs.matches(rhs, maximumDistance: threshold), distance <= threshold)
            }
        } }
        for ((image, clip), sample) in zip(observations, values) {
            let direct = matcher.identify(image: image, width: clip.width, height: clip.height, hotX: clip.hotX, hotY: clip.hotY)
            let reused = matcher.identify(image: image, width: clip.width, height: clip.height, hotX: clip.hotX, hotY: clip.hotY, sample: sample)
            expectEqual(direct, reused)
        }
    }
    func testSystemPixelAlignmentKeepsSourceGeometry() throws {
        let source = CursorClip(frames: [try ImportTests().frame(.red)], width: 32, height: 32, hotX: 7, hotY: 14)
        let scaled = source.scaled(by: 1.85), aligned = scaled.alignedToPixels()
        expectEqual(aligned.width, 59); expectEqual(aligned.height, 59)
        expectEqual(aligned.hotX, 13); expectEqual(aligned.hotY, 26)
        expectEqual(scaled.width, 59.2); expectEqual(source.hotX, 7)
        expectEqual(aligned.frames, source.frames)
        expectEqual(aligned.alignedToPixels(), aligned)
        for scale in [0.01, 0.0625, 0.25, 0.5, 1, 1.425, 1.85, 2, 3, 100] {
            var edge = source; edge.hotX = 31.9; edge.hotY = 31.9
            let clip = edge.scaled(by: scale).alignedToPixels()
            try clip.validate()
            expectEqual(clip.hotX.rounded(), clip.hotX); expectEqual(clip.hotY.rounded(), clip.hotY)
            for data in try CursorImages.capeDictionary(clip)["Representations"] as! [Data] {
                let bitmap = try CursorImages.bitmap(data)
                expectEqual(Double(bitmap.width).truncatingRemainder(dividingBy: clip.width), 0)
            }
        }
    }
    func testAppearanceCacheGeometryArchiveAndSharpSampling() throws {
        let pixels: [UInt8] = [255, 255, 255, 255, 0, 0, 0, 0, 0, 0, 0, 0, 255, 255, 255, 255]
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        let image = CGImage(width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let data = try CursorImages.png(image)
        let original = CursorClip(frames: [data, data], frameDuration: 0.2, width: 17, height: 17, hotX: 3, hotY: 5)
        var off = CursorAppearanceRenderer(CursorAppearance())
        expectEqual(try off.render(original), original)
        var renderer = CursorAppearanceRenderer(CursorAppearance(shadow: true))
        let shadow = try renderer.render(original)
        expectEqual(shadow.frames[0], shadow.frames[1]); expectEqual(shadow.duration, original.duration)
        expectEqual(shadow.width, 25); expectEqual(shadow.height, 25)
        expectEqual(shadow.hotX, 7); expectEqual(shadow.hotY, 9)
        expectEqual(try renderer.render(original), shadow)
        expectEqual(try CursorImages.bitmap(shadow.frames[0]).width, 75)
        var large = original; large.width = 128; large.height = 128
        let bounded = try renderer.render(large); try bounded.validate()
        expectEqual(bounded.width, 128); expectEqual(bounded.hotX, 3 * 120 / 128 + 4)
        let smooth = try CursorImages.capeDictionary(original, smoothEdges: true)
        let sharp = try CursorImages.capeDictionary(original, smoothEdges: false)
        expectFalse((smooth["Representations"] as! [Data]) == (sharp["Representations"] as! [Data]))
        var theme = GalleryTheme(name: "Appearance", roles: [CursorRole(id: "com.apple.coregraphics.Arrow", name: "Arrow", clips: ["normal": original])])
        theme.appearance = CursorAppearance(smoothEdges: false, shadow: true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gallery")
        let cape = url.deletingPathExtension().appendingPathExtension("cape")
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: cape) }
        try ThemeFiles.save(theme, to: url); expectEqual(try ThemeFiles.load(url), theme)
        try ThemeFiles.exportCape(theme, to: cape)
        let exported = try ThemeFiles.load(cape)
        expectEqual(exported.roles[0].clip(.normal)?.width, shadow.width)
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        json.removeValue(forKey: "appearance")
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        expectEqual(try ThemeFiles.load(url).appearance, CursorAppearance())
        expectEqual(theme.roles[0].clip(.normal), original)
    }
    func testThemeScaleArchivesLegacyAndCape() throws {
        let clip = CursorClip(frames: [try ImportTests().frame(.red)], width: 24, height: 24, hotX: 2, hotY: 3)
        let role = CursorRole(id: "com.apple.coregraphics.Arrow", name: "Arrow", clips: ["normal": clip], scale: 1.5)
        var theme = GalleryTheme(name: "Sized", roles: [role]); theme.pointerScale = 2
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("theme.gallery")
        try ThemeFiles.save(theme, to: url)
        expectEqual(try ThemeFiles.load(url, legacyPointerScale: 0.8), theme)
        expectEqual(try JSONDecoder().decode(GalleryTheme.self, from: JSONEncoder().encode(theme)), theme)
        for data in [try Data(contentsOf: url), try JSONEncoder().encode(theme)] {
            var old = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            old.removeValue(forKey: "pointerScale")
            try JSONSerialization.data(withJSONObject: old).write(to: url)
            expectEqual(try ThemeFiles.load(url).pointerScale, 1)
            expectEqual(try ThemeFiles.load(url, legacyPointerScale: 1.86).pointerScale, 1.86)
            expectEqual(try ThemeFiles.load(url).roles, theme.roles)
        }
        let cape = root.appendingPathComponent("theme.cape")
        try ThemeFiles.exportCape(theme, to: cape)
        let restored = try ThemeFiles.load(cape)
        expectEqual(restored.roles[0].clip(.normal)?.width, 72)
        expectEqual(restored.roles[0].clip(.normal)?.hotX, 6)
        expectEqual(restored.roles[0].clip(.normal)?.hotY, 9)
        expectEqual(restored.pointerScale, 1) // exported geometry already includes both scales
        expectEqual(theme.roles[0].clip(.normal), clip)
        var small = theme; small.pointerScale = 0.25; small.roles[0].scale = 0.25
        try ThemeFiles.save(small, to: url)
        expectEqual(try ThemeFiles.load(url), small)
        try ThemeFiles.exportCape(small, to: cape)
        let smallExport = try ThemeFiles.load(cape).roles[0].clip(.normal)!
        expectEqual(smallExport.width, 1.5)
        expectEqual(smallExport.hotX, 0.125); expectEqual(smallExport.hotY, 0.1875)
        expectEqual(small.roles[0].clip(.normal), clip)
        var invalidRole = small; invalidRole.roles[0].scale = 0.249
        expectThrows(try invalidRole.validate())
        for value in [Double.nan, .infinity, 0.24, 3.01] {
            var invalid = theme; invalid.pointerScale = value
            expectThrows(try invalid.validate())
        }
    }
    func testNormalLoopSurvivesBriefCursorRegionRebuilds() {
        var clocks = RoleAnimationClocks()
        expectEqual(clocks.start(for: "text", suggested: 1, now: 1), 1)
        expectEqual(clocks.start(for: "text", suggested: 1, now: 1.2), 1)
        expectEqual(clocks.start(for: "arrow", suggested: 1.21, now: 1.21), 1.21)
        expectEqual(clocks.start(for: "text", suggested: 1.22, now: 1.22), 1)
        expectEqual(clocks.start(for: "text", suggested: 2, now: 2), 2)
        clocks.reset()
        expectEqual(clocks.start(for: "text", suggested: 2.01, now: 2.01), 2.01)
    }
    func testCounterCreditsHandleBothPublicationOrdersAndWrap() {
        var ledger = MouseCounterLedger(downs: 0, ups: 0)
        ledger.acknowledge(.down)
        expectEqual(ledger.poll(downs: 0, ups: 0, isDown: true), [])
        expectEqual(ledger.poll(downs: 1, ups: 0, isDown: true), [])
        ledger.acknowledge(.up)
        expectEqual(ledger.poll(downs: 1, ups: 1, isDown: false), [])
        // A genuinely missed long-drag edge still reaches the fallback.
        expectEqual(ledger.poll(downs: 2, ups: 1, isDown: true), [.down])
        expectEqual(ledger.poll(downs: 2, ups: 2, isDown: false), [.up])
        expectEqual(ledger.poll(downs: 3, ups: 3, isDown: false), [.down, .up])
        expectEqual(ledger.poll(downs: 5, ups: 4, isDown: true), [.up, .down])
        var wrapped = MouseCounterLedger(downs: .max, ups: .max)
        wrapped.acknowledge(.down); wrapped.acknowledge(.up)
        expectEqual(wrapped.poll(downs: 0, ups: 0, isDown: false), [])
        expectEqual(wrapped.poll(downs: 1, ups: 1, isDown: false), [.down, .up])
        var beforeCallback = MouseCounterLedger(downs: 10, ups: 10)
        // The counter is already incremented when the callback acknowledges it.
        beforeCallback.acknowledge(.down); beforeCallback.acknowledge(.up)
        expectEqual(beforeCallback.poll(downs: 11, ups: 11, isDown: false), [])
        expectEqual(beforeCallback.poll(downs: 11, ups: 11, isDown: false), [])
    }
    func testAnimationDeadlinesAreNotRoundedToPollingIntervals() {
        expectEqual(PointerSchedule.delay(now: 10, polling: false, paused: false,
            frameDeadline: 10.002, transitionDeadline: nil, idleDeadline: nil), 0.002, accuracy: 0.000001)
        expectEqual(PointerSchedule.delay(now: 10, polling: false, paused: false,
            frameDeadline: nil, transitionDeadline: 10.0002, idleDeadline: nil), 0.001, accuracy: 0.000001)
    }
    func testSharedDragImagesPreferPrimaryRoles() throws {
        let clip = CursorClip(frames: [try ImportTests().frame(.red)])
        for order in [["com.apple.coregraphics.Alias", "com.apple.cursor.13"], ["com.apple.cursor.13", "com.apple.coregraphics.Alias"]] {
            var matcher = CursorMatcher()
            for id in order { matcher.add(clip, role: id) }
            expectEqual(matcher.match(clip), ["com.apple.cursor.13"])
        }
        var arrow = CursorMatcher()
        arrow.add(clip, role: "com.apple.cursor.5", applied: true)
        arrow.add(clip, role: "com.apple.coregraphics.Arrow", applied: true)
        expectEqual(arrow.match(clip), ["com.apple.coregraphics.Arrow"])
        var dragOnly = CursorMatcher(); dragOnly.add(clip, role: "com.apple.cursor.5")
        expectEqual(dragOnly.match(clip), ["com.apple.cursor.5"])
    }
    func testShakeEnvelopeDoesNotRestartAndShrinksSmoothly() {
        var shake = PointerShake()
        for (i, x) in [0.0, 140, -140, 140, -140].enumerated() { shake.observe(x: x, y: 0, at: Double(i) * 0.05) }
        let initial = shake.scale(at: 0.3)
        for i in 0..<8 { shake.observe(x: i % 2 == 0 ? 140 : -140, y: 0, at: 0.3 + Double(i) * 0.025) }
        expectEqual(initial, 2); expectEqual(shake.scale(at: 0.5), 2)
        var previous = 2.0
        for i in 0...30 {
            let next = shake.scale(at: 0.55 + Double(i) / 120)
            expectFalse(next > previous + 0.000001)
            expectFalse(previous - next > 0.06)
            previous = next
        }
        expectEqual(shake.scale(at: 0.85), 1, accuracy: 0.000001)
        expectEqual(shake.nextDeadline(at: 0.3)!, 0.60, accuracy: 0.000001)
    }
    func testHighResolutionStaticCursorObservation() throws {
        let clip = CursorClip(frames: [try ImportTests().frame(.red)], hotX: 4, hotY: 4)
        let image = try CursorImages.bitmap(clip.frames[0])
        let context = CGContext(data: nil, width: 320, height: 320, bitsPerComponent: 8, bytesPerRow: 1280,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: 320, height: 320))
        var matcher = CursorMatcher(); matcher.add(clip, role: "arrow")
        expectEqual(matcher.identify(image: context.makeImage()!, width: 320, height: 320, hotX: 40, hotY: 40).roles, ["arrow"])
    }
    func testRepeatedFrameRunsKeepLoopTiming() {
        let runs = FrameRunSchedule([1, 1, 2, 2, 1])
        expectEqual(runs.nextChange(after: 0, looping: true), 2)
        expectEqual(runs.nextChange(after: 2, looping: true), 4)
        expectEqual(runs.nextChange(after: 4, looping: true), 7)
        expectEqual(runs.nextChange(after: 5, looping: true), 7)
        expectEqual(runs.nextChange(after: 4, looping: false), nil)
        let still = FrameRunSchedule([7, 7, 7])
        expectEqual(still.isStatic, true); expectEqual(still.nextChange(after: 0, looping: true), nil)
    }
    func testRoleIdleOverrideArchiveAndLegacy() throws {
        let clip = CursorClip(frames: [try ImportTests().frame(.red)])
        let role = CursorRole(id: "com.apple.coregraphics.Arrow", name: "Arrow", clips: ["normal": clip, "idle": clip], idleDelayOverride: 17)
        var theme = GalleryTheme(name: "Idle", roles: [role]); theme.idleDelay = 5
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gallery")
        defer { try? FileManager.default.removeItem(at: url) }
        try ThemeFiles.save(theme, to: url)
        expectEqual(try ThemeFiles.load(url), theme)
        var m = InteractionMachine(now: 0)
        m.tick(now: 6, idleDelay: role.idleDelay(default: theme.idleDelay), idleEnabled: true)
        expectEqual(m.motion, .normal)
        m.tick(now: 17, idleDelay: role.idleDelay(default: theme.idleDelay), idleEnabled: true)
        expectEqual(m.motion, .idle); expectEqual(m.motionStartedAt, 17)
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(role)) as! [String: Any]
        object.removeValue(forKey: "idleDelayOverride")
        let legacy = try JSONDecoder().decode(CursorRole.self, from: JSONSerialization.data(withJSONObject: object))
        expectEqual(legacy.idleDelayOverride, nil); expectEqual(legacy.idleDelay(default: 5), 5)
        theme.roles[0].idleDelayOverride = 0; expectThrows(try theme.validate())
        theme.roles[0].idleDelayOverride = .infinity; expectThrows(try theme.validate())
    }
    func testWindowResizeIdentification() throws {
        let slots = [33, 34, 35, 29, 30, 37, 28, 32]
        var matcher = CursorMatcher()
        var resources: [(String, [String: Any], Bool)] = []
        let frames = ImportTests()
        for (index, slot) in slots.enumerated() {
            let id = "com.apple.cursor.\(slot)"
            expectEqual(CursorCatalog.isResize(id), true)
            expectEqual(NativeCursorCatalog.identity(id), id)
            let native = try frames.frame(NSColor(white: CGFloat(index) / 8, alpha: 1))
            let themed = try frames.frame(NSColor(red: 1, green: CGFloat(index) / 8, blue: 0, alpha: 1))
            for applied in [false, true] {
                let clip = CursorClip(frames: applied ? [themed, themed] : [native], hotX: 16, hotY: 16)
                let resource = try CursorImages.capeDictionary(clip)
                matcher.addRepresentations(resource, role: id, applied: applied)
                resources.append((id, resource, applied))
            }
        }
        for (id, resource, applied) in resources {
            let image = try CursorImages.bitmap((resource["Representations"] as! [Data])[0])
            let found = matcher.identify(image: image, width: 32, height: Double(image.height), hotX: 16, hotY: 16)
            expectEqual(found, CursorIdentification(roles: [id], appliedRoles: applied ? [id] : []))
        }
    }
    func testSharedRegistrationAndPreview() throws {
        let red = try ImportTests().frame(.red), blue = try ImportTests().frame(.blue)
        let clip = CursorClip(frames: [red, blue], frameDuration: 0.1, width: 30, height: 31, hotX: 1, hotY: 2)
        var encoder = CursorRegistrationEncoder(smoothEdges: true)
        let first = try encoder.encode(clip)
        var shifted = clip
        shifted.hotX = 20
        shifted.frameDuration = 0.17
        let second = try encoder.encode(shifted)
        let again = try encoder.encode(clip)
        expectEqual(again["Representations"] as? [Data], first["Representations"] as? [Data])
        expectEqual(second["HotSpotX"] as? Double, 20)
        expectEqual(second["FrameDuration"] as? Double, 0.17)
        expectEqual(again["HotSpotX"] as? Double, 1)
        expectEqual(again["FrameDuration"] as? Double, 0.1)
        var matcher = CursorMatcher()
        matcher.addRepresentations(first, roles: ["com.apple.coregraphics.Copy", "a", "b"], applied: true)
        matcher.addRepresentations(second, role: "c")
        expectEqual(matcher.matchCurrent(again), ["a", "b"])
        expectEqual(matcher.matchCurrent(second), ["c"])
        var malformed = first
        malformed["FrameCount"] = 241
        matcher.addRepresentations(malformed, role: "invalid")
        malformed["FrameCount"] = 2
        malformed["HotSpotY"] = Double.infinity
        matcher.addRepresentations(malformed, role: "invalid")
        expectEqual(matcher.matchCurrent(again), ["a", "b"])
        // A re-encoded PNG can have different metadata. Compare visible
        // pixels on the same premultiplied sRGB grid instead.
        func pixels(_ image: CGImage) throws -> Data {
            let canvas = try require(CGContext(data: nil, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            canvas.setBlendMode(.copy)
            canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return Data(bytes: try require(canvas.data), count: canvas.bytesPerRow * image.height)
        }
        for shadow in [false, true] {
            var renderer = CursorAppearanceRenderer(CursorAppearance(shadow: shadow))
            let rendered = try renderer.render(clip)
            for (i, frame) in clip.frames.enumerated() {
                let expected = try CursorImages.bitmap(rendered.frames[i])
                let actual = try renderer.preview(frame, clip: clip)
                expectEqual(expected.width, actual.width)
                expectEqual(expected.height, actual.height)
                expectEqual(try pixels(actual), try pixels(expected))
            }
        }
    }
    func testRetinaResizeFilmstrip() throws {
        let id = "com.apple.cursor.34"
        let red = try ImportTests().frame(.red), blue = try ImportTests().frame(.blue)
        let clip = CursorClip(frames: (0..<24).map { $0 < 12 ? red : blue },
                              width: 69, height: 69, hotX: 32, hotY: 32)
        let resource = try CursorImages.capeDictionary(clip)
        var matcher = CursorMatcher()
        matcher.addRepresentations(resource, role: id, applied: true)
        let expected = CursorIdentification(roles: [id], appliedRoles: [id])
        for data in resource["Representations"] as! [Data] {
            let image = try CursorImages.bitmap(data)
            let scale = Double(image.width) / clip.width
            expectEqual(matcher.identify(image: image, width: Double(image.width), height: Double(image.height),
                                         hotX: clip.hotX * scale, hotY: clip.hotY * scale), expected)
            expectEqual(matcher.identify(image: image, width: clip.width, height: clip.height,
                                         hotX: clip.hotX, hotY: clip.hotY, frameCount: 24), expected)
            expectEqual(matcher.identify(image: image, width: 138, height: 138,
                                         hotX: 64, hotY: 64, frameCount: 24), .unknown)
        }
    }
    func testRoleFamiliesIgnoreNamesAndSeparateSizes() {
        expectEqual(CursorCatalog.family("com.apple.cursor.17"), CursorCatalog.family("com.apple.cursor.19"))
        expectFalse(CursorCatalog.family("com.apple.cursor.19") == CursorCatalog.family("com.apple.cursor.23"))
        expectFalse(CursorCatalog.family("com.apple.cursor.19") == CursorCatalog.family("com.apple.cursor.13"))
        expectEqual(CursorCatalog.family("com.apple.coregraphics.ArrowS"), CursorCatalog.family("com.apple.cursor.0"))
    }
    func testDeliberateShakeAndRecovery() {
        var shake = PointerShake()
        for (i, x) in [0.0, 140, -140, 140, -140].enumerated() { shake.observe(x: x, y: 0, at: Double(i) * 0.05) }
        expectGreater(shake.scale(at: 0.25), 1.5)
        expectEqual(shake.scale(at: 1), 1)
        expectEqual(shake.nextDeadline(at: 1), nil)
        shake.reset()
        for i in 0..<40 { shake.observe(x: Double(i) * 80, y: 0, at: Double(i) * 0.04) }
        expectEqual(shake.scale(at: 1.6), 1)
        for i in 0..<6 { shake.observe(x: i % 2 == 0 ? 140 : -140, y: 0, at: 2 + Double(i)) }
        expectEqual(shake.scale(at: 7), 1)
    }
    func testSmallRapidMovementsAreNotShakes() {
        // A burst of tiny reversals used to add up to a long path, especially
        // after a single fast sweep. Check every sample, including the attack.
        for lead in [0.0, 600.0] {
            var shake = PointerShake()
            shake.observe(x: -lead, y: 0, at: 0)
            for i in 1...60 {
                let t = Double(i) * 0.012
                shake.observe(x: i.isMultiple(of: 2) ? 70 : -70, y: Double(i % 3) * 5, at: t)
                expectEqual(shake.nextDeadline(at: t), nil)
            }
        }
        var shake = PointerShake()
        for (i, x) in [0.0, 90, -90, 50, 38, 45, 40, 46].enumerated() {
            shake.observe(x: x, y: 0, at: Double(i) * 0.03)
        }
        expectEqual(shake.nextDeadline(at: 0.22), nil)
    }
    func testLoopOverridesRespectInput() {
        let original = CursorClip(frames: [Data([1]), Data([2])])
        for state in Motion.allCases { expectEqual(original.loops(in: state), state.loops) }
        var m = RoleInteractionMachine(now: 0)
        m.selectRole("arrow", now: 0)
        m.down(now: 0, pressDuration: 0.1, enabled: true, split: false, releaseDuration: 0.1,
               loopPress: true, loopRelease: true)
        m.tick(now: 1, idleDelay: 1, idleEnabled: true)
        expectEqual(m.motion, .press)
        expectEqual(m.transitionDeadline, nil)
        m.up(now: 1, enabled: true)
        m.tick(now: 1.5, idleDelay: 1, idleEnabled: true)
        expectEqual(m.motion, .release)
        expectEqual(m.canEnterIdle, true)
        m.activity(now: 1.6)
        expectEqual(m.motion, .normal)
        m.down(now: 2, pressDuration: 0.1, enabled: true, split: false, releaseDuration: 0.2, loopRelease: true)
        m.up(now: 2.01, enabled: true)
        expectEqual(m.motion, .release)
        m.tick(now: 4, idleDelay: 1, idleEnabled: true)
        expectEqual(m.motion, .idle)
    }
    func testLocateAfterSustainedReturns() {
        var shake = PointerShake()
        for (i, x) in [0.0, 130, -130, 130].enumerated() {
            shake.observe(x: x, y: x * 0.1, at: Double(i) * 0.085)
        }
        expectEqual(shake.nextDeadline(at: 0.26), nil)
        shake.interrupt()
        shake.observe(x: -130, y: -13, at: 0.34)
        expectEqual(shake.nextDeadline(at: 0.34), nil)
        for (i, x) in [0.0, 130, -130, 130, -130].enumerated() {
            shake.observe(x: x, y: x * 0.1, at: 1 + Double(i) * 0.085)
        }
        expectGreater(shake.scale(at: 1.44), 1.5)
        for (radius, dt) in [(90.0, 0.045), (140, 0.17)] {
            shake.reset()
            for i in 0..<10 {
                let t = Double(i) * dt
                shake.observe(x: i.isMultiple(of: 2) ? -radius : radius, y: 0, at: t)
                expectEqual(shake.nextDeadline(at: t), nil)
            }
        }
    }
    func testCircularMotionDoesNotLocatePointer() {
        for hz in [60, 90, 125, 240, 1000] {
            for radius in [42.0, 80, 120, 200] {
                for ratio in [1.0, 0.6, 0.4] {
                    var shake = PointerShake()
                    var triggered = false
                    for i in 0...hz {
                        let t = Double(i) / Double(hz), phase = 15 * Double.pi * t + 0.2
                        let x = radius * sin(phase), y = ratio * radius * cos(phase)
                        shake.observe(x: 400 + 0.8 * x - 0.6 * y, y: 300 + 0.6 * x + 0.8 * y, at: t)
                        triggered = triggered || shake.nextDeadline(at: t) != nil
                    }
                    expectFalse(triggered)
                }
            }
        }
    }
    func testBroadShakeAcrossDirectionsAndSampleRates() {
        for (dx, dy) in [(1.0, 0.0), (0, 1), (-0.8, 0.6)] {
            for hz in [60, 125, 1000] {
                var shake = PointerShake()
                for i in 0...(hz / 3) {
                    let t = Double(i) / Double(hz), x = 140 * sin(t * 12 * Double.pi)
                    let jitter = 2 * cos(t * 42 * Double.pi)
                    shake.observe(x: 400 + dx * x - dy * jitter, y: 300 + dy * x + dx * jitter, at: t)
                }
                expectGreater(shake.scale(at: 0.35), 1.5)
                shake.reset()
                expectEqual(shake.nextDeadline(at: 0.35), nil)
            }
        }
        var shake = PointerShake()
        for (i, x) in [0.0, 140, -140, 140, -140].enumerated() {
            shake.observe(x: x, y: 0, at: Double(i) * 0.26)
            expectEqual(shake.nextDeadline(at: Double(i) * 0.26), nil)
        }
    }
    func testGalleryCoverUsesArrowFirstFrameAndLegacyCache() throws {
        let red = try ImportTests().frame(.red), blue = try ImportTests().frame(.blue)
        let link = CursorRole(id: "com.apple.cursor.13", name: "Link", clips: ["normal": CursorClip(frames: [blue])])
        let arrow = CursorRole(id: "com.apple.coregraphics.Arrow", name: "Arrow", clips: ["normal": CursorClip(frames: [red, blue])])
        let theme = GalleryTheme(name: "Showcase", roles: [link, arrow]), id = UUID().uuidString
        let row = ThemeLibrary.thumbnails(id: id, theme: theme, previous: nil)
        let cover = try require(row.cover), bitmap = try CursorImages.bitmap(cover)
        expectFalse(bitmap.width > 192 || bitmap.height > 192)
        let color = NSBitmapImageRep(cgImage: bitmap).colorAt(x: 0, y: 0)!.usingColorSpace(.deviceRGB)!
        expectGreater(color.redComponent, 0.9)
        expectEqual(ThemeLibrary.thumbnails(id: id, theme: theme, previous: row), row)
        var changed = theme; changed.roles[1].clips["normal"]!.frames = [blue, red]
        let updated = ThemeLibrary.thumbnails(id: id, theme: changed, previous: row)
        expectFalse(updated.coverKey == row.coverKey)
        expectFalse(updated.cover == cover)
        let other = CursorRole(id: "com.apple.cursor.4", name: "Other", clips: ["normal": CursorClip(frames: [red])])
        var noArrow = GalleryTheme(name: "No arrow", roles: [link, other])
        var fallback = ThemeLibrary.thumbnails(id: id, theme: noArrow, previous: row)
        expectEqual(fallback.cover, updated.cover)
        expectFalse(ThemeLibrary.needsThumbnails(fallback))
        fallback.cover = nil; fallback.coverKey = nil
        expectEqual(ThemeLibrary.needsThumbnails(fallback), true)
        expectEqual(fallback.displayCover, fallback.roles.first?.thumbnail)
        fallback.roles[0].thumbnail = nil
        expectEqual(fallback.displayCover, fallback.roles[1].thumbnail)
        noArrow.roles.removeFirst()
        expectEqual(ThemeLibrary.thumbnails(id: id, theme: noArrow, previous: fallback).cover, cover)
        noArrow.coverFrame = blue
        expectEqual(noArrow.displayCover, blue)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(row)) as! [String: Any]
        json.removeValue(forKey: "cover"); json.removeValue(forKey: "coverKey")
        let legacy = try JSONDecoder().decode(LibraryTheme.self, from: JSONSerialization.data(withJSONObject: json))
        expectEqual(legacy.cover, nil)
        expectEqual(ThemeLibrary.thumbnails(id: id, theme: theme, previous: legacy).cover, cover)
        var custom = theme; custom.coverFrame = blue
        let customRow = ThemeLibrary.thumbnails(id: id, theme: custom, previous: row)
        let customBitmap = NSBitmapImageRep(cgImage: try CursorImages.bitmap(try require(customRow.cover)))
        expectGreater(customBitmap.colorAt(x: 0, y: 0)!.usingColorSpace(.deviceRGB)!.blueComponent, 0.9)
        expectEqual(custom.roles, theme.roles)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gallery")
        defer { try? FileManager.default.removeItem(at: url) }
        try ThemeFiles.save(custom, to: url)
        expectEqual(try ThemeFiles.load(url), custom)
        var archive = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        expectEqual((archive["images"] as! [String: String]).count, 2) // cover reuses a frame in the image pool
        // A cover is a snapshot: deleting/replacing that source frame retains it.
        for i in custom.roles.indices { custom.roles[i].clips["normal"]!.frames = [red] }
        try ThemeFiles.save(custom, to: url); expectEqual(try ThemeFiles.load(url).coverFrame, blue)
        archive = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        archive["coverFrame"] = "missing-image"
        try JSONSerialization.data(withJSONObject: archive).write(to: url)
        expectThrows(try ThemeFiles.load(url))
        custom.coverFrame = Data([1, 2, 3]); try ThemeFiles.save(custom, to: url)
        expectThrows(try ThemeFiles.load(url))
        custom.coverFrame = nil
        expectEqual(ThemeLibrary.thumbnails(id: id, theme: custom, previous: customRow).cover, cover)
    }
    func testPersistedThumbnailCacheAndLegacyIndex() throws {
        let clip = CursorClip(frames: [try ImportTests().frame(.red)])
        let role = CursorRole(id: "com.apple.coregraphics.Arrow", name: "Arrow", clips: ["normal": clip])
        let theme = GalleryTheme(name: "Cached", roles: [role]), id = UUID().uuidString
        let legacy = LibraryTheme(id: id, theme: theme)
        let decoded = try JSONDecoder().decode(LibraryTheme.self, from: JSONEncoder().encode(legacy))
        expectEqual(decoded.roles[0].thumbnail, nil)
        let cached = ThemeLibrary.thumbnails(id: id, theme: theme, previous: legacy)
        let image = try CursorImages.bitmap(require(cached.roles[0].thumbnail))
        expectFalse(image.width > 64 || image.height > 64)
        expectNotNil(cached.roles[0].thumbnailKey)
        expectEqual(ThemeLibrary.thumbnails(id: id, theme: theme, previous: cached), cached)
        var changed = theme; changed.roles[0].clips["normal"]!.frames = [try ImportTests().frame(.blue)]
        let refreshed = ThemeLibrary.thumbnails(id: id, theme: changed, previous: cached)
        expectFalse(refreshed.roles[0].thumbnailKey == cached.roles[0].thumbnailKey)
        let archive = try JSONEncoder().encode(cached)
        expectEqual(try JSONDecoder().decode(LibraryTheme.self, from: archive), cached)
    }
    func testDuplicateFrameOrderAndLimit() throws {
        let red = try ImportTests().frame(.red), blue = try ImportTests().frame(.blue)
        var clip = CursorClip(frames: [red, blue])
        expectEqual(try clip.duplicateFrame(at: 0), 1)
        expectEqual(clip.frames, [red, red, blue])
        expectEqual(clip.frameNumbers, [FrameNumber(1), FrameNumber(1, copy: 1), FrameNumber(2)])
        for invalid in [[FrameNumber(0), FrameNumber(1), FrameNumber(2)], [FrameNumber(1), FrameNumber(1), FrameNumber(2)], [FrameNumber(1)]] {
            var malformed = clip
            malformed.frameNumbers = invalid
            expectThrows(try malformed.validate())
        }
        var invalidBaseline = clip
        invalidBaseline.originalFrames = []
        expectThrows(try invalidBaseline.validate())
        var still = clip
        still.useStill(red)
        try still.validate()
        expectEqual(still.frameNumbers, nil)
        expectEqual(clip.duration, 0.15, accuracy: 0.00001)
        expectThrows(try clip.duplicateFrame(at: 8))
        var full = CursorClip(frames: Array(repeating: red, count: CursorClip.maximumFrames))
        expectThrows(try full.duplicateFrame(at: 0)); expectEqual(full.frames.count, CursorClip.maximumFrames)
    }
    func testRolePresentationArchiveAndLegacyDefaults() throws {
        let clip = CursorClip(frames: [try ImportTests().frame(.red)])
        var role = CursorRole(id: "com.apple.coregraphics.Arrow", name: "Arrow", clips: ["normal": clip], scale: 1.4, usesNative: true, sourceThemeName: "Other")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gallery")
        defer { try? FileManager.default.removeItem(at: url) }
        let theme = GalleryTheme(name: "Presentation", roles: [role])
        try ThemeFiles.save(theme, to: url); expectEqual(try ThemeFiles.load(url), theme)
        var archive = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        var rows = archive["roles"] as! [[String: Any]]
        for key in ["scale", "usesNative", "sourceThemeName"] { rows[0].removeValue(forKey: key) }
        archive["roles"] = rows
        try JSONSerialization.data(withJSONObject: archive).write(to: url)
        role = try ThemeFiles.load(url).roles[0]
        expectEqual(role.scale, 1); expectFalse(role.usesNative); expectEqual(role.sourceThemeName, nil)
    }
    func testNewVariantPreservesTargetAndOtherRoles() throws {
        let red = CursorClip(frames: [try ImportTests().frame(.red)]), blue = CursorClip(frames: [try ImportTests().frame(.blue)])
        let arrow = CursorRole(id: "com.apple.coregraphics.Arrow", name: "Arrow", clips: ["normal": red, "press": red], scale: 1.3)
        var alias = arrow; alias.id = "com.apple.cursor.0"
        let text = CursorRole(id: "com.apple.coregraphics.IBeam", name: "Text", clips: ["normal": red])
        var theme = GalleryTheme(name: "Mix", roles: [arrow, alias, text])
        try ThemeLibrary.addVariant(blue, name: "Other theme", for: .normal, to: arrow.id, in: &theme)
        expectEqual(theme.roles.map(\.id), [arrow.id, alias.id, text.id])
        expectEqual(theme.roles[0].scale, 1.3); expectEqual(theme.roles[0].name, "Arrow")
        expectEqual(theme.roles[0].clip(.normal), blue)
        expectEqual(theme.roles[0].clip(.press), red)
        expectEqual(theme.roles[1].variants, theme.roles[0].variants)
        expectEqual(theme.roles[2], text)
        var role = theme.roles[0]
        let original = try require(role.variants["normal"]?.first { $0.clip == red })
        role.selectVariant(original.id, for: .normal)
        expectEqual(role.clips, arrow.clips)
        for i in 2..<32 {
            try ThemeLibrary.addVariant(blue, name: String(i), for: .normal, to: arrow.id, in: &theme)
        }
        expectEqual(theme.roles[0].variants["normal"]?.count, 32)
        let full = theme
        expectThrows(try ThemeLibrary.addVariant(red, name: "Overflow", for: .normal, to: arrow.id, in: &theme))
        expectEqual(theme, full)
    }
    func testThemeDirectoryIndexAndTraversalRejection() throws {
        let role = CursorRole(id: "com.apple.coregraphics.Arrow", name: "Arrow", clips: ["normal": CursorClip(frames: [try ImportTests().frame(.red)])])
        let theme = GalleryTheme(name: "Folder", roles: [role])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let row = LibraryTheme(theme: theme)
        try ThemeLibrary.saveIndex([row], at: url); expectEqual(try ThemeLibrary.loadIndex(at: url), [row])
        try ThemeLibrary.saveIndex([LibraryTheme(id: "../bad", theme: theme)], at: url)
        expectThrows(try ThemeLibrary.loadIndex(at: url))
    }
    func testDirectBitmapDistinguishesNativeAndApplied() throws {
        let red = CursorClip(frames: [try ImportTests().frame(.red)]), blue = CursorClip(frames: [try ImportTests().frame(.blue)])
        var matcher = CursorMatcher(); matcher.add(red, role: "arrow"); matcher.add(blue, role: "arrow", applied: true)
        let native = matcher.identify(image: try CursorImages.bitmap(red.frames[0]), width: 32, height: 32, hotX: 0, hotY: 0)
        let custom = matcher.identify(image: try CursorImages.bitmap(blue.frames[0]), width: 32, height: 32, hotX: 0, hotY: 0)
        expectEqual(native.roles, ["arrow"]); expectEqual(native.appliedRoles, [])
        expectEqual(custom.appliedRoles, ["arrow"])
    }
    func testGlobalAnimationFilmstripObservation() throws {
        let helper = ImportTests()
        let clip = CursorClip(frames: try [NSColor.red, .blue, .green].map { try helper.frame($0) }, hotX: 4, hotY: 4)
        let registered = try CursorImages.capeDictionary(clip)
        var global = registered
        global["FrameCount"] = 1; global["PointsHigh"] = clip.height * 3
        var matcher = CursorMatcher(); matcher.add(clip, role: "animated")
        expectEqual(matcher.matchCurrent(global), ["animated"])
        var wrong = global; wrong["HotSpotX"] = clip.width * 0.9
        expectEqual(matcher.matchCurrent(wrong), [])
    }
    func testSizeScalesGeometryAndLeavesSourceUntouched() throws {
        let clip = CursorClip(frames: [try ImportTests().frame(.red)], width: 32, height: 24, hotX: 5, hotY: 7)
        let large = clip.scaled(by: 2)
        expectEqual(large.width, 64); expectEqual(large.height, 48)
        expectEqual(large.hotX, 10); expectEqual(large.hotY, 14)
        expectEqual(large.frames, clip.frames); expectEqual(clip.width, 32)
        try large.validate(); try clip.scaled(by: 100).validate()
        expectEqual(clip.scaled(by: .nan), clip)
    }
    func testUnsplitClickAutomaticallyPlaysRelease() {
        var m = InteractionMachine(now: 0)
        m.down(now: 1, pressDuration: 0.1, enabled: true, split: false, releaseDuration: 0.2)
        m.up(now: 1.01, releaseDuration: 0.2, enabled: true)
        expectEqual(m.motion, .press)
        m.tick(now: 1.11, idleDelay: 8, idleEnabled: true)
        expectEqual(m.motion, .release)
        m.tick(now: 1.31, idleDelay: 8, idleEnabled: true)
        expectEqual(m.motion, .normal)
    }
    func testUnsplitClickCompletesWithoutHoldOrRelease() {
        var m = InteractionMachine(now: 0)
        m.down(now: 1, pressDuration: 0.5, enabled: true, split: false)
        m.up(now: 1.01, releaseDuration: 1, enabled: true)
        expectEqual(m.motion, .press)
        m.tick(now: 1.51, idleDelay: 8, idleEnabled: true)
        expectEqual(m.motion, .normal)
        m.down(now: 2, pressDuration: 0.2, enabled: true, split: false)
        m.tick(now: 2.3, idleDelay: 8, idleEnabled: true)
        expectEqual(m.motion, .normal)
    }
    func testRoleDefaultsAndLegacyMigration() throws {
        let clip = CursorClip(frames: [try ImportTests().frame(.red)])
        for descriptor in CursorCatalog.all {
            let role = CursorRole(id: descriptor.id, name: descriptor.title, clips: ["normal": clip])
            expectFalse(role.splitClickAnimation)
            var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(role)) as! [String: Any]
            object.removeValue(forKey: "splitClickAnimation")
            let legacy = try JSONDecoder().decode(CursorRole.self, from: JSONSerialization.data(withJSONObject: object))
            expectEqual(legacy.splitClickAnimation, role.splitClickAnimation)
        }
        var role = CursorRole(id: "com.apple.cursor.13", name: "Link", clips: ["normal": clip, "press": clip, "release": clip], splitClickAnimation: true)
        expectFalse(role.splitClickAnimation)
        role.clips["hold"] = clip
        expectEqual(role.splitClickAnimation, true)
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(role)) as! [String: Any]
        old["splitClickAnimation"] = false
        let migrated = try JSONDecoder().decode(CursorRole.self, from: JSONSerialization.data(withJSONObject: old))
        expectEqual(migrated.splitClickAnimation, true)
        role.clips.removeValue(forKey: "hold"); expectFalse(role.splitClickAnimation)
    }
    func testPassiveQuickClickAndCounterWrap() {
        var edges = MouseEdgeTracker(downs: .max, ups: .max)
        expectEqual(edges.observe(downs: 0, ups: 0, isDown: false), [.down, .up])
        expectEqual(edges.observe(downs: 0, ups: 0, isDown: false), [])
        expectEqual(edges.observe(downs: 1, ups: 0, isDown: true), [.down])
        expectEqual(edges.observe(downs: 2, ups: 1, isDown: true), [.up, .down])
    }
    func testArchiveDeduplicatesAndPreservesOverrides() throws {
        let clip = CursorClip(frames: [try ImportTests().frame(.red)])
        let role = CursorRole(id: "com.apple.coregraphics.Arrow", name: "正常选择", clips: ["normal": clip, "press": clip], splitClickAnimation: false)
        let theme = GalleryTheme(name: "Archive", roles: [role])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gallery")
        defer { try? FileManager.default.removeItem(at: url) }
        try ThemeFiles.save(theme, to: url)
        expectEqual(try ThemeFiles.load(url), theme)
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        expectEqual((object["images"] as! [String: Any]).count, 1)
        expectEqual(object["formatVersion"] as! Int, 2)

        // An unused alternative's original frames must still pass the same
        // import checks as the displayed artwork in either archive format.
        var invalid = theme
        var alternative = clip
        alternative.originalFrames = [Data([0, 1, 2, 3])]
        invalid.roles[0].variants["normal"] = [CursorVariant(id: "other", name: "Other", clip: alternative)]
        for bytes in [try JSONEncoder().encode(invalid), try ThemeFiles.encoded(invalid)] {
            try bytes.write(to: url)
            expectThrows(try ThemeFiles.load(url))
        }
    }
    func testUnknownDoesNotPoisonLaterKnownMatch() throws {
        let helper = ImportTests()
        let red = CursorClip(frames: [try helper.frame(.red)], hotX: 4, hotY: 4)
        let blue = CursorClip(frames: [try helper.frame(.blue)], hotX: 4, hotY: 4)
        var matcher = CursorMatcher(); matcher.add(red, role: "arrow")
        expectEqual(matcher.match(red), ["arrow"])
        expectEqual(matcher.match(blue), [])
        expectEqual(matcher.match(red), ["arrow"])
    }
}
