"""Generate disposable Office, text and Preview fixtures in a new test directory."""
import sys
from pathlib import Path
from docx import Document
from pptx import Presentation
from reportlab.pdfgen.canvas import Canvas
root = Path(sys.argv[1])
root.mkdir(parents=True,exist_ok=False)
for i in range(13):
 p=root/f'DeskSnap-QA-104-{i:02}'
 p.mkdir(exist_ok=True)
 p.with_suffix('.txt').write_text('DeskSnap QA')
 p.with_suffix('.html').write_text('<title>DeskSnap QA</title>DeskSnap QA')
 doc=Document()
 doc.add_paragraph('DeskSnap QA')
 doc.save(p.with_suffix('.docx'))
 ppt=Presentation()
 ppt.slides.add_slide(ppt.slide_layouts[0])
 ppt.save(p.with_suffix('.pptx'))
 pdf=Canvas(str(p.with_suffix('.pdf')))
 pdf.drawString(90,500,'DeskSnap QA')
 pdf.save()
