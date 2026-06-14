#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.10"
# dependencies = []
# ///
"""Deterministic PII safety-net scrubber.

Reads text on stdin, writes scrubbed text to stdout; a one-line redaction tally
goes to stderr. This is the *backstop* that runs AFTER the LLM redaction pass —
it catches high-confidence structured tokens (secrets, emails, phones, cards,
SSNs) that must never reach the synced Obsidian vault. It deliberately does NOT
try to catch names / free-text PII; that is the LLM pass's job.

To upgrade later, replace `scrub()` with a library (scrubadub / Presidio) —
callers only depend on the stdin->stdout contract, so nothing else changes.
"""
import re
import sys


def luhn_ok(num: str) -> bool:
    digits = [int(d) for d in num if d.isdigit()]
    if not (13 <= len(digits) <= 19):
        return False
    total, alt = 0, False
    for d in reversed(digits):
        if alt:
            d *= 2
            if d > 9:
                d -= 9
        total += d
        alt = not alt
    return total % 10 == 0


# (name, compiled regex, replacement). Order matters — most specific first.
PATTERNS = [
    ("private_key", re.compile(
        r"-----BEGIN [A-Z ]*PRIVATE KEY-----.*?-----END [A-Z ]*PRIVATE KEY-----", re.S),
        "[private-key]"),
    ("jwt", re.compile(r"\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\b"), "[jwt]"),
    ("aws_key", re.compile(r"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"), "[aws-key]"),
    ("gh_token", re.compile(r"\b(?:ghp|gho|ghu|ghs|ghr|github_pat)_[A-Za-z0-9_]{20,}\b"), "[gh-token]"),
    ("slack_token", re.compile(r"\bxox[baprs]-[A-Za-z0-9-]{10,}\b"), "[slack-token]"),
    ("stripe_key", re.compile(r"\b[rs]k_(?:live|test)_[A-Za-z0-9]{16,}\b"), "[stripe-key]"),
    ("api_key", re.compile(r"\bsk-[A-Za-z0-9]{20,}\b"), "[api-key]"),
    ("bearer", re.compile(r"(?i)\bbearer\s+[A-Za-z0-9._\-]{12,}"), "bearer [token]"),
    ("email", re.compile(r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b"), "[email]"),
    ("ssn", re.compile(r"\b\d{3}-\d{2}-\d{4}\b"), "[ssn]"),
    ("phone", re.compile(
        r"(?<!\w)(?:\+?1[-.\s]?)?(?:\(\d{3}\)|\d{3})[-.\s]\d{3}[-.\s]\d{4}(?!\w)"), "[phone]"),
    ("ipv4", re.compile(
        r"\b(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)\b"), "[ip]"),
]

# Credit-card-like: 13-19 digit runs (optionally space/dash separated), Luhn-validated
# so we don't redact arbitrary long numbers (timestamps, ticket counts, etc.).
CARD_RE = re.compile(r"\b(?:\d[ -]?){13,19}\b")


def scrub(text: str):
    counts = {}

    def bump(name, n=1):
        counts[name] = counts.get(name, 0) + n

    for name, rx, repl in PATTERNS:
        text, n = rx.subn(repl, text)
        if n:
            bump(name, n)

    def card_sub(m):
        if luhn_ok(m.group(0)):
            bump("card")
            return "[card]"
        return m.group(0)

    text = CARD_RE.sub(card_sub, text)
    return text, counts


def main():
    data = sys.stdin.read()
    out, counts = scrub(data)
    sys.stdout.write(out)
    if counts:
        summary = ", ".join(f"{k}={v}" for k, v in sorted(counts.items()))
        sys.stderr.write(f"[pii-scrub] redactions: {summary}\n")


if __name__ == "__main__":
    main()
