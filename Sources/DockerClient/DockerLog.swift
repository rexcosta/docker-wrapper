import Foundation

extension Docker {
    /// A line that a container printed.
    public struct LogLine: Sendable, Hashable {
        /// Where the program in the container wrote it: standard output, or standard error.
        public enum Source: Sendable, Hashable { case output, errors }

        /// When docker got it.
        public let date: Date
        /// A container with a terminal of its own (`--tty`) has only `output`.
        public let source: Source
        /// The line as it is, without its end. It can have color codes.
        public let text: String

        public init(date: Date, source: Source, text: String) {
            self.date = date
            self.source = source
            self.text = text
        }
    }
}

extension Docker.LogLine {
    /// Reads what `docker logs --timestamps` prints. The two outputs come apart: their times put them back together.
    static func list(output: Data, errors: Data) -> [Docker.LogLine] {
        var output = stamped(output, from: .output)[...], errors = stamped(errors, from: .errors)[...]
        var lines: [Docker.LogLine] = []
        // Merged, and not sorted: when the clock of the engine is set back, each output still keeps its order.
        while let first = output.first, let second = errors.first {
            let isNext = second.stamp.lexicographicallyPrecedes(first.stamp)
            lines.append(isNext ? errors.removeFirst().line : output.removeFirst().line)
        }
        return lines + (output + errors).map(\.line)
    }

    /// The lines of an output, each with its time as docker writes it: in UTC and with nine decimals, so the bytes sort as
    /// the times do.
    ///
    /// It works with bytes: for Swift, the "\r\n" at the end of a terminal's line is one character, and docker can cut a
    /// long line in the middle of a character.
    private static func stamped(_ output: Data, from source: Source) -> [(stamp: ArraySlice<UInt8>, line: Docker.LogLine)] {
        [UInt8](output).split(separator: UInt8(ascii: "\n")).compactMap { line in
            let stamp = line.prefix { $0 != UInt8(ascii: " ") }
            guard let date = Date(docker: String(decoding: stamp, as: UTF8.self)) else { return nil }
            var text = line.dropFirst(stamp.count + 1)
            // Docker keeps a line of more than 16 KB in parts, and writes the time of the line before each one.
            if text.count > 16_384 { text = text.replacing(stamp + [UInt8(ascii: " ")], with: []) }
            if text.last == UInt8(ascii: "\r") { text.removeLast() }
            return (stamp, Docker.LogLine(date: date, source: source, text: String(decoding: text, as: UTF8.self)))
        }
    }
}
