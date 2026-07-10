from __future__ import annotations

import json
import re
from pathlib import Path

from pypdf import PdfReader


PDF_PATH = Path(r"D:\2024\2025上半年\论文\新建文件夹\GACBS.pdf")
OUT_TXT = Path("GACBS_extracted.txt")
OUT_DEFAULT_TXT = Path("GACBS_default_extracted.txt")
OUT_JSON = Path("GACBS_paragraphs.json")


def normalize_page_text(text: str) -> str:
    text = text.replace("\r\n", "\n").replace("\r", "\n")
    text = re.sub(r"[ \t]+", " ", text)
    text = re.sub(r"\n{3,}", "\n\n", text)
    return text.strip()


def dehyphenate(text: str) -> str:
    return re.sub(r"(\w)-\n(\w)", r"\1\2", text)


def join_wrapped_lines(block: str) -> str:
    lines = [line.strip() for line in block.splitlines()]
    out: list[str] = []
    for line in lines:
        if not line:
            if out and out[-1] != "":
                out.append("")
            continue
        if not out or out[-1] == "":
            out.append(line)
            continue
        prev = out[-1]
        if re.search(r"[\.\?\!\:\;]\s*(?:\[\d+\])?$", prev) or re.match(
            r"^(Abstract|Keywords|I\.|II\.|III\.|IV\.|V\.|VI\.|[A-Z]\.)\b", line
        ):
            out.append(line)
        else:
            out[-1] = f"{prev} {line}"
    return "\n".join(out)


def split_paragraphs(text: str) -> list[str]:
    text = dehyphenate(text)
    text = join_wrapped_lines(text)
    raw = re.split(r"\n\s*\n|\n(?=(?:Abstract|Keywords|I\.|II\.|III\.|IV\.|V\.|VI\.|[A-Z]\.)\b)", text)
    paragraphs = []
    for para in raw:
        para = re.sub(r"\s+", " ", para).strip()
        if not para:
            continue
        paragraphs.append(para)
    return paragraphs


def main() -> None:
    reader = PdfReader(str(PDF_PATH))
    pages = []
    default_pages = []
    for idx, page in enumerate(reader.pages, 1):
        text = page.extract_text(extraction_mode="layout") or page.extract_text() or ""
        pages.append(f"===== PAGE {idx} =====\n{normalize_page_text(text)}")
        default_text = page.extract_text() or ""
        default_pages.append(f"===== PAGE {idx} =====\n{normalize_page_text(default_text)}")
    full_text = "\n\n".join(pages)
    OUT_TXT.write_text(full_text, encoding="utf-8")
    default_full_text = "\n\n".join(default_pages)
    OUT_DEFAULT_TXT.write_text(default_full_text, encoding="utf-8")

    paragraphs = split_paragraphs(default_full_text)
    OUT_JSON.write_text(
        json.dumps({"source": str(PDF_PATH), "pages": len(reader.pages), "paragraphs": paragraphs}, ensure_ascii=False, indent=2),
        encoding="utf-8",
    )
    print(
        f"pages={len(reader.pages)} paragraphs={len(paragraphs)} "
        f"layout_txt={OUT_TXT} default_txt={OUT_DEFAULT_TXT} json={OUT_JSON}"
    )


if __name__ == "__main__":
    main()
