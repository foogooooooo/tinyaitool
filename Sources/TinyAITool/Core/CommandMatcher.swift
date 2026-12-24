import Foundation
import Synchronization

/// 用户在 `/` 后面打字时，筛出并排好匹配的指令。
///
/// 排序：前缀 > 中间包含 > 拼音首字母 > 全拼；同一档保持原来的顺序。
enum CommandMatcher {
    static func match(_ query: String, in commands: [QuickCommand]) -> [QuickCommand] {
        let q = fold(query).filter { !$0.isWhitespace }
        guard !q.isEmpty else { return commands }
        let ranked = commands.enumerated().compactMap { index, command in
            rank(q, Key.cached(command.label)).map { (rank: $0, index: index, command: command) }
        }
        return ranked.sorted { ($0.rank, $0.index) < ($1.rank, $1.index) }.map(\.command)
    }

    private static func rank(_ q: String, _ key: Key) -> Int? {
        if key.label.hasPrefix(q) { return 0 }
        if key.label.contains(q) { return 1 }
        // 首字母和全拼可以从任意一个字开始，但不能从一个字的拼音中间开始
        if key.initials.hasPrefix(q) { return 2 }
        if key.initials.contains(q) { return 3 }
        for (i, start) in key.fullPinyinStarts.enumerated() where start.hasPrefix(q) { return i == 0 ? 4 : 5 }
        return nil
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
    }

    private struct Key {
        /// 去掉空白的小写名字
        var label: String
        var initials: String
        /// 从每个字开始往后的全拼：`fanyiyixia`、`yiyixia`、`yixia`、`xia`
        var fullPinyinStarts: [String]

        init(_ raw: String) {
            let folded = CommandMatcher.fold(raw)
            label = folded.filter { !$0.isWhitespace }
            let syllables = Self.syllables(folded)
            initials = String(syllables.compactMap(\.first))
            fullPinyinStarts = syllables.indices.map { syllables[$0...].joined() }
            // 「绿」打 lv 或 lu 都算
            if fullPinyinStarts.contains(where: { $0.contains("v") }) {
                fullPinyinStarts += fullPinyinStarts.map { $0.replacingOccurrences(of: "v", with: "u") }
            }
        }

        /// 汉字一字一个音节；连续的字母数字算一个词
        private static func syllables(_ text: String) -> [String] {
            var out: [String] = []
            var word = ""
            for character in text {
                if character.isASCII, character.isLetter || character.isNumber {
                    word.append(character)
                    continue
                }
                if !word.isEmpty { out.append(word) }
                word = ""
                if let pinyin = pinyin(character) { out.append(pinyin) }
            }
            return word.isEmpty ? out : out + [word]
        }

        private static func pinyin(_ character: Character) -> String? {
            let buffer = NSMutableString(string: String(character))
            guard CFStringTransform(buffer, nil, kCFStringTransformMandarinLatin, false) else { return nil }
            let latin = (buffer as String).precomposedStringWithCanonicalMapping
                .replacing(#/[üǖǘǚǜ]/#, with: "v")
                .folding(options: .diacriticInsensitive, locale: nil)
            return latin.first?.isASCII == true && latin.first?.isLetter == true ? latin : nil
        }

        private static let cache = Mutex<[String: Key]>([:])

        static func cached(_ label: String) -> Key {
            cache.withLock { cache in
                if let key = cache[label] { return key }
                if cache.count > 500 { cache.removeAll() }
                let key = Key(label)
                cache[label] = key
                return key
            }
        }
    }
}
