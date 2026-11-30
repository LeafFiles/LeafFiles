import AppKit
import Darwin
import Foundation
import Security

enum AppIconChoice: String {
    case original, green
    static let preferenceKey = "Appearance.DockIcon.v1"
}

/// Installs the separately signed icon variant while keeping the Dock bookmark valid.
@MainActor enum AppIconInstaller {
    static let skipAutomaticRestoreArgument = "-LeafFilesSkipIconRestore"

    enum Failure: LocalizedError {
        case busy, missingVariant, invalidVariant, notWritable
        var errorDescription: String? {
            switch self {
            case .busy: return L("icon.switch.busy", "请等待文件操作完成后再切换图标。")
            case .missingVariant: return L("icon.switch.missing", "未找到当前版本的图标安装包，请重新安装 LeafFiles。")
            case .invalidVariant: return L("icon.switch.invalid", "图标安装包校验失败，当前应用未更改。")
            case .notWritable: return L("icon.switch.permission", "应用所在文件夹不可写，请将 LeafFiles 移到可写入的应用程序文件夹。")
            }
        }
    }

    static func installedChoice(bundle: Bundle = .main) -> AppIconChoice {
        bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String == "ClassicAppIcon" ? .original : .green
    }

    @discardableResult
    static func switchIfNeeded(to choice: AppIconChoice) throws -> Bool {
        guard choice != installedChoice() else { return false }
        guard !AppUpdatePolicy.hasActiveFileOperations(in: TabManager.allModels) else { throw Failure.busy }
        let fm = FileManager.default
        let app = Bundle.main.bundleURL.standardizedFileURL
        let parent = app.deletingLastPathComponent()
        guard fm.isWritableFile(atPath: parent.path), fm.isWritableFile(atPath: app.path) else { throw Failure.notWritable }
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        guard build.range(of: "^[0-9]+$", options: .regularExpression) != nil else { throw Failure.invalidVariant }
        let support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("LeafFiles/IconVariants/\(build)", isDirectory: true)
        try fm.createDirectory(at: support, withIntermediateDirectories: true)
        let green = support.appendingPathComponent("Green.app", isDirectory: true)
        let stage = parent.appendingPathComponent(".leaffiles-icon-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        var scheduled = false
        defer { if !scheduled { try? fm.removeItem(at: stage) } }

        let source: URL
        if choice == .original {
            guard let archive = Bundle.main.url(forResource: "ClassicVariant", withExtension: "zip") else { throw Failure.missingVariant }
            guard run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]),
                  run("/usr/bin/ditto", ["-x", "-k", archive.path, stage.path]) else { throw Failure.invalidVariant }
            source = stage.appendingPathComponent("LeafFiles.app")
            // A green backup of this exact build is required for switching back.
            if fm.fileExists(atPath: green.path) { try fm.removeItem(at: green) }
            guard run("/usr/bin/ditto", ["--noextattr", "--norsrc", app.path, green.path]) else { throw Failure.invalidVariant }
        } else {
            guard fm.fileExists(atPath: green.path) else { throw Failure.missingVariant }
            source = stage.appendingPathComponent("LeafFiles.app")
            guard run("/usr/bin/ditto", ["--noextattr", "--norsrc", green.path, source.path]) else { throw Failure.invalidVariant }
        }
        guard let candidate = Bundle(url: source), candidate.bundleIdentifier == Bundle.main.bundleIdentifier,
              candidate.object(forInfoDictionaryKey: "CFBundleVersion") as? String == build,
              installedChoice(bundle: candidate) == choice,
              run("/usr/bin/codesign", ["--verify", "--deep", "--strict", source.path]),
              hasSameSigningRequirement(source, as: app) else { throw Failure.invalidVariant }

