"""Makes a small EPUB and PDF for the screenshots, from a book in the public domain."""
import sys
import zipfile
from pathlib import Path

folder = Path(sys.argv[1])
TEXT = [
    "Squire Trelawney, Dr. Livesey, and the rest of these gentlemen having asked me to write down the whole "
    "particulars about Treasure Island, from the beginning to the end, keeping nothing back but the bearings of the "
    "island, and that only because there is still treasure not yet lifted, I take up my pen and go back to the time "
    "when my father kept the Admiral Benbow inn.",
    "I remember him as if it were yesterday, as he came plodding to the inn door, his sea-chest following behind him "
    "in a hand-barrow; a tall, strong, heavy, nut-brown man.",
] * 4
TITLES = ["The Old Sea-dog at the Admiral Benbow", "Black Dog Appears and Disappears", "The Black Spot"]

with zipfile.ZipFile(folder / "Treasure Island.epub", "w") as book:
    book.writestr("mimetype", "application/epub+zip")
    book.writestr("META-INF/container.xml", '<container><rootfiles><rootfile full-path="book.opf"/></rootfiles></container>')
    items = "".join(f'<item id="c{i}" href="c{i}.xhtml" media-type="application/xhtml+xml"/>' for i in range(3))
    refs = "".join(f'<itemref idref="c{i}"/>' for i in range(3))
    book.writestr("book.opf", f'<package xmlns:dc="http://purl.org/dc/elements/1.1/"><metadata><dc:title>Treasure Island</dc:title>'
                  f'<dc:creator>Robert Louis Stevenson</dc:creator></metadata><manifest>{items}</manifest><spine>{refs}</spine></package>')
    for i, title in enumerate(TITLES):
        body = "".join(f"<p>{text}</p>" for text in TEXT)
        book.writestr(f"c{i}.xhtml", f"<html><body><h2>{title}</h2>{body}</body></html>")

content = b"BT /F1 28 Tf 60 700 Td (A sample PDF) Tj ET"
objects = [
    b"<</Type/Catalog/Pages 2 0 R>>", b"<</Type/Pages/Kids[3 0 R 3 0 R]/Count 2>>",
    b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 480 760]/Contents 4 0 R/Resources<</Font<</F1 5 0 R>>>>>>",
    b"<</Length %d>>stream\n%s\nendstream" % (len(content), content), b"<</Type/Font/Subtype/Type1/BaseFont/Times-Roman>>",
]
pdf, places = b"%PDF-1.4\n", []
for number, item in enumerate(objects, 1):
    places.append(len(pdf))
    pdf += b"%d 0 obj%s\nendobj\n" % (number, item)
start = len(pdf)
pdf += b"xref\n0 6\n0000000000 65535 f \n" + b"".join(b"%010d 00000 n \n" % place for place in places)
pdf += b"trailer<</Size 6/Root 1 0 R>>\nstartxref\n%d\n%%%%EOF" % start
(folder / "A sample PDF.pdf").write_bytes(pdf)
