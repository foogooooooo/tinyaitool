import Foundation

struct StringRule {
    let open: [UInt16]
    let close: [UInt16]
    var multiline = false
    var escapes = true
    /// 字符串里嵌代码的开头：`\(`、`${`、`{`
    var interpolation: [UInt16]?
    /// 单引号字符字面量（Rust 里还可能是生命周期）
    var isChar = false

    init(_ open: String, _ close: String? = nil, multiline: Bool = false, escapes: Bool = true, interpolation: String? = nil, isChar: Bool = false) {
        self.open = Array(open.utf16)
        self.close = Array((close ?? open).utf16)
        self.multiline = multiline
        self.escapes = escapes
        self.interpolation = interpolation.map { Array($0.utf16) }
        self.isChar = isChar
    }
}

/// 一门语言的词法描述
struct Language {
    enum Family { case code, markup, css, keyValue, diff }

    let name: String
    var family: Family = .code
    var keywords: Set<String> = []
    var types: Set<String> = []
    var constants: Set<String> = []
    var lineComments: [[UInt16]] = []
    var blockComment: (open: [UInt16], close: [UInt16], nested: Bool)?
    /// 长的写在前面：`"""` 要先于 `"`
    var strings: [StringRule] = []
    var capitalTypes = true
    var hashDirective = false
    var dollarIdent = false
    var bangMacro = false
    var ignoresCase = false
    var isShell = false
    /// `->` 后面是成员（C 系、PHP），不是返回类型
    var arrowMember = false

    static let declaresFunction: Set<String> = ["func", "def", "fn", "function", "fun", "sub"]
    static let declaresType: Set<String> = ["class", "struct", "enum", "protocol", "interface", "trait", "impl", "extension", "actor", "typealias", "namespace"]
    static let shellHeads: Set<String> = ["then", "do", "else", "sudo", "if", "while", "exec", "time", "env"]

    /// 代码块左上角显示的名字
    static func displayName(_ raw: String) -> String {
        if raw.isEmpty { return "代码" }
        return plainNames[raw.lowercased()] ?? named(raw)?.name ?? raw
    }

    private static let plainNames = ["text": "文本", "txt": "文本", "plain": "文本", "plaintext": "文本", "md": "Markdown", "markdown": "Markdown",
                                     "latex": "LaTeX", "tex": "LaTeX", "mermaid": "Mermaid", "output": "输出", "console": "终端", "log": "日志",
                                     "dockerfile": "Dockerfile", "makefile": "Makefile", "powershell": "PowerShell", "ps1": "PowerShell", "bat": "Batch",
                                     "jsx": "JSX", "tsx": "TSX", "vue": "Vue", "svelte": "Svelte", "scss": "SCSS", "less": "Less", "sass": "Sass",
                                     "mysql": "MySQL", "postgresql": "PostgreSQL", "postgres": "PostgreSQL", "sqlite": "SQLite", "svg": "SVG", "plist": "plist",
                                     "scala": "Scala", "groovy": "Groovy", "dart": "Dart", "glsl": "GLSL", "hlsl": "HLSL", "metal": "Metal",
                                     "ini": "INI", "conf": "conf", "env": ".env", "properties": "properties"]

    static func named(_ raw: String) -> Language? { table[raw.lowercased()] }

    // MARK: 描述

    private static func words(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }
    private static func c(_ s: String...) -> [[UInt16]] { s.map { Array($0.utf16) } }
    private static let cBlock = (open: Array("/*".utf16), close: Array("*/".utf16), nested: false)
    private static let nestedBlock = (open: Array("/*".utf16), close: Array("*/".utf16), nested: true)

    static let swift = Language(
        name: "Swift",
        keywords: words("actor any as associatedtype async await break case catch class consume continue convenience default defer deinit do dynamic each else enum extension fallthrough fileprivate final for func get guard if import in indirect init inout internal is isolated lazy let macro mutating nonisolated nonmutating open operator optional override package postfix precedencegroup prefix private protocol public repeat required rethrows return self sending set some static struct subscript super switch throw throws try typealias unowned var weak where while willSet didSet"),
        types: words("Int Double Float Bool String Character Void Any AnyObject Self CGFloat"),
        constants: words("true false nil"),
        lineComments: c("//"), blockComment: nestedBlock,
        strings: [StringRule("\"\"\"", multiline: true, interpolation: "\\("), StringRule("#\"", "\"#", escapes: false), StringRule("\"", interpolation: "\\(")],
        hashDirective: true)

    static let python = Language(
        name: "Python",
        keywords: words("and as assert async await break class continue def del elif else except finally for from global if import in is lambda match case nonlocal not or pass raise return try while with yield self"),
        types: words("int float str bool list dict tuple set bytes object type"),
        constants: words("True False None"),
        lineComments: c("#"),
        strings: [StringRule("f\"\"\"", "\"\"\"", multiline: true, interpolation: "{"), StringRule("\"\"\"", multiline: true), StringRule("'''", multiline: true),
                  StringRule("f\"", "\"", interpolation: "{"), StringRule("f'", "'", interpolation: "{"), StringRule("r\"", "\"", escapes: false), StringRule("r'", "'", escapes: false),
                  StringRule("b\"", "\""), StringRule("\""), StringRule("'")])

