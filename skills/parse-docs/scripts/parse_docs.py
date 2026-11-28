#!/usr/bin/env python3
"""
Document parser using docling — converts documents to markdown.

Supports: PDF, HTML, DOCX, PPTX, XLSX, images, CSV, AsciiDoc, Markdown
Features: docling's layout and table models (on CUDA when torch has it), OCR of page images,
an output cache checked against the source and options that produced it

Usage:
    python parse_docs.py <file_path> [options]
    python parse_docs.py <file_path> --content     # Print markdown to stdout
    python parse_docs.py <file_path> --ocr         # PDF: docling's default options, without the native-text request
    python parse_docs.py <file_path> --vlm         # Use VLM pipeline (AI vision model)
    python parse_docs.py <file_path> --force       # Reconvert and replace a recognized same-source output
    python parse_docs.py <file_path> --cleanup     # Opt in to paragraph merging and one-character line removal
    python parse_docs.py <file_path> --trim-before-heading  # HTML: omit text before the first eligible heading
    python parse_docs.py --formats                 # List supported formats

Examples:
    python parse_docs.py document.pdf
    python parse_docs.py page.html --content
    python parse_docs.py complex.pdf --vlm
    python parse_docs.py report.docx --output-dir /custom/path
"""

import sys
import os
import re
import argparse
import hashlib
from pathlib import Path
from datetime import datetime
from typing import BinaryIO, Optional

# Ensure UTF-8 output on Windows (avoids charmap codec errors with Unicode filenames)
if sys.platform == "win32":
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    sys.stderr.reconfigure(encoding="utf-8", errors="replace")

# Docling 2.151.1's docling.datamodel.base_models.FormatToExtensions for this
# wrapper's formats, lowercased (rmd/Rmd). Keep --formats and cache hits import-free.
_FORMAT_EXTENSIONS = {
    "PDF": ("pdf",),
    "HTML": ("html", "htm", "xhtml"),
    "DOCX": ("docx", "dotx", "docm", "dotm"),
    "PPTX": ("pptx", "potx", "ppsx", "pptm", "potm", "ppsm"),
    "XLSX": ("xlsx", "xlsm", "xltx", "xltm"),
    "CSV": ("csv",),
    "Markdown": ("md", "markdown", "txt", "text", "qmd", "rmd"),
    "AsciiDoc": ("adoc", "asciidoc", "asc"),
    "Image": ("jpg", "jpeg", "png", "tif", "tiff", "bmp", "webp", "gif"),
}
SUPPORTED_EXTENSIONS = {
    f".{ext}": fmt for fmt, extensions in _FORMAT_EXTENSIONS.items() for ext in extensions
}


class OutputConflict(Exception):
    """The existing destination cannot be used for this conversion."""


# Sentence-ending punctuation: indicates a natural paragraph break follows
_SENTENCE_END = re.compile(r'[.!?:;»"\'\)]\s*$')
# Lines that start structural markdown elements — never merge into these
_STRUCTURAL_START = re.compile(r'^(\s*(#{1,6}\s|[-*+]\s|\d+[.)]\s|>\s|```|\|)|$)')
# Timestamp pattern found in social media / web-to-PDF content — never merge from/into these
_HAS_TIMESTAMP = re.compile(r'\d+[dhms]\s+ago', re.IGNORECASE)
# Short UI/meta lines that should not participate in merges
_UI_META_LINE = re.compile(
    r'^\s*('
    r'Reply|Share|Upvote|Downvote|Report|Save|Edit|Edits|Joined'
    r'|Created?\s|Public|Show more|Sort by:?\s*|Best|New|Top|Controversial|Old|Q&A'
    r'|Search Comments|OP|\[Create\]'
    r'|u/\w+'
    r')\s*$',
    re.IGNORECASE,
)


