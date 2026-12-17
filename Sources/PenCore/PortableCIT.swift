import Foundation

/// The verified Xiaoyezi layout stores the cover once, then two identical
/// recordings per occupied row in ascending OID order. The last directory
/// row aliases the cover row. The nonempty slot values are opaque, so require
/// every media boundary, duplicate and the exact end of the file to agree.
enum PortableCIT {
    struct Directory {
        let cover: UInt32
        let oids: [UInt32]
        let mediaStart: Int
        let coverSize: Int
    }

    private static let emptySlot = Data([0x24, 0xe0, 0x56, 0x6b, 0xc5, 0xc4, 0xea, 0x27])
    private static let ape = Data("APETAGEX".utf8)

    static func hasSignature(_ data: Data) -> Bool {
        data.count >= 244 && (try? data.u32(0)) == 1384 && (try? data.u32(8)) == 2 &&
            (try? data.u32(16)) == 240 && (try? data.u32(36)) == 10 && (try? data.u32(44)) == 236
    }

    static func directory(_ data: Data) throws -> Directory {
        let invalid = PenError.invalid("无法确认小叶子 CIT 双槽目录或封面，请检查版本及文件完整性。")
        guard hasSignature(data), data[0x90..<0xb0].allSatisfy({ (48...57).contains($0) || (65...70).contains($0) }),
              try (0..<10).allSatisfy({ try data.u32(0xb0 + 4 * $0) == 216 + UInt32(2 * $0) }) else { throw invalid }
        let cover = try data.u32(4), rows = Int(try data.u32(240))
        guard cover > 0, cover <= UInt16.max, rows == Int(cover) + 1 else { throw invalid }
        let media = 244 + 16 * rows
        guard media < data.count, data[(media - 32)..<(media - 16)] == data[(media - 16)..<media] else { throw invalid }
        var oids: [UInt32] = []
        var slots = Set<Data>()
        for index in 0..<Int(cover) {
            let start = 244 + 16 * index
            let first = data[start..<(start + 8)], second = data[(start + 8)..<(start + 16)]
            if first == emptySlot && second == emptySlot { continue }
            guard first != emptySlot, second != emptySlot,
                  slots.insert(first).inserted, slots.insert(second).inserted else {
                throw PenError.invalid("小叶子 CIT 点读码 \(index + 1) 的双槽目录缺失或重复。")
            }
            oids.append(UInt32(index + 1))
        }
        guard oids.last == cover else { throw invalid }
        let size = try clip(data, at: media, oid: cover).size
        guard size <= (data.count - media) / 3,
              data[media..<(media + size)] == data.suffix(size),
              data.suffix(size) == data[(data.count - 2 * size)..<(data.count - size)] else { throw invalid }
        return Directory(cover: cover, oids: oids, mediaStart: media, coverSize: size)
    }

    static func read(_ data: Data, title: String) throws -> ReadingPackage {
        let directory = try directory(data)
        var offset = directory.mediaStart + directory.coverSize
        var index = ReadingAudioIndex()
        var points: [ReadingPackage.Point] = []
        var trimmed: [UInt32] = [], converted: [UInt32] = []
        for oid in directory.oids {
            let recording = try clip(data, at: offset, oid: oid)
            let middle = offset + recording.size
            let end = middle + recording.size
            guard data[offset..<middle] == data[middle..<end],
                  oid != directory.cover || recording.size == directory.coverSize else {
                throw PenError.invalid("小叶子 CIT 点读码 \(oid) 的两份录音不一致，不支持此双音轨布局。")
            }
            offset = end
            let bytes: Data
            if recording.isWAV {
                bytes = try CITWaveConversion.mp3(recording.audio, oid: oid)
                converted.append(oid)
            } else {
                bytes = recording.audio
                if recording.partialFrame { trimmed.append(oid) }
            }
            points.append(.init(oid: oid, tracks: [index.insert(bytes)]))
        }
        guard offset == data.count else { throw PenError.invalid("小叶子 CIT 目录与音频区长度不一致，已停止导入。") }
        var notes = [
            "小叶子 CIT 按非空目录行顺序读取，每个点位的两份相同录音合并为一段。封面码 \(directory.cover) 由包头、重复末行及首尾录音核对得到。",
            "MP3 保留完整音频帧，去除文件标签及前置填充。"
        ]
        if !trimmed.isEmpty {
            notes.append("以下 \(trimmed.count) 个点位的原录音末帧不完整，已舍弃该帧并保留之前的完整帧。点读码 \(trimmed.map(String.init).joined(separator: "、"))。")
        }
        if !converted.isEmpty {
            notes.append("已用本机 FFmpeg 将 PCM WAV 转为 MP3，保留采样率及声道数。点读码 \(converted.map(String.init).joined(separator: "、"))。")
        }
        return ReadingPackage(title: title, sourceFormat: .cit, coverOIDs: [directory.cover],
                              points: points, audio: index.audio, importNotes: notes)
    }

    private struct Clip {
        let size: Int
        let audio: Data
        let isWAV: Bool
        let partialFrame: Bool
    }

