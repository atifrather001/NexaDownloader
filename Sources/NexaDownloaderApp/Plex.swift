// Plex.swift
// Optional work on a finished video, with ffmpeg: making it playable by Plex
// without conversion on the server ("direct play"), and raising its volume.
//
// The download itself has succeeded by then, so nothing here can make it fail:
// the new file replaces the downloaded one only after it has been checked, and
// if anything goes wrong the downloaded file stays as it is, with a note.

import Foundation

// MARK: - Options
struct VideoOptions: Equatable {
    var plex: Bool
    /// In dB; 0 leaves the volume alone.
    var gain: Double

    static let tag = " [Plex]"
    static let gainRange = 0.5...12.0

    /// What the user chose in Settings, or nil if finished videos are left alone.
    static var current: VideoOptions? {
        let preferences = Preferences.shared
        let options = VideoOptions(plex: preferences.plexDirectPlay, gain: preferences.boostVolume ? preferences.volumeGain : 0)
        return options.plex || options.gain > 0 ? options : nil
    }

    static func isVideo(_ file: URL) -> Bool {
        ["mp4", "m4v", "mov", "mkv", "webm", "avi", "wmv", "flv", "ts", "m2ts", "mpg", "mpeg", "3gp", "ogv"]
            .contains(file.pathExtension.lowercased())
    }

    static func gainText(_ gain: Double) -> String { "+" + String(format: "%g", gain) + " dB" }
}

// MARK: - What is in a file
struct VideoFacts {
    struct Stream {
        let index: Int
        let codec: String
        var channels = 0
    }
    var video: Stream?
    var audio: [Stream] = []
    var subtitles: [Stream] = []
    var pixelFormat = ""
    var transfer = ""
    var isDolbyVision = false
    var width = 0, height = 0
    var duration: Double?

    static let arguments = ["-v", "error", "-print_format", "json", "-show_streams", "-show_format"]

    init?(ffprobe data: Data) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let streams = root["streams"] as? [[String: Any]] else { return nil }
        for stream in streams {
            guard let index = stream["index"] as? Int else { continue }
            let entry = Stream(index: index, codec: (stream["codec_name"] as? String ?? "unknown").lowercased(),
                               channels: stream["channels"] as? Int ?? 0)
            switch stream["codec_type"] as? String {
            case "video":
                // A cover picture is a video stream too.
                guard video == nil, (stream["disposition"] as? [String: Any])?["attached_pic"] as? Int != 1 else { continue }
                video = entry
                pixelFormat = (stream["pix_fmt"] as? String ?? "").lowercased()
                transfer = (stream["color_transfer"] as? String ?? "").lowercased()
                width = stream["width"] as? Int ?? 0
                height = stream["height"] as? Int ?? 0
                let sideData = (stream["side_data_list"] as? [[String: Any]] ?? []).compactMap { $0["side_data_type"] as? String }
                let codecTag = (stream["codec_tag_string"] as? String ?? "").lowercased()
                isDolbyVision = sideData.contains { $0.localizedCaseInsensitiveContains("dovi") || $0.localizedCaseInsensitiveContains("dolby vision") }
                    || ["dvh1", "dvhe", "dvav", "dva1", "dav1"].contains(codecTag)
            case "audio": audio.append(entry)
            case "subtitle": subtitles.append(entry)
            default: break
            }
        }
        duration = ((root["format"] as? [String: Any])?["duration"] as? String).flatMap(Double.init)
    }

    private var isHighBitDepth: Bool { ["10le", "10be", "12le", "12be", "p010", "p012"].contains { pixelFormat.contains($0) } }

    /// Converting HDR to H.264 would lose it. 10-bit video that doesn't say what it is may be HDR as well.
    var isHDR: Bool {
        isDolbyVision || ["smpte2084", "arib-std-b67"].contains(transfer)
            || (isHighBitDepth && ["", "unknown", "unspecified", "reserved"].contains(transfer))
    }

    var hasPlexVideo: Bool { video?.codec == "h264" && ["yuv420p", "yuvj420p"].contains(pixelFormat) }
    var hasPlexAudio: Bool { audio.allSatisfy { $0.codec == "aac" } }
}

