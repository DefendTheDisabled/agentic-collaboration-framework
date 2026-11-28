---
name: parse-docs
description: "Convert PDF, HTML, DOCX, PPTX, XLSX, and images to Markdown with docling or MinerU OCR. Load for document-file inputs, conversion/extraction requests, or when ordinary reading fails on a non-text file."
---

# Parse Documents

Two document-to-markdown tools, each with different strengths, each installed in its own venv (Setup, below). Choose based on document type and quality needs.

## Tool Comparison

| | **Docling** | **MinerU** |
|---|---|---|
| **Package** | `docling` 2.151.1 (pinned) | `mineru` 3.0.9 (pinned) |
| **Python (tested)** | 3.14 and 3.12, in its own venv (Setup) | 3.12, in its own venv (Setup) |
| **Package Python range** | `>=3.10,<4` | `>=3.10,<3.14` |
| **Formats** | PDF, HTML, DOCX, PPTX, XLSX, images, CSV, AsciiDoc, Markdown | PDF, DOCX, images (3.0.9 skips PPTX and XLSX with a warning) |
| **PDF method** | The PDF's embedded text, with layout and table models; OCR for regions the text layer does not cover (see PDF Text and OCR). The layout model can split paragraphs on complex web-to-PDF layouts | With `-m auto` (the default), text from the PDF's text layer when MinerU's classifier finds it usable, otherwise OCR (see the pypdfium2 pin under MinerU); `-m txt` or `-m ocr` sets it. Layout, formula and table models either way (`-b pipeline`) |
| **HTML** | A saved local file's markup, with its structure (see HTML Input) | Not supported |
| **Tables** | TableFormer model | SLANet+ (ONNX) with other table models |
| **OCR** | Chosen from the available engines: the Setup install includes RapidOCR on torch; the `rapidocr` extra adds ONNX Runtime, which Docling's automatic choice can then use | PyTorch PaddleOCR models (mostly PP-OCRv5; upstream lists 109 languages) |
| **Best for** | HTML, DOCX, PPTX, XLSX, broad format coverage | PDF (especially scanned, dense text, scientific articles, SEC filings) |
| **License** | MIT | AGPL-3.0 (see Known Limitations) |

## When to Use Which

