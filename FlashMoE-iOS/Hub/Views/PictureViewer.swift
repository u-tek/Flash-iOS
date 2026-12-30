/*
 * PictureViewer.swift — pictures on their own, full screen: pinch or double-tap to zoom, drag
 * to look around, swipe for the next one, tap to hide the bar, pull down to put it back where
 * it was. Share, save and delete are in the bar. Every picture in the app opens in this one.
 */

import SwiftUI
import ImageIO
import UIKit
import HubKit

/// What to open the viewer on: the pictures it can swipe through, and the first to show.
struct PictureShow: Identifiable {
    let id = UUID()
    var pictures: [Attachment]
    var first: UUID

    init(_ pictures: [Attachment], first: UUID) { self.pictures = pictures; self.first = first }
    init(_ picture: Attachment) { self.init([picture], first: picture.id) }
}

struct PictureViewer: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ConversationStore.self) private var store
    @Environment(AppRouter.self) private var router
    @State private var pictures: [Attachment]
    @State private var current: UUID?
    @State private var zoomed = false
    @State private var bare = false
    @State private var saved: UUID?
    @State private var deleting: Attachment?
    /// for somebody opposite, on the Duo's back screen
    @State private var opposite: Attachment?
    @Environment(\.hasHinge) private var hasHinge
    /// where the small ones are, and who wants to know which one is showing
    private let space: Namespace.ID?
    private let onTurn: (UUID) -> Void

    init(_ show: PictureShow, space: Namespace.ID? = nil, onTurn: @escaping (UUID) -> Void = { _ in }) {
        _pictures = State(initialValue: show.pictures)
        _current = State(initialValue: show.first)
        self.space = space
        self.onTurn = onTurn
    }

    private var picture: Attachment? { pictures.first { $0.id == current } ?? pictures.first }

    var body: some View {
        NavigationStack {
            GeometryReader { g in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(pictures) { a in
                            ZoomablePicture(file: AttachmentStore.url(a), isCurrent: a.id == picture?.id, zoomed: $zoomed) {
                                withAnimation(Theme.Motion.quick) { bare.toggle() }
                            }
                            .frame(width: g.size.width, height: g.size.height)
                            .accessibilityLabel(a.displayName)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $current)
                .scrollIndicators(.hidden)
                .scrollDisabled(zoomed || pictures.count < 2)
            }
            .ignoresSafeArea()
            .background(Color.black.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if let a = picture {
                        Button("Change") { dismiss(); router.edit(a) }
                        ShareLink(item: AttachmentStore.url(a))
                        if hasHinge { Button { opposite = a } label: { Image(systemName: "person.wave.2") }.accessibilityLabel("Show on the back") }
                        Button { PictureFiles.saveToPhotos(a); saved = a.id } label: {
                            Image(systemName: saved == a.id ? "checkmark" : "square.and.arrow.down")
                        }
                        .accessibilityLabel(saved == a.id ? "Saved" : "Save to Photos")
                        Button { deleting = a } label: { Image(systemName: "trash") }.accessibilityLabel("Delete")
                    }
                }
            }
            .toolbar(bare ? .hidden : .visible, for: .navigationBar)
            .deletesPicture($deleting, delete: remove)
        }
        .fullScreenCover(item: $opposite) { a in BackPage(picture: PictureFiles.image(a)) }
        .statusBarHidden(bare)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(zoomed)
        .onChange(of: current) { _, id in if let id { onTurn(id) } }
        .modifier(GrownFrom(id: picture?.id ?? UUID(), space: space))
        .background { if let picture, Seal.chat(with: [picture.id]) != nil { SealedMark().ignoresSafeArea() } }
    }

    /// Shows the next picture, or closes after the last one.
    private func remove(_ a: Attachment) {
        guard let i = pictures.firstIndex(where: { $0.id == a.id }) else { return }
        let next = pictures.indices.contains(i + 1) ? pictures[i + 1].id : i > 0 ? pictures[i - 1].id : nil
        store.deletePicture(a)
        guard let next else { dismiss(); return }
        zoomed = false
        withAnimation(Theme.Motion.quick) {
            pictures.remove(at: i)
            current = next
        }
    }
}

