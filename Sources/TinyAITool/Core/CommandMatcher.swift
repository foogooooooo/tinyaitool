enum CommandMatcher {
    static func match(_ query: String, in commands: [QuickCommand]) -> [QuickCommand] {
        query.isEmpty ? commands : commands.filter { $0.label.localizedCaseInsensitiveContains(query) }
    }
}
