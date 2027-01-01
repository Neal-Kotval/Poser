import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Poser in the share menu. Keeps the photos or the link for Poser, then opens it.
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private var started = false
    private var appeared = false

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        appeared = true
    }

    /// Starts before the appearing is over, so Poser opens sooner.
    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        guard !started else { return }
        started = true
        // iOS puts a blank page behind this one, and it would slide up for a moment before Poser opens.
        for behind in sequence(first: view as UIView, next: \.superview) { behind.backgroundColor = .clear }
        let spinner = UIActivityIndicatorView(style: .large)
        spinner.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        spinner.startAnimating()
        view.addSubview(spinner)
        Task {
            let problem = await keepShared()
            spinner.stopAnimating()
            if let problem { return await finish(saying: problem) }
            if await openPoser() {
                extensionContext?.completeRequest(returningItems: nil)
            } else {
                await finish(saying: ShareNote(art: .saved, title: "Saved to Poser", message: "Open Poser to use it."))
            }
        }
    }

    /// Nil when there is something for Poser to open.
    private func keepShared() async -> ShareNote? {
        guard let folder = SharedPhotos.folder else { return ShareNote(art: .nothing, title: "Couldn’t add this", message: "Try importing it from inside Poser.") }
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        var kept = false
        for provider in providers where await keepPhoto(from: provider, in: folder) { kept = true }
        if kept { return nil }
        var page: URL?
        for provider in providers where page == nil { page = await link(from: provider) }
        page = page ?? items.lazy.compactMap { $0.attributedContentText?.string }.compactMap(SharedPhotos.page(in:)).first
        if let page {
            if let app = SharedPhotos.appHidingPhotos(page) {
                return ShareNote(art: .screenshot, title: "Take a screenshot instead",
                                 message: "\(app) links don’t come with the full photo. Screenshot the post, then share that to Poser.")
            }
            if (try? SharedPhotos.add(Data(page.absoluteString.utf8), to: folder)) != nil { return nil }
        }
        if providers.contains(where: { $0.hasItemConformingToTypeIdentifier(UTType.movie.identifier) }) {
            return ShareNote(art: .screenshot, title: "Take a screenshot instead",
                             message: "Pause on the pose you like and take a screenshot, then share that to Poser.")
        }
        return ShareNote(art: .nothing, title: "No photo to add", message: "Poser can use photos, screenshots and links to posts.")
    }

    /// The original file when there is one, copied without opening it, since a share extension gets little memory.
    /// A fresh screenshot may only exist as an image in memory.
    private func keepPhoto(from provider: NSItemProvider, in folder: URL) async -> Bool {
        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            let copied = await withCheckedContinuation { done in
                _ = provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { file, _ in
                    done.resume(returning: file.map { Self.copyPhoto($0, to: folder) } ?? false)
                }
            }
            if copied { return true }
            let image: Data? = await withCheckedContinuation { done in
                provider.loadItem(forTypeIdentifier: UTType.image.identifier) { item, _ in done.resume(returning: (item as? UIImage)?.pngData()) }
            }
            if let image { return (try? SharedPhotos.add(image, to: folder)) != nil }
        }
        if provider.canLoadObject(ofClass: UIImage.self) {
            let image: Data? = await withCheckedContinuation { done in
                _ = provider.loadObject(ofClass: UIImage.self) { image, _ in done.resume(returning: (image as? UIImage)?.pngData()) }
            }
            if let image { return (try? SharedPhotos.add(image, to: folder)) != nil }
        }
        guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier), let file = await url(from: provider) else { return false }
        return Self.copyPhoto(file, to: folder)
    }

    private static func copyPhoto(_ file: URL, to folder: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), CGImageSourceCopyPropertiesAtIndex(source, 0, nil) != nil else { return false }
        return (try? SharedPhotos.add(file, to: folder)) != nil
    }

    private func link(from provider: NSItemProvider) async -> URL? {
        if let url = await url(from: provider), let page = SharedPhotos.secure(url) { return page }
        guard provider.canLoadObject(ofClass: String.self) else { return nil }
        let text: String? = await withCheckedContinuation { done in
            _ = provider.loadObject(ofClass: String.self) { text, _ in done.resume(returning: text) }
        }
        return text.flatMap(SharedPhotos.page(in:))
    }

    private func url(from provider: NSItemProvider) async -> URL? {
        guard provider.canLoadObject(ofClass: URL.self) else { return nil }
        return await withCheckedContinuation { done in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) }
        }
    }

    /// shortcut: iOS has no official way to open the app from here, if this stops working the photo waits until Poser is opened.
    private func openPoser() async -> Bool {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication { return await application.open(SharedPhotos.link) }
            responder = current.next
        }
        return false
    }

    private func finish(saying note: ShareNote) async {
        while !appeared { try? await Task.sleep(for: .milliseconds(50)) }
        let page = UIHostingController(rootView: ShareNoteView(note) { [weak self] in self?.close() }
            // The share menu never counts as active, and the pigeon stands still until it does.
            .environment(\.scenePhase, .active))
        page.view.backgroundColor = UIColor(.poserSheet)
        let height = page.sizeThatFits(in: CGSize(width: view.bounds.width, height: .infinity)).height
        page.sheetPresentationController?.detents = [.custom { min(height, $0.maximumDetentValue) }]
        page.sheetPresentationController?.prefersGrabberVisible = true
        page.presentationController?.delegate = self
        present(page, animated: true)
    }

    private func close() {
        dismiss(animated: true) { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) }
    }
}

extension ShareViewController: UIAdaptivePresentationControllerDelegate {
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        extensionContext?.completeRequest(returningItems: nil)
    }
}