    static let javascript = script("JavaScript", extra: "")
    static let typescript = script("TypeScript", extra: "abstract any as asserts bigint boolean declare enum implements infer interface is keyof module namespace never number object private protected public readonly satisfies string symbol type unknown")

    private static func script(_ name: String, extra: String) -> Language {
        Language(
            name: name,
            keywords: words("async await break case catch class const continue debugger default delete do else export extends finally for from function get if import in instanceof let new of return set static super switch this throw try typeof var void while with yield " + extra),
            constants: words("true false null undefined NaN Infinity"),
            lineComments: c("//"), blockComment: cBlock,
            strings: [StringRule("`", multiline: true, interpolation: "${"), StringRule("\""), StringRule("'")],
            dollarIdent: true)
    }

    static let bash = Language(
        name: "Shell",
        keywords: words("if then else elif fi for while until do done case esac in function select return exit export local readonly declare unset source alias set shift trap sudo"),
        constants: words("true false"),
        lineComments: c("#"),
        strings: [StringRule("\"", multiline: true), StringRule("'", multiline: true, escapes: false), StringRule("`", multiline: true)],
        capitalTypes: false, isShell: true)

    static let sql = Language(
        name: "SQL",
        keywords: words("add all alter and any as asc auto_increment begin between by cascade case check column commit constraint create cross database default delete desc distinct drop else end except exists explain foreign from full group having if in index inner insert intersect into is join key left like limit not null offset on or order outer over partition primary recursive references returning right rollback row rows select set table then to transaction trigger truncate union unique update using values view when where window with"),
        types: words("bigint binary bit blob boolean char date datetime decimal double enum float int integer json jsonb numeric real serial smallint text time timestamp tinyint uuid varchar"),
        constants: words("true false"),
        lineComments: c("--"), blockComment: cBlock,
        strings: [StringRule("'", multiline: true, escapes: false), StringRule("\"", escapes: false), StringRule("`", escapes: false)],
        capitalTypes: false, ignoresCase: true)

    static let go = Language(
        name: "Go",
        keywords: words("break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var"),
        types: words("bool byte complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string uint uint8 uint16 uint32 uint64 uintptr any comparable"),
        constants: words("true false nil iota"),
        lineComments: c("//"), blockComment: cBlock,
        strings: [StringRule("`", multiline: true, escapes: false), StringRule("\""), StringRule("'")])

    static let rust = Language(
        name: "Rust",
        keywords: words("as async await break const continue crate dyn else enum extern fn for if impl in let loop match mod move mut pub ref return self static struct super trait type union unsafe use where while"),
        types: words("bool char f32 f64 i8 i16 i32 i64 i128 isize str u8 u16 u32 u64 u128 usize Self String Vec Option Result Box"),
        constants: words("true false None Some Ok Err"),
        lineComments: c("//"), blockComment: nestedBlock,
        strings: [StringRule("r#\"", "\"#", multiline: true, escapes: false), StringRule("r\"", "\"", escapes: false), StringRule("b\"", "\""), StringRule("\"", multiline: true), StringRule("'", isChar: true)],
        hashDirective: true, bangMacro: true)

    static let java = Language(
        name: "Java",
        keywords: words("abstract assert break case catch class const continue default do else enum extends final finally for goto if implements import instanceof interface native new package private protected public record return sealed static strictfp super switch synchronized this throw throws transient try var void volatile while yield permits"),
        types: words("boolean byte char double float int long short String"),
        constants: words("true false null"),
        lineComments: c("//"), blockComment: cBlock,
        strings: [StringRule("\"\"\"", multiline: true), StringRule("\""), StringRule("'")])

    static let kotlin = Language(
        name: "Kotlin",
        keywords: words("abstract actual annotation as break by catch class companion const constructor continue crossinline data do else enum expect external final finally for fun get if import in infix init inline inner interface internal is lateinit noinline object open operator out override package private protected public reified return sealed set super suspend tailrec this throw try typealias val var vararg when where while"),
        constants: words("true false null"),
        lineComments: c("//"), blockComment: nestedBlock,
        strings: [StringRule("\"\"\"", multiline: true, escapes: false, interpolation: "${"), StringRule("\"", interpolation: "${"), StringRule("'")])