- **PDF (scanned, dense, or high-accuracy needed)** → MinerU
- **PDF (simple digital, quick conversion)** → Docling
- **HTML / web pages** → Docling (MinerU doesn't support HTML)
- **DOCX, PPTX, XLSX** → Docling
- **Images** → Either (both OCR images)
- **Scientific articles with formulas** → MinerU (has formula recognition)
- **SEC filings (HTML from EDGAR)** → Docling. An inline-XBRL filing (`.htm` with `ix:` tags) needs Docling's XBRL extra (`arelle-release`), which is not installed here; it fails with a message naming the package
- **Batch PDF processing for knowledgebase** → MinerU (pipeline backend; `-p` takes a folder)

## Docling

### Quick Start

```bash
# Linux
"<docling-venv>/bin/python" "<base directory>/scripts/parse_docs.py" "/path/to/document.pdf"
```

```powershell
# Windows (PowerShell)
& "<docling-venv>\Scripts\python.exe" "<base directory>\scripts\parse_docs.py" "C:\path\to\document.pdf"
```

Then read the `.md` file it prints with the read tool. Below, `python` stands for Docling's venv interpreter and `parse_docs.py` for the script, each by its full, quoted path as above: an activated venv does not carry from one shell call to the next.

### Usage

```bash
# Basic conversion (any supported format)
python parse_docs.py document.pdf

# Output content directly to stdout (the .md file is still written)
python parse_docs.py document.pdf --content

# Reconvert and replace this source's existing conversion, including any edits (see Output and Cache)
python parse_docs.py document.pdf --force

# PDF: docling's default options without the native-text request (see PDF Text and OCR)
python parse_docs.py scanned.pdf --ocr

# Use VLM pipeline (Granite Docling 258M model)
python parse_docs.py complex.pdf --vlm

# Keep image placeholders in output (stripped by default)
python parse_docs.py document.pdf --keep-images

# Opt in to paragraph merging and one-character line removal (see Cleanup)
python parse_docs.py document.pdf --cleanup

# HTML: omit content before the first eligible heading (see HTML Input)
python parse_docs.py page.html --trim-before-heading

# Write to a folder of your choice
python parse_docs.py document.pdf --output-dir /path/to/folder

# List supported formats
python parse_docs.py --formats
```

### Supported Formats

The wrapper accepts Docling 2.151.1's filename suffixes for the formats in the comparison table, including `.markdown` as well as `.md`. `--formats` lists the accepted suffixes. Docling still determines whether it can convert the file's contents. Docling reads `.txt` and `.text` as UTF-8 Markdown: markup in them is interpreted (`__init__` becomes bold, HTML tags are dropped, lines are joined) and other encodings are mis-decoded, and the script prints a note saying so. Reading such a file directly keeps its text exact.

### Output and Cache

Writes `<stem>.md` in a `_md` sibling folder (`/project/docs/file.pdf` → `/project/docs_md/file.md`), or in `--output-dir`, and prints `Converted: <path>`, or `Cached: <path>` when it returns an existing file. New output headers record the source name, full local path, format, options, conversion time, Docling version and a hash of the Markdown body. The options distinguish cleanup on/off and, for HTML, keeping/trimming lead text. The Docling version is not a cache key.

The six source and conversion fields must be present, and the name, full path and format must match. With matching options and an output newer than the source, the script returns that file as it stands, edits included. If options differ or the source is at least as new, it only replaces a file automatically if its body still matches the recorded hash. Older outputs without a hash can be cache hits but are not replaced automatically, including when the new defaults change their options. If replacement is blocked by an edited or unhashed body, the script exits 1 without writing; a new `--output-dir` preserves the old file, while `--force` deliberately replaces it.

A link (dangling or not), a missing or incomplete header (including a conversion from before the header recorded the path), or another source's file is refused even with `--force`. For example, `report.pdf` and `report.html` in one folder both map to `report.md`; separate output folders give them separate paths.

These checks assume a normal output folder you control. The check before writing does not reserve the path, and Windows paths are compared without letter case, so concurrent conversions, and distinct Windows sources whose paths differ only by letter case, each need an output folder of their own. `--content` prints the full Markdown, header included. The cache check reads the header's local path, so it stays in the working file; remove it from a copy you share.

### PDF Text and OCR

In Docling 2.151.1, the version Setup installs, the default and `--ocr` use the same standard PDF extraction settings, and both enable automatic region OCR; the script records a different option label for each. The script's default asks for the PDF's embedded text instead of the layout model's text (`force_backend_text`), which has no effect on standard extraction; `--ocr` drops that request. In both, OCR runs on the layout regions the text layer does not account for: regions over an image, regions with no visible embedded text (a scanned page's), and regions holding shapes the text does not explain. Neither forces full-page OCR or replaces a broken text layer. `--vlm` reads pages with its vision model instead.

### HTML Input

The script takes a saved local HTML file, not a URL, and does not run the page's scripts: text a page builds with JavaScript is absent unless the saved markup itself contains it. Docling 2.151.1 parses that markup; it does not render the page as a browser would. It omits the `<title>`, scripts, `noscript`, styles, inert templates and the elements it recognizes as hidden (the `hidden` attribute, some inline styles and ARIA markers). The wrapper keeps lead text by default. With `--trim-before-heading`, Docling treats material before the first heading it recognizes (an `h1`–`h6` that is not inside a table, a definition list or a `<ul>`/`<ol>` item, and not hidden) as page furniture and omits it; with no such heading, that rule does not apply. `--keep-before-heading` selects the default and, given with `--trim-before-heading`, takes precedence, as `--no-cleanup` does over `--cleanup`. Page chrome present in the markup can remain.

### Cleanup

The default skips cleanup; `--no-cleanup` still selects that behavior. On any converted format, `--cleanup` applies these heuristics to the Markdown Docling exports:

- Merges a block that ends without sentence punctuation into a following block that starts lowercase (for paragraphs the PDF layout model split)
- Deletes standalone one-character lines other than digits and `# - * > |` (for OCR noise; a genuine one-letter line is deleted too)
- Repeats until stable

