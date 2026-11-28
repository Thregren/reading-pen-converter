import Foundation

/// Static v103 input candidates for GX B mode-2 type-30 game directories.
public struct BNLGameEntries: Codable, Sendable {
    public struct Candidate: Codable, Sendable {
        public let oid: Int
        public let source: String
        public let modes: [Int]?
        public var activeBookIDs: [Int]? = nil
    }

    public struct Slot: Codable, Sendable {
        public let index: Int
        public let questions: Int
        public let entries: [Candidate]
        public let filteredControls: [Int]
    }

    public var firmwareProfile = "v103"
    public var gameDirectoryOffset: Int? = nil
    public var mediaTableOffset: Int? = nil
    public let status: String
    public let slots: [Slot]
    public let issues: [String]

    public static func inspect(_ data: Data) -> Self {
        do {
            return try GameDirectory(data).inspect()
        } catch {
            return Self(status: "unsupported_or_invalid", slots: [], issues: [error.localizedDescription])
        }
    }

    /// Exports media and the ordinary first-mode routes of a validated game book.
    public static func extractAudio(source: URL, to destination: URL) throws -> BNLDecodedManifest {
        let data = try Data(contentsOf: source, options: .mappedIfSafe)
        let directory = try GameDirectory(data)
        let entries = try directory.inspect()
        guard entries.status == "static_candidates", !entries.slots.isEmpty else {
            throw PenError.invalid("未能验证游戏入口。" + entries.issues.joined(separator: " "))
        }
        let registered = try directory.registration()
        let routes = try directory.playbackRoutes(registered, directory: directory.pointer(0xa0),
                                                  media: directory.pointer(4), tracks: directory.pointer(0x20)).ordinary
        return try BNLBook(data: data, context: .v103, validatedGameRoutes: routes)
            .extract(sourceFilename: source.lastPathComponent, to: destination)
    }
}

private struct GameDirectory {
    let data: Data
    let keys: (UInt8, UInt8)
    let invalid = PenError.invalid("游戏目录、点读映射或题目记录未通过模式 2 类型 30 的结构校验。")

    init(_ data: Data) throws {
        self.data = data
        keys = try BNLBook.validatedPointerKeys(in: data, context: .v103)
    }

    func word(_ offset: Int) throws -> Int { Int(try data.u32(offset)) }

    func pointer(_ offset: Int) throws -> Int {
        let raw = try data.u32(offset)
        if raw == 0 || raw == .max { return Int(raw) }
        return Int(BNLBook.decodePointer(raw, keys.0, keys.1))
    }