    private static func cLike(_ name: String, extra: String, types extraTypes: String = "", constants: String = "true false NULL nullptr") -> Language {
        Language(
            name: name,
            keywords: words("auto break case const continue default do else enum extern for goto if inline register restrict return sizeof static struct switch typedef union volatile while " + extra),
            types: words("bool char double float int long short signed unsigned void size_t ssize_t int8_t int16_t int32_t int64_t uint8_t uint16_t uint32_t uint64_t wchar_t " + extraTypes),
            constants: words(constants),
            lineComments: c("//"), blockComment: cBlock,
            strings: [StringRule("\""), StringRule("'")],
            hashDirective: true, arrowMember: true)
    }

    static let c = cLike("C", extra: "")
    static let cpp = cLike("C++", extra: "alignas alignof and catch class co_await co_return co_yield concept consteval constexpr constinit const_cast decltype delete dynamic_cast explicit export final friend import module mutable namespace new noexcept not operator or override private protected public reinterpret_cast requires static_assert static_cast template this throw try typeid typename using virtual", types: "string vector map set unordered_map unique_ptr shared_ptr optional pair")
    static let objc = cLike("Objective-C", extra: "self super in", types: "id instancetype BOOL SEL Class NSInteger NSUInteger CGFloat", constants: "YES NO nil NULL true false")
    static let csharp = Language(
        name: "C#",
        keywords: words("abstract as async await base break case catch checked class const continue default delegate do else enum event explicit extern finally fixed for foreach get goto if implicit in init interface internal is lock namespace new operator out override params partial private protected public readonly record ref required return sealed set sizeof stackalloc static struct switch this throw try typeof unchecked unsafe using var virtual void volatile when where while with yield"),
        types: words("bool byte char decimal double dynamic float int long nint nuint object sbyte short string uint ulong ushort"),
        constants: words("true false null"),
        lineComments: c("//"), blockComment: cBlock,
        strings: [StringRule("\"\"\"", multiline: true), StringRule("$\"", "\"", interpolation: "{"), StringRule("@\"", "\"", multiline: true, escapes: false), StringRule("\""), StringRule("'")],
        hashDirective: true)

    static let ruby = Language(
        name: "Ruby",
        keywords: words("alias and begin break case class def defined? do else elsif end ensure for if in module next not or redo rescue retry return self super then undef unless until when while yield require require_relative attr_accessor attr_reader puts"),
        constants: words("true false nil"),
        lineComments: c("#"),
        strings: [StringRule("\"", interpolation: "#{"), StringRule("'")])

    static let php = Language(
        name: "PHP",
        keywords: words("abstract and array as break case catch class clone const continue declare default do echo else elseif extends final finally fn for foreach function global if implements include instanceof interface match namespace new or print private protected public readonly require require_once return static switch throw trait try use var while yield"),
        types: words("int float string bool mixed void"),
        constants: words("true false null TRUE FALSE NULL"),
        lineComments: c("//", "#"), blockComment: cBlock,
        strings: [StringRule("\"", multiline: true), StringRule("'", multiline: true)],
        dollarIdent: true, arrowMember: true)

    static let html = Language(name: "HTML", family: .markup)
    static let xml = Language(name: "XML", family: .markup)
    static let css = Language(name: "CSS", family: .css)
    static let json = Language(name: "JSON", family: .keyValue, constants: words("true false null"), lineComments: c("//"))
    static let yaml = Language(name: "YAML", family: .keyValue, constants: words("true false null yes no on off"), lineComments: c("#"))
    static let toml = Language(name: "TOML", family: .keyValue, constants: words("true false"), lineComments: c("#"))
    static let diff = Language(name: "Diff", family: .diff)

    private static let table: [String: Language] = {
        var t: [String: Language] = [:]
        func add(_ l: Language, _ names: String...) { for n in names { t[n] = l } }
        add(swift, "swift")
        add(python, "python", "py", "python3", "ipython")
        add(javascript, "javascript", "js", "jsx", "mjs", "node", "vue")
        add(typescript, "typescript", "ts", "tsx")
        add(bash, "bash", "sh", "shell", "zsh", "fish", "shellscript", "dockerfile", "makefile", "powershell", "ps1", "bat")
        add(sql, "sql", "mysql", "postgresql", "postgres", "sqlite", "plsql")
        add(go, "go", "golang")
        add(rust, "rust", "rs")
        add(java, "java", "scala", "groovy", "dart")
        add(kotlin, "kotlin", "kt", "kts")
        add(c, "c", "h")
        add(cpp, "cpp", "c++", "cc", "cxx", "hpp", "arduino", "glsl", "metal", "hlsl")
        add(objc, "objc", "objective-c", "objectivec", "mm")
        add(csharp, "csharp", "c#", "cs")
        add(ruby, "ruby", "rb")
        add(php, "php")
        add(html, "html", "htm", "svelte")
        add(xml, "xml", "svg", "plist", "xaml")
        add(css, "css", "scss", "less", "sass")
        add(json, "json", "jsonc", "json5", "jsonl")
        add(yaml, "yaml", "yml")
        add(toml, "toml", "ini", "conf", "properties", "env")
        add(diff, "diff", "patch")
        return t
    }()
}
