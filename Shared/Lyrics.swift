import Foundation

/// LRC 歌词解析与当前行定位。
enum LyricsParser {

    /// 解析 LRC 文本。一行可带多个时间标签；无时间标签的行会被忽略。
    static func parse(_ lrc: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        let pattern = #"\[(\d+):(\d+(?:\.\d+)?)\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        for rawLine in lrc.components(separatedBy: .newlines) {
            let nsLine = rawLine as NSString
            let matches = regex.matches(in: rawLine, range: NSRange(location: 0, length: nsLine.length))
            guard !matches.isEmpty else { continue }
            // 去掉所有时间标签，剩下的就是歌词文本。
            let text = regex.stringByReplacingMatches(
                in: rawLine,
                range: NSRange(location: 0, length: nsLine.length),
                withTemplate: ""
            ).trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            for match in matches {
                let minute = Double(nsLine.substring(with: match.range(at: 1))) ?? 0
                let second = Double(nsLine.substring(with: match.range(at: 2))) ?? 0
                lines.append(LyricLine(time: minute * 60 + second, text: text))
            }
        }
        return lines.sorted { $0.time < $1.time }
    }

    /// 给定播放进度，返回当前应显示的行（取时间 <= 进度的最后一行）。
    static func currentLine(_ lines: [LyricLine], at time: TimeInterval) -> LyricLine? {
        var current: LyricLine?
        for line in lines {
            if line.time <= time + 0.15 { current = line } else { break }
        }
        return current
    }
}
