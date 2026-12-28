// FormatOption.swift
// A single downloadable format reported by yt-dlp (-F): video, audio, or subtitle.

import Foundation

struct FormatOption: Identifiable, Hashable, Codable {
    let id: String              // format_id or "sub:<lang>"
    let kind: Kind              // video / audio / subtitle
    let label: String           // e.g. "1080p", "128 kbps (m4a)", "English subtitles"
    let resolution: String?     // e.g. "1920x1080", "1080p"
    let height: Int?            // for sorting video high→low
    let ext: String
    let filesize: Int64?
    let note: String?           // yt-dlp format note
    var isSelected = false

    enum Kind: String, Codable, CaseIterable, Hashable {
        case video, audio, subtitle
    }

    static func == (lhs: FormatOption, rhs: FormatOption) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// MARK: - Format listing via yt-dlp -F
extension DownloadManager {
    /// Ask yt-dlp to list available formats for a URL. Returns video/audio/subtitle options.
    func listFormats(for url: URL, ytDlpPath: String, completion: @escaping (Result<[FormatOption], Error>) -> Void) {
        guard FileManager.default.isExecutableFile(atPath: ytDlpPath) else {
            completion(.failure(NSError(domain: "NexaDownloader", code: 10,
                                        userInfo: [NSLocalizedDescriptionKey: "yt-dlp not found at \(ytDlpPath). Install it with: brew install yt-dlp"])))
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ytDlpPath)
        process.arguments = ["-F", "--no-warnings", url.absoluteString]
        var out = Data(), err = Data()
        let outPipe = Pipe(), errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        outPipe.fileHandleForReading.readabilityHandler = { h in out.append(h.availableData) }
        errPipe.fileHandleForReading.readabilityHandler = { h in err.append(h.availableData) }
        process.terminationHandler = { _ in
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            let text = String(data: out, encoding: .utf8) ?? ""
            let es = String(data: err, encoding: .utf8) ?? ""
            guard process.terminationStatus == 0 else {
                completion(.failure(NSError(domain: "NexaDownloader", code: 11,
                                            userInfo: [NSLocalizedDescriptionKey: "yt-dlp -F failed: \(es)"])))
                return
            }
            completion(.success(self.parseFormatList(text)))
        }
        do {
            try process.run()
        } catch {
            completion(.failure(error))
        }
    }

    private static func firstMatchGroups(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let match = regex.firstMatch(in: text, range: range) else { return nil }
        var groups: [String] = []
        for i in 0..<match.numberOfRanges {
            let r = match.range(at: i)
            groups.append(r.location == NSNotFound ? "" : ns.substring(with: r))
        }
        return groups
    }

