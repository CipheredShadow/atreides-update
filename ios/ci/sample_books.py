"""Makes a small EPUB, PDF, comic and Circle for the screenshots, from a book in the public domain."""
import json
import struct
import sys
import zipfile
import zlib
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


def png(width, height, color):
    """A picture with a frame, to see where a page ends."""
    rows = b"".join(
        b"\0" + b"".join(bytes(color) if 40 < x < width - 40 and 40 < y < height - 40 else b"\xf4\xf0\xe6" for x in range(width))
        for y in range(height)
    )
    def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


for number in (1, 2):
    with zipfile.ZipFile(folder / f"Sample Comic - Chapter {number}.cbz", "w") as comic:
        for page, color in enumerate([(70, 110, 90), (190, 130, 60), (90, 110, 150)], 1):
            comic.writestr(f"{page}.png", png(480, 720, color))

circle = folder.parent / "Library/Application Support/Atreides/Circle"
(circle / "friends").mkdir(parents=True, exist_ok=True)
book = {"type": "Book", "title": "Treasure Island", "author": "Robert Louis Stevenson", "sourceId": 1, "url": "Treasure Island.epub"}
comic = {"type": "Manga", "title": "Sample Comic", "sourceId": 0, "url": "Sample Comic"}
NOW = "2027-01-01T10:00:00Z"
ME, FRIEND = "6f9619ff-8b86-4011-b42d-00c04fc964ff", "0b6f6d52-5a0c-4f0e-9d0b-1f2e3d4c5b6a"
(circle / "mine.json").write_text(json.dumps({
    "member": {"id": ME, "name": "Sam"}, "updatedAt": NOW, "readings": [{"title": book, "status": "Reading", "percent": 12, "updatedAt": NOW}],
}))
(circle / f"friends/{FRIEND}.json").write_text(json.dumps({
    "member": {"id": FRIEND, "name": "Alex"}, "updatedAt": NOW,
    "shares": [
        {"title": book, "note": "Slow for two chapters, then you won't put it down.", "rating": 9, "recipients": [ME], "sharedAt": NOW},
        {"title": comic, "note": "Look at the colors.", "sharedAt": NOW},
    ],
    "readings": [{"title": book, "status": "Completed", "updatedAt": NOW}],
    "comments": [
        {"id": "c1", "title": book, "text": "This sentence sets up everything.", "writtenAt": NOW, "anchor": {
            "chapterName": "Treasure Island", "chapterNumber": 1, "progress": 0, "text": {"section": 0, "start": 36, "end": 52, "quote": "Squire Trelawney"}}},
        {"id": "c2", "title": book, "text": "I did not see that coming.", "writtenAt": NOW, "anchor": {"chapterName": "Treasure Island", "chapterNumber": 1, "progress": 9000}},
        {"id": "c3", "title": comic, "text": "Who is that in the corner?", "writtenAt": NOW, "anchor": {
            "chapterName": "Chapter 1", "chapterNumber": 1, "progress": 0, "page": {"index": 0, "x": 0.3, "y": 0.4}}},
    ],
}))
