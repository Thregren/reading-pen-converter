import Foundation
import XCTest
@testable import PenCore

final class PortableCITTests: XCTestCase {
    private let tone = MP3TestFixture.tone
    private let silence = Data(Array(repeating: Data([0xff, 0xfb, 0x90, 0]) + Data(repeating: 0, count: 413),
                                     count: 5).joined())
    private let empty = Data([0x24, 0xe0, 0x56, 0x6b, 0xc5, 0xc4, 0xea, 0x27])

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    private func encode(_ data: Data) -> Data {
        Data(data.enumerated().map { i, byte in
            let coded = byte ^ PortableCIT.mask[i % 2048]
            return [0, 255].contains(byte) || [0, 255].contains(coded) ? byte : coded
        })
    }

    private func recording(_ frames: Data) -> Data {
        func tag(_ flags: UInt32) -> Data {
            var bytes = Data("APETAGEX".utf8)
            for value: UInt32 in [2000, 32, 0, flags, 0, 0] { bytes.appendWord(value) }
            return bytes
        }
        return frames + tag(0xa0000000) + tag(0x80000000)
    }

    /// A sparse book with the final row aliasing OID 10. Values here are
    /// synthetic slot identifiers. The importer must never treat them as offsets.
    private func sample(_ body: [Int: Data]) -> Data {
        var data = Data(repeating: 0, count: 244)
        for (offset, value) in [0: 1384, 4: 10, 8: 2, 16: 240, 36: 10, 44: 236, 240: 11] {
            NODOpenBook.put(&data, offset, UInt32(value))
        }
        data.replaceSubrange(0x90..<0xb0, with: String(repeating: "A1", count: 16).utf8)
        for i in 0..<10 { NODOpenBook.put(&data, 0xb0 + i * 4, UInt32(216 + 2 * i)) }
        let cover = encode(recording(tone))
        var media = cover
        for oid in 1...10 {
            guard let raw = oid == 10 ? recording(tone) : body[oid] else {
                data.append(empty + empty)
                continue
            }
            data.append(Data(repeating: UInt8(oid), count: 8))
            data.append(Data(repeating: UInt8(oid + 10), count: 8))
            let bytes = encode(raw)
            media.append(bytes + bytes)
        }
        data.append(Data(data.suffix(16)))
        return data + media
    }

