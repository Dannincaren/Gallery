import AppKit
import GalleryCore

/// Preview only. The gallery, runtime and normal autosaves continue to see
/// the committed theme. Snapshots share the underlying immutable PNG data.
struct FrameSequenceDraft {
    enum Action {
        case move(Int), duplicate, remove, append([Data]), restore, undo, redo
    }
    struct Target: Equatable {
        let theme: String
        let role: String
        let motion: Motion
        let variant: String?
    }
    private struct Frame: Equatable {
        let image: Data
        let number: FrameNumber
        static func sequence(_ images: [Data], numbers: [FrameNumber]? = nil) -> [Frame] {
            images.enumerated().map { Frame(image: $0.element, number: numbers?[$0.offset] ?? FrameNumber($0.offset + 1)) }
        }
    }
    private struct Snapshot {
        let frames: [Frame]
        let index: Int
        let highest: Int
    }
    let target: Target
    private let saved: [Frame]
    private let original: [Frame]
    private var frames: [Frame]
    // Share these arrays across redraws and saves. Only edits rebuild them.
    private var images: [Data]
    private var numbers: [FrameNumber]?
    private var highest: Int
    private var retainedNumber: Int?
    private let originalImages: [Data]
    private(set) var animatedRevision = 0
    private(set) var changed = false
    private(set) var canRestore: Bool
    private var past = [Snapshot]()
    private var future = [Snapshot]()
    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    init(target: Target, clip: CursorClip) {
        self.target = target
        saved = Frame.sequence(clip.frames, numbers: clip.frameNumbers)
        frames = saved
        images = clip.frames
        numbers = clip.frameNumbers
        highest = clip.highestFrameNumber
        retainedNumber = clip.lastAssignedFrameNumber
        originalImages = clip.originalFrames ?? clip.frames
        original = Frame.sequence(clip.originalFrames ?? clip.frames)
        canRestore = original != saved
    }
    func matches(_ clip: CursorClip) -> Bool {
        saved == Frame.sequence(clip.frames, numbers: clip.frameNumbers)
    }
    func apply(to clip: inout CursorClip) {
        clip.frames = images
        clip.frameNumbers = numbers
        clip.lastAssignedFrameNumber = retainedNumber
        clip.originalFrames = canRestore ? originalImages : nil
    }

    mutating func perform(_ action: Action, at index: Int) -> Int? {
        guard frames.indices.contains(index) else { return nil }
        let before = Snapshot(frames: frames, index: index, highest: highest)
        var next = index
        switch action {
        case .undo:
            guard let previous = past.popLast() else { return nil }
            future.append(before)
            frames = previous.frames
            highest = previous.highest
            next = previous.index
        case .redo:
            guard let following = future.popLast() else { return nil }
            past.append(before)
            frames = following.frames
            highest = following.highest
            next = following.index
        case .move(let offset):
            guard offset == 1 || offset == -1, frames.indices.contains(index + offset) else { return nil }
            next += offset
            frames.swapAt(index, next)
        case .duplicate:
            guard frames.count < CursorClip.maximumFrames else { return nil }
            next += 1
            let duplicate = frames[index].number.nextCopy(in: frames.map(\.number))
            frames.insert(Frame(image: frames[index].image, number: duplicate), at: next)
        case .remove:
            guard frames.count > 1 else { return nil }
            frames.remove(at: index)
            next = min(index, frames.count - 1)
        case .append(let extra):
            guard !extra.isEmpty, extra.count <= CursorClip.maximumFrames - frames.count else { return nil }
            next = frames.count
            guard highest <= Int(Int32.max) - extra.count else { return nil }
            let first = highest + 1
            highest += extra.count
            for (offset, image) in extra.enumerated() {
                frames.append(Frame(image: image, number: FrameNumber(first + offset)))
            }
        case .restore:
            guard canRestore else { return nil }
            frames = original
            highest = original.count
            next = 0
        }
        switch action {
        case .undo, .redo: break
        default:
            future.removeAll()
            past.append(before)
            if past.count > 64 { past.removeFirst() }
        }
        switch action {
        case .restore: break
        default: animatedRevision &+= 1
        }
        images = frames.map(\.image)
        let labels = frames.map(\.number)
        numbers = labels.enumerated().allSatisfy { $0.element == FrameNumber($0.offset + 1) } ? nil : labels
        retainedNumber = highest > max(original.count, labels.lazy.map(\.base).max() ?? 0) ? highest : nil
        changed = frames != saved
        canRestore = frames != original
        return next
    }
}

