import Foundation

public enum A8SGameConversion {
    public struct Report: Codable, Sendable {
        public let sourceSHA256: String
        public let outputSHA256: String
        /// An ordinary point used to select the converted book.
        public let cover: UInt32
        public let stagedEntries: [String: Int]
        public let warnings: [String]
        public var variant: String? = nil
        public var variantCount: Int? = nil
        public var mappedRouteCount: Int? = nil
    }

    public struct Output: Codable, Sendable {
        public let url: URL
        public let report: Report
    }

    struct Package {
        var label: String? { report.variant }
        let data: Data
        let report: Report
    }

    static func prefersNOB(_ data: Data) throws -> Bool {
        if try BNLBook.containsGameDirectory(data) { return true }
        let book = try BNLBook(data: data, context: .v103)
        return book.routes.contains { route in
            !route.mediaIDs.isEmpty && (route.code < 100_000 || route.cyclesAudio == true)
        }
    }

    public static func required(for source: URL) throws -> Bool {
        guard source.pathExtension.lowercased() == "bnl" else { return false }
        return try prefersNOB(Data(contentsOf: source, options: .mappedIfSafe))
    }

    public static func convert(_ source: URL, in folder: URL) throws -> (URL, Report) {
        let output = try convertAll(source, in: folder)[0]
        return (output.url, output.report)
    }

    public static func convertAll(_ source: URL, in folder: URL) throws -> [Output] {
        let data = try Data(contentsOf: source, options: .mappedIfSafe)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyyMMdd"
        let date = formatter.string(from: Date())
        let packages = try BNLBook.containsGameDirectory(data) ? prepare(data, date: date) : [ordinary(data, date: date)]
        let manager = FileManager.default
        var saved: [Output] = []
        var created: [URL] = []
        do {
            for package in packages {
                var report = package.report
                if packages.count > 1 { report.variantCount = packages.count }
                let name = "\(report.cover).nob"
                let direct = folder.appendingPathComponent(name)
                if packages.count == 1, let existing = verifiedReport(at: direct),
                   existing.sourceSHA256 == report.sourceSHA256, existing.outputSHA256 == report.outputSHA256 {
                    saved.append(.init(url: direct, report: existing))
                    continue
                }
                var targetFolder = folder
                if packages.count > 1 || reserved(direct) {
                    targetFolder = folder.appendingPathComponent(source.deletingPathExtension().lastPathComponent + "-转换")
                    if let variant = report.variant { targetFolder.appendPathComponent(variant) }
                    try manager.createDirectory(at: targetFolder, withIntermediateDirectories: true)
                }
                let target = targetFolder.appendingPathComponent(name)
                if reserved(target), let existing = verifiedReport(at: target),
                   existing.sourceSHA256 == report.sourceSHA256, existing.outputSHA256 == report.outputSHA256,
                   existing.variant == report.variant {
                    saved.append(.init(url: target, report: existing))
                    continue
                }
                try ConversionFiles.save(package.data, report: report, to: target)
                saved.append(.init(url: target, report: report))
                created.append(target)
            }
            return saved
        } catch {
            for target in created {
                try? manager.removeItem(at: target.appendingPathExtension("conversion.json"))
                try? manager.removeItem(at: target)
            }
            throw error
        }
    }

    private static func reserved(_ target: URL) -> Bool {
        let manager = FileManager.default
        return manager.fileExists(atPath: target.path)
            || manager.fileExists(atPath: target.appendingPathExtension("conversion.json").path)
    }

    private static func verifiedReport(at target: URL) -> Report? {
        guard let raw = try? Data(contentsOf: target.appendingPathExtension("conversion.json")),
              let report = try? JSONDecoder().decode(Report.self, from: raw),
              let data = try? Data(contentsOf: target, options: .mappedIfSafe),
              report.outputSHA256 == data.sha256 else { return nil }
        return report
    }

    private static func ordinary(_ data: Data, date: String) throws -> Package {
        let book = try BNLBook(data: data, context: .v103)
        let routes = book.routes.compactMap { route -> NOBV3.Route? in
            guard !route.mediaIDs.isEmpty else { return nil }
            return NOBV3.Route(code: route.code, mediaIDs: route.mediaIDs,
                               playback: route.cyclesAudio == true ? .cycle : .playlist)
        }
        guard let cover = routes.filter({ $0.playback == .playlist }).map(\.code).min() else {
            throw PenError.invalid("未找到可用的开书点读码。")
        }
        var warnings = ["保留源包默认模式的普通点读码和音频。"]
        if routes.contains(where: { $0.playback == .cycle }) {
            warnings.append("随机无重复播放列表改为固定顺序轮换，每次点读播一段。")
        }
        let output = try encode(book, cover: cover, routes: routes, games: [], answersWithoutAudio: [], date: date)
        return .init(data: output, report: .init(sourceSHA256: book.sourceSHA256, outputSHA256: output.sha256,
                                                cover: cover, stagedEntries: [:], warnings: warnings,
                                                mappedRouteCount: routes.count))
    }

