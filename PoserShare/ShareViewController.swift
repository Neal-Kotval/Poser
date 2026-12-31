import ImageIO
import UIKit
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

    /// Starts while the sheet is still sliding up, so it is barely seen before Poser opens.
    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        guard !started else { return }
        started = true
        let spinner = UIActivityIndicatorView(style: .large)
        spinner.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        spinner.startAnimating()
        view.addSubview(spinner)
        Task {
            let problem = await keepShared()
            spinner.stopAnimating()
            if let problem { return await finish(saying: problem.title, problem.message) }
            if await openPoser() {
                extensionContext?.completeRequest(returningItems: nil)
            } else {
                await finish(saying: "Saved to Poser", "Open Poser to use it.")
            }
        }
    }

    /// Nil when there is something for Poser to open.
    private func keepShared() async -> (title: String, message: String)? {
        guard let folder = SharedPhotos.folder else { return ("Couldn’t add this", "Try importing it from inside Poser.") }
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
                return ("Take a screenshot instead", "\(app) links don’t come with the full photo. Take a screenshot of the post and share that to Poser.")
            }
            if (try? SharedPhotos.add(Data(page.absoluteString.utf8), to: folder)) != nil { return nil }
        }
        if providers.contains(where: { $0.hasItemConformingToTypeIdentifier(UTType.movie.identifier) }) {
            return ("Take a screenshot instead", "Pause the video on the pose you like, take a screenshot and share that to Poser.")
        }
        return ("No photo to add", "Poser can use photos, screenshots and links to posts.")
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

    private func finish(saying title: String, _ message: String) async {
        while !appeared { try? await Task.sleep(for: .milliseconds(50)) }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in
            self?.extensionContext?.completeRequest(returningItems: nil)
        })
        present(alert, animated: true)
    }
}
