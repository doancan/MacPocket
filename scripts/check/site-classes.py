"""Every class a generated page uses is styled by a stylesheet that page loads, or by none at all.

Each page loads the shared style.css and only its own site/build/<page>.<hash>.css. A section moved from one page to
another keeps its classes, and if their rules stay behind in the old page's stylesheet the section renders unstyled
with a clean console. This check reads every generated page, the stylesheets it links, and the rules of every other
stylesheet, and fails when a class on the page is styled only in a stylesheet the page does not load.

    python3 -I scripts/check/site-classes.py [--self-test]
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
SITE = ROOT / "site"
CLASS_ATTRIBUTE = re.compile(r'\sclass="([^"]*)"')
STYLESHEET = re.compile(r'<link rel="stylesheet" href="/(build/[^"]+\.css)">')
COMMENT = re.compile(r"/\*.*?\*/", re.S)
SELECTOR_CLASS = re.compile(r"\.(-?[_a-zA-Z][\w-]*)")


def classes_styled(css):
    """Classes named in the selectors of a stylesheet (declarations and comments ignored)."""
    css = COMMENT.sub("", css)
    found = set()
    for selectors in re.findall(r"([^{}]+)\{", css):
        if selectors.strip().startswith("@"):
            continue
        # Drop attribute selectors and strings, where a dot is not a class.
        selectors = re.sub(r"\[[^\]]*\]|\"[^\"]*\"|'[^']*'", "", selectors)
        found |= {name for name in SELECTOR_CLASS.findall(selectors) if not re.fullmatch(r"\d.*", name)}
    return found


def problems_in(pages, sheets):
    """pages: {name: markup}; sheets: {site path: css}. One line per class styled only elsewhere."""
    styled = {path: classes_styled(css) for path, css in sheets.items()}
    problems = []
    for name, markup in sorted(pages.items()):
        loaded = set(STYLESHEET.findall(markup))
        mine = set().union(*(styled.get(path, set()) for path in loaded))
        used = {token for value in CLASS_ATTRIBUTE.findall(markup) for token in value.split()}
        for token in sorted(used - mine):
            elsewhere = sorted(path for path, names in styled.items() if token in names and path not in loaded)
            if elsewhere:
                problems.append(f"{name}: .{token} is styled only in {', '.join(elsewhere)}, which the page does not load")
    return problems


def self_test():
    sheets = {"build/style.1.css": ".card{} .a .b{}", "build/one.1.css": ".only-one{} [data-x='.no']{}", "build/two.1.css": ".only-two{}"}
    page = '<link rel="stylesheet" href="/build/style.1.css"><link rel="stylesheet" href="/build/one.1.css"><p class="card only-one only-two unstyled no">'
    assert problems_in({"one.html": page}, sheets) == ["one.html: .only-two is styled only in build/two.1.css, which the page does not load"]
    assert classes_styled("@media (x) { .a:hover, .b::after { c: d } } /* .c */") == {"a", "b"}
    print("site-classes: self-test passed")


def main():
    if "--self-test" in sys.argv:
        self_test()
        return
    pages = {str(path.relative_to(SITE)): path.read_text(encoding="utf-8")
             for path in SITE.rglob("*.html") if SITE / "assets" not in path.parents}
    sheets = {str(path.relative_to(SITE)): path.read_text(encoding="utf-8") for path in (SITE / "build").glob("*.css")}
    problems = problems_in(pages, sheets)
    if problems:
        sys.exit("\n".join(f"site-classes: {problem}" for problem in problems))
    print(f"site-classes: {len(pages)} pages use only classes their own stylesheets style")


if __name__ == "__main__":
    main()
