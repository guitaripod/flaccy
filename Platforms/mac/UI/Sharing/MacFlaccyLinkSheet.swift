import SwiftUI
import FlaccyCore

/// The page someone sent, drawn on the Mac: the cover, the services and a Play
/// row when the music is already in this library.
struct MacFlaccyLinkSheet: View {

    let content: FlaccyShareContent
    let onPlay: (() -> Void)?
    let onClose: () -> Void

    @State private var copied = false
    @State private var libraryCover: PlatformImage?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            backdrop
            ScrollView {
                VStack(spacing: 18) {
                    hero
                    linkCard
                    if let onPlay {
                        Button(action: onPlay) {
                            Label(String(localized: "Play"), systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    }
                    if !content.platformLinks.isEmpty {
                        services
                    }
                    Text(String(localized: "One link for every service."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(22)
                .frame(maxWidth: .infinity)
            }
            closeButton
        }
        .frame(width: 440, height: 660)
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: content.link.displayText) { libraryCover = await content.libraryArtwork() }
    }

    private var backdrop: some View {
        ZStack {
            artwork(520)
                .blur(radius: 50)
                .opacity(0.28)
            LinearGradient(
                colors: [Color.black.opacity(0.05), Color(nsColor: .windowBackgroundColor).opacity(0.86)],
                startPoint: .top,
                endPoint: .center
            )
        }
        .frame(width: 440, height: 660)
        .clipped()
        .allowsHitTesting(false)
    }

    private var hero: some View {
        VStack(spacing: 14) {
            artwork(168)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(.white.opacity(0.16), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
            VStack(spacing: 3) {
                Text(content.title)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                Text(content.artist)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                if let subtitle = content.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .padding(.top, 10)
    }

    @ViewBuilder
    private func artwork(_ size: CGFloat) -> some View {
        Group {
            if let local = content.artwork ?? libraryCover {
                Image(nsImage: local)
                    .resizable()
                    .scaledToFill()
            } else if let url = content.artworkURL {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    placeholderArtwork
                }
            } else {
                placeholderArtwork
            }
        }
        .frame(width: size, height: size)
        .clipped()
    }

    private var placeholderArtwork: some View {
        ZStack {
            Color.secondary.opacity(0.12)
            Image(systemName: "music.note")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(.secondary)
        }
    }

    private var linkCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Color(red: 0.45, green: 0.78, blue: 1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(FlaccyLink.host)
                    .font(.headline)
                Text(content.link.displayText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(content.link.pageURL.absoluteString, forType: .string)
                copied = true
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help(String(localized: "Copy Link"))
            ShareLink(item: content.link.pageURL) {
                Image(systemName: "square.and.arrow.up")
            }
            .buttonStyle(.borderless)
            .help(String(localized: "Share"))
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(localized: "Open \(FlaccyLink.host) link"))
    }

    private var services: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "Available On").localizedUppercase)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            VStack(spacing: 2) {
                ForEach(content.platformLinks, id: \.key) { link in
                    Link(destination: link.url) {
                        HStack(spacing: 12) {
                            Image(systemName: link.iconName)
                                .frame(width: 22)
                                .foregroundStyle(brandColor(link.tintColorHex))
                            Text(link.displayName)
                            Spacer()
                            Image(systemName: "arrow.up.forward")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
                .background(.thinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .padding(10)
        .accessibilityLabel(String(localized: "Close"))
    }

    /// A brand's own color for a service glyph, lifted to the label color when
    /// the brand is near black so it reads in dark mode.
    private func brandColor(_ hex: UInt) -> Color {
        let red = CGFloat((hex >> 16) & 0xFF) / 255
        let green = CGFloat((hex >> 8) & 0xFF) / 255
        let blue = CGFloat(hex & 0xFF) / 255
        if max(red, green, blue) < 0.2 {
            return Color(nsColor: .labelColor)
        }
        return Color(nsColor: NSColor(srgbRed: red, green: green, blue: blue, alpha: 1))
    }
}
