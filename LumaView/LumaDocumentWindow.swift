import AppKit
import Combine
import ImageIO

/// Page keys belong to this document, not to a SwiftUI scene or a global
/// event monitor. Monterey does not reliably register shortcuts on the HUD.
class LumaDocumentWindow: NSWindow {
    /// Физические коды клавиш не зависят от раскладки (например, русской).
    enum KeyCode {
        static let c: UInt16 = 8
        static let f: UInt16 = 3
        static let i: UInt16 = 34
        static let n: UInt16 = 45
        static let returnKey: UInt16 = 36
        static let keypadEnter: UInt16 = 76
        static let space: UInt16 = 49
        static let backspace: UInt16 = 51
        static let escape: UInt16 = 53
        static let forwardDelete: UInt16 = 117
        static let leftArrow: UInt16 = 123
        static let rightArrow: UInt16 = 124
        static let equal: UInt16 = 24
        static let minus: UInt16 = 27
        static let keypadPlus: UInt16 = 69
        static let keypadMinus: UInt16 = 78
    }

    weak var browser: ImageBrowserStore?
    var trashNoticeDefaults: UserDefaults = .standard
    /// Контроллер окна знает о переходах в полный экран, поэтому переключение делегируется ему.
    var fullScreenToggleHandler: (() -> Void)?
    /// Завершение программы вынесено в замыкание, чтобы его можно было подменить в тестах.
    var quitHandler: () -> Void = { NSApp.terminate(nil) }
    /// Провайдер данных буфера обмена должен жить, пока буфер обмена владеет элементом.
    private var pasteboardProvider: ImagePasteboardProvider?
    private var copyNoticeTask: Task<Void, Never>?

    /// Пользователь не может вернуть тулбар через меню или контекстное меню заголовка.
    override func toggleToolbarShown(_ sender: Any?) {}

    /// Физически зажата ли клавиша fn. Флаг .function у самой клавиши Forward Delete выставляется всегда, поэтому состояние fn берём из flagsChanged.
    var isFnHeld = false

    override func sendEvent(_ event: NSEvent) {
        if event.type == .flagsChanged { isFnHeld = event.modifierFlags.contains(.function) }
        if handleViewerKey(event) { return }
        if handleTrashShortcut(event) { return }
        if handlePDFNavigation(event) { return }
        super.sendEvent(event)
    }

    private var currentLocalization: L10n {
        let raw = UserDefaults.standard.string(forKey: "luma.language") ?? "automatic"
        return L10n(language: AppLanguage(rawValue: raw) ?? .automatic)
    }

    /// Общие условия: событие адресовано именно этому окну, нет листов/модальных окон и текстового ввода.
    private func acceptsViewerKey(_ event: NSEvent) -> Bool {
        event.type == .keyDown && isKeyWindow && event.windowNumber == windowNumber
            && attachedSheet == nil && NSApp?.modalWindow == nil
            && !(firstResponder is NSTextView) && !(firstResponder is NSControl)
    }

