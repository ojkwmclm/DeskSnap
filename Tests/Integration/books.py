"""Generate disposable workbooks. Requires openpyxl. Refuse to overwrite files."""
import sys
from pathlib import Path
from openpyxl import Workbook

directory = Path(sys.argv[1])
directory.mkdir(parents=True, exist_ok=True)
for index in range(21):
    book = Workbook()
    book.active['A1'] = 'DeskSnap 1.0.4 QA'
    book.active['B1'] = index
    with (directory / f'DeskSnap-QA-104-{index:02}.xlsx').open('xb') as output:
        book.save(output)
