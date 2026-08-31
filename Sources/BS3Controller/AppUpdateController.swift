import AppKit
import Combine
import CryptoKit
import Foundation

struct GitHubReleaseAsset: Decodable, Sendable {
    let name: String
    let browserDownloadURL: URL
    let digest: String?

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case digest
    }
}

struct GitHubRelease: Decodable, Identifiable, Sendable {
    let tagName: String
    let name: String
    let htmlURL: URL
    let body: String?
    let assets: [GitHubReleaseAsset]

    var id: String { tagName }

    var buildNumber: Int? {
        guard tagName.hasPrefix("build-") else { return nil }
        return Int(tagName.dropFirst("build-".count))
    }

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case htmlURL = "html_url"
        case body
        case assets
    }
}

@MainActor
final class AppUpdateController: ObservableObject {
    static let shared = AppUpdateController()

    @Published private(set) var availableRelease: GitHubRelease?
    @Published private(set) var isChecking = false
    @Published private(set) var isInstalling = false
    @Published private(set) var statusMessage = "尚未检查更新"
    @Published var automaticallyChecksForUpdates: Bool

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版"
    }

    var currentBuild: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0
    }

    private let defaults = UserDefaults.standard
    private let automaticCheckKey = "BS3AutomaticallyChecksForUpdates"
    private let lastCheckKey = "BS3LastUpdateCheckDate"
    private var automaticCheckTask: Task<Void, Never>?

    private init() {
        if defaults.object(forKey: automaticCheckKey) == nil {
            automaticallyChecksForUpdates = true
        } else {
            automaticallyChecksForUpdates = defaults.bool(forKey: automaticCheckKey)
        }
    }

    func startAutomaticChecks() {
        guard automaticallyChecksForUpdates else { return }
        automaticCheckTask?.cancel()
        automaticCheckTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            while !Task.isCancelled {
                guard let self, self.automaticallyChecksForUpdates else { return }
                let lastCheck = self.defaults.object(forKey: self.lastCheckKey) as? Date ?? .distantPast
                if Date().timeIntervalSince(lastCheck) >= 24 * 60 * 60 {
                    self.checkForUpdates(userInitiated: false)
                }
                try? await Task.sleep(nanoseconds: 60 * 60 * 1_000_000_000)
            }
        }
    }

    func setAutomaticallyChecksForUpdates(_ enabled: Bool) {
        automaticallyChecksForUpdates = enabled
        defaults.set(enabled, forKey: automaticCheckKey)
        if enabled {
            startAutomaticChecks()
        } else {
            automaticCheckTask?.cancel()
            automaticCheckTask = nil
        }
    }

    func checkForUpdates(userInitiated: Bool = true) {
        guard !isChecking, !isInstalling else { return }
        isChecking = true
        statusMessage = "正在检查 GitHub Releases…"

        Task { [weak self] in
            guard let self else { return }
            do {
                let release = try await Self.fetchLatestRelease()
                guard let releaseBuild = release.buildNumber else {
                    throw AppUpdateError.invalidRelease("Latest Release 的标签不是 build-N 格式")
                }

                self.defaults.set(Date(), forKey: self.lastCheckKey)
                if releaseBuild > self.currentBuild {
                    self.availableRelease = release
                    self.statusMessage = "发现新版本 \(release.tagName)"
                } else {
                    self.availableRelease = nil
                    self.statusMessage = "已是最新版本（\(self.currentVersion)，build \(self.currentBuild)）"
                }
            } catch {
                self.statusMessage = userInitiated
                    ? "检查更新失败：\(error.localizedDescription)"
                    : "自动检查更新失败，稍后将重试"
            }
            self.isChecking = false
        }
    }

    func openReleasePage() {
        guard let url = availableRelease?.htmlURL else { return }
        NSWorkspace.shared.open(url)
    }

    func installAvailableUpdate() {
        guard let release = availableRelease, !isChecking, !isInstalling else { return }
        isInstalling = true
        statusMessage = "正在下载并验证 \(release.tagName)…"
        let relaunchInBackground = NSApplication.shared.activationPolicy() == .accessory

        Task { [weak self] in
            guard let self else { return }
            do {
                let prepared = try await Self.downloadAndPrepare(release: release)
                try Self.launchInstaller(
                    prepared: prepared,
                    relaunchInBackground: relaunchInBackground
                )
                self.statusMessage = "更新已准备完成，正在重新启动…"
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    NSApplication.shared.terminate(nil)
                }
            } catch {
                self.statusMessage = "更新失败：\(error.localizedDescription)"
                self.isInstalling = false
            }
        }
    }

    private nonisolated static func fetchLatestRelease() async throws -> GitHubRelease {
        let url = URL(string: "https://api.github.com/repos/fenghengzhi/flydigi-bs3-macos/releases/latest")!
        let (data, response) = try await URLSession.shared.data(for: githubRequest(url: url))
        try validateHTTPResponse(response)
        return try JSONDecoder().decode(GitHubRelease.self, from: data)
    }

    private nonisolated static func downloadAndPrepare(release: GitHubRelease) async throws -> PreparedUpdate {
        guard let releaseBuild = release.buildNumber else {
            throw AppUpdateError.invalidRelease("缺少有效的构建编号")
        }
        guard let archiveAsset = release.assets.first(where: { $0.name == "BS3-Controller-macOS.zip" }),
              let checksumAsset = release.assets.first(where: { $0.name == "BS3-Controller-macOS.zip.sha256" }) else {
            throw AppUpdateError.invalidRelease("Release 缺少应用包或 SHA-256 校验文件")
        }

        let workDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BS3-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)

        do {
            async let archiveDownload = URLSession.shared.download(for: githubRequest(url: archiveAsset.browserDownloadURL))
            async let checksumDownload = URLSession.shared.data(for: githubRequest(url: checksumAsset.browserDownloadURL))
            let ((downloadedArchive, archiveResponse), (checksumData, checksumResponse)) = try await (
                archiveDownload,
                checksumDownload
            )
            try validateHTTPResponse(archiveResponse)
            try validateHTTPResponse(checksumResponse)

            let archiveURL = workDirectory.appendingPathComponent("BS3-Controller-macOS.zip")
            try FileManager.default.moveItem(at: downloadedArchive, to: archiveURL)
            let archiveData = try Data(contentsOf: archiveURL)
            let actualChecksum = SHA256.hash(data: archiveData)
                .map { String(format: "%02x", $0) }
                .joined()
            let checksumText = String(decoding: checksumData, as: UTF8.self)
            guard let expectedChecksum = checksumText
                .split(whereSeparator: { $0.isWhitespace })
                .first
                .map(String.init)?
                .lowercased(),
                  expectedChecksum.count == 64,
                  expectedChecksum == actualChecksum else {
                throw AppUpdateError.checksumMismatch
            }

            if let serverDigest = archiveAsset.digest?.lowercased(), serverDigest.hasPrefix("sha256:") {
                guard String(serverDigest.dropFirst("sha256:".count)) == actualChecksum else {
                    throw AppUpdateError.checksumMismatch
                }
            }

            let expandedDirectory = workDirectory.appendingPathComponent("expanded", isDirectory: true)
            try FileManager.default.createDirectory(at: expandedDirectory, withIntermediateDirectories: true)
            try runProcess("/usr/bin/ditto", arguments: ["-x", "-k", archiveURL.path, expandedDirectory.path])

            let stagedApp = expandedDirectory.appendingPathComponent("BS3 Controller.app", isDirectory: true)
            guard let stagedBundle = Bundle(url: stagedApp),
                  stagedBundle.bundleIdentifier == "dev.flydigi.bs3controller" else {
                throw AppUpdateError.invalidRelease("下载内容不是 BS3 Controller 应用")
            }
            let stagedBuild = Int(
                stagedBundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
            ) ?? 0
            guard stagedBuild == releaseBuild else {
                throw AppUpdateError.invalidRelease("应用构建编号与 Release 标签不一致")
            }

            try runProcess(
                "/usr/bin/codesign",
                arguments: ["--verify", "--deep", "--strict", stagedApp.path]
            )
            return PreparedUpdate(workDirectory: workDirectory, stagedApp: stagedApp)
        } catch {
            try? FileManager.default.removeItem(at: workDirectory)
            throw error
        }
    }

    private nonisolated static func launchInstaller(
        prepared: PreparedUpdate,
        relaunchInBackground: Bool
    ) throws {
        let currentApp = Bundle.main.bundleURL.standardizedFileURL
        guard currentApp.pathExtension == "app",
              Bundle(url: currentApp)?.bundleIdentifier == "dev.flydigi.bs3controller" else {
            throw AppUpdateError.notRunningFromAppBundle
        }
        guard FileManager.default.isWritableFile(atPath: currentApp.path) else {
            throw AppUpdateError.applicationNotWritable
        }

        let script = """
        set -u
        current_app="$1"
        staged_app="$2"
        work_dir="$3"
        app_pid="$4"
        background="$5"
        log_file="$work_dir/update.log"
        exec >>"$log_file" 2>&1

        while kill -0 "$app_pid" 2>/dev/null; do
          sleep 0.2
        done

        backup_app="$work_dir/BS3 Controller.backup.app"
        if ! /usr/bin/ditto "$current_app" "$backup_app"; then
          /usr/bin/open -n "$current_app"
          exit 1
        fi

        if /usr/bin/ditto "$staged_app" "$current_app" && /usr/bin/codesign --verify --deep --strict "$current_app"; then
          if [ "$background" = "1" ]; then
            /usr/bin/open -n "$current_app" --args --background
          else
            /usr/bin/open -n "$current_app"
          fi
          (sleep 5; /bin/rm -rf "$work_dir") &
          exit 0
        fi

        /usr/bin/ditto "$backup_app" "$current_app"
        /usr/bin/open -n "$current_app"
        exit 1
        """

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c",
            script,
            "bs3-updater",
            currentApp.path,
            prepared.stagedApp.path,
            prepared.workDirectory.path,
            String(ProcessInfo.processInfo.processIdentifier),
            relaunchInBackground ? "1" : "0",
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    private nonisolated static func githubRequest(url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("BS3-Controller-macOS", forHTTPHeaderField: "User-Agent")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.timeoutInterval = 30
        return request
    }

    private nonisolated static func validateHTTPResponse(_ response: URLResponse) throws {
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw AppUpdateError.networkFailure
        }
    }

    private nonisolated static func runProcess(_ executable: String, arguments: [String]) throws {
        let process = Process()
        let errorPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errorPipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(
                decoding: errorPipe.fileHandleForReading.readDataToEndOfFile(),
                as: UTF8.self
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            throw AppUpdateError.commandFailed(message.isEmpty ? executable : message)
        }
    }
}

private struct PreparedUpdate: Sendable {
    let workDirectory: URL
    let stagedApp: URL
}

private enum AppUpdateError: LocalizedError {
    case networkFailure
    case invalidRelease(String)
    case checksumMismatch
    case commandFailed(String)
    case notRunningFromAppBundle
    case applicationNotWritable

    var errorDescription: String? {
        switch self {
        case .networkFailure:
            return "无法从 GitHub 下载更新"
        case .invalidRelease(let message):
            return message
        case .checksumMismatch:
            return "更新包的 SHA-256 校验失败"
        case .commandFailed(let message):
            return "处理更新包失败：\(message)"
        case .notRunningFromAppBundle:
            return "请从 BS3 Controller.app 中运行后再更新"
        case .applicationNotWritable:
            return "当前应用位置不可写，请手动下载并替换应用"
        }
    }
}
