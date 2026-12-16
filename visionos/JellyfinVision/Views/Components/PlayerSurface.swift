import AVKit
import SwiftUI

/// Hosts AVPlayerViewController so visionOS gets the native playback controls,
/// Picture in Picture, AirPlay, Now Playing and Spatial Video support.
struct PlayerSurface: UIViewControllerRepresentable {
    let player: AVPlayer
    let onAttach: (AVPlayerViewController) -> Void

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.updatesNowPlayingInfoCenter = true
        controller.videoGravity = .resizeAspect
        controller.showsPlaybackControls = true
        onAttach(controller)
        return controller
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        if uiViewController.player !== player {
            uiViewController.player = player
        }
    }
}