def merge_split_paragraphs(text: str) -> str:
    """
    Merge paragraphs that were split by the layout model at visual line boundaries.

    Detects patterns where:
    - Block A ends without sentence-ending punctuation
    - One or more blank line separators
    - Block B starts with a lowercase letter (continuation)

    Skips UI/meta lines (Reply, Share, timestamps, usernames) to avoid false merges.
    Also removes standalone one-character lines (meant for OCR artifacts; a genuine
    one-letter line is removed too). Applies to any format when --cleanup is set.
    """
    lines = text.split("\n")
    result = []
    i = 0
    while i < len(lines):
        line = lines[i]

        # Remove single-char OCR noise (e.g., "O", "脑" from UI elements)
        # Keep markdown structural chars (#, -, *, >, |) and digits
        stripped = line.strip()
        if len(stripped) == 1 and stripped not in "#-*>|0123456789":
            i += 1
            continue

        # Check for split paragraph pattern:
        # current line (non-empty, no sentence-end, not UI/timestamp) → blank lines → continuation (lowercase)
        if (
            stripped
            and not _SENTENCE_END.search(stripped)
            and not _STRUCTURAL_START.match(stripped)
            and not _UI_META_LINE.match(stripped)
            and not _HAS_TIMESTAMP.search(stripped)
        ):
            # Look ahead past blank lines and single-char noise for a lowercase continuation
            j = i + 1
            while j < len(lines):
                peek = lines[j].strip()
                if peek == "" or (len(peek) == 1 and peek not in "#-*>|0123456789"):
                    j += 1
                    continue
                break
            next_stripped = lines[j].strip() if j < len(lines) else ""
            if (
                j > i + 1  # at least one blank line skipped
                and next_stripped
                and next_stripped[0].islower()
                and not _STRUCTURAL_START.match(next_stripped)
                and not _UI_META_LINE.match(next_stripped)
                and not _HAS_TIMESTAMP.search(next_stripped)
            ):
                # Merge: join current line with continuation, skip blank lines between
                result.append(line.rstrip() + " " + next_stripped)
                i = j + 1
                continue

        result.append(line)
        i += 1

    merged = "\n".join(result)

    # The merge may expose new merge opportunities (e.g., merging A+B creates a line
    # that now ends without punctuation before C). Iterate until stable.
    if merged != text:
        return merge_split_paragraphs(merged)
    return merged


def get_mirror_path(source_path: Path, output_dir: Optional[Path] = None) -> Path:
    """
    Calculate the mirror path for a source file.

    If output_dir is specified, use it directly.
    Otherwise, create a _md sibling directory next to the source's parent.

    Example:
        /project/docs/file.pdf   -> /project/docs_md/file.md
        /project/pages/page.html -> /project/pages_md/page.md

    The name keys on the stem only: file.pdf and file.html in one folder share
    file.md, so existing_output() checks whose conversion a file at this path is.
    """
    if output_dir is not None:
        return output_dir / (source_path.stem + ".md")

    parent = source_path.parent
    mirror_dir = parent.parent / f"{parent.name}_md"
    return mirror_dir / (source_path.stem + ".md")


_HEADER_START = "<!--\nSource: "
_HEADER_END = re.compile(rb"(?:\r\n|[\r\n])-->")
_BODY_HASH = "Body SHA256"


def _read_header(stream: BinaryIO) -> tuple[dict[str, str], bytes]:
    """Return the opening header fields and body bytes already read past it."""
    # Allow up to four bytes per character from the old 4096-character probe.
    initial = stream.read(4 * 4096)
    end = _HEADER_END.search(initial)
    if end is None:
        return {}, b""
    head = initial[:end.start()].decode("utf-8", errors="replace")
    head = head.replace("\r\n", "\n").replace("\r", "\n")
    if not head.startswith(_HEADER_START):
        return {}, b""
    fields = {}
    for line in head[len("<!--\n"):].split("\n"):
        key, sep, value = line.partition(": ")
        if sep:
            fields[key] = value
    return fields, initial[end.end():]


def _same_path(a: str, b: Path) -> bool:
    return os.path.normcase(a) == os.path.normcase(str(b))


_HEADER_FIELDS = ("Source", "Path", "Format", "Options", "Converted", "Tool")