/// True if the index of an mp4 file comes before its contents, so that it can start playing at once.
func isFastStart(_ file: URL) -> Bool {
    guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
    defer { try? handle.close() }
    var position: UInt64 = 0
    for _ in 0..<100 {
        guard (try? handle.seek(toOffset: position)) != nil,
              let header = try? handle.read(upToCount: 16), header.count >= 8 else { return false }
        let bytes = [UInt8](header)
        func number(_ range: Range<Int>) -> UInt64 { bytes[range].reduce(0) { $0 << 8 | UInt64($1) } }
        switch String(decoding: bytes[4..<8], as: UTF8.self) {
        case "moov": return true
        case "mdat": return false
        default: break
        }
        var size = number(0..<4)
        if size == 1, bytes.count == 16 { size = number(8..<16) }
        guard size >= 8, size < 1 << 60 else { return false }
        position += size
    }
    return false
}

// MARK: - What to do
struct VideoPlan {
    enum Work { case nothing, rename, convert(arguments: [String]) }
    let work: Work
    /// Shown while it is running.
    var label = ""
    /// Shown with the finished download.
    let note: String?
    /// The result plays in Plex as it is, so its name gets the tag.
    var isPlex = false
    var fileExtension: String
    var reencodesVideo = false

    private static let mp4 = ["mp4", "m4v", "mov"]
    private static let textSubtitles = ["subrip", "srt", "ass", "ssa", "mov_text", "webvtt", "text"]

    /// `software`: use the slower encoder that takes any size of video.
    init(file: URL, facts: VideoFacts, isFastStart: Bool, options: VideoOptions, software: Bool = false) {
        let ext = file.pathExtension.lowercased()
        fileExtension = ext
        let gain = facts.audio.isEmpty ? 0 : options.gain
        let gainNote = gain > 0 ? VideoOptions.gainText(gain) : nil
        func note(_ parts: String?...) -> String? {
            let text = parts.compactMap { $0 }.joined(separator: " · ")
            return text.isEmpty ? nil : text
        }
        guard let video = facts.video else {
            work = .nothing
            self.note = nil
            return
        }

        let convertsForPlex = options.plex && (facts.hasPlexVideo || !facts.isHDR)
        guard convertsForPlex else {
            // Same kind of file, same picture; only the sound changes.
            let kept = options.plex ? "\(facts.isDolbyVision ? "Dolby Vision" : "HDR") picture kept, not converted for Plex" : nil
            guard gain > 0 else {
                work = .nothing
                self.note = note(kept)
                return
            }
            guard Self.mp4.contains(ext) || ["mkv", "webm", "ts"].contains(ext) else {
                work = .nothing
                self.note = note(kept, "Volume not changed: .\(ext) files aren't supported")
                return
            }
            var args = ["-map", "0:v?", "-map", "0:a", "-map", "0:s?"]
            if ext == "mkv" { args += ["-map", "0:t?"] }
            args += ["-c", "copy"] + Self.audioArguments(facts, gain: gain, encoder: ext == "webm" ? "libopus" : "aac")
            if facts.isDolbyVision { args += ["-strict", "unofficial"] }   // or its Dolby Vision label is left out
            if Self.mp4.contains(ext) { args += ["-movflags", "+faststart"] }
            work = .convert(arguments: args)
            label = "Raising volume"
            self.note = note(gainNote, kept)
            return
        }

        isPlex = true
        self.note = note("Plex direct play", gainNote)
        if Self.mp4.contains(ext), facts.hasPlexVideo, facts.hasPlexAudio, isFastStart, gain == 0 {
            work = .rename
            return
        }
        fileExtension = "mp4"
        var args = ["-map", "0:\(video.index)", "-map", "0:a?"]
        for subtitle in facts.subtitles where Self.textSubtitles.contains(subtitle.codec) { args += ["-map", "0:\(subtitle.index)"] }
        args += ["-c:s", "mov_text"]
        if facts.hasPlexVideo {
            args += ["-c:v", "copy"]
            label = facts.hasPlexAudio && gain > 0 ? "Raising volume" : "Preparing for Plex"
        } else {
            reencodesVideo = true
            #if arch(arm64)
            args += software ? Self.softwareEncoder : ["-c:v", "h264_videotoolbox", "-q:v", "65", "-profile:v", "high"]
            #else
            args += Self.softwareEncoder
            #endif
            args += ["-pix_fmt", "yuv420p"]
            // H.264 needs an even width and height.
            if facts.width % 2 != 0 || facts.height % 2 != 0 { args += ["-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2"] }
            label = "Converting for Plex"
        }
        args += Self.audioArguments(facts, gain: gain, encoder: "aac")
        args += ["-movflags", "+faststart"]
        work = .convert(arguments: args)
    }

