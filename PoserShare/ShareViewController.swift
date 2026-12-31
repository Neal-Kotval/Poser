import UIKit
import UniformTypeIdentifiers

/// Poser in the share menu. Keeps the photos or the Pinterest link for Poser, then opens it.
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
            let kept = await keepPhotos()
            spinner.stopAnimating()
            guard kept > 0 else { return await finish(saying: "No photo to add", "Poser can use photos, screenshots and Pinterest links. For anything else, share a screenshot.") }
            if await openPoser() {
                extensionContext?.completeRequest(returningItems: nil)
            } else {
                await finish(saying: "Saved to Poser", "Open Poser to use it.")
            }
        }
    }

    private func keepPhotos() async -> Int {
        guard let folder = SharedPhotos.folder else { return 0 }
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        var kept = 0
        for provider in items.flatMap({ $0.attachments ?? [] }) {
            guard let data = await photo(from: provider) else { continue }
            do {
                try SharedPhotos.add(data, to: folder)
                kept += 1
            } catch { continue }
        }
        guard kept == 0 else { return kept }
        for provider in items.flatMap({ $0.attachments ?? [] }) where provider.canLoadObject(ofClass: URL.self) {
            let link: URL? = await withCheckedContinuation { done in
                _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) }
            }
            guard let link, SharedPhotos.isPin(link) else { continue }
            if (try? SharedPhotos.add(Data(link.absoluteString.utf8), to: folder)) != nil { return 1 }
        }
        return 0
    }

    /// The original file when there is one. A fresh screenshot may only exist as an image in memory.
    private func photo(from provider: NSItemProvider) async -> Data? {
        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            let data: Data? = await withCheckedContinuation { done in
                _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in done.resume(returning: data) }
            }
            if let data, UIImage(data: data) != nil { return data }
        }
        guard provider.canLoadObject(ofClass: UIImage.self) else { return nil }
        return await withCheckedContinuation { done in
            _ = provider.loadObject(ofClass: UIImage.self) { image, _ in done.resume(returning: (image as? UIImage)?.pngData()) }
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
