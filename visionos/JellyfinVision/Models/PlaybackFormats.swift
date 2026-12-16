import Foundation

/// Containers AVPlayer can direct-play. Shared by server capability negotiation
/// (`DeviceProfileBuilder`) and offline download eligibility (`DownloadStore`).
enum PlaybackFormats {
    static let videoContainers = ["mp4", "m4v", "mov"]
    static let audioContainers = ["mp3", "m4a", "aac", "flac", "wav", "alac"]
}