    private static let softwareEncoder = ["-c:v", "libx264", "-crf", "21", "-preset", "medium", "-profile:v", "high"]

    /// Sound that is fine as it is gets copied, unless its volume changes.
    private static func audioArguments(_ facts: VideoFacts, gain: Double, encoder: String) -> [String] {
        var args: [String] = []
        for (number, stream) in facts.audio.enumerated() {
            if gain == 0, stream.codec == "aac" {
                args += ["-c:a:\(number)", "copy"]
            } else {
                args += ["-c:a:\(number)", encoder, "-b:a:\(number)", stream.channels > 2 ? "384k" : "160k"]
            }
        }
        // The limiter keeps loud passages from distorting. Without level=disabled it would raise the volume further.
        if gain > 0 { args += ["-af", "volume=\(gain)dB,alimiter=limit=0.95:level=disabled"] }
        return args
    }
}

// MARK: - Doing it
/// Takes the place of the download's transfer, so pausing, quitting and cancelling work the same way.
/// Used on the main thread; the tools run in the background. Videos take turns, as converting uses the whole Mac.
final class VideoTransfer: Transfer {
    private static var line: [VideoTransfer] = []

    private let file: URL
    private let options: VideoOptions
    private let handler: (TransferEvent) -> Void
    private var process: ToolProcess?
    private var output: URL?
    private var stopped = false
    private var lastReport = Date.distantPast

    init(file: URL, options: VideoOptions, handler: @escaping (TransferEvent) -> Void) {
        self.file = file
        self.options = options
        self.handler = handler
    }

    func start() {
        guard FileManager.default.fileExists(atPath: file.path) else {
            // Later, as the manager is still setting this transfer up.
            DispatchQueue.main.async { [self] in handler(.failed("The downloaded file is no longer there.")) }
            return
        }
        Self.line.append(self)
        if Self.line.first === self {
            DispatchQueue.main.async { [self] in if !stopped { inspect() } }
        } else {
            DispatchQueue.main.async { [self] in if !stopped, Self.line.first !== self { handler(.processing("Waiting to convert", nil)) } }
        }
    }

    func stop() -> [Segment] {
        stopped = true
        process?.kill()
        removeOutput()
        leaveLine()
        return []
    }

    private func leaveLine() {
        let wasFirst = Self.line.first === self
        Self.line.removeAll { $0 === self }
        if wasFirst, let next = Self.line.first { DispatchQueue.main.async { if !next.stopped { next.inspect() } } }
    }

    private func removeOutput() {
        if let output { try? FileManager.default.removeItem(at: output) }
        output = nil
    }

    private func finish(_ url: URL, note: String?) {
        removeOutput()
        stopped = true
        leaveLine()
        handler(.processed(url, note: note))
    }

    private func keepOriginal(because reason: String) {
        NSLog("NexaDownloader: kept a video as downloaded: \(reason)")
        finish(file, note: "Kept as downloaded: \(reason)")
    }

    private func probe(_ url: URL, completion: @escaping (VideoFacts?, _ isFastStart: Bool) -> Void) {
        guard let ffprobe = Tools.find("ffprobe") else { return completion(nil, false) }
        let process = ToolProcess()
        self.process = process
        process.run(ffprobe, VideoFacts.arguments + [url.path]) { status, output, _ in
            let facts = status == 0 ? VideoFacts(ffprobe: output) : nil
            let fast = isFastStart(url)
            DispatchQueue.main.async { [self] in if !stopped { completion(facts, fast) } }
        }
    }

    private func inspect() {
        guard process == nil else { return }   // already on it
        guard Tools.find("ffmpeg") != nil, Tools.find("ffprobe") != nil else {
            return keepOriginal(because: "ffmpeg is not installed. In Terminal, run: brew install ffmpeg")
        }
        handler(.processing("Checking video", nil))
        probe(file) { [self] facts, fast in
            guard let facts else { return keepOriginal(because: "the video could not be read") }
            carryOut(VideoPlan(file: file, facts: facts, isFastStart: fast, options: options), facts: facts, isFastStart: fast)
        }
    }

