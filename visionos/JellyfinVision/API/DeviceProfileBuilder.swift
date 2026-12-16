import Foundation

/// 对应原仓库 `native/nativeshell.js` 中的 `getDeviceProfile()`：
/// 告诉 Jellyfin 服务器当前设备能直连什么、转码时需要什么格式。
enum DeviceProfileBuilder {
    static func build(maxBitrate: Int, directPlayEnabled: Bool, hdrEnabled: Bool = true) -> [String: Any] {
        var directPlayProfiles: [[String: Any]] = []
        if directPlayEnabled {
            directPlayProfiles = [
                [
                    "Container": PlaybackFormats.videoContainers.joined(separator: ","),
                    "Type": "Video",
                    "VideoCodec": "h264,hevc",
                    "AudioCodec": "aac,mp3,ac3,eac3,alac,flac"
                ],
                [
                    "Container": PlaybackFormats.audioContainers.joined(separator: ","),
                    "Type": "Audio",
                    "AudioCodec": "aac,mp3,flac,alac,pcm_s16le"
                ]
            ]
        }

        let hlsBase: [String: Any] = [
            "Protocol": "hls",
            "Context": "Streaming",
            "MaxAudioChannels": "2",
            "MinSegments": 1,
            "BreakOnNonKeyFrames": true
        ]
        let transcodingProfiles: [[String: Any]] = [
            hlsBase.merging([
                "Container": "ts",
                "Type": "Video",
                "VideoCodec": "h264",
                "AudioCodec": "aac"
            ]) { _, new in new },
            hlsBase.merging([
                "Container": "ts",
                "Type": "Audio",
                "AudioCodec": "aac"
            ]) { _, new in new }
        ]

        let subtitleProfiles: [[String: Any]] = [
            ["Format": "vtt", "Method": "External"],
            ["Format": "ass", "Method": "Encode"],
            ["Format": "srt", "Method": "Encode"],
            ["Format": "ssa", "Method": "Encode"],
            ["Format": "pgssub", "Method": "Encode"],
            ["Format": "dvdsub", "Method": "Encode"],
            ["Format": "dvbsub", "Method": "Encode"]
        ]

        return [
            "MaxStreamingBitrate": maxBitrate,
            "DirectPlayProfiles": directPlayProfiles,
            "TranscodingProfiles": transcodingProfiles,
            "SubtitleProfiles": subtitleProfiles,
            "CodecProfiles": hdrEnabled ? [] : [
                [
                    "Type": "Video",
                    "Conditions": [
                        "DOVI", "DOVIWithHDR10", "DOVIWithHLG", "DOVIWithSDR",
                        "HDR10", "HLG", "HDR10Plus"
                    ].map { range in
                        [
                            "Condition": "NotEquals",
                            "Property": "VideoRangeType",
                            "Value": range
                        ]
                    }
                ]
            ]
        ]
    }
}
