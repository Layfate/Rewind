"""Checks that every place Rewind's version is written agrees: src/init.luau,
wally.toml, pesde.toml, the Wally install line in README.md, and a section of
CHANGELOG.md. CI runs it on every push, so a missed bump fails the pull request
instead of the release.

  python3 scripts/check-versions.py           the versions agree
  python3 scripts/check-versions.py vX.Y.Z    ... and match this release tag

Run from the repository root.
"""

import os
import pathlib
import re
import sys
import tomllib


def find(path, pattern):
    match = re.search(pattern, pathlib.Path(path).read_text(), re.MULTILINE)
    return match.group(1) if match else None


def main():
    if len(sys.argv) > 2 or (len(sys.argv) == 2 and not sys.argv[1].startswith("v")):
        print(__doc__.strip(), file=sys.stderr)
        sys.exit(2)
    tag = sys.argv[1] if len(sys.argv) == 2 else None

    versions = {
        "src/init.luau": find("src/init.luau", r'^local VERSION = "([^"]+)"$'),
        "wally.toml": tomllib.loads(pathlib.Path("wally.toml").read_text())["package"]["version"],
        "pesde.toml": tomllib.loads(pathlib.Path("pesde.toml").read_text())["version"],
        "README.md": find("README.md", r'^Rewind = "layfate/rewind@([^"]+)"$'),
    }
    expected = tag[1:] if tag else versions["src/init.luau"]
    problems = [
        f"{path} says {version or 'nothing'}, expected {expected}"
        for path, version in versions.items()
        if version != expected
    ]
    if not re.search(rf"^## \[{re.escape(expected)}\]", pathlib.Path("CHANGELOG.md").read_text(), re.MULTILINE):
        problems.append(f"CHANGELOG.md has no '## [{expected}]' section")

    if problems:
        prefix = "::error::" if os.environ.get("GITHUB_ACTIONS") else "error: "
        for problem in problems:
            print(prefix + problem, file=sys.stderr)
        sys.exit(1)
    print(f"Every version is {expected}" + (f", matching the tag {tag}" if tag else ""))


if __name__ == "__main__":
    main()