extension View {
    /// Opens pictures out of the small one that was tapped (`GrowsFrom` with the attachment's id).
    func pictureViewer(_ show: Binding<PictureShow?>, from space: Namespace.ID, onTurn: @escaping (UUID) -> Void = { _ in }) -> some View {
        fullScreenCover(item: show) { PictureViewer($0, space: space, onTurn: onTurn) }
    }

    /// Asks before a picture is deleted.
    func deletesPicture(_ asked: Binding<Attachment?>, delete: @escaping (Attachment) -> Void) -> some View {
        alert("Delete this picture?", isPresented: Binding(get: { asked.wrappedValue != nil }, set: { if !$0 { asked.wrappedValue = nil } }),
              presenting: asked.wrappedValue) { a in
            Button("Delete", role: .destructive) { delete(a) }
            Button("Cancel", role: .cancel) {}
        }
    }
}

enum PictureFiles {
    static func image(_ a: Attachment) -> UIImage? { UIImage(contentsOfFile: AttachmentStore.url(a).path) }

    nonisolated(unsafe) private static let made: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.totalCostLimit = 60 << 20; return c }()
    nonisolated(unsafe) private static let sizes = NSCache<NSString, NSValue>()

    /// A picture's size, from the start of its file. Nil when there's no picture there.
    static func size(_ file: URL) -> CGSize? {
        if let s = sizes.object(forKey: file.path as NSString) { return s.cgSizeValue }
        guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary), let s = size(source) else { return nil }
        sizes.setObject(NSValue(cgSize: s), forKey: file.path as NSString)
        return s
    }

    private static func size(_ source: CGImageSource) -> CGSize? {
        guard let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = (p[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue, let h = (p[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              w > 0, h > 0 else { return nil }
        let lies = ((p[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1) >= 5
        return lies ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
    }

    static func key(_ file: URL, _ side: CGFloat, _ version: String) -> String { "\(file.path)|\(Int(side))|\(version)" }
    static func kept(_ key: String) -> UIImage? { made.object(forKey: key as NSString) }

    /// A copy as large as it's shown (`side`: its shorter one, in points), made off the main thread.
    static func small(_ file: URL, side: CGFloat, key: String) async -> UIImage? {
        let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary), let s = size(source) else { return nil }
            let long = max(s.width, s.height), short = min(s.width, s.height)
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceShouldCacheImmediately: true,
                                            kCGImageSourceThumbnailMaxPixelSize: Int(min(long, side * 3 * long / short).rounded(.up))]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
        }.value
        if let image { made.setObject(image, forKey: key as NSString, cost: Int(image.size.width * image.size.height) * 4) }
        return image
    }

    static func saveToPhotos(_ a: Attachment) {
        if let img = image(a) { UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil) }
    }
}

/// A picture from a file, filling what it's given. It's read and shrunk off the main thread,
/// and there at once when it scrolls back in.
struct FilePicture: View {
    let file: URL?
    /// About how large it's shown.
    let side: CGFloat
    var alignment: Alignment = .center
    /// Changes when the file was written again.
    var version = ""
    @State private var loaded: (key: String, image: UIImage)?

    private var key: String? { file.map { PictureFiles.key($0, side, version) } }

    var body: some View {
        let key = self.key
        let image = key.flatMap { k in loaded?.key == k ? loaded?.image : PictureFiles.kept(k) }
        Color.clear
            .overlay(alignment: alignment) { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .clipped()
            .task(id: key) {
                guard let file, let key else { return }
                if let i = PictureFiles.kept(key) { loaded = (key, i); return }
                let i = await PictureFiles.small(file, side: side, key: key)
                if let i, !Task.isCancelled { loaded = (key, i) }
            }
    }
}

extension ConversationStore {
    /// Takes a picture out of the chats that show it, and its file off the phone. In Create's own
    /// chat the request goes too, once none of its pictures are left.
    func deletePicture(_ a: Attachment) {
        func shows(_ p: ContentPart) -> Bool {
            switch p {
            case .generatedImage(let x), .attachment(let x): return x.id == a.id
            default: return false
            }
        }
        for c in conversations where c.messages.contains(where: { $0.parts.contains(where: shows) }) {
            update(c.id, touch: false) { c in
                for i in c.messages.indices.reversed() where c.messages[i].parts.contains(where: shows) {
                    c.messages[i].parts.removeAll(where: shows)
                    guard c.messages[i].parts.isEmpty else { continue }
                    if c.isPictureStudio {
                        c.messages.remove(at: i)
                        if i > 0, c.messages[i - 1].role == .user { c.messages.remove(at: i - 1) }
                    } else {
                        c.messages[i].parts = [.text("Picture deleted")]
                    }
                }
            }
        }
        AttachmentStore.remove(a)
        PictureSessions.shared.deleted(a.id)
        flush()
    }
}

extension Conversation {
    static let pictureStudio = "Image Studio"
    /// The chat Create keeps its pictures in.
    var isPictureStudio: Bool { title == Self.pictureStudio && !toolsEnabled }
    /// What it's called where it's listed.
    var shownTitle: String { isPictureStudio ? "Create" : title }

    /// The line under its title: what was said last.
    var lastWords: String {
        if isDark { return "" }   // nor in a widget
        guard let m = messages.last(where: { !$0.text.isEmpty || $0.isPicture }) else { return "" }
        if m.text.isEmpty { return "Picture" }
        // a question that's in the title already, and nothing after it
        return m.role == .user && ChatTitle.repeats(m.text, title) ? "No reply" : m.text
    }
}

private extension Message {
    var isPicture: Bool { parts.contains { if case .generatedImage = $0 { true } else { false } } }
}

// MARK: - Zoom

/// One picture that zooms like in Photos.
private struct ZoomablePicture: UIViewRepresentable {
    let file: URL
    let isCurrent: Bool
    @Binding var zoomed: Bool
    let onTap: () -> Void

    func makeUIView(context: Context) -> ZoomView {
        let v = ZoomView()
        v.load(file)
        return v
    }

    func updateUIView(_ v: ZoomView, context: Context) {
        v.onTap = onTap
        v.onZoom = { z in
            guard isCurrent, zoomed != z else { return }
            Task { @MainActor in zoomed = z }   // not while the view is being laid out
        }
        if !isCurrent { v.reset() }
    }
}

final class ZoomView: UIScrollView, UIScrollViewDelegate {
    private let picture = UIImageView()
    private var laidOut = CGSize.zero
    var onZoom: (Bool) -> Void = { _ in }
    var onTap: () -> Void = {}

    init() {
        super.init(frame: .zero)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 6
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        picture.contentMode = .scaleAspectFit
        addSubview(picture)
        let two = UITapGestureRecognizer(target: self, action: #selector(tappedTwice))
        two.numberOfTapsRequired = 2
        let one = UITapGestureRecognizer(target: self, action: #selector(tappedOnce))
        one.require(toFail: two)
        addGestureRecognizer(two)
        addGestureRecognizer(one)
    }

    required init?(coder: NSCoder) { fatalError("not in a storyboard") }

    func load(_ file: URL) {
        Task { [weak self] in
            let img = await Task.detached(priority: .userInitiated) { UIImage(contentsOfFile: file.path)?.preparingForDisplay() }.value
            guard let self else { return }
            picture.image = img
            laidOut = .zero
            setNeedsLayout()
        }
    }

    func reset() { if zoomScale != 1 { zoomScale = 1 } }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let size = picture.image?.size, size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        if laidOut != bounds.size {   // new, turned or unfolded: whole again
            laidOut = bounds.size
            zoomScale = 1
            let k = min(bounds.width / size.width, bounds.height / size.height)
            picture.frame = CGRect(x: 0, y: 0, width: size.width * k, height: size.height * k)
            contentSize = picture.frame.size
            centre()
        }
    }

    /// Keeps a picture smaller than the screen in the middle of it.
    private func centre() {
        let x = max(0, (bounds.width - contentSize.width) / 2), y = max(0, (bounds.height - contentSize.height) / 2)
        let inset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        if contentInset != inset { contentInset = inset }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centre()
        onZoom(zoomScale > 1.01)
    }

    @objc private func tappedOnce() { onTap() }

    @objc private func tappedTwice(_ tap: UITapGestureRecognizer) {
        if zoomScale > 1.01 { setZoomScale(1, animated: true); return }
        let at = tap.location(in: picture), k: CGFloat = 2.5
        let size = CGSize(width: bounds.width / k, height: bounds.height / k)
        zoom(to: CGRect(x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }
}
