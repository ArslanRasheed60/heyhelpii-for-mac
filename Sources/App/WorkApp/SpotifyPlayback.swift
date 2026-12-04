import HelpiiModel
import Foundation

/// Track URI rule 22 characters.
enum SpotifyPlayback {
    static let tool = ToolDefinition(
        name: "play_on_spotify",
        description: "Plays a track in the Spotify app when you know its spotify:track URI. With only a name, opens Spotify's search for it, and the person presses play.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "query": .object(["type": .string("string"), "description": .string("Song and artist.")]),
                "spotify_uri": .object(["type": .string("string"), "description": .string("A spotify:track: URI, only if you are sure of it.")]),
            ]),
            "required": .array([.string("query")]),
        ]))

    static func isTrackURI(_ uri: String) -> Bool {
        uri.range(of: "^spotify:track:[A-Za-z0-9]{22}$", options: .regularExpression) != nil
    }

    /// Nil when there is nothing safe to run. Only validated or percent-encoded text reaches the script.
    static func script(query: String, spotifyURI: String?) -> [String]? {
        if let spotifyURI {
            guard isTrackURI(spotifyURI) else { return nil }
            return ["tell application \"Spotify\"", "play track \"\(spotifyURI)\"", "delay 0.4", "return name of current track", "end tell"]
        }
        let allowed = CharacterSet.alphanumerics
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return ["tell application \"Spotify\"", "activate", "open location \"spotify:search:\(encoded)\"", "end tell"]
    }

    static func summary(query: String, played: Bool, output: String) -> String {
        guard played else { return "Opened Spotify's search for \(query). It needs them to press play." }
        let name = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Started Spotify playback." : "Now playing \(name) on Spotify."
    }

    /// `/usr/bin/osascript`, one `-e` per line.
    @Sendable static func runLive(_ lines: [String]) async -> String? {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = lines.flatMap { ["-e", $0] }
            let output = Pipe()
            process.standardOutput = output
            process.standardError = Pipe()
            process.terminationHandler = { finished in
                let data = output.fileHandleForReading.readDataToEndOfFile()
                continuation.resume(returning: finished.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil)
            }
            do { try process.run() } catch { continuation.resume(returning: nil) }
        }
    }
}