extension GalleryStore {
    private var frameTarget: FrameSequenceDraft.Target? {
        guard let index = roleIndex else { return nil }
        return .init(theme: selectedThemeID, role: selectedRole, motion: selectedMotion,
                     variant: theme.roles[index].selectedVariants[selectedMotion.rawValue])
    }
    var hasFrameChanges: Bool { frameDraft?.changed == true }
    var canEditFrames: Bool { !editingActiveTheme && !importing && !mappingEditorOpen }
    var canRestoreFrames: Bool { frameDraft?.canRestore ?? (clip?.originalFrames != nil) }
    var framePreviewClip: CursorClip? {
        guard var clip else { return nil }
        if let draft = frameDraft, draft.target == frameTarget { draft.apply(to: &clip) }
        return clip
    }
    func editFrames(_ action: FrameSequenceDraft.Action, at index: Int) -> Int? {
        guard canEditFrames, let target = frameTarget, let clip else { return nil }
        var draft = frameDraft ?? FrameSequenceDraft(target: target, clip: clip)
        guard draft.target == target, let next = draft.perform(action, at: index) else { return nil }
        frameDraft = draft
        return next
    }
    func discardFrameChanges() { frameDraft = nil }

    @discardableResult
    func saveFrameChanges() -> Bool {
        guard canEditFrames, let draft = frameDraft, draft.changed, draft.target == frameTarget,
              let i = roleIndex, var current = clip, draft.matches(current) else { return false }
        let key = selectedMotion.rawValue
        let version = theme.roles[i].currentVariantID(for: selectedMotion)
        draft.apply(to: &current)
        var candidate = theme
        candidate.updateRoleSettings(for: selectedRole) { role in
            role.clips[key] = current
            if let version, let index = role.variants[key]?.firstIndex(where: { $0.id == version }) {
                role.selectedVariants[key] = version
                role.variants[key]?[index].clip = current
            }
        }
        guard commitFrameTheme(candidate) else { return false }
        frameDraft = nil
        return true
    }

    // SwiftUI actions must return before another SwiftUI button can fire.
    // Resume navigation only after the attached sheet has finished closing.
    struct FrameDecision {
        let target: FrameSequenceDraft.Target
        let leaving: Bool
        let resume: () -> Void
        var choice: GalleryPrompt.Choice = .cancel
    }
    func confirmFrameChanges(leaving: Bool = true, then resume: @escaping () -> Void = {}) {
        guard frameDecision == nil else { return }
        guard let draft = frameDraft, draft.changed else {
            if leaving, frameDraft != nil { discardFrameChanges() }
            resume()
            return
        }
        guard frameTarget == draft.target else { return }
        frameDecision = FrameDecision(target: draft.target, leaving: leaving, resume: resume)
        showingFrameDecision = true
    }

    func chooseFrameAction(_ choice: GalleryPrompt.Choice) {
        guard showingFrameDecision else { return }
        frameDecision?.choice = choice
        showingFrameDecision = false
    }

    func finishFrameDecision() {
        guard let request = frameDecision else { return }
        frameDecision = nil
        guard request.target == frameTarget, request.target == frameDraft?.target else { return }
        switch request.choice {
        case .confirm: guard saveFrameChanges() else { return }
        case .discard where request.leaving: discardFrameChanges()
        default: return
        }
        request.resume()
    }
}