    static func prepare(_ data: Data, date: String = "20250617") throws -> [Package] {
        let (book, variants) = try BNLGameEntries.readForConversion(data)
        return try variants.map { variant in
            let entries = Set(variant.games.map(\.entry) + variant.dictation.map(\.code))
            var interactive = entries
            var answers = Set<UInt32>()
            for game in variant.games {
                for question in game.questions {
                    answers.formUnion(question.correct)
                    answers.formUnion(question.hints.map(\.code))
                    if let selector = question.selector { answers.insert(selector) }
                }
            }
            guard entries.isDisjoint(with: answers) else {
                throw PenError.invalid("游戏入口与答题点冲突。")
            }
            interactive.formUnion(answers)
            guard let cover = variant.routes.lazy.filter({ $0.playback == .playlist && $0.code > 0 && !interactive.contains($0.code) }).map(\.code).min() else {
                throw PenError.invalid("未找到可用的开书点读码。")
            }
            let dictationEntries = Set(variant.dictation.map(\.code))
            let routes = variant.routes.filter { !dictationEntries.contains($0.code) } + variant.dictation
            let answersWithoutAudio = answers.subtracting(variant.routes.lazy.map(\.code))
            let output = try encode(book, cover: cover, routes: routes, games: variant.games,
                                    answersWithoutAudio: answersWithoutAudio, date: date)
            var warnings = ["自动开书码选自原书可点读且不参与答题的点位，实体位置及笔上选书需实测。"]
            if variant.conditionalEntries {
                warnings.append("保留可在原书各选书状态下使用的游戏入口。另有依赖特定选书状态的入口未移植。")
            }
            if variant.label != nil {
                warnings.append("中文、英文提问版使用相同的纸面码。请在笔上只保留其中一个版本。")
            } else if !variant.games.isEmpty {
                warnings.append("部分原游戏参数和语言模式在目标格式中有所调整。")
            }
            let questions = variant.games.flatMap(\.questions)
            let omittedReminders = questions.count { $0.progress?.rule == .byOID && $0.progress?.reminder != nil }
            if omittedReminders > 0 {
                warnings.append("\(omittedReminders) 道多步题的部分继续提示有所简化，保留对应的点读码和判题规则。")
            }
            if questions.contains(where: { $0.progress?.rule == .ordered }) {
                warnings.append("顺序题按原顺序判题，重复点读时的反馈可能有差异。")
            }
            if variant.games.contains(where: { !$0.groups.isEmpty }) {
                warnings.append("三题池保留抽题、逐项反馈和计数。重复点击后的答错计数与原包有所差异。")
            }
            if !variant.dictation.isEmpty {
                warnings.append("听写沿用原书入口，并在每段题目后按源包记录留出停顿。")
            }
            if variant.routes.contains(where: { $0.playback == .cycle }) {
                warnings.append("轮换点位使用固定顺序，每次点读播一段。")
            }
            if !answersWithoutAudio.isEmpty {
                warnings.append("\(answersWithoutAudio.count) 个答题点在源包中没有普通点读音频。退出游戏后点这些位置会保持静音。")
            }
            return Package(data: output, report: .init(sourceSHA256: book.sourceSHA256, outputSHA256: output.sha256,
                                                      cover: cover, stagedEntries: variant.entries, warnings: warnings,
                                                      variant: variant.label, mappedRouteCount: routes.count))
        }
    }

    private static func encode(_ book: BNLBook, cover: UInt32, routes: [NOBV3.Route], games: [NOBV3.Game],
                               answersWithoutAudio: Set<UInt32>, date: String) throws -> Data {
        let tracks = Dictionary(uniqueKeysWithValues: book.media.map { ($0.id, $0) })
        return try NOBV3.build(cover: cover, routes: routes, games: games,
                               answersWithoutAudio: answersWithoutAudio, date: date) { id in
            guard let track = tracks[id] else { throw PenError.invalid("媒体 \(id) 不存在。") }
            let allocated = try book.allocatedAudio(track)
            guard let bounds = MP3Structure.bounds(allocated) else { throw PenError.invalid("媒体 \(id) 无法完整解码为 MP3。") }
            return Data(allocated.prefix(bounds.contentEnd))
        }
    }
}
