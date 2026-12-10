import SwiftUI
import UniformTypeIdentifiers

/// The application is deliberately a single-canvas viewer. Folder discovery is
/// retained only as the source for previous/next navigation; it has no persistent
/// browser chrome, list rendering, or sidebar state.
struct ContentView: View {
    @ObservedObject var browser: ImageBrowserStore
    @ObservedObject var updateChecker: UpdateChecker
    /// Stable per-document automation identity. It is not announced by
    /// VoiceOver; it lets the UI suite distinguish multiple real windows even
    /// while their selected image and native window title change.
    let windowAccessibilityIdentifier: String?
    let showPDFPagePicker: (L10n) -> Void
    @AppStorage("luma.language") private var languageRaw = AppLanguage.automatic.rawValue
    @AppStorage("luma.appearance") private var appearanceRaw = AppAppearance.system.rawValue
    @State private var isDropTarget = false
    @State private var dropTask: Task<Void, Never>?

    private var language: AppLanguage { AppLanguage(rawValue: languageRaw) ?? .automatic }
    private var appearance: AppAppearance { AppAppearance(rawValue: appearanceRaw) ?? .system }
    private var l: L10n { L10n(language: language) }

    var body: some View {
        // Фон просмотрщика всегда чёрный, поэтому его содержимое рисуется в тёмной теме независимо от оформления окна.
        viewer
            .environment(\.colorScheme, .dark)
            .environment(\.locale, language.locale)
    }

    private var viewer: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            ImageCanvasView(browser: browser, l: l, showPDFPagePicker: showPDFPagePicker)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            // An available-update notice is transient chrome. Overlay it so it
            // never changes the canvas height that the document window locks
            // to the current image aspect ratio.
            VStack(spacing: 8) {
                UpdateAvailableBanner(checker: updateChecker, l: l)
                OpeningWindowsMessage(notice: LumaViewWindowRegistry.shared.batchOpenNotice, l: l)
            }
                .zIndex(1)
            if browser.isHelpVisible {
                ShortcutsOverlay(l: l) { browser.isHelpVisible = false }
                    .zIndex(2)
                    .transition(.opacity)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTarget, perform: receiveDrop(providers:))
        .onDisappear {
            dropTask?.cancel()
            dropTask = nil
        }
        .overlay {
            if isDropTarget {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.accentColor.opacity(0.09))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    }
                    .padding(20)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(windowAccessibilityIdentifier.map { "window.document.\($0)" } ?? "window.welcome")
    }

    private func receiveDrop(providers: [NSItemProvider]) -> Bool {
        guard providers.contains(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else { return false }
        dropTask?.cancel()
        let selectionGeneration = browser.selectionGeneration
        let openRevision = browser.documentOpenRevision
        dropTask = Task { @MainActor [weak browser] in
            let urls = await DocumentDrop.fileURLs(from: providers)
            // A slow provider must not replace a newer drop, a file opened
            // meanwhile, or reopen documents after its window disappeared.
            guard !Task.isCancelled, let browser,
                  browser.selectionGeneration == selectionGeneration,
                  browser.documentOpenRevision == openRevision else { return }
            if urls.count == 1, let url = urls.first {
                browser.requestOpen(url)
            } else {
                let images = await DocumentFileAccess.probe(or: [URL]()) {
                    ExternalDocumentOpenRoute.acceptedURLs(from: urls, isCancelled: $0)
                }
                guard !Task.isCancelled, browser.selectionGeneration == selectionGeneration,
                      browser.documentOpenRevision == openRevision else { return }
                if images.isEmpty, let url = urls.first { browser.requestOpen(url) }
                else { LumaViewWindowRegistry.shared.openPreparedDocuments(images) }
            }
        }
        return true
    }
}

private struct OpeningWindowsMessage: View {
    @ObservedObject var notice: BatchOpenNotice
    let l: L10n

    var body: some View {
        if let count = notice.count {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text(l.text("window.openingBatch", count))
            }
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .padding(.top, 8)
            .allowsHitTesting(false)
        }
    }
}