    func inspect() throws -> BNLGameEntries {
        let count = try pointer(0x34), directory = try pointer(0xa0), media = try pointer(4)
        let tracks = try pointer(0x20)
        guard directory >= 0x200, directory <= media, media <= data.count,
              tracks > 0, tracks <= 65536, tracks <= (data.count-media)/8,
              count <= (media-directory)/4 else { throw invalid }
        if count == 0 {
            guard directory == media else { throw invalid }
            return .init(status: "no_game_directory", slots: [], issues: [])
        }
        let starts = try (0..<count).map { try word(directory + 4*$0) } + [media]
        guard starts[0] == directory + 4*count else { throw invalid }
        let questions = try (0..<count).map {
            try questionCount(start: starts[$0], end: starts[$0+1], media: media, tracks: tracks)
        }
        var issues: [String] = []
        let base = try word(0x1a4)
        let systemRange = 52100...52999 // Entire inverse of v103 commands 0x1000…0x1999.
        if base != 0 && !systemRange.contains(base) { issues.append("游戏基值越界，v103 会按零基值处理。") }
        let registered = try registration()
        let overrides = [0x05c19ce1:0xcc6f, 0x05c42f98:0xcc6f, 0x05c1a0e3:0xcc70,
                         0x05c42ffb:0xcc70, 0x05c1a4c3:0xccda, 0x05c43067:0xccda, 0x05c1a8cb:0xcd55]
        let filters: [(ClosedRange<Int>, [Int])] = [
            (0xcb84...0xcc0d, [0x05c198a5,0x05c42f0e]), (0xcc0e...0xcc6e, [0x05c19ce1,0x05c42f98]),
            (0xcc71...0xccd9, [0x05c1a0e3,0x05c42ffb]), (0xccdd...0xcd0d, [0x05c1a4c3,0x05c43067]),
            (0xcd0e...0xcd54, [0x05c1a8cb,0x05c43098]), (0xcd56...0xcd6c, [0x05c1a8cb,0x05c430e0])
        ]
        let headerBase = systemRange.contains(base) ? base : 0
        if registered.contains(where: { range in overrides[range.lowerBound].map { $0 != headerBase } ?? false }) {
            issues.append("固件可能按当前书标识覆盖入口基值，需要核对选书状态。")
        }
        let tags = try playbackRoutes(registered, directory: directory, media: media, tracks: tracks).tags
        if tags.keys.contains(where: { !questions.indices.contains($0) || questions[$0] == 0 }) {
            issues.append("D 标签引用空槽或越界槽。")
        }
        var slots: [BNLGameEntries.Slot] = []
        for (index, n) in questions.enumerated() where n > 0 {
            var accepted: [Int: [String: [Int]]] = [:]
            var filtered = Set<Int>()
            for range in registered {
                let bookID = range.lowerBound
                let effective = overrides[bookID] ?? headerBase
                let oid = (effective == 0 ? systemRange.lowerBound : effective) + index
                guard systemRange.contains(oid) else { continue }
                if filters.contains(where: { $0.0.contains(oid) && $0.1.contains(bookID) }) {
                    filtered.insert(oid)
                    continue
                }
                let source = effective != headerBase ? "runtime_base" : (effective == 0 ? "default_table" : "header_base")
                accepted[oid, default: [:]][source, default: []].append(bookID)
            }
            var entries: [BNLGameEntries.Candidate] = []
            for (oid, bySource) in accepted.sorted(by: { $0.key < $1.key }) {
                for (source, ids) in bySource.sorted(by: { $0.key < $1.key }) {
                    let conditional = ids.count != registered.count
                    if conditional { issues.append("入口 \(oid) 取决于当前选书码。") }
                    entries.append(.init(oid: oid, source: source, modes: nil, activeBookIDs: conditional ? ids : nil))
                }
            }
            for (oid, modes) in (tags[index] ?? [:]).sorted(by: { $0.key < $1.key }) {
                entries.append(.init(oid: oid, source: "D_tag", modes: modes))
            }
            if entries.isEmpty { issues.append("槽 \(index) 未识别出入口。") }
            slots.append(.init(index: index, questions: n, entries: entries, filteredControls: filtered.sorted()))
        }
        let status = issues.isEmpty ? (slots.isEmpty ? "no_playable_slots" : "static_candidates") : "needs_review"
        return .init(gameDirectoryOffset: directory, mediaTableOffset: media, status: status, slots: slots, issues: issues)
    }

    func validMedia(_ id: Int, table: Int, count: Int) throws -> Bool {
        guard (0..<count).contains(id) else { return false }
        let position = try pointer(table + id*8), meta = try pointer(table + id*8 + 4)
        let length = (meta & 0xffffff)*512
        return meta >> 24 == 1 && length > 0 && position >= table + count*8 && position <= data.count-length
    }