        guard let executable = candidate.executableURL else { throw Failure.invalidVariant }
        let process = Process()
        process.executableURL = executable
        process.arguments = ["--install-icon-variant", String(ProcessInfo.processInfo.processIdentifier), app.path]
        try process.run()
        scheduled = true
        return true
    }

    static func installPreparedVariant(_ arguments: ArraySlice<String>) -> Bool {
        guard arguments.count == 2, let pid = arguments.first.flatMap(Int32.init), pid > 0,
              let path = arguments.last else { return false }
        let candidate = Bundle.main.bundleURL.standardizedFileURL.resolvingSymlinksInPath()
        let app = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
        let stage = candidate.deletingLastPathComponent()
        guard stage.lastPathComponent.hasPrefix(".leaffiles-icon-"),
              stage.deletingLastPathComponent() == app.deletingLastPathComponent() else { return false }

        var canRemoveStage = true
        defer { if canRemoveStage { try? FileManager.default.removeItem(at: stage) } }
        let deadline = ProcessInfo.processInfo.systemUptime + 30
        while kill(pid, 0) == 0 {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return false }
            Thread.sleep(forTimeInterval: 0.2)
        }

        let choice = installedChoice()
        do {
            try exchangeContents(of: app, with: candidate)
        } catch {
            NSLog("LeafFiles icon switch failed: %@", error.localizedDescription)
            _ = registerAndOpen(app, recovering: true)
            return false
        }
        let defaults = UserDefaults.standard
        let previousChoice = defaults.object(forKey: AppIconChoice.preferenceKey)
        defaults.set(choice.rawValue, forKey: AppIconChoice.preferenceKey)
        defaults.synchronize()
        if registerAndOpen(app) { return true }

        do {
            try exchangeContents(of: app, with: candidate)
            defaults.set(previousChoice, forKey: AppIconChoice.preferenceKey)
            defaults.synchronize()
            _ = registerAndOpen(app, recovering: true)
        } catch {
            canRemoveStage = false
            NSLog("LeafFiles icon switch could not be rolled back: %@", error.localizedDescription)
        }
        return false
    }

    static func exchangeContents(of app: URL, with candidate: URL) throws {
        // Dock bookmarks track the original .app directory. Swap the signed
        // contents atomically so that directory keeps its filesystem identity.
        let installed = app.appendingPathComponent("Contents", isDirectory: true)
        let replacement = candidate.appendingPathComponent("Contents", isDirectory: true)
        guard renameatx_np(AT_FDCWD, installed.path, AT_FDCWD, replacement.path, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    private static func registerAndOpen(_ app: URL, recovering: Bool = false) -> Bool {
        _ = run("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", ["-f", app.path])
        let arguments = recovering ? [app.path, "--args", skipAutomaticRestoreArgument] : [app.path]
        return run("/usr/bin/open", arguments)
    }

    private static func run(_ executable: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run(); process.waitUntilExit(); return process.terminationStatus == 0 } catch { return false }
    }

    private static func hasSameSigningRequirement(_ candidate: URL, as current: URL) -> Bool {
        var currentCode: SecStaticCode?
        var candidateCode: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(current as CFURL, [], &currentCode) == errSecSuccess,
              SecStaticCodeCreateWithPath(candidate as CFURL, [], &candidateCode) == errSecSuccess,
              let currentCode, let candidateCode,
              SecCodeCopyDesignatedRequirement(currentCode, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        if SecStaticCodeCheckValidity(candidateCode, SecCSFlags(rawValue: kSecCSStrictValidate), requirement) == errSecSuccess {
            return true
        }
        // Ad-hoc designated requirements contain the executable's cdhash, which
        // necessarily differs when the Info.plist icon changes. Compare the
        // unsigned executable contents only when *both* bundles are ad-hoc.
        func isAdHoc(_ code: SecStaticCode) -> Bool {
            var information: CFDictionary?
            guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
                  let info = information as? [String: Any],
                  let flags = info[kSecCodeInfoFlags as String] as? NSNumber else { return false }
            return flags.uint32Value & 0x0002 != 0 // kSecCodeSignatureAdhoc
        }
        guard isAdHoc(currentCode), isAdHoc(candidateCode) else { return false }
        let fm = FileManager.default
        let temporary = fm.temporaryDirectory.appendingPathComponent("leaf-icon-verify-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: temporary, withIntermediateDirectories: false)
            defer { try? fm.removeItem(at: temporary) }
            let a = temporary.appendingPathComponent("current")
            let b = temporary.appendingPathComponent("candidate")
            try fm.copyItem(at: current.appendingPathComponent("Contents/MacOS/WinFile"), to: a)
            try fm.copyItem(at: candidate.appendingPathComponent("Contents/MacOS/WinFile"), to: b)
            guard run("/usr/bin/codesign", ["--remove-signature", a.path]),
                  run("/usr/bin/codesign", ["--remove-signature", b.path]) else { return false }
            return try Data(contentsOf: a, options: .mappedIfSafe) == Data(contentsOf: b, options: .mappedIfSafe)
        } catch { return false }
    }
}