/// Displays the one canonical LumaView logo asset. It is intentionally not
/// re-drawn in SwiftUI, so every placement shares the approved mark exactly.
/// The asset is a full square; this mask matches the macOS app icon squircle.
struct LumaMark: View {
    /// Continuous corner radius as a fraction of the side, matching the system icon mask.
    static let cornerRadiusRatio: CGFloat = 0.2237

    let size: CGFloat

    init(size: CGFloat = 18) {
        self.size = size
    }

    var body: some View {
        Image("LumaLogo")
            .resizable()
            .renderingMode(.original)
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * Self.cornerRadiusRatio, style: .continuous))
            .accessibilityLabel("LikeWinView")
    }
}

struct LumaWordmark: View {
    var body: some View {
        HStack(spacing: 7) {
            LumaMark(size: 18)
            Text("LikeWinView")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("LikeWinView")
    }
}

/// Resolve every dropped file in its original order. No window/UI work happens
/// in item-provider callbacks, and duplicate aliases are opened only once.
@MainActor
enum DocumentDrop {
    static func fileURLs(from providers: [NSItemProvider]) async -> [URL] {
        var urls: [URL] = []
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            guard !Task.isCancelled else { return [] }
            let url: URL? = await withCheckedContinuation { continuation in
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                    continuation.resume(returning: url)
                }
            }
            guard !Task.isCancelled else { return [] }
            if let url, url.isFileURL {
                urls.append(url)
            }
        }
        let droppedURLs = urls
        let canonicalURLs = await DocumentFileAccess.probe(or: [URL]()) { isCancelled in
            var seen = Set<URL>()
            return droppedURLs.compactMap { url in
                guard !isCancelled() else { return nil }
                let canonical = url.standardizedFileURL.resolvingSymlinksInPath()
                return seen.insert(canonical).inserted ? canonical : nil
            }
        }
        return Task.isCancelled ? [] : canonicalURLs
    }
}

/// Окно «О программе»: что это за приложение и какие есть горячие клавиши. Рисуется поверх изображения,
/// поэтому одинаково работает и в полноэкранном, и в оконном режиме.
private struct ShortcutsOverlay: View {
    let l: L10n
    let close: () -> Void

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    private var rows: [(keys: String, text: String)] {
        [
            ("\(l.text("help.key.space")) / →", l.text("help.next")),
            ("←", l.text("help.previous")),
            ("+ / −", l.text("help.zoom")),
            ("F", l.text("help.fullscreen")),
            ("C / ⌘C", l.text("help.copy")),
            ("⌫ / ⌦ (Delete)", l.text("help.trash")),
            ("fn + ⌫ / fn + ⌦", l.text("help.trashNow")),
            ("↩", l.text("help.reveal")),
            ("I", l.text("help.info")),
            ("N", l.text("help.statusBar")),
            ("Esc", l.text("help.quit")),
            (l.text("help.trackpad"), l.text("help.gestures"))
        ]
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea().onTapGesture(perform: close)
            GeometryReader { geometry in
                ScrollView(.vertical, showsIndicators: false) {
                    card.padding(24).frame(maxWidth: .infinity, minHeight: geometry.size.height)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("help.overlay")
    }

    private var card: some View {
        VStack(spacing: 14) {
            LumaMark(size: 64).accessibilityHidden(true)
            Text("LikeWinView").font(.system(size: 24, weight: .bold, design: .rounded))
            if !version.isEmpty {
                Text(version).font(.caption).foregroundStyle(.secondary)
            }
            Text(l.text("about.description"))
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Divider().padding(.vertical, 2)
            Text(l.text("help.title")).font(.headline)
            VStack(spacing: 7) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text(row.keys)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                            .frame(width: 130, alignment: .trailing)
                        Text(row.text)
                            .font(.system(size: 13))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text(l.text("help.close")).font(.caption).foregroundStyle(.secondary).padding(.top, 4)
        }
        .padding(26)
        .frame(width: 520)
        .background(Color(white: 0.13), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
        .onTapGesture {}
    }
}