    func testSparseImportAndFolderDiscovery() throws {
        // Independently computed over the fixture, including the 2048-byte wrap.
        XCTAssertEqual(encode(recording(tone)).sha256, "6bf0b2053b6c397202aa1c6e9fb4c459a0a9137f49ebbbb1e263064d02d33c0a")
        let dir = try folder(), source = dir.appendingPathComponent("书.CIT")
        let bytes = sample([1: recording(silence), 4: recording(tone), 7: tone])
        try bytes.write(to: source)
        let inputs = ConversionSession.identify([dir])
        XCTAssertEqual(inputs.count, 1)
        XCTAssertEqual(inputs.first?.identification?.format, .cit)
        let book = try ReadingPackageConversion.read(source)
        XCTAssertEqual(book.sourceFormat, .cit)
        XCTAssertEqual(book.coverOIDs, [10])
        XCTAssertEqual(book.points.map(\.oid), [1, 4, 7, 10])
        XCTAssertEqual(book.points.map(\.tracks), [[0], [1], [1], [1]])
        XCTAssertEqual(book.audio, [silence, tone])
        XCTAssertEqual(try Inspector.inspect(source).details["音频点"], "4")
        let other = dir.appendingPathComponent("renamed.bin")
        try bytes.write(to: other)
        XCTAssertEqual(try PackageIdentification.inspect(other).format, .cit)
        var renamed = book
        renamed.title = "renamed"
        XCTAssertEqual(try ReadingPackageConversion.read(other, as: .cit), renamed)
        XCTAssertFalse(ReadingPackage.Format.outputFormats.contains(.cit))
        XCTAssertThrowsError(try ConversionSession.run(inputs, target: "cit", directory: dir, options: .init()) { _ in })
        XCTAssertThrowsError(try ReadingPackageConversion.convert(source, to: dir.appendingPathComponent("out.cit"), as: .cit))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testG3SkipsOnlyConfirmedSilenceWithConsentAndKeepsTheCoverAudio() throws {
        let dir = try folder(), source = dir.appendingPathComponent("书.cit")
        try sample([1: recording(silence), 4: recording(tone), 7: recording(silence)]).write(to: source)
        let output = dir.appendingPathComponent("book.bnf")
        XCTAssertThrowsError(try ReadingPackageConversion.convert(source, to: output, as: .babyBusG3))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        var options = ReadingPackageConversion.Options()
        options.allowLossy = true
        let report = try ReadingPackageConversion.convert(source, to: output, as: .babyBusG3, options: options)
        XCTAssertEqual(report.sourceFormat, .cit)
        XCTAssertEqual(report.pointCount, 3)
        XCTAssertTrue(report.changes.contains { $0.contains("静音点 1") })
        let book = try ReadingPackageConversion.read(output, as: .babyBusG3)
        XCTAssertEqual(book.bookID, 1004)
        XCTAssertEqual(book.points.map(\.oid), [4, 7, 10])
        XCTAssertEqual(book.points.map { book.audio[$0.tracks[0]] }, [tone, silence, tone])
        XCTAssertTrue(book.coverOIDs.isEmpty)
    }

    func testG3RequiresMappingForAudibleSystemCodes() throws {
        let dir = try folder(), source = dir.appendingPathComponent("book.cit")
        try sample([1: recording(silence), 2: recording(tone)]).write(to: source)
        let output = dir.appendingPathComponent("book.bnf")
        var options = ReadingPackageConversion.Options()
        options.allowLossy = true
        XCTAssertThrowsError(try ReadingPackageConversion.convert(source, to: output, as: .babyBusG3, options: options)) {
            XCTAssertTrue($0.localizedDescription.contains("点读码 2"))
        }
        options.oidMap = [1: 3, 2: 4]
        let report = try ReadingPackageConversion.convert(source, to: output, as: .babyBusG3, options: options)
        XCTAssertFalse(report.changes.contains { $0.contains("静音点") })
        XCTAssertEqual(try ReadingPackageConversion.read(output).points.map(\.oid), [3, 4, 10])
    }

    func testHandlesDoubleID3PaddingAndPartialFinalFrameOnlyBeforeValidatedTag() throws {
        let id3 = Data([0x49, 0x44, 0x33, 3, 0, 0, 0, 0, 0, 0])
        let prefix = id3 + id3 + Data(repeating: 0, count: 33000)
        let clip = recording(prefix + tone + tone.prefix(20)) + Data("TAG".utf8) + Data(repeating: 0, count: 125)
        let book = try PortableCIT.read(sample([3: clip]), title: "test")
        XCTAssertEqual(book.audio, [tone])
        XCTAssertTrue(book.importNotes?.contains { $0.contains("末帧") && $0.contains("点读码 3") } == true)
        for invalid in [recording(tone + Data([8, 9, 10, 11])), recording(Data(tone.prefix(200))),
                        Data(recording(tone).dropLast(1)), tone + tone.prefix(20),
                        recording(tone + Data([0xff, 0xfb, 0x94, 0xc0]))] {
            XCTAssertThrowsError(try PortableCIT.read(sample([3: invalid]), title: "test"))
        }
    }

    func testRejectsDamagedDirectoryUnequalRecordingsAndUnaccountedBytes() throws {
        let source = sample([3: recording(silence)])
        let media = 244 + 11 * 16
        for offset in [0, 4, 8, 16, 36, 44, 0x90, 0xb0, 240, 244, media - 1,
                       media + 43, media + recording(tone).count + recording(silence).count + 20, source.count - 1] {
            var bad = source
            bad[offset] ^= 1
            XCTAssertThrowsError(try PortableCIT.read(bad, title: "bad"), "offset \(offset)")
        }
        var extra = source
        extra.insert(0, at: media + recording(tone).count)
        XCTAssertThrowsError(try PortableCIT.read(extra, title: "bad"))
        for size in [0, 243, 244, media, media + 16, source.count - 1] {
            XCTAssertThrowsError(try PortableCIT.read(Data(source.prefix(size)), title: "bad"))
        }
        let fake = try folder().appendingPathComponent("bad.CIT")
        try Data(repeating: 0, count: 4096).write(to: fake)
        XCTAssertThrowsError(try PackageIdentification.inspect(fake))
    }

    func testPCMRequiresValidHeaderAndPreservesChannelsAndRate() throws {
        var wave = Data("RIFF".utf8)
        wave.appendWord(36 + 44100)
        wave.append(Data("WAVEfmt ".utf8))
        for value: UInt32 in [16, 0x00020001, 11025, 44100, 0x00100004] { wave.appendWord(value) }
        wave.append(Data("data".utf8))
        wave.appendWord(44100)
        wave.append(Data(repeating: 0, count: 44100))
        var invalid = wave
        invalid[32] = 2
        XCTAssertThrowsError(try PortableCIT.read(sample([6: invalid]), title: "bad")) {
            XCTAssertTrue($0.localizedDescription.contains("16 位 PCM"))
        }
        guard ProcessInfo.processInfo.environment["PEN_TEST_FFMPEG"] == "1" else { return }
        let book = try PortableCIT.read(sample([6: wave]), title: "wave")
        let result = try MP3Decoder.validate(book.audio[0])
        XCTAssertEqual(result.channels, 2)
        XCTAssertEqual(result.sampleRate, 11025)
        XCTAssertLessThanOrEqual(abs(Int(result.sampleFrames) - 11025), 2304)
        XCTAssertTrue(book.importNotes?.contains { $0.contains("FFmpeg") && $0.contains("点读码 6") } == true)
    }
}