`<!-- image -->` placeholders are stripped unless `--keep-images`, with or without cleanup.

### Script Location

`scripts/parse_docs.py` in this skill's base directory (`<base directory>` above; the skill's load output names it)

## MinerU

These are MinerU 3.x commands, for `mineru` 3.0.9 (Setup). MinerU 4 (2026-09-16) replaced this CLI and `mineru.json`, and a plain `pip install -U mineru` installs 4.x, with which this skill's conversion commands do not work. Setup also pins pypdfium2 at 4.30.0. MinerU 3.0.9 accepts any version from 4.30.0 up, and without the pin pip now installs 5.10.1. With 5.10.1, MinerU's PDF classifier fails when it checks a sampled page that has an image, and logs `ERROR ... Failed to classify PDF with hybrid strategy: 'PdfImage' object has no attribute 'get_pos'`. `-m auto` then OCRs the whole PDF even when it has a usable text layer, and the conversion still succeeds. In a fresh install without the pin, this dropped ligatures ("atention", "fi xed") that the pinned install's output does not drop. On a venv with 5.10.1, two settings avoid the error: `MINERU_PDF_CLASSIFY_STRATEGY=legacy` selects MinerU's older classifier, and `-m txt` skips classification, for a PDF with a usable text layer.

### Quick Start

```bash
# Linux
"<mineru-venv>/bin/mineru" -p "/path/to/document.pdf" -o "/path/to/output_dir" -b pipeline
```

```powershell
# Windows (PowerShell)
& "<mineru-venv>\Scripts\mineru.exe" -p "C:\path\to\document.pdf" -o "C:\path\to\output_dir" -b pipeline
```

Below, `mineru` stands for that executable by its full, quoted path.

### Usage

```bash
# Pipeline backend (traditional OCR + layout — recommended for most PDFs)
mineru -p document.pdf -o ./output -b pipeline

# Default backend, hybrid-auto-engine (no -b): runs the VLM model with the pipeline models,
# so run locally it needs a supported GPU and a compatible engine build (Setup, Known Limitations)
mineru -p document.pdf -o ./output

# OCR language: ch by default; -l en for English (pipeline and hybrid backends)
mineru -p document.pdf -o ./output -b pipeline -l en

# Process a folder: its top-level PDFs, images and DOCX files
mineru -p /path/to/pdf_directory/ -o ./output -b pipeline
```

### Output Structure

MinerU creates a subdirectory per document:
```
output_dir/
  document_name/
    auto/
      document_name.md          ← the markdown output
      document_name_layout.pdf  ← visual layout debug
      document_name_middle.json ← structured intermediate data
      document_name_model.json  ← model predictions
```

`auto/` is the `-b pipeline` folder, named for the parse method `-m` (`auto` by default, `txt` or `ocr`); the default hybrid backend writes `hybrid_<method>/` (`hybrid_auto/`), the `vlm-*` backends `vlm/`, and DOCX input `office/`. In a folder run, MinerU can rename a document whose name collides with another's or is too long, so take each folder name from its output.

### From Python

Call the CLI; MinerU's in-process Python API differs between releases.

```python
import subprocess
MINERU = r"<mineru-venv>\Scripts\mineru.exe"  # Linux: "<mineru-venv>/bin/mineru"
subprocess.run([MINERU, "-p", "input.pdf", "-o", "output_dir", "-b", "pipeline"], check=True)
# Markdown: output_dir/input/auto/input.md
```

### Known Limitations

