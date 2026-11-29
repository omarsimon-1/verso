import AppKit
import AVKit
import ImageIO
import SwiftUI
import VersoCore

/// Inline photo or click-to-play video attachment matching Linux `src/ui.rs:966-1026`.
struct MediaAttachmentView: View {
    @Bindable var state: AppState
    let media: VersoMedia

    @State private var image: NSImage?
    @State private var imageFailed: Bool = false
    @State private var player: AVPlayer?
    @State private var isLoadingVideo: Bool = false
    @State private var isHoveringVideoButton: Bool = false

    var body: some View {
        let p = state.palette
        let px = CGFloat(state.fontSize)
        let col = state.columnWidth

        Group {
            if media.video {
                if let player {
                    InlineVideoPlayerView(player: player)
                        .frame(width: col, height: col * 9.0 / 16.0)
                        .clipShape(RoundedRectangle(cornerRadius: 2))
                } else {
                    Button {
                        openVideo()
                    } label: {
                        HStack(spacing: 10) {
                            Text("▶")
                            Text(isLoadingVideo ? "Opening \(media.name)…" : media.name)
                                .lineLimit(1)
                        }
                        .font(VersoTypography.monoFont(size: max(11, px - 1)))
                        .foregroundStyle(isHoveringVideoButton ? p.fg : p.muted)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .overlay(
                            RoundedRectangle(cornerRadius: 3)
                                .stroke(isHoveringVideoButton ? p.accent : p.rule, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isLoadingVideo)
                    .onHover { hovering in
                        isHoveringVideoButton = hovering
                    }
                }
            } else {
                if let image {
                    let size = fittedSize(for: image.size, maxWidth: col)
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: size.width, height: size.height)
                } else if imageFailed {
                    Text("[\(media.name)]")
                        .font(VersoTypography.monoFont(size: max(11, px - 1)))
                        .foregroundStyle(p.muted)
                } else {
                    Color.clear
                        .frame(width: min(col, 200), height: 24)
                }
            }
        }
        .padding(.top, 10)
        .task(id: media.file) {
            guard !media.video else { return }
            loadImage()
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }

    private func fittedSize(for raw: NSSize, maxWidth: CGFloat) -> CGSize {
        guard raw.width > 0, raw.height > 0 else { return CGSize(width: maxWidth, height: maxWidth * 0.6) }
        let w = min(raw.width, maxWidth)
        let h = w * raw.height / raw.width
        return CGSize(width: w, height: h)
    }

    private func loadImage() {
        let file = media.file
        guard let vault = state.vault else { return }
        Task.detached(priority: .userInitiated) {
            let data = try? vault.readMedia(file: file)
            await MainActor.run {
                if let data, let decoded = Self.decodeImage(data: data) {
                    self.image = decoded
                } else {
                    self.imageFailed = true
                }
            }
        }
    }

    /// Synchronous image decode used both asynchronously in UI and synchronously in offscreen snapshot mode.
    static func decodeImage(data: Data) -> NSImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else {
            return NSImage(data: data)
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600,
        ]
        if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
        return NSImage(data: data)
    }

    private func openVideo() {
        guard !isLoadingVideo else { return }
        isLoadingVideo = true
        let file = media.file
        Task {
            do {
                let url = try await state.decryptVideoToTemp(file: file)
                let avPlayer = AVPlayer(url: url)
                self.player = avPlayer
                self.isLoadingVideo = false
                avPlayer.play()
            } catch {
                self.isLoadingVideo = false
                state.setStatus("Could not open that video.")
            }
        }
    }
}

struct InlineVideoPlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        view.player = player
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }
}
