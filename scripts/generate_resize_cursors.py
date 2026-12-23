"""Generate matching transparent 32-point SVG/PDF resize cursors."""
from pathlib import Path
from reportlab.pdfgen.canvas import Canvas

ROOT = Path(__file__).resolve().parent.parent / "kitchen_crafter" / "icons"
# One double-headed arrow, rotated around the (16,16) hotspot for each axis.
POINTS = [(4, 16), (11, 9), (11, 13), (21, 13), (21, 9), (28, 16),
          (21, 23), (21, 19), (11, 19), (11, 23)]

for axis, angle in (("h", 0), ("v", 90), ("d", -45)):
    name = ROOT / f"cursor_resize_{axis}"
    coords = " ".join(f"{x},{y}" for x, y in POINTS)
    svg = (f'<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32">'
           f'<g transform="rotate({angle} 16 16)">'
           f'<polygon points="{coords}" fill="#202823" stroke="white" stroke-width="2" '
           'stroke-linejoin="round"/></g></svg>\n')
    name.with_suffix(".svg").write_text(svg, encoding="utf-8")
    canvas = Canvas(str(name.with_suffix(".pdf")), pagesize=(32, 32), invariant=1)
    canvas.setTitle(f"Kitchen Crafter resize {axis}")
    canvas.translate(16, 16)
    canvas.rotate(-angle)
    canvas.translate(-16, -16)
    canvas.setFillColorRGB(32 / 255, 40 / 255, 35 / 255)
    canvas.setStrokeColorRGB(1, 1, 1)
    canvas.setLineWidth(2)
    canvas.setLineJoin(1)
    path = canvas.beginPath()
    path.moveTo(POINTS[0][0], 32 - POINTS[0][1])
    for x, y in POINTS[1:]:
        path.lineTo(x, 32 - y)
    path.close()
    canvas.drawPath(path, fill=1, stroke=1)
    canvas.showPage()
    canvas.save()