- **VLM and hybrid backends**: run locally, `hybrid-auto-engine` (the default) and `vlm-auto-engine` need a supported GPU and a compatible engine build (Setup); on a CPU-only machine use `-b pipeline`. The `*-http-client` backends can instead use an inference server you supply. On Windows, MinerU uses LMDeploy when it can import it; for LMDeploy's TurboMind backend on an RTX 50-series (Blackwell) GPU, use a Blackwell-capable build, such as the matching CUDA 12.8 wheel published with LMDeploy 0.11.1.
- **Formats**: PDF, images and DOCX. HTML, PPTX and XLSX go to docling (3.0.9 skips PPTX and XLSX with a warning).
- **AGPL-3.0** (3.0.9's licence file and licence field; its package classifier says Apache): running MinerU, modified or not, and converting documents with it carry no condition; its output is covered only if that output's own content is a covered work (§2). Conditions apply to conveying copies of MinerU (§§4–6) and to offering a modified version to users over a network (§13).

## Setup

Give each tool its own venv, made with a supported Python (Tool Comparison), and run every later command with that venv's own executables by full, quoted path: `<venv>/bin/...` on Linux, `<venv>\Scripts\...` on Windows. Angle brackets mark placeholders to replace. The examples use Python 3.12. On Windows without the `py` launcher, use the full path of a Python 3.12 interpreter. On Linux, if 3.12 is not installed, use another supported Python, or install 3.12 by your distribution's supported method, and use the same interpreter in each command. If `venv` reports that `ensurepip` is missing, install the venv package for that interpreter: `python3.12-venv` on Ubuntu 24.04, or `python3-venv` for the distribution's default Python on Debian and Ubuntu.

**Docling**, pinned to 2.151.1, which includes the fixes for the published resource-exhaustion advisories on HTML input (fixed in 2.131.0) and on XLSX and AsciiDoc input (fixed in 2.151.1). To use a later release, check it first with this skill's script and a new output folder.

```bash
# Linux
python3.12 -m venv "<docling-venv>"
"<docling-venv>/bin/python" -m pip install "docling==2.151.1"
```

```powershell
# Windows (PowerShell)
py -3.12 -m venv "<docling-venv>"
& "<docling-venv>\Scripts\python.exe" -m pip install "docling==2.151.1"
```

Install it in a new venv. Docling 2.151.1 is a small package over `docling-slim`, which holds the code at the same `docling/...` paths, so an in-place upgrade from a docling release before 2.151 can leave the package incomplete: pip's removal of the old release deletes files `docling-slim` has just written, and imports fail. If you upgraded in place, repair it in the same venv with `-m pip install --force-reinstall --no-deps "docling-slim==2.151.1"`.

`--vlm` also needs the `vlm` extra at the same version: `-m pip install "docling[vlm]==2.151.1"`.

**MinerU**, pinned to 3.0.9, since MinerU 4 replaced this skill's commands, with pypdfium2 pinned to 4.30.0, which MinerU's PDF classifier needs (MinerU, above). Start with `mineru[core]` and `-b pipeline`, the supported route on a CPU-only machine. For the VLM and hybrid backends on a GPU, install `"mineru[all]==3.0.9" "pypdfium2==4.30.0"` instead, which adds vLLM (Linux) or LMDeploy (Windows), and follow that engine's wheel and driver requirements.

```bash
# Linux
python3.12 -m venv "<mineru-venv>"
"<mineru-venv>/bin/python" -m pip install "mineru[core]==3.0.9" "pypdfium2==4.30.0"
"<mineru-venv>/bin/mineru" --version
```

```powershell
# Windows (PowerShell)
py -3.12 -m venv "<mineru-venv>"
& "<mineru-venv>\Scripts\python.exe" -m pip install "mineru[core]==3.0.9" "pypdfium2==4.30.0"
& "<mineru-venv>\Scripts\mineru.exe" --version
```

**torch**: pip's default Windows x64 torch is CPU-only; its default Linux x64 torch includes CUDA libraries, with or without a GPU. For a CPU-only torch on Linux, install `torch` and `torchvision` from PyTorch's CPU index into the venv before the converter (`-m pip install torch torchvision --index-url https://download.pytorch.org/whl/cpu`). For an NVIDIA GPU on Windows, install CUDA builds of `torch` and `torchvision` into the venv with the command pytorch.org/get-started/locally gives for your CUDA version, at versions the converter accepts. Check in the same venv: `-c "import torch; print(torch.__version__, torch.cuda.is_available())"`.

**Models**: MinerU fetches the models it needs on first use from Hugging Face (the default) or ModelScope, as `MINERU_MODEL_SOURCE` selects; `local` reads existing model folders named by `models-dir` in `mineru.json` and downloads nothing. Docling's layout and table models come from Hugging Face; its OCR engine can fetch separate files of its own. The Hugging Face cache is `HF_HUB_CACHE` if set, else the legacy `HUGGINGFACE_HUB_CACHE`, else `<HF_HOME>/hub`; `HF_HOME` defaults to `huggingface` under `XDG_CACHE_HOME`, or under `~/.cache` (`~` is `%USERPROFILE%` on Windows), and also holds Hub tokens. Setting `HF_HUB_CACHE` in the converter's environment before it starts moves the Hub's model files alone, not other engines' caches. Disk use measured on 2026-11-20, not download totals: in one Windows run on the CPU (Docling 2.151.1; MinerU 3.0.9 `[all]` with `-b pipeline`), Hugging Face's cache held 1.03 GiB for MinerU and 0.49 GiB for Docling after first use, pip's cache 0.91 GiB, and the two venvs 3.97 GiB; in one Linux run with CUDA torch and `[all]`, pip's cache held 8.08 GiB and the two venvs 16.96 GiB. With `[core]` on the same Windows machine, pip chose torch 2.15.0 and no engine, the MinerU venv took 1.56 GiB, and the pipeline gave the same Markdown as under `[all]`. `mineru-models-download -m pipeline` fetches the full pipeline set, 2.42 GiB; MinerU's VLM models are a separate set of about 2.2 GiB. On Windows a first MinerU model download can stop with `OSError: [WinError 1314]` when Hugging Face tries to create a symlink; running the same command again in the same cache continued it in these runs. If it keeps failing, enable Windows Developer Mode, which lets an ordinary account create symlinks.

**MinerU config**: `mineru.json`, not needed for the default Hugging Face source. It is read from the user home, or from the absolute path in `MINERU_TOOLS_CONFIG_JSON`. `mineru-models-download` (an optional prefetch) creates or updates it, and replaces a file below config version 1.3.1 with MinerU's current online template; to keep an existing file, point `MINERU_TOOLS_CONFIG_JSON` at a new one first.

**GPU or CPU**:
- Docling's layout and table models use a CUDA GPU when the venv's torch has one. Docling chooses its OCR engine from those available: the base install includes RapidOCR with torch, and `-m pip install "docling[rapidocr]==2.151.1"` in the same venv adds ONNX Runtime, which the automatic choice can then use; whether OCR runs on the CPU or a GPU depends on the engine and its build. Leave `DOCLING_DEVICE` at `auto` for device detection (the CPU when no supported accelerator is found), or set `cpu`; an explicit GPU request (`cuda`, `cuda:N`, `mps`, `xpu`) that is not available fails, so retry with `auto` or `cpu`.
- MinerU's `-b pipeline` runs on the CPU, or on an NVIDIA Volta-or-later GPU with at least 4 GB VRAM. MinerU 3.0.9's guide lists the default hybrid backend and `vlm-auto-engine` as needing such a GPU with at least 8 GB VRAM, and as unsupported on the CPU alone; it asks for at least 16 GB RAM (32 GB recommended) and 20 GB of disk. `MINERU_DEVICE_MODE=cpu` makes the pipeline backend use the CPU.

## Workflow for Document Reading

1. **Identify document type and quality needs**
2. **Choose tool**: MinerU for PDFs needing high OCR accuracy, docling for everything else
3. **Run conversion** with the shell tool
4. **Read the .md file** it names with the `read` tool
5. **Proceed with analysis**

### Example: PDF with MinerU

```
Step 1: Convert
  shell: mineru -p "/path/to/scan.pdf" -o "/path/to/output" -b pipeline
  
Step 2: Read
  read: /path/to/output/scan/auto/scan.md
```

### Example: HTML with Docling

```
Step 1: Convert a saved local file (see HTML Input) into a new folder
  shell: python <base directory>/scripts/parse_docs.py "/path/to/page.html" --output-dir "/path/to/page_md_new"

Step 2: Read the path it prints
  read: /path/to/page_md_new/page.md
```
