#!/usr/bin/env python3
"""Fail if a tracked file looks like it holds real financial data.

Public repo rule (docs/wayfinder/tickets/16-open-source-repo-settings.md):
tracked files must not contain a Luhn-valid 12-19 digit run, an ABA-valid
9-digit routing number, or a simplefin.org URL with credentials. Known
synthetic test fixture values are listed in no_real_data_allowlist.txt.
"""

import os
import re
import subprocess
import sys

ALLOWLIST_PATH = os.path.join(os.path.dirname(__file__), "no_real_data_allowlist.txt")

# A digit run, optionally grouped with single spaces or dashes, that is not
# part of a longer alphanumeric token (so commit SHAs and hex ids are ignored).
_RUN = re.compile(r"(?<![0-9A-Za-z])\d+(?:[ -]\d+)*(?![0-9A-Za-z])")
_GROUP = re.compile(r"\d+")
_CREDENTIALED_SIMPLEFIN_URL = re.compile(
    r"([A-Za-z][A-Za-z0-9+.-]*)://[^\s/@:]+:[^\s/@]+@([A-Za-z0-9.-]*simplefin\.org)",
    re.IGNORECASE,
)


def luhn(digits: str) -> bool:
    total = 0
    for i, ch in enumerate(reversed(digits)):
        n = int(ch)
        if i % 2:
            n *= 2
            if n > 9:
                n -= 9
        total += n
    return total % 10 == 0


def aba(digits: str) -> bool:
    weights = (3, 7, 1)
    return sum(int(ch) * weights[i % 3] for i, ch in enumerate(digits)) % 10 == 0


def find_issues(text: str, allowlist: set[str]) -> list[str]:
    """Return a description for every real-data-shaped value in text."""
    found = []
    for match in _RUN.finditer(text):
        groups = [g.group(0) for g in _GROUP.finditer(match.group(0))]
        i = 0
        while i < len(groups):
            card_end = None
            for j in range(len(groups), i, -1):
                digits = "".join(groups[i:j])
                if 12 <= len(digits) <= 19 and luhn(digits):
                    card_end = j
                    break
            if card_end is not None:
                digits = "".join(groups[i:card_end])
                if digits not in allowlist:
                    found.append(f"card-like number ending in {digits[-4:]}")
                i = card_end
                continue
            routing_end = None
            digits = ""
            for j in range(i, len(groups)):
                digits += groups[j]
                if len(digits) > 9:
                    break
                if len(digits) == 9 and aba(digits):
                    routing_end = j + 1
                    break
            if routing_end is not None:
                if digits not in allowlist:
                    found.append(f"ABA routing number ending in {digits[-4:]}")
                i = routing_end
                continue
            i += 1
    for match in _CREDENTIALED_SIMPLEFIN_URL.finditer(text):
        found.append(f"credentialed SimpleFIN URL {match.group(1)}://{match.group(2)}")
    return found


def load_allowlist(path: str = ALLOWLIST_PATH) -> set[str]:
    values = set()
    if not os.path.exists(path):
        return values
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            line = line.split("#", 1)[0].strip()
            if line:
                values.add(line)
    return values


def tracked_files() -> list[str]:
    output = subprocess.check_output(["git", "ls-files", "-z"])
    return [name for name in output.decode().split("\0") if name]


def scan(files: list[str], allowlist: set[str]) -> list[str]:
    # The checker and its allowlist legitimately contain the patterns/values.
    skip = {
        os.path.realpath(__file__),
        os.path.realpath(ALLOWLIST_PATH),
    }
    failures = []
    for name in files:
        if os.path.realpath(name) in skip:
            continue
        try:
            with open(name, "rb") as handle:
                raw = handle.read()
        except OSError:
            continue
        if b"\0" in raw:
            continue
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError:
            continue
        for lineno, line in enumerate(text.splitlines(), 1):
            for issue in find_issues(line, allowlist):
                failures.append(f"{name}:{lineno}: {issue}")
    return failures


def main() -> int:
    allowlist = load_allowlist()
    failures = scan(tracked_files(), allowlist)
    if failures:
        print("Tracked files appear to contain real financial data:", file=sys.stderr)
        for failure in failures:
            print(f"  {failure}", file=sys.stderr)
        print(
            "Remove the data. Only known synthetic fixtures belong in "
            "tool/ci/no_real_data_allowlist.txt.",
            file=sys.stderr,
        )
        return 1
    print("No real financial data found in tracked files.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
