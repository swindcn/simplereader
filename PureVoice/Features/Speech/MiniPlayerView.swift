import SwiftUI

struct MiniPlayerView: View {
    @Environment(\.appStrings) private var strings
    @ObservedObject var viewModel: ListeningViewModel
    let onOpen: () -> Void
    var onTogglePlayback: (() -> Void)?
    let onClose: () -> Void
    var reservesTabBarSpace = false

    var body: some View {
        if viewModel.isMiniPlayerVisible {
            HStack(spacing: 12) {
                Button(action: onOpen) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(viewModel.title)
                            .font(.headline)
                            .lineLimit(1)
                        Text(viewModel.currentSentence)
                            .font(.caption)
                            .foregroundStyle(DesignTokens.onSurfaceVariant)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(strings.returnToListeningAccessibility(viewModel.title))
                .accessibilityIdentifier("miniPlayer.open")

                Button {
                    if let onTogglePlayback {
                        onTogglePlayback()
                    } else {
                        viewModel.togglePlayback()
                    }
                } label: {
                    Image(systemName: viewModel.state.isPlaybackRequested ? "pause.fill" : "play.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(viewModel.state.isPlaybackRequested ? strings.pause : strings.play)
                .accessibilityIdentifier("miniPlayer.playPause")

                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(strings.closeListening)
                .accessibilityIdentifier("miniPlayer.close")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(DesignTokens.surfaceElevated.opacity(0.94))
            .overlay(alignment: .top) { Divider() }
            .padding(.bottom, reservesTabBarSpace ? DesignTokens.minimumTouchTarget : 0)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("miniPlayer")
        }
    }
}