    /// Decode a bounded window at a time. Every recording must fit twice.
    /// APEv2 anchors the end even when the last MPEG frame was cut short.
    private static func clip(_ data: Data, at offset: Int, oid: UInt32) throws -> Clip {
        let invalid = PenError.invalid("小叶子 CIT 点读码 \(oid) 的录音不完整或格式不支持（文件偏移 \(offset)）。")
        let limit = min((data.count - offset) / 2, 64 * 1024 * 1024)
        guard limit >= 44 else { throw invalid }
        var bytes = Data()
        while bytes.count < limit {
            let start = bytes.count
            let end = min(limit, max(32768, start * 2))
            bytes.count = end
            data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                bytes.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
                    for i in start..<end {
                        let value = raw[offset + i], changed = value ^ mask[i & 2047]
                        out[i] = value == 0 || value == 255 || changed == 0 || changed == 255 ? value : changed
                    }
                }
            }
            if bytes.starts(with: "RIFF".utf8) {
                let size = Int(try bytes.u32(4)) + 8
                guard size >= 44, size <= limit, bytes[8..<12].elementsEqual("WAVE".utf8) else { throw invalid }
                if size > end { continue }
                return Clip(size: size, audio: Data(bytes.prefix(size)), isWAV: true, partialFrame: false)
            }
            guard var first = MP3Structure.audioStart(bytes) else { continue }
            if bytes[first...].starts(with: "ID3".utf8) {
                guard let extra = MP3Structure.audioStart(Data(bytes[first...])) else { continue }
                first += extra
            }
            while first < end && bytes[first] == 0 { first += 1 }
            if end - first < 4 { continue }
            let marker = bytes.range(of: ape, in: first..<end)?.lowerBound
            let boundary = marker ?? end
            var cursor = first, frames = 0
            while cursor < boundary, let length = MP3Structure.frameLength(bytes, cursor),
                  length <= boundary - cursor {
                cursor += length
                frames += 1
            }
            // A bare frame stream can only end between complete frames. An
            // incomplete frame is acceptable only against a verified APE tag.
            var trailer = cursor
            if cursor < boundary, MP3Structure.frameLength(bytes, cursor) != nil {
                guard let marker else { continue }
                guard marker - cursor >= 4, bytes[cursor + 1] & 0x1e == bytes[first + 1] & 0x1e,
                      bytes[cursor + 2] & 0x0c == bytes[first + 2] & 0x0c,
                      (bytes[cursor + 3] >> 6 == 3) == (bytes[first + 3] >> 6 == 3) else { throw invalid }
                trailer = marker
            }
            if end < min(trailer + 128, limit) { continue }
            guard frames >= 3 else { throw invalid }
            if trailer == marker {
                guard trailer <= end - 32 else { throw invalid }
                let footerEnd = trailer + Int(try bytes.u32(trailer + 12)) + 32
                guard footerEnd <= limit else { throw invalid }
                if end < min(footerEnd + 128, limit) { continue }
            }
            guard let size = MP3Structure.metadataEnd(bytes, after: trailer) else { throw invalid }
            return Clip(size: size, audio: bytes.subdata(in: first..<cursor), isWAV: false, partialFrame: trailer != cursor)
        }
        throw invalid
    }

    // The byte transform restarts at each recording, including its duplicate.
    static let mask: [UInt8] = {
        let seed: [UInt8] = [
            0x70, 0x41, 0x21, 0xa2, 0x72, 0x41, 0x72, 0xdb, 0x7a, 0x41, 0x72, 0xab, 0x66, 0x71, 0x69, 0xa4,
            0x71, 0x50, 0xd2, 0xa0, 0x5a, 0x61, 0x39, 0xa3, 0x72, 0x71, 0xd2, 0xa2, 0x73, 0x71, 0xf0, 0xa6,
            0x66, 0x71, 0x69, 0xa4, 0x73, 0x71, 0xf1, 0xa3, 0x66, 0x71, 0x79, 0xa4, 0x80, 0xbe, 0x8d, 0xab,
            0x72, 0x41, 0xd2, 0xa2, 0x62, 0x51, 0xd2, 0xa2, 0x49, 0x61, 0xd2, 0xa2, 0x87, 0x43, 0x72, 0xaa,
            0x73, 0x71, 0xd2, 0xa2, 0x6a, 0x71, 0x79, 0xa4, 0x6a, 0x71, 0x69, 0xa4, 0x76, 0x41, 0x21, 0xa2,
            0x72, 0x41, 0x72, 0xdb, 0x3c, 0x41, 0x72, 0xab, 0x72, 0x41, 0xd2, 0xa2, 0x6a, 0x51, 0x69, 0xa4,
            0x70, 0x64, 0xd2, 0xa2, 0x32, 0x71, 0xd2, 0xa2, 0x7c, 0x42, 0x72, 0xaa, 0x70, 0x74, 0xd2, 0xa2,
            0x52, 0x71, 0xf1, 0xa3, 0x6e, 0x71, 0x79, 0xa4, 0x72, 0x71, 0xd2, 0xa2, 0x66, 0x71, 0x79, 0xa4
        ]
        return (0..<2048).map { i in seed[i % seed.count] ^ UInt8(truncatingIfNeeded: (i >> 3) + (i << 5)) }
    }()
}
