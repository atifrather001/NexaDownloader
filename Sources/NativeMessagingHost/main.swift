// NativeMessagingHost
// Bridge between the browser extension and NexaDownloader. Reads length-prefixed
// JSON messages from stdin and answers each one, in order, on stdout.

import Foundation
import BrowserRequests

func readExactly(_ handle: FileHandle, count: Int) -> Data? {
    var data = Data()
    while data.count < count {
        // read(upToCount:) never takes more than asked for; availableData would
        // swallow the message body together with the length prefix.
        guard let chunk = try? handle.read(upToCount: count - data.count), !chunk.isEmpty else { return nil }
        data.append(chunk)
    }
    return data
}

// The browser sends and expects a 32-bit length in native byte order
// (little-endian on both Intel and Apple Silicon).
func readMessage(from handle: FileHandle) -> Data? {
    guard let prefix = readExactly(handle, count: 4) else { return nil }
    let length = prefix.reversed().reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    guard length > 0, length <= 1_048_576 else { return nil }
    return readExactly(handle, count: Int(length))
}

func writeMessage(_ data: Data, to handle: FileHandle) {
    var length = UInt32(data.count).littleEndian
    handle.write(Data(bytes: &length, count: 4) + data)
}

func reply(_ message: Message) {
    if let json = try? JSONSerialization.data(withJSONObject: message) {
        writeMessage(json, to: FileHandle.standardOutput)
    }
}

// Answer messages until the browser closes the channel.
while let data = readMessage(from: FileHandle.standardInput) {
    if let message = try? JSONSerialization.jsonObject(with: data) as? Message {
        reply(answer(message))
    } else {
        reply(failure("Invalid message"))
    }
}
