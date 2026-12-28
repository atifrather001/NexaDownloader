// Updater.swift
// Check for Updates: looks up the newest GitHub release, downloads it, checks it
// against the SHA-256 GitHub publishes for the file, and installs it when the
// user clicks Install. The network is only used after a click.

import AppKit
import CryptoKit
import SwiftUI

final class Updater: ObservableObject {
    static let shared = Updater()
    static let repository = "atifrather001/NexaDownloader"

    enum State: Equatable {
        case idle, checking, current, installing
        case downloading(version: String, fraction: Double)
        case ready(version: String)
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let digest: String?
            let browser_download_url: URL
        }
        let tag_name: String
        let assets: [Asset]
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    /// The unzipped release, once it is ready to install.
    private var package: URL?
    private var task: Task<Void, Never>?
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        return URLSession(configuration: configuration)
    }()

    // MARK: - What the button shows and does

    var buttonTitle: String {
        switch state {
        case .idle, .current: return "Check for Updates"
        case .checking, .downloading: return "Cancel"
        case .ready: return "Install and Reopen"
        case .installing: return "Installing…"
        case .failed: return "Try Again"
        }
    }

    var message: String {
        switch state {
        case .idle: return ""
        case .checking: return "Checking for updates…"
        case .current: return "NexaDownloader \(Self.currentVersion) is the newest version."
        case .downloading(let version, let fraction): return "Downloading NexaDownloader \(version): \(Int(fraction * 100))%"
        case .ready(let version): return "NexaDownloader \(version) is ready. Unfinished downloads continue after it reopens."
        case .installing: return "NexaDownloader will quit and reopen."
        case .failed(let message): return message
        }
    }

    func act() {
        switch state {
        case .idle, .current, .failed: check()
        case .checking, .downloading:
            task?.cancel()
            state = .idle
        case .ready: install()
        case .installing: break
        }
    }

    /// Checks at once, and opens the About screen, which shows how it is going.
    func checkInAbout() {
        DownloadManager.shared.sheet = .about
        check()
    }

    func check() {
        switch state {
        case .checking, .downloading, .ready, .installing: return
        case .idle, .current, .failed: break
        }
        state = .checking
        task = Task { @MainActor in
            do {
                let result = try await findUpdate()
                try Task.checkCancellation()
                state = result
            } catch {
                guard !Task.isCancelled else { return }
                state = .failed(error is Failure ? error.localizedDescription
                                : "Couldn't get the update. Check your internet connection and try again.")
            }
        }
    }

    // MARK: - Steps

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        func numbers(_ version: String) -> [Int]? {
            let parts = version.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
            guard !parts.isEmpty, parts.count <= 3, !parts.contains(nil) else { return nil }
            return parts.compactMap { $0 } + Array(repeating: 0, count: 3 - parts.count)
        }
        guard let a = numbers(candidate), let b = numbers(current) else { return false }
        return b.lexicographicallyPrecedes(a)
    }

    @MainActor
    private func findUpdate() async throws -> State {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: break
        case 403, 429: throw Failure("GitHub is limiting requests from your network. Try again in an hour.")
        case let code: throw Failure("GitHub couldn't be checked (error \(code ?? 0)). Try again later.")
        }
        let release = try JSONDecoder().decode(Release.self, from: data)
        let version = release.tag_name.hasPrefix("v") ? String(release.tag_name.dropFirst()) : release.tag_name
        guard Self.isNewer(version, than: Self.currentVersion) else { return .current }

        guard let asset = release.assets.first(where: { $0.name == "NexaDownloader-macOS.zip" }),
              asset.browser_download_url.absoluteString
                  .hasPrefix("https://github.com/\(Self.repository)/releases/download/"),
              let digest = asset.digest, digest.hasPrefix("sha256:") else {
            throw Failure("NexaDownloader \(version) has no download that can be checked. Try again later.")
        }
        state = .downloading(version: version, fraction: 0)
        let zip = try await download(asset.browser_download_url, version: version)
        defer { try? FileManager.default.removeItem(at: zip) }
        try Task.checkCancellation()
        package = try await Task.detached {
            try Self.unpack(zip, sha256: String(digest.dropFirst(7)), version: version)
        }.value
        return .ready(version: version)
    }

    @MainActor
    private func download(_ url: URL, version: String) async throws -> URL {
        let bytesTask = Box<URLSessionDownloadTask>()
        let observation = Box<NSKeyValueObservation>()
        defer { observation.value?.invalidate() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let download = session.downloadTask(with: url) { file, response, error in
                    do {
                        if let error { throw error }
                        guard let file, (response as? HTTPURLResponse)?.statusCode == 200 else {
                            throw Failure("The update couldn't be downloaded. Try again later.")
                        }
                        // The system deletes `file` when this handler returns.
                        let kept = FileManager.default.temporaryDirectory
                            .appendingPathComponent("NexaDownloader-\(UUID().uuidString).zip")
                        try FileManager.default.moveItem(at: file, to: kept)
                        continuation.resume(returning: kept)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
                observation.value = download.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
                    let fraction = progress.fractionCompleted
                    DispatchQueue.main.async {
                        guard let self, case .downloading = self.state else { return }
                        self.state = .downloading(version: version, fraction: fraction)
                    }
                }
                bytesTask.value = download
                download.resume()
            }
        } onCancel: {
            DispatchQueue.main.async { bytesTask.value?.cancel() }
        }
    }

    private final class Box<Value>: @unchecked Sendable { var value: Value? }

    /// Checks the zip and unpacks it. Returns the folder that holds the installer.
    private static func unpack(_ zip: URL, sha256: String, version: String) throws -> URL {
        let hash = SHA256.hash(data: try Data(contentsOf: zip, options: .mappedIfSafe))
        guard hash.map({ String(format: "%02x", $0) }).joined() == sha256.lowercased() else {
            throw Failure("The downloaded update is damaged, so it was deleted. Try again.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NexaDownloader-update", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, folder.path])
        let package = folder.appendingPathComponent("NexaDownloader-macOS", isDirectory: true)
        let app = package.appendingPathComponent("NexaDownloader.app")
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              info["CFBundleShortVersionString"] as? String == version,
              FileManager.default.fileExists(atPath: package.appendingPathComponent("install-release.sh").path) else {
            throw Failure("The downloaded update isn't complete. Try again later.")
        }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        return package
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure("The downloaded update couldn't be opened. Try again.") }
    }

    /// Starts the release's installer, which waits for this app to quit, replaces it and opens the new one.
    private func install() {
        guard let package else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [package.appendingPathComponent("install-release.sh").path, "--update"]
        process.standardInput = FileHandle.nullDevice
        let log = package.deletingLastPathComponent().appendingPathComponent("install.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let output = (try? FileHandle(forWritingTo: log)) ?? FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        do {
            try process.run()
            state = .installing
            NSApp.terminate(nil)
        } catch {
            state = .failed("The update couldn't be installed: \(error.localizedDescription)")
        }
    }
}

/// The Check for Updates button and the line that says how it is going.
struct UpdateControl: View {
    @ObservedObject private var updater = Updater.shared

    private var isError: Bool { if case .failed = updater.state { return true } else { return false } }

    var body: some View {
        VStack(spacing: 6) {
            Button(updater.buttonTitle) { updater.act() }
                .disabled(updater.state == .installing)
            Text(updater.message)
                .font(.caption)
                .foregroundStyle(isError ? Color.red : Color.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 16)
        }
    }
}
