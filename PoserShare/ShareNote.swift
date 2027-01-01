import CoreText
import SwiftUI

/// What the share menu says when it can't just open Poser.
struct ShareNote {
    enum Art { case screenshot, nothing, saved }

    let art: Art
    let title: String
    let message: String
}

struct ShareNoteView: View {
    let note: ShareNote
    let onDone: () -> Void

    init(_ note: ShareNote, onDone: @escaping () -> Void) {
        self.note = note
        self.onDone = onDone
        let fonts = Bundle.poser.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? []
        CTFontManagerRegisterFontURLs(fonts as CFArray, .process, false, nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch note.art {
                case .screenshot: ScreenshotLesson()
                case .nothing: PigeonView(.peck, height: 130)
                case .saved: PigeonView(.wave, .wave, .idle, height: 150)
                }
            }
            .frame(height: 204, alignment: .bottom)
            Text(note.title)
                .font(.poser(22, .semibold)).tracking(-0.4)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 26)
            Text(note.message)
                .font(.poser(17)).foregroundStyle(Color.poserSecondary)
                .padding(.top, 6)
                .padding(.horizontal, 24)
            FilledAction("Got it", action: onDone)
                .padding(.top, 24)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 20)
        .padding(.top, 34)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        .foregroundStyle(Color.poserInk)
    }
}

/// The pigeon takes a picture of a photo and the print pops out.
private struct ScreenshotLesson: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flashes = 0
    @State private var printed = false

    /// Always this one, because the app being shared from doesn't hand over its photo.
    private static let photo = Bundle.poser.url(forResource: "dupe-e320ca81-ac8d-4189-8532-f8f59b51b8cf", withExtension: "jpg", subdirectory: "PinterestLibrary/images")
        .flatMap { UIImage(contentsOfFile: $0.path)?.preparingThumbnail(of: CGSize(width: 423, height: 564)) }

    var body: some View {
        let printed = printed || reduceMotion
        ZStack(alignment: .bottomLeading) {
            picture
                .overlay {
                    Color.white.keyframeAnimator(initialValue: 0.0, trigger: flashes) { $0.opacity($1) } keyframes: { _ in
                        LinearKeyframe(0.8, duration: 0.05)
                        LinearKeyframe(0, duration: 0.5, timingCurve: .easeOut)
                    }
                }
                .frame(width: 141, height: 188)
                .clipShape(.rect(cornerRadius: 16))
                .rotationEffect(.degrees(-3))
                .offset(x: 38, y: -8)
            picture
                .frame(width: 74, height: 102)
                .clipShape(.rect(cornerRadius: 7))
                .padding(5)
                .background(.white, in: .rect(cornerRadius: 12))
                .stickerShadow()
                .scaleEffect(printed ? 1 : 1.68)
                .rotationEffect(.degrees(printed ? -9 : -3))
                .offset(x: printed ? 0 : 67, y: printed ? 4 : -46)
                .opacity(printed ? 1 : 0)
                .animation(.poserSlap, value: printed)
            PigeonView(.snap, .idle, height: 150)
                .scaleEffect(x: -1)
                .offset(x: 172)
        }
        .frame(width: 291, alignment: .leading)
        .accessibilityHidden(true)
        .task {
            guard !reduceMotion else { return }
            // The moment the pigeon's camera goes off.
            try? await Task.sleep(for: .milliseconds(900))
            flashes += 1
            try? await Task.sleep(for: .milliseconds(120))
            self.printed = true
        }
    }

    @ViewBuilder private var picture: some View {
        if let photo = Self.photo { Image(uiImage: photo).resizable().scaledToFill() } else { Color.poserAvatar }
    }
}
