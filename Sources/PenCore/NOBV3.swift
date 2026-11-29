import Foundation

/// Plain NOB V3 for regular audio routes and type-1 quizzes.
enum NOBV3 {
    struct Route {
        let code: UInt32
        let mediaIDs: [Int]
    }

    struct Hint {
        let code: UInt32
        let media: Int
    }

    struct Question {
        let selector: UInt32?
        let prompt: Int
        let success: Int
        let failure: Int
        let error: Int
        let attempts: UInt8
        let correct: [UInt32]
        let hints: [Hint]
    }

    struct Game {
        let entry: UInt32
        let manual: Bool
        let perRound: UInt8
        let opening: Int
        let ending: Int
        let selectAgain: Int
        let questions: [Question]
    }

    private struct IndexEntry {
        let code: UInt32
        let kind: UInt16
        let headerSize: UInt16
        let position: Int
    }

    private static let prefixCRC = 0xc40
    private static let firstRoute = prefixCRC + 4
    private static let gameHeader = 184
    private static let questionHeader = 200
    private static let fileLimit = 0xf7ffffff
    private static let silentTrack = -1
    // Three MP3 frames supply the required per-answer audio field.
    private static let silence = Data(base64Encoded: """
        //tQxAADwAABpAAAACAAADSAAAAETEFNRTQuMFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
        VVVVVVVVVVVVVVVVVVVVVUxBTUU0LjBVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
        VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
        VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVf/7UsRdg8AAAaQAAAAgAAA0gAAA
        BFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
        VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
        VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
        VVVVVVVVVVVVVVVVVVVVVVVV//tSxKGDwAABpAAAACAAADSAAAAEVVVVVVVVVVVVVVVVVVVVVVVV
        VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
        VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
        VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVU=
        """, options: .ignoreUnknownCharacters)!

    static func build(cover: UInt32, routes: [Route], games: [Game], answersWithoutAudio: Set<UInt32>, date: String,
                      loadAudio: (Int) throws -> Data) throws -> Data {
        let entries = Set(games.map(\.entry))
        // The player looks up every tap in the global index before dispatching it to the quiz.
        let silentRoutes = answersWithoutAudio.map { Route(code: $0, mediaIDs: [silentTrack]) }
        let ordinary = (routes.filter { !entries.contains($0.code) } + silentRoutes).sorted { $0.code < $1.code }
        guard cover > 0, !games.isEmpty, ordinary.contains(where: { $0.code == cover }),
              ordinary.allSatisfy({ $0.code > 0 && !$0.mediaIDs.isEmpty }),
              date.utf8.count == 8, date.utf8.allSatisfy({ (48...57).contains($0) }) else {
            throw PenError.invalid("NOB 缺少有效的游戏、开书点读码或日期。")
        }
        var audio = Data()
        var references: [Int: Data] = [:]
        func audioReference(_ id: Int) throws -> Data {
            if let previous = references[id] { return previous }
            let clip = id == silentTrack ? silence : try loadAudio(id)
            guard !clip.isEmpty, clip.count <= fileLimit - audio.count else {
                throw PenError.invalid("NOB 音频为空或超过最大文件大小。")
            }
            var reference = Data()
            append(UInt32(audio.count), to: &reference)
            append(UInt32(clip.count), to: &reference)
            audio.append(clip)
            references[id] = reference
            return reference
        }

        var output = Data(repeating: 0, count: firstRoute)
        var index: [IndexEntry] = []
        for route in ordinary {
            let position = output.count
            guard position <= fileLimit - 20 - route.mediaIDs.count*8 else {
                throw PenError.invalid("NOB 普通点读目录过大。")
            }
            index.append(.init(code: route.code, kind: route.code == cover ? 7 : 1, headerSize: 12, position: position))
            append(12 as UInt32, to: &output)
            append(0x101 as UInt32, to: &output)
            append(0 as UInt32, to: &output)
            append(UInt32(position+20), to: &output)
            append(UInt32(route.mediaIDs.count), to: &output)
            for media in route.mediaIDs { output.append(try audioReference(media)) }
        }
        for game in games.sorted(by: { $0.entry < $1.entry }) {
            index.append(.init(code: game.entry, kind: 4, headerSize: UInt16(gameHeader), position: output.count))
            output.append(try encode(game, at: output.count, audioReference: audioReference))
        }
        guard Set(index.map(\.code)).count == index.count else { throw PenError.invalid("NOB 点读码重复。") }
        let indexOffset = (output.count + 0x1ff) & ~0x1ff
        let indexLength = 12 * index.count
        let audioOffset = indexOffset + indexLength + 16 + 0x1000
        let size = audioOffset + audio.count + 128
        guard size <= fileLimit else { throw PenError.invalid("NOB 超过最大文件大小。") }
        output.append(Data(repeating: 0, count: indexOffset - output.count))
        for entry in index.sorted(by: { $0.code < $1.code }) {
            append(entry.code, to: &output)
            append(entry.kind, to: &output)
            append(entry.headerSize, to: &output)
            append(UInt32(entry.position), to: &output)
        }
        output.append(contentsOf: "COMMON_AUDIO".utf8)
        output.append(Data(repeating: 0, count: 4 + 0x1000))
        output.append(audio)

        output.replaceSubrange(0..<3, with: "NOB".utf8)
        output.replaceSubrange(8..<10, with: "V3".utf8)
        output.replaceSubrange(0x14..<0x1c, with: "20250617".utf8)
        output.replaceSubrange(0x24..<0x2c, with: date.utf8)
        output[0x40] = 1
        output[0x43] = 1
        for (field, value) in [(0x10, 0xb0), (0x3c, Int(cover)), (0x44, audioOffset),
                               (0x4c, indexOffset), (0x50, indexLength), (0x6c, size)] {
            NODOpenBook.put(&output, field, UInt32(value))
        }
        // The writer's verification marker participates in the CRC and is cleared before delivery.
        var checksumHeader = Data(output.prefix(prefixCRC))
        checksumHeader.replaceSubrange(0x300..<0x340, with: NODOpenBook.verification)
        NODOpenBook.put(&output, prefixCRC, NODOpenBook.crc(checksumHeader))
        output.append(NODOpenBook.digest(output.dropFirst(firstRoute)))
        return output
    }

