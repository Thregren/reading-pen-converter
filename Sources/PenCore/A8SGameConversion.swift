import Foundation

public enum A8SGameConversion {
    public struct Report: Codable, Sendable {
        public let sourceSHA256: String
        public let outputSHA256: String
        /// An ordinary point used to select the converted book.
        public let cover: UInt32
        public let stagedEntries: [String: Int]
        public let warnings: [String]
    }

    public static func convert(_ source: URL, in folder: URL) throws -> (URL, Report) {
        let data = try Data(contentsOf: source, options: .mappedIfSafe)
        let (book, games, entries) = try BNLGameEntries.readForConversion(data)
        var interactive = Set(games.map(\.entry))
        var answers = Set<UInt32>()
        for game in games {
            for question in game.questions {
                answers.formUnion(question.correct)
                answers.formUnion(question.hints.map(\.code))
                if let selector = question.selector { interactive.insert(selector) }
            }
        }
        guard Set(games.map(\.entry)).isDisjoint(with: answers) else {
            throw PenError.invalid("游戏入口与答题点冲突。")
        }
        interactive.formUnion(answers)
        guard let cover = book.routes.lazy.map(\.code).filter({ $0 > 0 && !interactive.contains($0) }).min() else {
            throw PenError.invalid("未找到可用的开书点读码。")
        }
        let target = folder.appendingPathComponent("\(cover).nob")
        let manager = FileManager.default
        guard !manager.fileExists(atPath: target.path),
              !manager.fileExists(atPath: target.appendingPathExtension("conversion.json").path) else {
            throw PenError.invalid("该开书码的 NOB 或报告已存在。请使用另一个输出文件夹。")
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyyMMdd"
        let tracks = Dictionary(uniqueKeysWithValues: book.media.map { ($0.id, $0) })
        let routes = book.routes.map { NOBV3.Route(code: $0.code, mediaIDs: $0.mediaIDs) }
        let answersWithoutAudio = answers.subtracting(book.routes.lazy.map(\.code))
        let output = try NOBV3.build(cover: cover, routes: routes, games: games,
                                    answersWithoutAudio: answersWithoutAudio, date: formatter.string(from: Date())) { id in
            guard let track = tracks[id] else { throw PenError.invalid("媒体 \(id) 不存在。") }
            let allocated = try book.allocatedAudio(track)
            guard let bounds = MP3Structure.bounds(allocated) else { throw PenError.invalid("媒体 \(id) 无法完整解码为 MP3。") }
            return allocated.subdata(in: 0..<bounds.contentEnd)
        }
        var warnings = ["自动开书码选自原书可点读且不参与答题的点位，实体位置及笔上选书需实测。",
                        "通用错误提示采用首题错误音。未移植原语言模式和目标格式无对应字段的游戏参数。"]
        if !answersWithoutAudio.isEmpty {
            warnings.append("\(answersWithoutAudio.count) 个答题点在源包中没有普通点读音频。这些点可用于答题，退出游戏后保持静音。")
        }
        let report = Report(sourceSHA256: book.sourceSHA256, outputSHA256: output.sha256, cover: cover,
                            stagedEntries: entries, warnings: warnings)
        try ConversionFiles.save(output, report: report, to: target)
        return (target, report)
    }
}
