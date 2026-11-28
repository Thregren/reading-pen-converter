#if os(macOS)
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

    private struct StagingReport: Decodable {
        let sourceSHA256: String
        let cover: UInt32
        let stagedEntries: [String: Int]
        let unstagedSlots: [Int]
        let warnings: [String]
    }

    public static func convert(_ source: URL, in folder: URL, tools: URL, cli: URL) throws -> (URL, Report) {
        let manager = FileManager.default
        let environment = ProcessInfo.processInfo.environment
        let home = manager.homeDirectoryForCurrentUser
        let library = home.appendingPathComponent("Library/Application Support")
        let support = library.appendingPathComponent("ReadingPenConverter")
        let python = try program(environment["PENCONVERT_PYTHON"], defaults: [
            "/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"
        ], description: "Python 3")
        let wine = try program(environment["PENCONVERT_WINE"], defaults: [
            library.appendingPathComponent("com.isaacmarovitz.Whisky/Libraries/Wine/bin/wine64").path,
            "/opt/homebrew/bin/wine64", "/opt/homebrew/bin/wine", "/usr/local/bin/wine64", "/usr/local/bin/wine"
        ], description: "64 位 Wine")
        let project = tools.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sdkPaths = [
            environment["PENCONVERT_NOB_SDK"],
            support.appendingPathComponent("libnobV3.dll").path,
            project.appendingPathComponent("research/updater-latest-extracted/win32-x86-64/libnobV3.dll").path
        ].compactMap { $0 }
        let supportedSDK = "56bb665e5931398281d126c402db3a568c7e72abbffadfcff6ac736f22fd9037"
        guard let sdk = sdkPaths.lazy.compactMap({ try? Data(contentsOf: URL(fileURLWithPath: $0)) })
            .first(where: { $0.sha256 == supportedSDK }) else {
            throw PenError.invalid("缺少已验证版本的官方 A8S 制包库。请把 libnobV3.dll 放到 ~/Library/Application Support/ReadingPenConverter。")
        }
        let script = tools.appendingPathComponent("prepare_a8s_game.py")
        let writer = tools.appendingPathComponent("a8s-writer.exe")
        guard manager.isReadableFile(atPath: script.path), manager.isReadableFile(atPath: writer.path),
              manager.isExecutableFile(atPath: cli.path) else {
            throw PenError.invalid("应用缺少 A8S 游戏转换组件。")
        }
        // The SDK's native file interface accepts short ANSI paths.
        let workspace = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            .appendingPathComponent("pen-a8s-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: workspace, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: workspace) }
        let stage = workspace.appendingPathComponent("stage", isDirectory: true)
        try run(python, [script.path, source.path, stage.path, "--penconvert", cli.path],
                in: workspace, environment: environment, action: "读取源游戏")
        let preparation = try JSONDecoder().decode(StagingReport.self,
            from: Data(contentsOf: stage.appendingPathComponent("game-source.json")))
        guard preparation.cover > 0, !preparation.stagedEntries.isEmpty, preparation.unstagedSlots.isEmpty else {
            throw PenError.invalid("题库未能完整写入 A8S 游戏表。")
        }
        let target = folder.appendingPathComponent("\(preparation.cover).nob")
        guard !manager.fileExists(atPath: target.path),
              !manager.fileExists(atPath: target.appendingPathExtension("conversion.json").path) else {
            throw PenError.invalid("该开书码的 NOB 或报告已存在。请使用另一个输出文件夹。")
        }
        try sdk.write(to: stage.appendingPathComponent("libnobV3.dll"), options: .withoutOverwriting)
        let localWriter = stage.appendingPathComponent("a8s-writer.exe")
        try manager.copyItem(at: writer, to: localWriter)
        let windowsPath = "Z:" + stage.path.replacingOccurrences(of: "/", with: "\\")
        var wineEnvironment = environment
        wineEnvironment["WINEDEBUG"] = "-all"
        if wineEnvironment["WINEPREFIX"] == nil {
            try manager.createDirectory(at: support, withIntermediateDirectories: true)
            wineEnvironment["WINEPREFIX"] = support.appendingPathComponent("Wine").path
        }
        try run(wine, [localWriter.path, windowsPath, String(preparation.cover)], in: workspace,
                environment: wineEnvironment, action: "官方 A8S 制包")
        let output = try Data(contentsOf: stage.appendingPathComponent("result.nob"), options: .mappedIfSafe)
        guard !output.isEmpty else { throw PenError.invalid("官方制包组件返回空文件。") }
        let report = Report(sourceSHA256: preparation.sourceSHA256, outputSHA256: output.sha256,
                            cover: preparation.cover, stagedEntries: preparation.stagedEntries,
                            warnings: preparation.warnings)
        try ConversionFiles.save(output, report: report, to: target)
        return (target, report)
    }

    private static func program(_ explicit: String?, defaults: [String], description: String) throws -> URL {
        guard let path = ([explicit].compactMap { $0 } + defaults)
            .first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw PenError.invalid("缺少游戏转换所需的 \(description)。")
        }
        return URL(fileURLWithPath: path)
    }

    private static func run(_ program: URL, _ arguments: [String], in directory: URL,
                            environment: [String: String], action: String) throws {
        let log = directory.appendingPathComponent("process.log")
        try Data().write(to: log)
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = program
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = directory
        process.standardOutput = handle
        process.standardError = handle
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let text = String(decoding: (try? Data(contentsOf: log).suffix(1_200)) ?? Data(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw PenError.invalid("\(action)失败（\(process.terminationStatus)）。\n\(text)")
        }
    }
}
#endif