    private func carryOut(_ plan: VideoPlan, facts: VideoFacts, isFastStart fast: Bool, isRetry: Bool = false) {
        switch plan.work {
        case .nothing: finish(file, note: plan.note)
        case .rename: replaceOriginal(with: nil, plan: plan)
        case .convert(let arguments):
            // Hidden, beside the original, so that the last step is only a change of name.
            let folder = file.deletingLastPathComponent(), prefix = ".\(file.lastPathComponent).nexa-"
            // After a crash there can be a leftover, which ffmpeg may even still be writing to.
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(prefix) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            }
            let output = folder.appendingPathComponent("\(prefix)\(UUID().uuidString.prefix(8)).\(plan.fileExtension)")
            self.output = output
            let process = ToolProcess()
            self.process = process
            handler(.processing(plan.label, 0))
            process.run(Tools.find("ffmpeg") ?? "", ["-nostdin", "-v", "error", "-nostats", "-progress", "pipe:1", "-y", "-i", file.path]
                        + arguments + [output.path], onLine: { [weak self] line in
                guard let duration = facts.duration, duration > 0, line.hasPrefix("out_time_us="),
                      let time = Double(line.dropFirst("out_time_us=".count)) else { return }
                DispatchQueue.main.async { self?.report(plan.label, time / 1_000_000 / duration) }
            }) { status, _, errors in
                DispatchQueue.main.async { [self] in
                    guard !stopped else { return }
                    guard status == 0 else {
                        removeOutput()
                        let software = VideoPlan(file: file, facts: facts, isFastStart: fast, options: options, software: true)
                        // The Mac's own encoder refuses some videos, for example larger than 4K.
                        if plan.reencodesVideo, !isRetry { return carryOut(software, facts: facts, isFastStart: fast, isRetry: true) }
                        let reason = errors.components(separatedBy: .newlines).last { !$0.isEmpty } ?? "ffmpeg stopped"
                        return keepOriginal(because: "ffmpeg failed (\(reason))")
                    }
                    check(output, plan: plan, before: facts)
                }
            }
        }
    }

    private func report(_ label: String, _ fraction: Double) {
        guard !stopped, Date().timeIntervalSince(lastReport) >= 0.5 else { return }
        lastReport = Date()
        handler(.processing(label, min(max(fraction, 0), 1)))
    }

    private func check(_ output: URL, plan: VideoPlan, before: VideoFacts) {
        probe(output) { [self] after, fast in
            guard let after, after.video != nil, after.audio.count == before.audio.count else {
                return keepOriginal(because: "the new file was incomplete")
            }
            if let was = before.duration, abs((after.duration ?? 0) - was) > max(2, was * 0.01) {
                return keepOriginal(because: "the new file had a different length")
            }
            if plan.isPlex, !(after.hasPlexVideo && after.hasPlexAudio && fast) {
                return keepOriginal(because: "the new file would not direct play")
            }
            if !plan.isPlex, after.transfer != before.transfer || after.isDolbyVision != before.isDolbyVision {
                return keepOriginal(because: "the new file would have lost its HDR information")
            }
            replaceOriginal(with: output, plan: plan)
        }
    }

    /// Puts the new file in place of the downloaded one. Without a new file, only the name changes.
    private func replaceOriginal(with new: URL?, plan: VideoPlan) {
        let files = FileManager.default
        guard plan.isPlex else {
            guard let new, rename(new.path, file.path) == 0 else { return keepOriginal(because: "the file could not be replaced") }
            output = nil
            return finish(file, note: plan.note)
        }
        let folder = file.deletingLastPathComponent()
        let oldName = file.deletingPathExtension().lastPathComponent
        let name = oldName.hasSuffix(VideoOptions.tag) ? oldName : oldName + VideoOptions.tag
        let target = "\(name).\(plan.fileExtension)"
        let destination = target == file.lastPathComponent ? file : uniqueDestination(folder: folder, filename: target)
        do {
            if let new {
                if destination == file {
                    guard rename(new.path, file.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
                } else {
                    try files.moveItem(at: new, to: destination)
                    try? files.removeItem(at: file)
                }
                output = nil
            } else if destination != file {
                try files.moveItem(at: file, to: destination)
            }
        } catch {
            return keepOriginal(because: error.localizedDescription)
        }
        // Plex finds subtitle files by the name of the video.
        let newName = destination.deletingPathExtension().lastPathComponent
        for subtitle in (try? files.contentsOfDirectory(atPath: folder.path)) ?? []
        where newName != oldName && subtitle.hasPrefix(oldName + ".") && subtitle.lowercased().hasSuffix(".srt") {
            try? files.moveItem(at: folder.appendingPathComponent(subtitle),
                                to: folder.appendingPathComponent(newName + subtitle.dropFirst(oldName.count)))
        }
        finish(destination, note: plan.note)
    }
}