def existing_output(md_path: Path, source_path: Path, format_type: str, options: str,
                    *, force: bool = False, writing: bool = False) -> str:
    """
    Classify what md_path holds for this source and these options:
      'absent'      nothing there
      'current'     this source's conversion with these options, newer than the source;
                    only usable when reading the cache, not when force or writing is set
      'replaceable' a matching source header and a matching body hash (or explicit force)
      'legacy'      a matching source header with no body hash when replacement is needed
      'edited'      a matching source header but no match to the recorded body hash when
                    replacement is needed
      'other'       a link (dangling or not), a missing or incomplete source header, or a
                    conversion of another source; force does not waive this check
    """
    if os.path.islink(md_path):
        # exists() follows links, so a dangling link would read as absent and the write
        # would create its target outside the output folder
        return "other"
    if not md_path.exists():
        return "absent"
    try:
        with md_path.open("rb") as stream:
            header, body_start = _read_header(stream)
            if (
                any(field not in header for field in _HEADER_FIELDS)
                or header["Source"] != source_path.name
                or header["Format"] != format_type
                or not _same_path(header["Path"], source_path)
            ):
                return "other"
            if force:
                return "replaceable"
            if (not writing and header["Options"] == options
                    and md_path.stat().st_mtime > source_path.stat().st_mtime):
                return "current"
            expected = header.get(_BODY_HASH)
            if expected is None:
                return "legacy"
            if not re.fullmatch(r"[0-9a-f]{64}", expected):
                return "edited"
            digest = hashlib.sha256(body_start)
            for chunk in iter(lambda: stream.read(65536), b""):
                digest.update(chunk)
            return "replaceable" if digest.hexdigest() == expected else "edited"
    except OSError:
        return "other"


def options_label(format_type: str, use_ocr: bool, use_vlm: bool, keep_images: bool,
                  cleanup: bool, keep_before_heading: bool) -> str:
    """The options that shape this format's output, as recorded in the header."""
    flags = []
    if format_type == "PDF" and use_vlm:
        flags.append("vlm")
    elif format_type == "PDF" and use_ocr:
        flags.append("ocr")
    if format_type == "HTML":
        flags.append("keep-before-heading" if keep_before_heading else "trim-before-heading")
    if keep_images:
        flags.append("keep-images")
    flags.append("cleanup" if cleanup else "no-cleanup")
    return ", ".join(flags)


def _require_writable(md_path: Path, source_path: Path, state: str) -> None:
    if state in ("absent", "replaceable"):
        return
    if state in ("legacy", "edited"):
        reason = ("has no recorded body hash" if state == "legacy"
                  else "does not match its recorded body hash")
        raise OutputConflict(
            f"{md_path} needs reconverting (its recorded options differ from this call's, or the source "
            f"is at least as new) but {reason}; it may contain edits and nothing was written. It can still "
            "be read as it is. Use a new --output-dir to keep it, or --force to deliberately replace it."
        )
    raise OutputConflict(
        f"{md_path} exists and is not a recognized conversion of {source_path} (it is a link, "
        "cannot be read, or lacks a complete matching source header); nothing was written. "
        "Use a new --output-dir."
    )


