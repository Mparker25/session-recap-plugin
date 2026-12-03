#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.10"
# dependencies = []
# ///
"""Send the weekly digest via Gmail SMTP, headless-safe, as styled HTML.

The markdown digest (stdin) is rendered to a clean HTML email with a plaintext
fallback; the YAML frontmatter is stripped from both. Markdown images are
supported: remote (https) sources render as plain <img> tags; local file paths
are attached inline via CID so the email is self-contained (10MB budget,
oversized/missing files dropped with a stderr note). The app password is read
from the macOS Keychain (never stored in plaintext or passed on the command
line). Exit codes let the caller distinguish "not set up yet" from a real
failure so it can alert appropriately:

  0  sent (or rendered, in DIGEST_RENDER_ONLY mode)
  3  not configured yet — sender/recipient unset OR no Keychain credential
  4  send failed (real failure -> caller should scream)

Configuration comes entirely from the environment (no addresses are baked in),
normally written to ~/.claude/weekly-digest.conf by the setup flow and exported
by weekly-memory-digest.sh:
  DIGEST_EMAIL_FROM        sender Gmail address           (required)
  DIGEST_EMAIL_TO          recipient address              (required)
  DIGEST_KEYCHAIN_SERVICE  Keychain item holding the app  (default below)
                           password for the sender account

Usage:  send_digest_email.py "Subject line"  < body.md
        DIGEST_RENDER_ONLY=1 send_digest_email.py < body.md   # print HTML, no send
One-time credential setup (run /session-recap:setup, or by hand):
  security add-generic-password -U -T /usr/bin/security \
    -a "$DIGEST_EMAIL_FROM" -s "$DIGEST_KEYCHAIN_SERVICE" -w
"""
import os
import re
import sys
import ssl
import html
import smtplib
import mimetypes
import subprocess
from pathlib import Path
from email.message import EmailMessage

# Config from env only — no personal defaults are baked in (this is a shareable
# plugin). DIGEST_EMAIL_FROM / DIGEST_EMAIL_TO are required; if unset the caller
# treats email as "not configured yet" (exit 3) and skips it gracefully.
SENDER = os.environ.get("DIGEST_EMAIL_FROM", "")
RECIPIENT = os.environ.get("DIGEST_EMAIL_TO", "")
KEYCHAIN_SERVICE = os.environ.get("DIGEST_KEYCHAIN_SERVICE") or "gmail-digest-app-password"

# Inline styles (Gmail strips <style> blocks, so style every element directly).
S = {
    "h1": "font-size:22px;font-weight:700;margin:0 0 16px;color:#11111f;",
    "h2": "font-size:16px;font-weight:700;margin:26px 0 8px;color:#5b3fb5;"
          "border-bottom:1px solid #eceaf6;padding-bottom:5px;",
    "h3": "font-size:14px;font-weight:700;margin:18px 0 6px;color:#11111f;",
    "ul": "margin:0 0 14px;padding-left:22px;",
    "li": "margin:0 0 7px;",
    "p": "margin:0 0 12px;",
    "code": "background:#f0eef9;padding:1px 5px;border-radius:4px;"
            "font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:13px;color:#5b3fb5;",
    "a": "color:#5b3fb5;",
    "strong": "color:#11111f;",
    "img": "max-width:100%;height:auto;border-radius:8px;border:1px solid #e6e6ef;"
           "display:block;margin:6px 0 16px;",
}

# Inline-image budget: Gmail rejects messages over ~25MB; stay well under it.
MAX_INLINE_BYTES = 10 * 1024 * 1024
IMG_MD = re.compile(r"!\[([^\]]*)\]\(([^)]+)\)")


def embed_local_images(md: str):
    """Rewrite local-path markdown images to cid: refs; return (md, attachments).

    Remote (http/https) images pass through untouched — they render as plain
    <img src> in the HTML. Local files are attached inline (CID) so the email is
    self-contained; missing files or anything past the size budget is dropped
    (the whole image line, so no broken references reach the email).
    attachments: list of (cid, bytes, maintype, subtype).
    """
    attachments = []
    budget = [MAX_INLINE_BYTES]

    def sub(m):
        alt, src = m.group(1), m.group(2).strip()
        if src.startswith(("http://", "https://", "cid:")):
            return m.group(0)
        p = Path(src).expanduser()
        if not p.is_file():
            print(f"IMAGE_SKIPPED: not found: {src}", file=sys.stderr)
            return ""
        data = p.read_bytes()
        if len(data) > budget[0]:
            print(f"IMAGE_SKIPPED: over size budget: {src}", file=sys.stderr)
            return ""
        mime, _ = mimetypes.guess_type(p.name)
        if not mime or not mime.startswith("image/"):
            print(f"IMAGE_SKIPPED: not an image type: {src}", file=sys.stderr)
            return ""
        budget[0] -= len(data)
        cid = f"img{len(attachments)}"
        attachments.append((cid, data, *mime.split("/", 1)))
        return f"![{alt}](cid:{cid})"

    return IMG_MD.sub(sub, md), attachments