    func questionCount(start: Int, end: Int, media: Int, tracks: Int) throws -> Int {
        guard end <= media, start + 72 <= end, try word(start) == 30 else { throw invalid }
        let count = try word(start+4), opening = try word(start+16), ending = try word(start+20)
        if count == 0 {
            guard end == start+72, opening == 65535, ending == 65535 else { throw invalid }
            return 0
        }
        guard count <= (end-start-72)/96, try validMedia(opening, table: media, count: tracks),
              try validMedia(ending, table: media, count: tracks) else { throw invalid }
        let vectors = try stride(from: start+72, to: end-4*count, by: 4).filter { try word($0) == $0+4*count }
        guard vectors.count == 1, let vector = vectors.first else { throw invalid }
        let breaks = try (0..<count).map { try word(vector+4*$0) } + [end]
        for i in 0..<count {
            let start = breaks[i], limit = breaks[i+1]
            guard limit <= end, start+92 <= limit, (limit-start)%4 == 0,
                  try validMedia(word(start+4), table: media, count: tracks) else { throw invalid }
            var cursor = start+48
            for _ in 0..<11 {
                guard cursor+4 <= limit else { throw invalid }
                let size = try word(cursor)
                cursor += 4
                guard size <= (limit-cursor)/4 else { throw invalid }
                cursor += size*4
            }
            if cursor != limit {
                guard cursor+4 == limit, try word(cursor) == 0 else { throw invalid }
            }
        }
        return count
    }

    func registration() throws -> [ClosedRange<Int>] {
        let table = try pointer(0), begin = try pointer(0x194), end = try pointer(0x198)
        guard begin <= end, table >= 0x200, table <= data.count else { throw invalid }
        if table == 0x200 { return [begin...end] }
        let n = Int(try data.u16(0x200))
        guard n > 0, n <= (table-0x202)/8 else { throw invalid }
        let ranges = try (0..<n).map { index -> ClosedRange<Int> in
            let a = try word(0x202+index*8), b = try word(0x206+index*8)
            guard a <= b else { throw invalid }
            return a...b
        }
        guard ranges.first == begin...end else { throw invalid }
        let sorted = ranges.sorted { $0.lowerBound < $1.lowerBound }
        guard zip(sorted, sorted.dropFirst()).allSatisfy({ $0.upperBound < $1.lowerBound }) else { throw invalid }
        return ranges
    }

    func playbackRoutes(_ ranges: [ClosedRange<Int>], directory: Int, media: Int, tracks: Int) throws
        -> (tags: [Int: [Int: [Int]]], ordinary: [BNLRoute]) {
        let table = try pointer(0), mapEnd = try word(0x19c)
        let mapStart = mapEnd - 4*ranges.reduce(0) { $0 + $1.count }
        let listEnd = try directory - pointer(0x190), modes = try pointer(0x30)
        guard table+4 <= mapStart, mapEnd <= listEnd, listEnd <= directory, modes > 0 else { throw invalid }
        var routes: [(oid: Int, offset: Int)] = []
        var pos = mapStart
        for range in ranges {
            for oid in range {
                let index = try word(pos)
                pos += 4
                if index == Int(UInt32.max) { continue }
                guard index == routes.count, table+(index+2)*4 <= mapStart else { throw invalid }
                let offset = try pointer(table+(index+1)*4)
                guard offset >= mapEnd, offset < listEnd else { throw invalid }
                routes.append((oid, offset))
            }
        }
        guard table+4*(routes.count+1) == mapStart else { throw invalid }
        var tags: [Int:[Int:[Int]]] = [:]
        var ordinary: [BNLRoute] = []
        for (i, route) in routes.enumerated() {
            var p = route.offset
            let end = i+1 < routes.count ? routes[i+1].offset : listEnd
            guard p < end, modes <= (end-p)/2 else { throw invalid }
            var firstMode: [Int] = []
            for mode in 0..<modes {
                guard p+2 <= end else { throw invalid }
                let tag = Int(try data.u16(p)), tagged = tag >> 12 == 13
                p += 2
                let n = tagged ? 1 : tag
                guard n <= (end-p)/2 else { throw invalid }
                if tagged { tags[max(0, (tag & 0xfff)-1), default: [:]][route.oid, default: []].append(mode) }
                for _ in 0..<n {
                    let id = Int(try data.u16(p))
                    guard try validMedia(id, table: media, count: tracks) else { throw invalid }
                    if mode == 0, !tagged { firstMode.append(id) }
                    p += 2
                }
            }
            guard p == end else { throw invalid }
            ordinary.append(.init(code: UInt32(route.oid), index: UInt32(i), playlistOffset: route.offset, mediaIDs: firstMode))
        }
        return (tags, ordinary)
    }
}
