import Foundation
import Dispatch

/// Only the fixed 44-byte, 16-bit PCM WAVE layout observed in CIT is accepted.
/// Feed raw samples to FFmpeg so that no source metadata or paths are interpreted.
enum CITWaveConversion {
    private static func ffmpeg() -> URL? {
        #if os(Windows)
        let name = "ffmpeg.exe"
        let path = ProcessInfo.processInfo.environment.first { $0.key.uppercased() == "PATH" }?.value ?? ""
        let paths = path.split(separator: ";")
            .map(String.init).filter { $0.range(of: #"^[A-Za-z]:[\\/]"#, options: .regularExpression) != nil }
        #else
        let name = "ffmpeg"
        let paths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
        #endif
        return paths.lazy.map { URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    static func mp3(_ data: Data, oid: UInt32) throws -> Data {
        let invalid = PenError.invalid("小叶子 CIT 点读码 \(oid) 的 WAV 不是受支持的 16 位 PCM 录音。")
        guard data.count > 44, data.starts(with: "RIFF".utf8), try data.u32(4) == data.count - 8,
              data[8..<16].elementsEqual("WAVEfmt ".utf8), try data.u32(16) == 16,
              try data.u16(20) == 1, try data.u16(34) == 16, data[36..<40].elementsEqual("data".utf8),
              try data.u32(40) == data.count - 44 else { throw invalid }
        let channels = Int(try data.u16(22)), rate = Int(try data.u32(24))
        guard [1, 2].contains(channels), [8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000].contains(rate),
              try data.u16(32) == 2 * channels, try data.u32(28) == 2 * channels * rate,
              (data.count - 44).isMultiple(of: channels * 2) else { throw invalid }
        guard let executable = ffmpeg() else {
            throw PenError.invalid("小叶子 CIT 点读码 \(oid) 含 WAV，需要安装带 libmp3lame 的 FFmpeg。Windows 请将其加入 PATH，Mac 可用 Homebrew 安装。")
        }
        let frames = (data.count - 44) / (channels * 2)
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: folder) }
        let source = folder.appendingPathComponent("source.pcm"), output = folder.appendingPathComponent("audio.mp3")
        try data.dropFirst(44).write(to: source)
        let process = Process()
        process.executableURL = executable
        process.arguments = ["-nostdin", "-v", "error", "-xerror", "-protocol_whitelist", "file",
                             "-f", "s16le", "-ar", String(rate), "-ac", String(channels), "-i", source.path,
                             "-map_metadata", "-1", "-c:a", "libmp3lame", "-q:a", "0", "-write_xing", "0",
                             "-id3v2_version", "0", "-f", "mp3", output.path]
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        guard finished.wait(timeout: .now() + max(60, Double(frames) / Double(rate))) == .success else {
            if process.isRunning { process.terminate() }
            throw PenError.invalid("小叶子 CIT 点读码 \(oid) 的 WAV 转换超时。")
        }
        // Allow encoder delay and padding of at most two MPEG-1 frames.
        guard process.terminationStatus == 0, let audio = try? Data(contentsOf: output),
              let decoded = try? MP3Decoder.validate(audio), decoded.channels == channels,
              decoded.sampleRate == Double(rate), abs(Int(decoded.sampleFrames) - frames) <= 2304 else {
            throw PenError.invalid("小叶子 CIT 点读码 \(oid) 的 FFmpeg 转换或音频校验失败，请检查 libmp3lame 支持。")
        }
        return audio
    }
}
