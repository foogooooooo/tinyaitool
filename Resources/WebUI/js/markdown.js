(function (global) {
  function escapeHtml(str) {
    return String(str)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function renderInline(escaped) {
    // Inline code
    var codeTokens = [];
    var text = escaped.replace(/`([^`]+)`/g, function (_, code) {
      var idx = codeTokens.length;
      codeTokens.push("<code>" + code + "</code>");
      return "\u0000CODE" + idx + "\u0000";
    });

    // Links [label](https://...)
    text = text.replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g, function (_, label, url) {
      return '<a href="' + url + '" target="_blank" rel="noopener noreferrer">' + label + "</a>";
    });

    // Bold **text**
    text = text.replace(/\*\*([^*]+)\*\*/g, "<strong>$1</strong>");
    // Italic *text*
    text = text.replace(/(^|[^*])\*([^*]+)\*(?!\*)/g, "$1<em>$2</em>");

    // Restore inline code
    text = text.replace(/\u0000CODE(\d+)\u0000/g, function (_, i) {
      return codeTokens[Number(i)] || "";
    });
    return text;
  }

  function renderMarkdown(raw) {
    if (!raw) return "";
    var normalized = String(raw).replace(/\r\n/g, "\n");

    // Extract fenced code blocks first
    var blocks = [];
    var withPlaceholders = normalized.replace(/```([a-zA-Z0-9_-]*)\n([\s\S]*?)```/g, function (_, lang, code) {
      var idx = blocks.length;
      var safeLang = escapeHtml(lang || "text");
      var safeCode = escapeHtml(code.replace(/\n$/, ""));
      blocks.push(
        '<div class="code-block">' +
          '<div class="code-head"><span>' + safeLang + '</span><button class="code-copy" type="button">复制</button></div>' +
          "<pre><code>" + safeCode + "</code></pre>" +
        "</div>"
      );
      return "\n\u0000BLK" + idx + "\u0000\n";
    });

    var lines = escapeHtml(withPlaceholders).split("\n");
    var out = [];
    var inUl = false;
    var inOl = false;

    function closeLists() {
      if (inUl) { out.push("</ul>"); inUl = false; }
      if (inOl) { out.push("</ol>"); inOl = false; }
    }

    for (var i = 0; i < lines.length; i++) {
      var line = lines[i];
      var blkMatch = line.match(/^\u0000BLK(\d+)\u0000$/);
      if (blkMatch) {
        closeLists();
        out.push(blocks[Number(blkMatch[1])] || "");
        continue;
      }

      var hMatch = line.match(/^(#{1,3})\s+(.+)$/);
      if (hMatch) {
        closeLists();
        var level = hMatch[1].length;
        out.push("<h" + level + ">" + renderInline(hMatch[2]) + "</h" + level + ">");
        continue;
      }

      var bqMatch = line.match(/^&gt;\s?(.*)$/);
      if (bqMatch) {
        closeLists();
        out.push("<blockquote>" + renderInline(bqMatch[1]) + "</blockquote>");
        continue;
      }

      var ulMatch = line.match(/^\s*[-*•]\s+(.+)$/);
      if (ulMatch) {
        if (inOl) { out.push("</ol>"); inOl = false; }
        if (!inUl) { out.push("<ul>"); inUl = true; }
        out.push("<li>" + renderInline(ulMatch[1]) + "</li>");
        continue;
      }

      var olMatch = line.match(/^\s*\d+\.\s+(.+)$/);
      if (olMatch) {
        if (inUl) { out.push("</ul>"); inUl = false; }
        if (!inOl) { out.push("<ol>"); inOl = true; }
        out.push("<li>" + renderInline(olMatch[1]) + "</li>");
        continue;
      }

      if (line.trim() === "") {
        closeLists();
        continue;
      }

      closeLists();
      out.push("<p>" + renderInline(line) + "</p>");
    }
    closeLists();

    var html = out.join("");
    // Restore any block placeholders that remained inside lines
    html = html.replace(/\u0000BLK(\d+)\u0000/g, function (_, idx) {
      return blocks[Number(idx)] || "";
    });
    return html;
  }

  global.renderMarkdown = renderMarkdown;
})(window);