    /// Горячие клавиши просмотрщика: Esc, F, C, I, N, Space, стрелки, Return, +/-.
    @discardableResult
    func handleViewerKey(_ event: NSEvent) -> Bool {
        guard acceptsViewerKey(event), let browser else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])

        // ⌘C работает всегда, когда есть что копировать.
        if flags == .command, event.keyCode == KeyCode.c {
            if !event.isARepeat { copySelectedImage() }
            return browser.selectedURL != nil
        }

        // Пока открыто окно справки, остальные клавиши не должны ничего делать с фотографией.
        if browser.isHelpVisible {
            guard !flags.contains(.command) else { return false }
            if [KeyCode.escape, KeyCode.i, KeyCode.returnKey, KeyCode.keypadEnter].contains(event.keyCode) {
                if !event.isARepeat { browser.isHelpVisible = false }
            }
            return true
        }

        let hasSelection = browser.selectedURL != nil
        let zoomFlags = flags.subtracting(.shift)
        if zoomFlags.isEmpty, let direction = zoomDirection(for: event) {
            guard hasSelection else { return false }
            if direction > 0 { browser.zoomIn() } else { browser.zoomOut() }
            return true
        }

        guard flags.isEmpty else { return false }
        switch event.keyCode {
        case KeyCode.escape:
            if !event.isARepeat { quitHandler() }
            return true
        case KeyCode.f:
            if !event.isARepeat { fullScreenToggleHandler?() }
            return true
        case KeyCode.i:
            if !event.isARepeat { browser.isHelpVisible.toggle() }
            return true
        case KeyCode.n:
            // Настройка общая для всех окон и сохраняется между запусками (читается через @AppStorage в канве).
            if !event.isARepeat {
                let defaults = UserDefaults.standard
                defaults.set(!(defaults.object(forKey: ImageCanvasView.showsStatusBarKey) as? Bool ?? true), forKey: ImageCanvasView.showsStatusBarKey)
            }
            return true
        case KeyCode.c:
            guard hasSelection else { return false }
            if !event.isARepeat { copySelectedImage() }
            return true
        case KeyCode.space, KeyCode.rightArrow:
            // Для многостраничного PDF стрелки вверх/вниз по-прежнему листают страницы, а вправо — файлы.
            guard hasSelection else { return false }
            browser.next()
            return true
        case KeyCode.leftArrow:
            guard hasSelection else { return false }
            browser.previous()
            return true
        case KeyCode.returnKey, KeyCode.keypadEnter:
            guard hasSelection else { return false }
            if !event.isARepeat { revealInFinderAndClose() }
            return true
        default:
            return false
        }
    }

    /// +1 для увеличения, -1 для уменьшения, nil если клавиша не относится к масштабу.
    private func zoomDirection(for event: NSEvent) -> Int? {
        switch event.keyCode {
        case KeyCode.keypadPlus: return 1
        case KeyCode.keypadMinus: return -1
        default: break
        }
        switch event.charactersIgnoringModifiers {
        case "+", "=": return 1
        case "-", "_": return -1
        default: break
        }
        switch event.keyCode {
        case KeyCode.equal: return 1
        case KeyCode.minus: return -1
        default: return nil
        }
    }

    /// Enter: закрыть просмотр и показать файл в Finder (открывается папка с выделенным файлом).
    func revealInFinderAndClose() {
        browser?.revealInFinder()
        close()
    }

    // MARK: - Полный экран без отдельного рабочего стола

    /// Нативный полноэкранный режим создаёт отдельный Space: при входе и выходе macOS показывает анимацию переключения рабочих столов,
    /// а после закрытия окна выбрасывает пользователя на первый рабочий стол. Поэтому полный экран сделан вручную: окно без рамки
    /// растягивается на экран на текущем рабочем столе, а Dock и строка меню скрываются через presentationOptions.
    private(set) var isPseudoFullScreen = false
    /// Пока показано модальное окно диалога удаления, ключевым становится оно, а не это окно.
    private var isShowingModalAlert = false
    private var frameBeforeFullScreen: NSRect?
    private var styleMaskBeforeFullScreen: NSWindow.StyleMask?
    private var hadShadowBeforeFullScreen = true

    /// У окна без рамки по умолчанию нет возможности стать главным, из-за чего не работала бы клавиатура.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    func enterPseudoFullScreen() {
        guard !isPseudoFullScreen, let screen = screen ?? NSScreen.main else { return }
        isPseudoFullScreen = true
        frameBeforeFullScreen = frame
        styleMaskBeforeFullScreen = styleMask
        hadShadowBeforeFullScreen = hasShadow
        // Минимальный размер и пропорции относятся к оконному режиму и не должны мешать растягиванию на экран.
        contentAspectRatio = .zero
        // Безопасная зона (вырез под камеру) задаётся до смены рамки: первый же кадр рисуется уже ниже выреза, без «прыжка».
        applyFullScreenSafeArea(screen.safeAreaInsets)
        styleMask = [.borderless]
        hasShadow = false
        setFrame(screen.frame, display: true)
        updatePresentationOptions()
    }

    /// Окно занимает весь экран (фон чёрный, поэтому полоса у выреза не заметна), а содержимое SwiftUI не заходит в безопасную зону.
    func applyFullScreenSafeArea(_ insets: NSEdgeInsets) {
        contentView?.additionalSafeAreaInsets = insets
    }

    /// Временно поднимает окно выше системных окон, чтобы затухающее превью файла из анимации открытия (Finder) не было видно поверх чёрного фона.
    func raiseAboveSystemOpenAnimation() {
        level = .screenSaver
    }

    /// Возвращает обычный уровень окна, чтобы оно не перекрывало диалоги и другие приложения.
    func restoreNormalLevel() {
        if level != .normal { level = .normal }
    }

    func exitPseudoFullScreen() {
        guard isPseudoFullScreen else { return }
        isPseudoFullScreen = false
        restoreNormalLevel()
        applyFullScreenSafeArea(NSEdgeInsets())
        if let styleMaskBeforeFullScreen { styleMask = styleMaskBeforeFullScreen }
        hasShadow = hadShadowBeforeFullScreen
        if let frameBeforeFullScreen { setFrame(frameBeforeFullScreen, display: true) }
        frameBeforeFullScreen = nil
        styleMaskBeforeFullScreen = nil
        updatePresentationOptions()
        installZoomButtonOverride()
    }

    /// Скрываем Dock и строку меню только пока окно в полном экране и активно: настройки Dock и меню нужны остальным окнам приложения.
    /// Пока над окном показан диалог (sheet или модальное окно), ключевым становится он, а не окно, — но Dock и меню при этом должны оставаться скрытыми.
    func updatePresentationOptions(isClosing: Bool = false) {
        let shouldHide = isPseudoFullScreen && (isKeyWindow || attachedSheet != nil || isShowingModalAlert) && !isClosing
        let options: NSApplication.PresentationOptions = shouldHide ? [.hideDock, .hideMenuBar] : []
        if NSApp.presentationOptions != options { NSApp.presentationOptions = options }
    }

    /// Зелёная кнопка окна должна включать наш полный экран, а не нативный.
    func installZoomButtonOverride() {
        guard let button = standardWindowButton(.zoomButton) else { return }
        button.target = self
        button.action = #selector(zoomButtonPressed(_:))
    }

    @objc private func zoomButtonPressed(_ sender: Any?) {
        fullScreenToggleHandler?()
    }

    override func becomeKey() {
        super.becomeKey()
        updatePresentationOptions()
    }

    override func resignKey() {
        isFnHeld = false
        super.resignKey()
        updatePresentationOptions()
    }

    // MARK: - Копирование в буфер обмена

    /// Меню «Правка → Скопировать» приходит сюда по цепочке ответчиков.
    @objc func copy(_ sender: Any?) {
        copySelectedImage()
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(copy(_:)) { return browser?.selectedURL != nil }
        return super.validateMenuItem(menuItem)
    }

    func copySelectedImage() {
        guard let browser, let url = browser.selectedURL else { return }
        let provider = ImagePasteboardProvider(url: url, pageIndex: browser.pdfPageIndex)
        let item = NSPasteboardItem()
        // Файл вставляется в Finder, а PNG/TIFF — в редакторы и мессенджеры. Пиксели готовятся лениво.
        item.setString(url.absoluteString, forType: .fileURL)
        item.setDataProvider(provider, forTypes: [.png, .tiff])
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else { return }
        pasteboardProvider = provider
        browser.status = .copied
        copyNoticeTask?.cancel()
        copyNoticeTask = Task { @MainActor [weak browser] in
            do { try await Task.sleep(nanoseconds: 1_500_000_000) } catch { return }
            if browser?.status == .copied { browser?.status = nil }
        }
    }

    // MARK: - Жесты трекпада

    /// Смахивание двумя/тремя пальцами: влево — следующее фото, вправо — предыдущее.
    override func swipe(with event: NSEvent) {
        guard let browser, browser.selectedURL != nil, !browser.isHelpVisible, attachedSheet == nil else {
            super.swipe(with: event)
            return
        }
        if event.deltaX > 0 { browser.next() }
        else if event.deltaX < 0 { browser.previous() }
        else { super.swipe(with: event) }
    }

    /// Двойное касание двумя пальцами (smart zoom): между «вписать» и увеличением.
    override func smartMagnify(with event: NSEvent) {
        guard let browser, browser.selectedURL != nil else { return super.smartMagnify(with: event) }
        if browser.zoom == 1 { browser.zoom = 2.5 } else { browser.fitImage() }
    }

    // MARK: - Удаление

    /// Backspace и Delete (Forward Delete) — диалог «Удалить фото?» с фокусом на кнопке «Удалить»; с зажатой fn (fn + ⌫ или fn + ⌦) — без диалога.
    @discardableResult
    func handleTrashShortcut(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.keyCode == KeyCode.backspace || event.keyCode == KeyCode.forwardDelete,
              isKeyWindow, event.windowNumber == windowNumber,
              attachedSheet == nil, NSApp?.modalWindow == nil,
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              !(firstResponder is NSTextView), !(firstResponder is NSControl),
              browser?.isHelpVisible != true,
              browser?.canMoveToTrash == true else { return false }
        // Holding Delete must never remove the next image by key repeat.
        if !event.isARepeat {
            if isFnHeld {
                moveSelectedFileToTrashImmediately(currentLocalization)
            } else {
                confirmAndMoveSelectedFileToTrash(currentLocalization)
            }
        }
        return true
    }

    /// Диалог показывается всегда; кнопка «Удалить» — по умолчанию, поэтому Return подтверждает удаление.
    func confirmAndMoveSelectedFileToTrash(_ l: L10n) {
        guard attachedSheet == nil, let selection = browser?.trashSelection else { return }
        let alert = NSAlert()
        alert.messageText = l.text("trash.deletePhotoTitle")
        alert.informativeText = l.text("trash.deletePhotoMessage", selection.url.lastPathComponent)
        // Первая кнопка — по умолчанию: фокус на «Удалить», Return подтверждает.
        alert.addButton(withTitle: l.text("button.delete")).keyEquivalent = "\r"
        alert.addButton(withTitle: l.text("button.cancel")).keyEquivalent = "\u{1b}"
        presentTrashAlert(alert) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.trashFile(selection, localization: l)
        }
    }

    func moveSelectedFileToTrashImmediately(_ l: L10n) {
        guard attachedSheet == nil, let selection = browser?.trashSelection else { return }
        trashFile(selection, localization: l)
    }

    func moveSelectedFileToTrash(_ l: L10n) {
        guard attachedSheet == nil, let selection = browser?.trashSelection else { return }
        if trashNoticeDefaults.bool(forKey: "luma.trashNoticeAccepted") {
            trashFile(selection, localization: l)
            return
        }
        let alert = NSAlert()
        alert.messageText = l.text("trash.confirmTitle")
        alert.informativeText = l.text("trash.confirmMessage", selection.url.lastPathComponent)
        alert.addButton(withTitle: l.text("menu.moveToTrash"))
        alert.addButton(withTitle: l.text("button.cancel"))
        presentTrashAlert(alert) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.trashFile(selection, localization: l)
        }
    }

    func presentTrashAlert(_ alert: NSAlert, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        // Отдельное модальное окно вместо sheet: система не затемняет содержимое окна с фото.
        isShowingModalAlert = true
        updatePresentationOptions()
        // AppKit сам смещает окно диалога выше центра при показе, поэтому ставим его по центру экрана и повторяем это в момент, когда окно становится ключевым.
        alert.layout()
        let alertWindow = alert.window
        // В полноэкранном режиме центрируем по экрану, в оконном — по окну с фото.
        let area: NSRect? = isPseudoFullScreen ? (screen ?? NSScreen.main)?.frame : frame
        let centerAlert = { [weak alertWindow] in
            guard let alertWindow, let area else { return }
            alertWindow.setFrameOrigin(NSPoint(x: area.midX - alertWindow.frame.width / 2, y: area.midY - alertWindow.frame.height / 2))
        }
        centerAlert()
        let keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: alertWindow, queue: .main) { _ in centerAlert() }
        RunLoop.main.perform(inModes: [.modalPanel, .common]) { centerAlert() }
        let response = NSApp.runModal(for: alertWindow)
        NotificationCenter.default.removeObserver(keyObserver)
        alertWindow.orderOut(nil)
        isShowingModalAlert = false
        // Окно становится ключевым сразу после закрытия диалога, поэтому пересчитываем настройки на следующем такте: без мигания Dock и меню.
        DispatchQueue.main.async { [weak self] in self?.updatePresentationOptions() }
        completion(response)
    }

    private func trashFile(_ selection: TrashSelection, localization l: L10n) {
        // A sheet can outlive its original selection or document window.
        guard browser?.trashSelection == selection else { return }
        Task { [weak self, weak browser] in
            guard let browser else { return }
            do {
                if try await browser.moveSelectedFileToTrash(selection) != nil {
                    self?.trashNoticeDefaults.set(true, forKey: "luma.trashNoticeAccepted")
                }
            } catch {
                guard let self, browser.trashSelection == selection else { return }
                let changed = error is TrashSelectionChanged
                if changed { browser.requestOpen(selection.url) }
                let alert = NSAlert()
                alert.messageText = l.text("trash.failed")
                alert.informativeText = changed ? l.text("trash.selectionChanged") : error.localizedDescription
                alert.addButton(withTitle: l.text("button.ok"))
                self.presentTrashAlert(alert) { _ in }
            }
        }
    }

    func showPDFPagePicker(_ l: L10n) {
        guard attachedSheet == nil, NSApp?.modalWindow == nil,
              let browser, browser.hasMultiplePDFPages else { return }
        let generation = browser.selectionGeneration
        let count = browser.pdfPageCount
        let alert = NSAlert()
        alert.messageText = l.text("pdf.goToPageTitle")
        alert.informativeText = l.text("pdf.enterPage", count)

        let pageField = NSTextField(frame: NSRect(x: 0, y: 0, width: 210, height: 24))
        pageField.placeholderString = String(browser.pdfPageIndex + 1)
        pageField.setAccessibilityLabel(l.text("pdf.pageNumber"))
        pageField.setAccessibilityIdentifier("pdf.goToPage.number")
        alert.accessoryView = pageField

        let go = alert.addButton(withTitle: l.text("pdf.go"))
        go.isEnabled = false
        alert.addButton(withTitle: l.text("button.cancel")).keyEquivalent = "\u{1b}"
        alert.layout()
        alert.window.initialFirstResponder = pageField

        let enteredPageIndex = { () -> Int? in
            let text = pageField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                .precomposedStringWithCompatibilityMapping
            guard let page = Int(text), (1...count).contains(page) else { return nil }
            return page - 1
        }
        let textChanges = NotificationCenter.default.publisher(for: NSControl.textDidChangeNotification, object: pageField)
            .sink { _ in go.isEnabled = enteredPageIndex() != nil }
        alert.beginSheetModal(for: self) { [weak browser] response in
            textChanges.cancel()
            guard response == .alertFirstButtonReturn,
                  let browser, browser.selectionGeneration == generation,
                  let index = enteredPageIndex() else { return }
            browser.selectPDFPage(index)
        }
    }

    @discardableResult
    func handlePDFNavigation(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, isKeyWindow,
              event.windowNumber == windowNumber,
              attachedSheet == nil, NSApp?.modalWindow == nil,
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              !(firstResponder is NSTextView), !(firstResponder is NSControl),
              let browser, browser.hasMultiplePDFPages else { return false }

        // Physical arrow/page key codes are independent of the input method.
        // Consume boundary presses as well, so the scroll view cannot pan.
        switch event.keyCode {
        case 126, 116: browser.previousPage() // Up, Page Up (Fn-Up)
        case 125, 121: browser.nextPage()     // Down, Page Down (Fn-Down)
        default: return false
        }
        return true
    }
}

