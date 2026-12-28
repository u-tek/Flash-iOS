/*
 * FoundRows.swift — what the search in Chats found that isn't a chat: files, recordings,
 * pictures and the journal, under the chats. A tap opens it where the words are.
 */

import HubKit
import QuickLook
import SwiftUI

struct FoundRows: View {
    /// what's searched for
    let words: String
    let leading: CGFloat
    let trailing: CGFloat
    @State private var desk = FindDesk.shared
    @State private var lock = JournalLock.shared
    @State private var all: Set<FindGroup> = []
    @State private var show: PictureShow?
    @State private var photo: PhotoHit?
    @State private var look: URL?
    @Environment(AppRouter.self) private var router
    @Environment(ConversationStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @Namespace private var space

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if desk.isFor(words) {
                rows(.files)
                rows(.recordings)
                pictures
            }
            journal
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: words) { all = [] }
        .pictureViewer($show, from: space)
        .sheet(item: $photo) { PhotoViewer(hit: $0) }
        .quickLookPreview($look)
    }

    private func found(_ g: FindGroup) -> [FoundThing] { desk.found[g] ?? [] }

    /// It was sent or made in a sealed chat.
    private func isSealed(_ f: FoundThing) -> Bool {
        switch f.opens {
        case .file(_, _, _, let chat): store.conversation(chat)?.sealed == true
        case .picture(_, let chat): store.conversation(chat)?.sealed == true
        default: false
        }
    }

    // MARK: files, recordings and the journal's days

    @ViewBuilder private func rows(_ g: FindGroup) -> some View {
        let found = self.found(g)
        if !found.isEmpty {
            FoundHeading(name: g == .journal ? NavItem.journal.title : g.name, leading: leading, trailing: trailing)
            ForEach(all.contains(g) ? found : Array(found.prefix(5))) { f in
                FoundRow(thing: f, words: words, leading: leading, trailing: trailing) { open(f) }
                    .background { if isSealed(f) { SealedMark() } }
            }
            more(g, found.count, over: 5)
        }
    }

    @ViewBuilder private func more(_ g: FindGroup, _ count: Int, over few: Int) -> some View {
        if count > few, !all.contains(g) {
            Button("Show all \(count)") { all.insert(g) }.buttonStyle(.wideQuiet)
                .padding(.leading, leading).padding(.trailing, trailing).padding(.top, Theme.Space.s)
        }
    }

    /// With the lock on it only offers to open it, whatever is in there.
    @ViewBuilder private var journal: some View {
        if desk.hasJournal, lock.isShut {
            FoundHeading(name: NavItem.journal.title, leading: leading, trailing: trailing)
            Button("Unlock") { Task { if await lock.unlock() { desk.again() } } }.buttonStyle(.pillQuiet)
                .padding(.leading, leading).padding(.trailing, trailing).padding(.vertical, Theme.Space.s)
        } else if desk.isFor(words), phase == .active || !desk.isJournalLocked {
            rows(.journal)
        }
    }

    // MARK: pictures

    @ViewBuilder private var pictures: some View {
        let found = self.found(.pictures)
        if !found.isEmpty {
            FoundHeading(name: FindGroup.pictures.name, leading: leading, trailing: trailing)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 74, maximum: 130), spacing: Theme.Space.s)], spacing: Theme.Space.s) {
                ForEach(all.contains(.pictures) ? found : Array(found.prefix(8))) { f in
                    Button { open(f) } label: { FoundPicture(thing: f, space: space) }
                        .buttonStyle(.press)
                        .background { if isSealed(f) { SealedMark() } }
                        .accessibilityLabel(f.title)
                }
            }
            .padding(.leading, leading).padding(.trailing, trailing).padding(.vertical, Theme.Space.s)
            more(.pictures, found.count, over: 8)
        }
    }

    // MARK: opening

    private func open(_ f: FoundThing) {
        switch f.opens {
        case .chat: break   // those are rows of the list itself
        case .file(let ref, let place, let reads, let chat):
            guard reads else { look = ref.url; return }
            let d = FileDesk.on(ref)
            d.chat = chat   // what's asked on its page keeps to a sealed chat's rules
            if let place { d.show(place) }
            router.open(.file(ref), in: chat.map { AppPage.chat($0) } ?? .files)
        case .recording(let id, let second):
            let d = RecordingDesk.on(id), r = RecordingStore.shared.recording(id)
            if let second { d.show(second, in: r) } else if r?.notes != nil { d.open.insert(-1) }
            router.open(.recording(id), in: .files)
        case .picture(let a, _):
            show = PictureShow(found(.pictures).compactMap { p in if case .picture(let a, _) = p.opens { return a }; return nil }, first: a.id)
        case .photo(let p): photo = p
        case .entry(let id): router.open(.journalEntry(id), in: .journal)
        }
    }
}

/// The name of a group, as over the chats.
private struct FoundHeading: View {
    let name: String
    let leading: CGFloat
    let trailing: CGFloat
    var body: some View {
        Text(name).font(Theme.Typography.groupTitle).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader)
            .padding(.leading, leading).padding(.trailing, trailing)
            .padding(.top, Theme.Space.xl + Theme.Space.xs).padding(.bottom, Theme.Space.s + 2)
    }
}

/// Something that was found: its name, where in it, and the words. It looks like a chat's row.
private struct FoundRow: View {
    let thing: FoundThing
    let words: String
    let leading: CGFloat
    let trailing: CGFloat
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: Theme.Space.m + 3) {
                ListTile(symbol: thing.symbol)
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                        Found.marked(thing.title, words).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                        Spacer(minLength: 0)
                        if let n = thing.note {
                            Text(n).font(Theme.Typography.meta).monospacedDigit().foregroundStyle(Theme.Palette.textTertiary).fixedSize()
                        }
                    }
                    if let l = thing.line, !l.isEmpty {
                        Found.marked(l, words).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                    }
                }
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: Theme.Size.tile, alignment: .leading)
            .padding(.vertical, Theme.Space.m)
            .padding(.leading, leading).padding(.trailing, trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// A picture of the app's own, or one of the photos.
private struct FoundPicture: View {
    let thing: FoundThing
    let space: Namespace.ID
    @State private var photo: UIImage?

    var body: some View {
        ZStack {
            Theme.Palette.surfaceStrong
            if case .picture(let a, _) = thing.opens { FilePicture(file: AttachmentStore.url(a), side: 130) }
            else if let photo { Color.clear.overlay { Image(uiImage: photo).resizable().scaledToFill() }.clipped() }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tileSmall, style: .continuous))
        .modifier(GrowsFrom(id: id, space: space, radius: Theme.Radius.tileSmall))
        .task(id: thing.id) {
            if case .photo(let p) = thing.opens { photo = await PhotoIndexer.thumbnail(p.id, side: 390) }
        }
    }

    /// what the viewer grows out of
    private var id: AnyHashable {
        if case .picture(let a, _) = thing.opens { return a.id }
        return thing.id
    }
}