def convert_document(
    source_path: str | Path,
    output_dir: Optional[Path] = None,
    force: bool = False,
    use_ocr: bool = False,
    use_vlm: bool = False,
    keep_images: bool = False,
    cleanup: bool = False,
    keep_before_heading: bool = True,
) -> tuple[Path, str, bool]:
    """
    Convert a document to markdown using docling.

    Args:
        source_path: Path to the source document
        output_dir: Optional custom output directory
        force: If True, reconvert a recognized same-source output regardless of body hash or age
        use_ocr: PDF only: docling's default options, without the native-text request
        use_vlm: Use VLM pipeline for advanced AI document understanding (PDF only)
        keep_images: If True, keep <!-- image --> placeholders in output
        cleanup: If True, run paragraph merging and one-character line removal
        keep_before_heading: HTML only: keep text before the first heading

    Returns:
        Tuple of (output_path, markdown_content, cached): cached is True when an existing
        conversion was returned without converting

    Raises:
        OutputConflict: the destination is unrecognized or cannot be replaced safely
        without force (see existing_output); it is left unchanged.
    """
    source_path = Path(source_path).resolve()

    if not source_path.exists():
        raise FileNotFoundError(f"File not found: {source_path}")

    ext = source_path.suffix.lower()
    format_type = SUPPORTED_EXTENSIONS.get(ext)
    if format_type is None:
        raise ValueError(
            f"Unsupported format: {ext or '(no filename suffix)'} is not mapped for this wrapper. "
            "Use --formats to list accepted suffixes."
        )
    if ext in (".txt", ".text"):
        print(f"Note: Docling reads {source_path.name} as UTF-8 Markdown, so markup in it is interpreted "
              "and other encodings are mis-decoded; reading the file directly keeps its text exact.",
              file=sys.stderr)
    md_path = get_mirror_path(source_path, output_dir)
    options = options_label(format_type, use_ocr, use_vlm, keep_images, cleanup, keep_before_heading)

    # Check what the output path already holds
    state = existing_output(md_path, source_path, format_type, options, force=force)
    if state == "current":
        content = md_path.read_text(encoding="utf-8")
        return md_path, content, True
    _require_writable(md_path, source_path, state)

    # Import docling (deferred to avoid startup cost when cache hits)
    from docling.document_converter import DocumentConverter

    converter_kwargs = {}

    # Configure PDF-specific pipelines
    if format_type == "PDF" and use_vlm:
        from docling.datamodel.base_models import InputFormat
        from docling.document_converter import PdfFormatOption
        from docling.pipeline.vlm_pipeline import VlmPipeline

        converter_kwargs["format_options"] = {
            InputFormat.PDF: PdfFormatOption(pipeline_cls=VlmPipeline)
        }
        print("Using VLM pipeline (Granite Docling model)...", file=sys.stderr)
    elif format_type == "PDF" and use_ocr:
        from docling.datamodel.base_models import InputFormat
        from docling.datamodel.pipeline_options import PdfPipelineOptions
        from docling.document_converter import PdfFormatOption

        pipeline_options = PdfPipelineOptions()
        pipeline_options.do_ocr = True  # docling's default; OCR covers page images
        converter_kwargs["format_options"] = {
            InputFormat.PDF: PdfFormatOption(pipeline_options=pipeline_options)
        }
        print("Docling default PDF options (OCR of regions the text layer does not cover)...", file=sys.stderr)
    elif format_type == "PDF":
        # Default PDF: request the PDF's embedded text instead of the layout model's
        # text segmentation, which can split paragraphs on web-to-PDF pages. Docling's
        # standard PDF pipeline does not read force_backend_text (checked at runtime in
        # 2.88.0 and 2.151.1), so this gives the same result as its defaults and --ocr.
        from docling.datamodel.base_models import InputFormat
        from docling.datamodel.pipeline_options import PdfPipelineOptions
        from docling.document_converter import PdfFormatOption

        pipeline_options = PdfPipelineOptions()
        pipeline_options.force_backend_text = True
        converter_kwargs["format_options"] = {
            InputFormat.PDF: PdfFormatOption(pipeline_options=pipeline_options)
        }
    elif format_type == "HTML":
        # Docling's HTML backend treats everything before the first heading as page
        # furniture, which the Markdown export leaves out; keep it as body text.
        from docling.datamodel.backend_options import HTMLBackendOptions
        from docling.datamodel.base_models import InputFormat
        from docling.document_converter import HTMLFormatOption

        converter_kwargs["format_options"] = {
            InputFormat.HTML: HTMLFormatOption(
                backend_options=HTMLBackendOptions(infer_furniture=not keep_before_heading)
            )
        }

    # Convert
    print(f"Converting {source_path.name} ({format_type})...", file=sys.stderr)
    converter = DocumentConverter(**converter_kwargs)
    result = converter.convert(str(source_path))

    # Export to markdown with optimized settings:
    # - image_placeholder='': removes <!-- image --> noise (UI elements, avatars, icons)
    # - traverse_pictures=True: recovers text the layout model placed inside picture items
    export_kwargs = {"traverse_pictures": True}
    if not keep_images:
        export_kwargs["image_placeholder"] = ""
    content = result.document.export_to_markdown(**export_kwargs)

    # Post-process: merge paragraphs split by layout model at visual line boundaries
    if cleanup:
        content = merge_split_paragraphs(content)

    # Hash the exact UTF-8 bytes after the closing comment, including the blank
    # separator; pin LF when writing so Windows does not change the hashed bytes.
    body = "\n\n" + content
    header = (
        "<!--\n"
        f"Source: {source_path.name}\n"
        f"Path: {source_path}\n"
        f"Format: {format_type}\n"
        f"Options: {options}\n"
        f"Converted: {datetime.now().isoformat()}\n"
        f"Tool: docling {_get_docling_version()}\n"
        f"{_BODY_HASH}: {hashlib.sha256(body.encode('utf-8')).hexdigest()}\n"
        "-->"
    )
    content = header + body

    # Recheck identity and body before writing; even a current file is vulnerable
    # to edits made during the conversion. This does not reserve the path.
    state = existing_output(md_path, source_path, format_type, options, force=force, writing=True)
    _require_writable(md_path, source_path, state)
    md_path.parent.mkdir(parents=True, exist_ok=True)
    md_path.write_text(content, encoding="utf-8", newline="\n")

    return md_path, content, False