/// Лениво готовит пиксели оригинального файла для вставки в другое приложение.
/// Полноразмерное изображение декодируется только тогда, когда его действительно запросили.
final class ImagePasteboardProvider: NSObject, NSPasteboardItemDataProvider {
    private static let maximumPixelSize = 16_384
    private let url: URL
    private let pageIndex: Int

    init(url: URL, pageIndex: Int) {
        self.url = url
        self.pageIndex = pageIndex
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard let cgImage = Self.loadImage(at: url, pageIndex: pageIndex) else { return }
        let representation = NSBitmapImageRep(cgImage: cgImage)
        let fileType: NSBitmapImageRep.FileType
        switch type {
        case .png: fileType = .png
        case .tiff: fileType = .tiff
        default: return
        }
        if let data = representation.representation(using: fileType, properties: [:]) {
            item.setData(data, forType: type)
        }
    }

    func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {}

    /// Оригинальное разрешение с учётом EXIF-ориентации; PDF рисуется как текущая страница.
    static func loadImage(at url: URL, pageIndex: Int) -> CGImage? {
        if url.pathExtension.lowercased() == "pdf" { return renderPDFPage(at: url, pageIndex: pageIndex) }
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
            let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: min(max(width, height, 1), maximumPixelSize)
            ]
            if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) { return image }
        }
        return NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    private static func renderPDFPage(at url: URL, pageIndex: Int) -> CGImage? {
        guard let document = CGPDFDocument(url as CFURL), let page = document.page(at: pageIndex + 1) else { return nil }
        let box = page.getBoxRect(.cropBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let scale = min(2, CGFloat(maximumPixelSize) / max(box.width, box.height))
        let size = CGSize(width: (box.width * scale).rounded(), height: (box.height * scale).rounded())
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        return context.makeImage()
    }
}

extension NSWindow {
    /// Окно просмотрщика в нашем полноэкранном режиме (или любое окно в нативном полном экране).
    var isViewerFullScreen: Bool {
        (self as? LumaDocumentWindow)?.isPseudoFullScreen ?? styleMask.contains(.fullScreen)
    }
}
