import AppKit
import SwiftUI

/// 演示和验收用的文档
enum MarkdownDemo {
    static let text = """
    # 一级标题：液态玻璃
    正文里有 **加粗**、*斜体 italic*、***粗斜体***、~~删除线~~、`行内代码` 和 [一个链接](https://developer.apple.com)，也有裸网址 https://www.swift.org/blog ，中英文 mixed 排在一起要自然。**注意：**中文紧挨着加粗标点也要认得出来。

    ## 二级标题
    第二段比较长，用来看行距和断行：玻璃只给浮在内容之上的控件，正文保持实心，这样读字才稳；两块玻璃靠近时，放进同一个 `GlassEffectContainer` 才会融合，否则各画各的。

    ### 三级标题
    1. 有序列表第一项
    2. 第二项，文字长一点看看折行后是不是和上一行的字对齐，而不是跑到序号下面去
       - 嵌套的无序列表
       - 再来一项 `inline`
         - 第三层
           - 第四层
             - 第五层
    3. 第三项

    - [x] 做完的任务
    - [ ] 没做的任务

    > 引用里的文字，左边是一条细线。引用可以有 **样式**，也可以很长，折行以后竖线要连着。
    >
    > > 嵌套的引用
    >
    > 回到外层

    ---

    水是 H<sub>2</sub>O，面积单位 m<sup>2</sup>。价格从 $5 涨到 $10。👨‍👩‍👧 emoji 🎉 也要正常。
    """

    static let blocks = """
    代码块，浅底、可横向滚动：

    ```swift
    /// 发送一条消息
    func send(_ text: String, retry: Int = 3) async throws -> Reply {
        guard !text.isEmpty else { throw ChatError.empty } // 空的不发
        let url = URL(string: "https://api.example.com/v1/\\(model)")!
        return try await client.post(url, body: ["text": text, "stream": true, "temperature": 0.7, "max_tokens": 4096])
    }
    ```

    表格按内容定列宽：

    | 变体 | 适合 | 模糊 | 价格 |
    |:---|:---|:---:|---:|
    | **regular** | 工具栏、菜单 | 强 | ¥12.50 |
    | `clear` | 照片、视频上方 | 弱 | ¥8.00 |
    | identity | [看文档](https://developer.apple.com) | 无 | ¥0.00 |

    放不下时最宽的列折行：

    | 方案 | 优点 | 缺点 |
    |---|---|---|
    | 自绘 CoreText | 跨段选中、逐字淡入、只重画一行，三件事都能同时做到 | 右键菜单、查词、无障碍这些系统功能都要自己接上 |
    | NSTextView | 系统功能齐全 | 代码块没法横向滚动 |

    1. 列表里的代码：

       ```bash
       # 构建并运行
       swift build -c release && ./run.sh --port 8080 "$HOME/logs"
       ```
    2. 列表里的表格不常见

    > 引用里的代码
    > ```json
    > {"name": "TinyAITool", "stars": 128, "open": true, "tags": ["ai", "macos"]}
    > ```
    """

    static let math = """
    行内公式 $E = mc^2$、$\\alpha + \\beta \\leq \\gamma$、$x_{n+1} = \\frac{x_n}{2}$ 和文字混排，$\\sqrt{x^2 + y^2}$ 也行。

    $$
    x = \\frac{-b \\pm \\sqrt{b^2 - 4ac}}{2a}
    $$

    $$
    \\sum_{i=1}^{n} i = \\frac{n(n+1)}{2}, \\qquad \\int_0^\\infty e^{-x^2}\\,dx = \\frac{\\sqrt{\\pi}}{2}
    $$

    \\[
    \\mathbf{A} = \\begin{pmatrix} a_{11} & a_{12} \\\\ a_{21} & a_{22} \\end{pmatrix}, \\quad
    f(x) = \\begin{cases} x^2 & x \\geq 0 \\\\ -x & \\text{其他} \\end{cases}
    \\]

    $$
    \\begin{aligned}
    (a+b)^2 &= a^2 + 2ab + b^2 \\\\
    \\lim_{x \\to 0} \\frac{\\sin x}{x} &= 1
    \\end{aligned}
    $$

    速度 $v = \\frac{\\text{距离}}{\\text{时间}}$，向量 $\\vec{a} \\cdot \\hat{b}$，集合 $x \\in \\mathbb{R}$，$\\overline{AB}$，$\\left(\\frac{1}{2}\\right)^n$，不认识的 $\\foobar{x}$ 原样留着。
    """

    static let languages = """
    ```python
    @dataclass
    class Point:
        \"\"\"二维点\"\"\"
        x: float = 0.0
        def dist(self, other: "Point") -> float:  # 欧氏距离
            return math.sqrt((self.x - other.x) ** 2 + 1e-9)
    print(f"结果是 {p.dist(q):.2f}")
    ```

    ```ts
    export async function load<T>(id: number): Promise<T | null> {
      const res = await fetch(`/api/items/${id}?t=${Date.now()}`);
      if (!res.ok) return null; /* 出错 */
      return (await res.json()) as T;
    }
    ```

    ```html
    <!-- 卡片 -->
    <div class="card" data-id="3"><a href="/x">打开 &rarr;</a></div>
    <style>.card { color: #333; padding: 12px 1em; }</style>
    ```

    ```css
    .panel:hover > a { background: rgba(255, 255, 255, 0.8); border-radius: 12px; }
    ```

    ```sql
    SELECT u.name, COUNT(*) AS n FROM users u LEFT JOIN orders o ON o.uid = u.id
    WHERE u.age >= 18 AND u.city = '上海' GROUP BY u.name -- 成年用户
    ```

    ```go
    func main() {
        ch := make(chan int, 10) // 缓冲
        go func() { defer close(ch); ch <- 42 }()
        fmt.Println("got", <-ch, nil)
    }
    ```

    ```rust
    #[derive(Debug, Clone)]
    fn longest<'a>(x: &'a str, y: &'a str) -> Option<&'a str> { println!("{}", x); Some(if x.len() > 3 { x } else { y }) }
    ```

    ```java
    public static void main(String[] args) { System.out.println("你好" + args.length); }
    ```

    ```cpp
    #include <vector>
    template <typename T> T sum(const std::vector<T>& v) { T s = 0; for (auto x : v) s += x; return s; }
    ```

    ```bash
    for f in *.png; do sips -Z 512 "$f" --out ./out/ | grep -v error; done
    ```

    ```yaml
    name: build # 注释
    on: [push]
    timeout: 30
    ```

    ```diff
    - let a = 1
    + let a = 2
    ```
    """

