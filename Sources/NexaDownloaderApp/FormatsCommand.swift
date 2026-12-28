// FormatsCommand.swift
// `NexaDownloader --formats <json>`: prints the formats of a page as JSON and
// exits, without showing the app. The native messaging host uses it to fill the
// menu under the Nexa button.

import Foundation

enum FormatsCommand {
    private struct Input: Decodable {
        let url: String
        let referrer: String?
        let title: String?
        let media: String?
    }

    struct Option: Encodable {
        let label: String
        let detail: String
        let format: String
        let suffix: String
        let hasVideo: Bool
        let size: Int64?
    }

    struct Subtitle: Encodable {
        let id: String
        let label: String
    }

    struct Output: Encodable {
        var ok = true
        var message = ""
        /// What to download: the page, or the stream it was playing.
        var url: String?
        var referrer: String?
        /// Set when the file should be named after the page.
        var fixedTitle: String?
        var title: String?
        var options: [Option] = []
        var subtitles: [Subtitle] = []
    }

    static func run(_ json: String) -> Never {
        guard let input = try? JSONDecoder().decode(Input.self, from: Data(json.utf8)),
              let url = DownloadManager.webURL(from: input.url) else {
            finish(Output(ok: false, message: "The video's address is not valid."))
        }
        guard Preferences.shared.useYtDlp else {
            finish(Output(ok: false, message: "Turn on yt-dlp in NexaDownloader's Settings to download this video."))
        }
        let referrer = input.referrer.flatMap { $0.isEmpty ? nil : $0 }
        let media = input.media.flatMap(DownloadManager.webURL)
        _ = YtDlp.loadInfo(for: url, referrer: referrer) { result in
            switch result {
            case .success(let info):
                finish(output(info, url: url, referrer: referrer, fixedTitle: nil))
            case .failure(let error):
                guard let media else { finish(Output(ok: false, message: error.localizedDescription)) }
                _ = YtDlp.loadInfo(for: media, referrer: url.absoluteString) { result in
                    switch result {
                    case .success(let info):
                        finish(output(info, url: media, referrer: url.absoluteString, fixedTitle: input.title))
                    case .failure(let error):
                        finish(Output(ok: false, message: error.localizedDescription))
                    }
                }
            }
        }
        dispatchMain()
    }

    static func output(_ info: MediaInfo, url: URL, referrer: String?, fixedTitle: String?) -> Output {
        func option(_ video: FormatOption?, _ audio: FormatOption?, label: String, detail: String) -> Option {
            let job = YtDlpJob(info: info, video: video, audio: audio, subtitle: nil)
            return Option(label: label, detail: detail, format: job.formatSelector,
                          suffix: job.filenameSuffix, hasVideo: job.hasVideo, size: job.expectedBytes)
        }
        var options = info.video.map { option($0, info.audio.first, label: $0.label, detail: $0.note) }
        if let audio = info.audio.first {
            options.append(option(nil, audio, label: "Audio only", detail: "\(audio.label) · \(audio.note)"))
        }
        return Output(url: url.absoluteString, referrer: referrer, fixedTitle: fixedTitle,
                      title: fixedTitle ?? info.title, options: options,
                      subtitles: info.subtitles.map { Subtitle(id: $0.id, label: $0.label) })
    }

    private static func finish(_ output: Output) -> Never {
        FileHandle.standardOutput.write((try? JSONEncoder().encode(output)) ?? Data())
        exit(0)
    }
}
