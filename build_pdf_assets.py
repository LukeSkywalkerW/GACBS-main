from pathlib import Path
import pypdfium2 as pdfium

SOURCE = Path(r"D:\2024\2025上半年\2026上半年\青教赛\16384-AAAI26.NiY-MS.pdf")
OUT = Path("16384-AAAI26.NiY-MS_reader/assets")
OUT.mkdir(parents=True, exist_ok=True)

# Coordinates are in PDF points (612 x 792); crops contain only the visual/table.
CROPS = {
    "fig1.png": (0, (312, 496, 558, 608)),
    "fig2.png": (3, (48, 44, 300, 172)),
    "fig3.png": (3, (314, 392, 568, 492)),
    "fig4.png": (6, (48, 48, 570, 250)),
    "table1.png": (5, (320, 410, 570, 485)),
    "table2.png": (6, (300, 470, 580, 675)),
}

doc = pdfium.PdfDocument(str(SOURCE))
for name, (page_index, (x0, y0, x1, y1)) in CROPS.items():
    page = doc[page_index]
    scale = 3
    bitmap = page.render(scale=scale)
    image = bitmap.to_pil()
    crop = image.crop((int(x0 * scale), int(y0 * scale), int(x1 * scale), int(y1 * scale)))
    crop.save(OUT / name, optimize=True)
print(f"Wrote {len(CROPS)} assets to {OUT}")
