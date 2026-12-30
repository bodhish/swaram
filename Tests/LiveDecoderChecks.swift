import AVFoundation
import Foundation
import TinyASR

/// Arguments are the models directory and optional 16 kHz mono speech fixtures.
@main
struct LiveDecoderChecks {
    static func main() throws {
        try checkCaptions()
        let resources = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "App/Resources")
        let decoder = try LiveDecoder(resources: resources)
        let silence = [Float](repeating: 0, count: 16_000)
        // Cross a session renewal without creating phantom words.
        for _ in 0..<46 {
            let text = try decoder.push(silence)
            precondition(text == LiveText())
        }
        let result = try decoder.finish()
        precondition(result == LiveText())

        for path in CommandLine.arguments.dropFirst(2) {
            try checkFile(URL(fileURLWithPath: path), resources: resources)
        }
        print("Live decoder checks passed")
    }

    private static func checkFile(_ url: URL, resources: URL) throws {
        let decoder = try LiveDecoder(resources: resources)
        let file = try AVAudioFile(forReading: url)
        precondition(file.processingFormat.sampleRate == 16_000 && file.processingFormat.channelCount == 1)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 2_560)!
        var last = LiveText()
        var updates = 0
        var first: Double?
        var heardMalayalam = false
        let began = Date.now
        while file.framePosition < file.length {
            try file.read(into: buffer)
            guard buffer.frameLength > 0 else { break }
            let pcm = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
            let text = try decoder.push(pcm)
            checkBounds(text)
            if text.partial.unicodeScalars.contains(where: { (0x0D00...0x0D7F).contains($0.value) }) {
                heardMalayalam = true
            }
            if !text.partial.isEmpty && text.partial != last.partial {
                if first == nil { first = Double(file.framePosition) / 16_000 }
                updates += 1
            }
            last = text
        }
        let final = try decoder.finish()
        checkBounds(final)
        precondition(first != nil && updates > 1 && heardMalayalam, "Expected evolving Malayalam words before finish")
        precondition(final.partial.isEmpty && !final.confirmed.isEmpty)
        let duration = Double(file.framePosition) / 16_000
        let seconds = Date.now.timeIntervalSince(began)
        print("\(url.lastPathComponent) produced \(updates) draft changes in \(duration)s of audio. First draft at \(first!)s. Processing took \(seconds)s.")
    }

    private static func checkBounds(_ text: LiveText) {
        let combined = [text.confirmed, text.partial].filter { !$0.isEmpty }.joined(separator: " ")
        precondition(combined.count <= 300)
        precondition(combined.split(separator: " ").count <= 32)
    }

    private static func checkCaptions() throws {
        var captions = LiveCaptions()
        func events(_ json: String) throws -> [RecognitionEvent] {
            try JSONDecoder().decode([RecognitionEvent].self, from: Data(json.utf8))
        }
        let draft = try events("""
        [{"type":"partial","open":[{"text":"ഒരു","start":0,"end":1}],
          "tail":[{"text":"കഥ","start":1,"end":2}]}]
        """)
        captions.consume(draft)
        captions.consume(draft)
        precondition(captions.text == LiveText(partial: "ഒരു കഥ"))
        let commit = try events("""
        [{"type":"commit","words":[{"text":"ഒരു","start":0,"end":1},{"text":"കഥ.","start":1,"end":2}]},
         {"type":"partial","open":[],"tail":[{"text":"Thank","start":2,"end":3}]}]
        """)
        captions.consume(commit)
        precondition(captions.text == LiveText(confirmed: "ഒരു കഥ.", partial: "Thank"))
        for _ in 0..<100 { captions.consume(commit) }
        checkBounds(captions.text)
        let replacement = try events("""
        [{"type":"replace","words":[{"text":"നന്ദി.","start":2,"end":3}]}]
        """)
        captions.consume(replacement, finished: true)
        precondition(captions.text == LiveText(confirmed: "നന്ദി."))
        let longDraft = String(repeating: "കഥ", count: 180)
        captions.consume(try events("""
        [{"type":"partial","open":[{"text":"\(longDraft)","start":3,"end":4}],"tail":[]}]
        """))
        checkBounds(captions.text)
        precondition(captions.text.confirmed.isEmpty && captions.text.partial.count == 300)
    }
}
