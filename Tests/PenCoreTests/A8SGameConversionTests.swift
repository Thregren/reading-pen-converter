import Foundation
import XCTest
@testable import PenCore

final class A8SGameConversionTests: XCTestCase {
    private let cover: UInt32 = 91_000_000
    private let entry: UInt32 = 52_100

    private func fixture(dictation: Bool) throws -> (source: Data, audio: [Data], start: Int) {
        let context = BNLContext.v103
        let first = BNLBook.key(context.table1[2]), second = BNLBook.key(context.table2[0])
        let keys = (0..<16).map { BNLBook.key(context.table1[$0]) }
        // Identical synthetic tone frames with distinct metadata give each test track a unique digest.
        let audio = (0..<10).map { id in
            MP3TestFixture.tone + Data("TAG".utf8) + Data(repeating: UInt8(id), count: 125)
        }
        let directory = dictation ? 0x21e : 0x224
        let start = directory+4
        let question = start + (dictation ? 24 : 76)
        let header: [UInt32] = dictation ? [33, 1, 1, 1, 0] : [30, 1, 1, 1, 0, 1] + Array(repeating: 0, count: 12)
        var words: [UInt32] = [UInt32(start)] + header + [UInt32(question)]
        if dictation {
            words += [0, 2, 0, 0, 0, 7, 65535, 65535, 0, 0, 2, 1, 65535, 0, 0, 0, 0, 0, 0]
        } else {
            words += [0, 2, 0, 0, 0, 3, 0, 0, 65535, 65535, 15, 0]
            let lists: [[UInt32]] = [[2, 3, 3], [cover+3, cover+4], [cover+5], [7, 65535],
                                     [], [8], [9], [4, 5, 6], [], [], []]
            for list in lists { words += [UInt32(list.count)] + list }
        }
        let media = directory + words.count * 4
        var data = Data(repeating: 0, count: media + audio.count * 8)
        func put(_ offset: Int, _ value: UInt32) { NODOpenBook.put(&data, offset, value) }
        func pointer(_ offset: Int, _ value: Int) throws {
            put(offset, try BNLBook.encodePointer(UInt32(value), first, second))
        }
        data.replaceSubrange(0x1c0..<0x1c9, with: "Chomptech".utf8.map { $0 ^ 0x80 })
        let marker: UInt32 = 0x47584202
        let tag = (0..<4).reduce(UInt32(0)) { value, byte in
            value | UInt32(BNLBook.encodeByte(UInt8(truncatingIfNeeded: marker >> (8*byte)), first, second)) << (8*byte)
        }
        put(0x1b8, tag)
        try pointer(0, 0x200)
        try pointer(4, media)
        try pointer(0x20, audio.count)
        try pointer(0x30, dictation ? 1 : 2)
        try pointer(0x34, 1)
        try pointer(0xa0, directory)
        try pointer(0x194, Int(cover))
        try pointer(0x198, Int(cover+1))
        put(0x19c, 0x214)
        try pointer(0x204, 0x214)
        try pointer(0x208, dictation ? 0x218 : 0x21c)
        put(0x20c, 0); put(0x210, 1)
        if dictation {
            put(0x214, 0x00040001)
            put(0x218, 0x0005f822)
            data[0x21c] = 6
        } else {
            put(0x214, 0x00040001)
            put(0x218, 0x00050001)
            put(0x21c, 0x00060001)
            put(0x220, 0x00060001)
        }
        for (index, value) in words.enumerated() { put(directory + 4*index, value) }
        for (id, clip) in audio.enumerated() {
            let blocks = (clip.count+511)/512
            let offset = data.count
            try pointer(media + 8*id, offset)
            try pointer(media + 8*id + 4, 0x01000000 | blocks)
            let padded = clip + Data(repeating: 0, count: blocks*512-clip.count)
            data.append(BNLBook.encodeAudio(padded, offset: offset, keys: keys))
        }
        return (data, audio, start)
    }

    private func index(_ data: Data) throws -> [UInt32: Int] {
        let start = Int(try data.u32(0x4c)), count = Int(try data.u32(0x50))/12
        return try Dictionary(uniqueKeysWithValues: (0..<count).map {
            let position = start+12*$0
            return (try data.u32(position), Int(try data.u32(position+8)))
        })
    }