def _get_docling_version() -> str:
    """Get installed docling version."""
    try:
        from importlib.metadata import version
        return version("docling")
    except Exception:
        return "unknown"


def main():
    parser = argparse.ArgumentParser(
        description="Convert documents to Markdown using docling",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=__doc__,
    )
    parser.add_argument("file_path", nargs="?", help="Path to the document file")
    parser.add_argument("--output-dir", "-o", help="Custom output directory")
    parser.add_argument("--force", "-f", action="store_true",
                        help="Reconvert and replace a recognized same-source output even if current, "
                             "edited or missing a body hash")
    parser.add_argument("--content", "-c", action="store_true", help="Print markdown content to stdout")
    parser.add_argument("--ocr", action="store_true",
                        help="PDF only: docling's default options, without the native-text request; "
                             "OCR of regions the text layer does not cover is on either way, and "
                             "neither forces full-page OCR")
    parser.add_argument("--vlm", action="store_true", help="Use VLM pipeline for AI document understanding (PDF only)")
    parser.add_argument("--keep-images", action="store_true", help="Keep <!-- image --> placeholders in output")
    parser.add_argument("--cleanup", action="store_true",
                        help="Apply paragraph merging and one-character line removal (off by default)")
    parser.add_argument("--no-cleanup", action="store_true",
                        help="Skip cleanup (the default); takes precedence over --cleanup")
    parser.add_argument("--trim-before-heading", action="store_true",
                        help="HTML only: omit material before the first eligible heading")
    parser.add_argument("--keep-before-heading", action="store_true",
                        help="Keep HTML lead text (the default); takes precedence over --trim-before-heading")
    parser.add_argument("--formats", action="store_true", help="List supported formats and exit")

    args = parser.parse_args()

    if args.formats:
        print("Supported formats:")
        for fmt, extensions in sorted(_FORMAT_EXTENSIONS.items()):
            print(f"  {fmt}: {', '.join('.' + ext for ext in extensions)}")
        return

    if args.file_path is None:
        parser.error("the following arguments are required: file_path")

    try:
        output_dir = Path(args.output_dir) if args.output_dir else None
        md_path, content, cached = convert_document(
            Path(args.file_path),
            output_dir=output_dir,
            force=args.force,
            use_ocr=args.ocr,
            use_vlm=args.vlm,
            keep_images=args.keep_images,
            cleanup=args.cleanup and not args.no_cleanup,
            keep_before_heading=args.keep_before_heading or not args.trim_before_heading,
        )

        if args.content:
            print(content)
        else:
            print(f"{'Cached' if cached else 'Converted'}: {md_path}")

    except OutputConflict as e:
        print(f"ERROR: {e}", file=sys.stderr)
        sys.exit(1)
    except FileNotFoundError as e:
        print(f"ERROR: {e}", file=sys.stderr)
        sys.exit(1)
    except ValueError as e:
        print(f"ERROR: {e}", file=sys.stderr)
        sys.exit(1)
    except Exception as e:
        print(f"ERROR: Conversion failed: {e}", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