    private static func encode(_ game: Game, at start: Int, audioReference: (Int) throws -> Data) throws -> Data {
        var header = Data(repeating: 0, count: gameHeader)
        let variableStart = start + gameHeader
        var variable = Data()
        var questions = Data()
        NODOpenBook.put(&header, 0, UInt32(gameHeader))
        header[4] = 1 // Type 1 quiz.
        header[6] = game.manual ? 2 : 1
        guard let count = UInt8(exactly: game.questions.count), let first = game.questions.first,
              (1...count).contains(game.perRound) else {
            throw PenError.invalid("游戏 \(game.entry) 的题目数量无效。")
        }
        header[7] = count
        header[8] = game.manual ? 0 : 2
        header[9] = game.perRound
        header[11] = 30 // Timeout in seconds.
        header[12] = 2 // Number of timeouts before exit.
        NODOpenBook.put(&header, 0x10, UInt32(questionHeader))
        func playlist(_ media: Int) throws -> Data {
            var list = Data()
            append(1 as UInt32, to: &list)
            list.append(try audioReference(media))
            return list
        }
        for item in game.questions {
            var question = Data(repeating: 0, count: questionHeader)
            NODOpenBook.put(&question, 0, UInt32(questionHeader))
            NODOpenBook.put(&question, 4, item.selector ?? 0)
            question[9] = 1 // One accepted answer is sufficient.
            question[10] = item.attempts
            question[11] = 1 // Any of the listed OIDs is accepted.
            question[13] = 1 // Built-in praise strategy selector.
            for (offset, media) in [(0x18, item.prompt), (0x28, item.success), (0x30, item.failure), (0x40, item.error)] {
                try place(try audioReference(media), count: 1, at: offset, in: &question, body: &variable, base: variableStart)
            }
            var correct = Data()
            let quiet = try playlist(silentTrack)
            for code in item.correct {
                append(code, to: &correct)
                correct.append(quiet)
            }
            try place(correct, count: item.correct.count, at: 0x80, in: &question, body: &variable, base: variableStart)
            var hints = Data()
            for hint in item.hints {
                append(hint.code, to: &hints)
                hints.append(try playlist(hint.media))
            }
            try place(hints, count: item.hints.count, at: 0x88, in: &question, body: &variable, base: variableStart)
            let reminder = try playlist(item.error)
            let reminders = item.correct.reduce(into: Data()) { data, _ in data.append(reminder) }
            try place(reminders, count: item.correct.count, at: 0x90, in: &question, body: &variable, base: variableStart)
            questions.append(question)
        }
        let questionStart = variableStart + variable.count
        let gameAudioStart = questionStart + questions.count
        guard gameAudioStart <= fileLimit else { throw PenError.invalid("NOB 游戏表过大。") }
        NODOpenBook.put(&header, 0x14, UInt32(questionStart))
        var gameAudio = Data()
        var sounds = [game.opening, game.ending, first.error, game.ending, game.ending, game.ending]
        if game.manual { sounds.append(game.selectAgain) }
        for (index, media) in sounds.enumerated() {
            try place(try audioReference(media), count: 1, at: 0x18 + 8*index,
                      in: &header, body: &gameAudio, base: gameAudioStart)
        }
        header.append(variable)
        header.append(questions)
        header.append(gameAudio)
        return header
    }

    private static func place(_ data: Data, count: Int, at offset: Int,
                              in header: inout Data, body: inout Data, base: Int) throws {
        guard count > 0 else { return }
        guard base + body.count <= fileLimit - data.count else { throw PenError.invalid("NOB 游戏列表过大。") }
        NODOpenBook.put(&header, offset, UInt32(base + body.count))
        NODOpenBook.put(&header, offset + 4, UInt32(count))
        body.append(data)
    }

    private static func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var bytes = value.littleEndian
        withUnsafeBytes(of: &bytes) { data.append(contentsOf: $0) }
    }
}