    private func parseFormatList(_ text: String) -> [FormatOption] {
        var options: [FormatOption] = []
        let lines = text.components(separatedBy: .newlines)
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            // Skip headers and separators from the yt-dlp -F table.
            guard !trimmed.isEmpty,
                  !trimmed.hasPrefix("ID"),
                  !trimmed.hasPrefix("--"),
                  !trimmed.hasPrefix("format"),
                  !trimmed.hasPrefix("Subtitles"),
                  !trimmed.hasPrefix("Video"),
                  !trimmed.hasPrefix("Audio") else { continue }

            let parts = trimmed.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            guard parts.count >= 3 else { continue }

            let formatId = parts[0]
            let ext = parts.count > 1 ? parts[1] : ""
            let rest = parts.dropFirst(2).joined(separator: " ")

            // Subtitle rows (vtt/srt/ttml/json3) are exposed as SRT downloads.
            if ["vtt", "srt", "ttml", "json3"].contains(ext.lowercased()) ||
                formatId.lowercased().hasPrefix("sub") {
                let lang = parts.count > 2 ? parts[2] : "unknown"
                options.append(FormatOption(
                    id: "sub:\(lang)", kind: .subtitle,
                    label: "\(lang.capitalized) subtitles", resolution: nil, height: nil,
                    ext: "srt", filesize: nil, note: rest))
                continue
            }

            var height: Int? = nil
            var resolution: String? = nil
            var kind: FormatOption.Kind = .audio

            if let groups = DownloadManager.firstMatchGroups(#"(\d{3,5})x(\d{3,5})"#, in: trimmed),
               groups.count >= 3, let h = Int(groups[2]) {
                resolution = "\(groups[1])x\(groups[2])"
                height = h
                kind = .video
            } else if let groups = DownloadManager.firstMatchGroups(#"(\d{3,5})p"#, in: trimmed),
                      groups.count >= 2, let h = Int(groups[1]) {
                resolution = "\(h)p"
                height = h
                kind = .video
            }

            let label: String
            if kind == .video, let h = height {
                label = "\(h)p"
            } else if kind == .video {
                label = resolution ?? "Video"
            } else if let groups = DownloadManager.firstMatchGroups(#"(\d{2,4})k"#, in: trimmed),
                      groups.count >= 2 {
                label = "\(groups[1]) kbps audio (\(ext))"
            } else {
                label = "Audio (\(ext))"
            }

            options.append(FormatOption(id: formatId, kind: kind, label: label,
                                        resolution: resolution, height: height, ext: ext,
                                        filesize: nil, note: rest))
        }

        // Sort: video high→low, then audio, then subtitles.
        options.sort {
            if $0.kind != $1.kind {
                let order: [FormatOption.Kind] = [.video, .audio, .subtitle]
                let a = order.firstIndex(of: $0.kind) ?? 0
                let b = order.firstIndex(of: $1.kind) ?? 0
                return a < b
            }
            if $0.kind == .video {
                return ($0.height ?? 0) > ($1.height ?? 0)
            }
            return $0.label < $1.label
        }
        return options
    }

    /// Download a specific format (or best video+audio) via yt-dlp, with optional subtitles.
    func downloadWithYtDlp(
        url: URL,
        formatId: String?,
        subtitles: Bool,
        subtitleLangs: [String],
        outputFolder: URL,
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        guard FileManager.default.isExecutableFile(atPath: ytDlpPath) else {
            completion(.failure(NSError(domain: "NexaDownloader", code: 12,
                                        userInfo: [NSLocalizedDescriptionKey: "yt-dlp not found at \(ytDlpPath). Install it with: brew install yt-dlp"])))
            return
        }
        var args: [String] = []
        if let formatId, !formatId.isEmpty, formatId != "best" {
            args.append(contentsOf: ["-f", formatId])
        } else {
            args.append(contentsOf: ["-f", "bestvideo+bestaudio/best"])
        }
        if subtitles {
            args.append("--write-subs")
            args.append(contentsOf: ["--sub-format", "srt/best"])
            if !subtitleLangs.isEmpty {
                args.append(contentsOf: ["--sub-lang", subtitleLangs.joined(separator: ",")])
            } else {
                args.append(contentsOf: ["--sub-lang", "en"])
            }
        }
        args.append(contentsOf: ["-o", outputFolder.appendingPathComponent("%(title)s.%(ext)s").path,
                                 "--no-warnings", url.absoluteString])

        let process = Process()
        process.executableURL = URL(fileURLWithPath: ytDlpPath)
        process.arguments = args
        var err = Data()
        let errPipe = Pipe()
        process.standardError = errPipe
        errPipe.fileHandleForReading.readabilityHandler = { h in err.append(h.availableData) }
        process.terminationHandler = { p in
            errPipe.fileHandleForReading.readabilityHandler = nil
            if p.terminationStatus == 0 {
                completion(.success(outputFolder))
            } else {
                let es = String(data: err, encoding: .utf8) ?? ""
                completion(.failure(NSError(domain: "NexaDownloader", code: 13,
                                            userInfo: [NSLocalizedDescriptionKey: "yt-dlp download failed: \(es)"])))
            }
        }
        do {
            try process.run()
        } catch {
            completion(.failure(error))
        }
    }
}