    static let edges = """
    超长无空格字符串 \(String(repeating: "abcdefghij", count: 14)) 后面还有字。

    没有闭合的 **加粗、`代码 和 [链接](http

    - 
    - 空项后面
    10. 十
    11. 十一
    100. 一百

    | 表头 |
    |---|

    ```
    没写语言，也没有闭合
    \tTab 缩进
    ```

    阿拉伯文 مرحبا بالعالم 和泰文 ภาษาไทย，组合字符 é ñ 👩🏽‍💻🇨🇳。
    """
}

// MARK: - 演示场景

/// md-static：一屏看完全部元素；md-stream：模拟流式输出；md-long：长回答自动滚动
@MainActor
func registerMarkdownScenes() {
    DemoHarness.scenes["md-static"] = { _ in
        let page = HStack(alignment: .top, spacing: 14) {
            MarkdownDemoCard(text: MarkdownDemo.text).frame(width: 520)
            VStack(spacing: 14) {
                MarkdownDemoCard(text: MarkdownDemo.blocks)
            }
            .frame(width: 520)
            VStack(spacing: 14) {
                MarkdownDemoCard(text: MarkdownDemo.math)
                MarkdownDemoCard(text: MarkdownDemo.edges)
            }
            .frame(width: 440)
        }
        MarkdownDemo.show(page.padding(14), size: CGSize(width: 1550, height: 860))
    }
    DemoHarness.scenes["md-stream"] = { _ in
        MarkdownDemo.show(MarkdownStreamDemo().padding(14), size: CGSize(width: 508, height: 640))
    }
    DemoHarness.scenes["md-long"] = { _ in
        MarkdownDemo.show(MarkdownLongDemo().padding(14), size: CGSize(width: 588, height: 700))
    }
}

extension MarkdownDemo {
    /// 流式演示的内容：段落、列表、代码、表格、公式、引用都过一遍
    static let stream = DemoChatEngine.sample + """


    面积公式 $S = \\pi r^2$，求根公式：

    $$
    x = \\frac{-b \\pm \\sqrt{b^2 - 4ac}}{2a}
    $$

    最后 English words 也要一个一个 **smoothly** 出现，不能在换行的地方跳来跳去。
    """

    static var long: String { (1...14).map { "## 第 \($0) 节\n\n" + [text, blocks, math][$0 % 3] }.joined(separator: "\n\n") }

    @MainActor
    fileprivate static func show(_ view: some View, size: CGSize) {
        let origin = CGPoint(x: 60, y: 40)
        DemoHarness.backdrop(CGRect(x: origin.x - 30, y: origin.y - 30, width: size.width + 60, height: size.height + 60))
        let w = NSWindow(contentRect: CGRect(origin: origin, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.isOpaque = false
        w.backgroundColor = .clear
        w.contentView = NSHostingView(rootView: view)
        DemoHarness.present(w)
    }
}

private struct MarkdownDemoCard: View {
    let text: String

    var body: some View {
        MarkdownView(text: text)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(Theme.panelSolid, in: .rect(cornerRadius: Theme.radiusBlock, style: .continuous))
    }
}

/// 约每 28ms 到几个字，结束后同一个 MarkdownView 只切 isStreaming
struct MarkdownStreamDemo: View {
    @State private var text = ""
    @State private var isStreaming = true
    @State private var position = ScrollPosition(edge: .top)

    var body: some View {
        ScrollView {
            MarkdownView(text: text, isStreaming: isStreaming)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
        }
        .scrollPosition($position)
        .onChange(of: text) { position.scrollTo(edge: .bottom) }
        .background(Theme.panelSolid, in: .rect(cornerRadius: Theme.radiusBlock, style: .continuous))
        .task {
            try? await Task.sleep(for: .milliseconds(600))
            for (k, c) in DemoChatEngine.chunks(MarkdownDemo.stream).enumerated() {
                text += c
                // 真实网络一阵一阵的：偶尔停一下，再连着来几段
                try? await Task.sleep(for: .milliseconds(k % 23 == 22 ? 180 : k % 23 < 4 ? 6 : 28))
            }
            isStreaming = false
        }
    }
}

private struct MarkdownLongDemo: View {
    @State private var position = ScrollPosition(edge: .top)

    var body: some View {
        ScrollView {
            MarkdownView(text: MarkdownDemo.long)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
        }
        .scrollPosition($position)
        .background(Theme.panelSolid, in: .rect(cornerRadius: Theme.radiusBlock, style: .continuous))
        .task {
            try? await Task.sleep(for: .milliseconds(700))
            withAnimation(.easeInOut(duration: 6)) { position.scrollTo(edge: .bottom) }
        }
    }
}
