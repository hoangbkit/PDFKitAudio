#!/usr/bin/env python3
"""Check shared literal export contracts with independent Markdown/HTML parsers.

This does not execute Swift. The Swift regression suite separately compares real
converter output to these same fixtures. Install markdown-it-py and html5lib.
"""
import json
from pathlib import Path
import html5lib
from markdown_it import MarkdownIt

ROOT = Path(__file__).resolve().parents[1]
CASES = ROOT / "Tests/PDFKitAudioTests/TestFixtures/PDFLayout/semantic-export-cases.json"


def fragment(markup):
    return html5lib.parseFragment(markup, treebuilder="etree", namespaceHTMLElements=False)


def visible_text(node):
    text = node.text or ""
    for child in node:
        text += "\n" if child.tag == "br" else visible_text(child)
        # Newlines immediately after generated <br> are author formatting, not
        # another intentional break. Preformatted content is examined separately.
        tail = child.tail or ""
        if child.tag == "br" and tail.startswith("\n"):
            tail = tail[1:]
        text += tail
    return text


def main():
    renderer = MarkdownIt("commonmark")
    rows = json.loads(CASES.read_text())
    for row in rows:
        html = fragment(row["html"])
        markdown = fragment(renderer.render(row["markdown"]))
        assert len(html) == len(markdown) == 1, row["name"]
        assert markdown[0].tag == row["markdownTag"], row["name"]
        assert visible_text(html[0]) == row["visible"], (row["name"], "HTML")
        assert visible_text(markdown[0]) == row["visible"], (row["name"], "Markdown")
    # Demonstrate that the review fixtures detect the previous failures.
    assert fragment(renderer.render("Title<br>\n==="))[0].tag == "h1"
    assert visible_text(fragment('<pre>\n  A &amp; &lt;B&gt;\n</pre>')[0]) == "  A & <B>\n"
    assert "\\*literal\\*" in visible_text(fragment(renderer.render("<br>\n\\*literal\\*")))
    print(f"PASS: {len(rows)} rendered fixture contracts; previous heading/HTML/newline failures reproduced")


if __name__ == "__main__":
    main()