    private func clip(_ data: Data, reference: Int) throws -> Data {
        let offset = Int(try data.u32(0x44)) + Int(try data.u32(reference))
        return data.subdata(in: offset..<(offset + Int(try data.u32(reference+4))))
    }

    func testTimedDictationAndRotationKeepOriginalCodesAndAudio() throws {
        let fixture = try fixture(dictation: true)
        let input = fixture.source
        XCTAssertEqual(BNLGameEntries.inspect(input).slots.first?.entries.first?.oid, Int(entry))
        let variants = try A8SGameConversion.prepare(input)
        XCTAssertEqual(variants.count, 1)
        let variant = try XCTUnwrap(variants.first)
        XCTAssertNil(variant.label)
        let data = variant.data, routes = try index(data)
        XCTAssertEqual(Set(routes.keys), [entry, cover, cover+1])
        let position = try XCTUnwrap(routes[entry])
        XCTAssertEqual(try data.u32(position+16), 4)
        XCTAssertEqual(try clip(data, reference: position+20), fixture.audio[0])
        XCTAssertEqual(try clip(data, reference: position+28), fixture.audio[2])
        let silence = try MP3Decoder.validate(clip(data, reference: position+36))
        XCTAssertEqual(Double(silence.sampleFrames)/silence.sampleRate, 7, accuracy: 0.04)
        XCTAssertEqual(try clip(data, reference: position+44), fixture.audio[1])
        let cycle = try XCTUnwrap(routes[cover+1])
        XCTAssertEqual(try data.u32(cycle+4), 0x102)
        XCTAssertEqual(try clip(data, reference: cycle+20), fixture.audio[5])
        XCTAssertEqual(try clip(data, reference: cycle+28), fixture.audio[6])
    }

    func testUnknownTimedDictationAnswerFieldsAreRejected() throws {
        let fixture = try fixture(dictation: true)
        var input = fixture.source
        NODOpenBook.put(&input, fixture.start+24+8, cover+5)
        XCTAssertThrowsError(try A8SGameConversion.prepare(input))
    }

    func testBilingualQuizPreservesLanguageAndAnswerFeedbackIndependently() throws {
        let fixture = try fixture(dictation: false)
        let variants = try A8SGameConversion.prepare(fixture.source)
        XCTAssertEqual(variants.map(\.label), ["中文提问", "英文提问"])
        for (mode, variant) in variants.enumerated() {
            let data = variant.data, routes = try index(data)
            XCTAssertEqual(Set(routes.keys), [entry, cover, cover+1, cover+3, cover+4, cover+5])
            XCTAssertEqual(try clip(data, reference: XCTUnwrap(routes[cover])+20), fixture.audio[4+mode])
            let game = try XCTUnwrap(routes[entry])
            XCTAssertEqual(data[game+11], 15)
            let question = Int(try data.u32(game+0x14))
            XCTAssertEqual(try clip(data, reference: Int(try data.u32(question+0x18))), fixture.audio[2+mode])
            let praise = Int(try data.u32(question+0x28))
            XCTAssertEqual(try data.u32(question+0x2c), 3)
            XCTAssertEqual(try (0..<3).map { try clip(data, reference: praise+8*$0) }, Array(fixture.audio[4...6]))
            let failure = try clip(data, reference: Int(try data.u32(question+0x30)))
            XCTAssertEqual(try MP3Decoder.validate(failure).sampleFrames, 3*1152)
            let correct = Int(try data.u32(question+0x80))
            XCTAssertEqual(try data.u32(question+0x84), 2)
            XCTAssertEqual(try data.u32(correct), cover+3)
            XCTAssertEqual(try data.u32(correct+16), cover+4)
            XCTAssertEqual(try clip(data, reference: correct+8), fixture.audio[7])
            XCTAssertEqual(try clip(data, reference: correct+24), fixture.audio[7])
            let hint = Int(try data.u32(question+0x88))
            XCTAssertEqual(try data.u32(hint), cover+5)
            XCTAssertEqual(try clip(data, reference: hint+8), fixture.audio[8])
        }
    }
}