def strip_frontmatter(md: str) -> str:
    """Drop a leading YAML frontmatter block (--- ... ---) if present."""
    lines = md.lstrip("\n").split("\n")
    if lines and lines[0].strip() == "---":
        for i in range(1, len(lines)):
            if lines[i].strip() == "---":
                return "\n".join(lines[i + 1:]).lstrip("\n")
    return md


def inline(text: str) -> str:
    text = html.escape(text, quote=False)
    text = re.sub(r"`([^`]+)`", rf'<code style="{S["code"]}">\1</code>', text)
    text = re.sub(r"\*\*([^*]+)\*\*", rf'<strong style="{S["strong"]}">\1</strong>', text)
    # Images before links — ![alt](src) would otherwise half-match the link rule.
    text = re.sub(r"!\[([^\]]*)\]\(([^)]+)\)", rf'<img alt="\1" src="\2" style="{S["img"]}">', text)
    text = re.sub(r"\[([^\]]+)\]\(([^)]+)\)", rf'<a style="{S["a"]}" href="\2">\1</a>', text)
    return text


def md_to_html_body(md: str) -> str:
    out, para, in_list = [], [], False

    def flush_para():
        nonlocal para
        if para:
            out.append(f'<p style="{S["p"]}">' + "<br>".join(inline(x) for x in para) + "</p>")
            para = []

    def close_list():
        nonlocal in_list
        if in_list:
            out.append("</ul>")
            in_list = False

    for raw in md.split("\n"):
        stripped = raw.strip()
        if not stripped:
            # Blank line ends a paragraph but NOT a list — the digest separates
            # bullets with blank lines, so keep them in one <ul>. The list is
            # closed lazily when a heading or paragraph line actually follows.
            flush_para(); continue
        h = re.match(r"^(#{1,4})\s+(.*)$", stripped)
        if h:
            flush_para(); close_list()
            lvl = min(len(h.group(1)), 3)
            out.append(f'<h{lvl} style="{S[f"h{lvl}"]}">{inline(h.group(2))}</h{lvl}>')
            continue
        b = re.match(r"^[-*]\s+(.*)$", stripped)
        if b:
            flush_para()
            if not in_list:
                out.append(f'<ul style="{S["ul"]}">'); in_list = True
            out.append(f'<li style="{S["li"]}">{inline(b.group(1))}</li>')
            continue
        close_list()
        para.append(stripped)
    flush_para(); close_list()
    return "\n".join(out)


def wrap_html(body_html: str) -> str:
    return (
        '<!DOCTYPE html><html><head><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width,initial-scale=1.0"></head>'
        '<body style="margin:0;padding:0;background:#f4f5f7;">'
        '<div style="max-width:680px;margin:0 auto;background:#ffffff;padding:30px 26px;'
        "font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;"
        'color:#1a1a2e;line-height:1.6;font-size:15px;">'
        f"{body_html}"
        '<hr style="border:none;border-top:1px solid #e6e6ef;margin:28px 0 12px;">'
        '<p style="font-size:12px;color:#8a8a9a;margin:0;">'
        "Generated from your Claude memories &amp; session recaps · PII-scrubbed before sending.</p>"
        "</div></body></html>"
    )


def get_password():
    try:
        out = subprocess.run(
            ["security", "find-generic-password", "-s", KEYCHAIN_SERVICE, "-w"],
            capture_output=True, text=True, check=True,
        )
        return out.stdout.strip()
    except subprocess.CalledProcessError:
        return None


def main():
    subject = sys.argv[1] if len(sys.argv) > 1 else "Weekly Review"
    md = sys.stdin.read()
    body = strip_frontmatter(md)          # plaintext fallback keeps original paths/URLs
    body_html_src, attachments = embed_local_images(body)
    html_doc = wrap_html(md_to_html_body(body_html_src))

    if os.environ.get("DIGEST_RENDER_ONLY"):
        sys.stdout.write(html_doc)
        return

    if not SENDER or not RECIPIENT:
        print("NOT_CONFIGURED: DIGEST_EMAIL_FROM / DIGEST_EMAIL_TO unset — run "
              "/session-recap:setup", file=sys.stderr)
        sys.exit(3)

    pw = get_password()
    if not pw:
        print(f"NO_CREDENTIAL: Keychain item '{KEYCHAIN_SERVICE}' not found", file=sys.stderr)
        sys.exit(3)

    msg = EmailMessage()
    msg["From"] = SENDER
    msg["To"] = RECIPIENT
    msg["Subject"] = subject
    msg.set_content(body)                       # text/plain fallback (no frontmatter)
    msg.add_alternative(html_doc, subtype="html")
    if attachments:
        html_part = msg.get_payload()[-1]       # the text/html alternative
        for cid, data, maintype, subtype in attachments:
            html_part.add_related(data, maintype=maintype, subtype=subtype, cid=f"<{cid}>")

    try:
        ctx = ssl.create_default_context()
        with smtplib.SMTP("smtp.gmail.com", 587, timeout=30) as s:
            s.starttls(context=ctx)
            s.login(SENDER, pw)
            s.send_message(msg)
    except Exception as e:  # noqa: BLE001 - any SMTP failure should surface to caller
        print(f"SEND_FAILED: {e}", file=sys.stderr)
        sys.exit(4)

    print("sent")


if __name__ == "__main__":
    main()
