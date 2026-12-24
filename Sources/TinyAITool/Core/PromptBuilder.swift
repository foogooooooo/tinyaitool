enum PromptBuilder {
    static func compose(command: QuickCommand, body: String) -> String {
        body.isEmpty ? command.prompt : command.prompt + "\n\n---\n" + body
    }
}
