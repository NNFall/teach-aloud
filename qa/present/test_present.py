from __future__ import annotations

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import zipfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "python_lib"))
from PIL import Image, ImageDraw
from pptx import Presentation
from pptx.dml.color import RGBColor
from pptx.util import Inches, Pt


PROGRAM = ROOT / "tools" / "present.py"


def make_pdf(path: Path):
    pages = []
    for color, title in [((226, 62, 45), "one"), ((35, 155, 201), "two")]:
        im = Image.new("RGB", (1280, 720), color)
        ImageDraw.Draw(im).rectangle((100, 100, 240, 240), fill="white")
        pages.append(im)
    pages[0].save(path, "PDF", save_all=True, append_images=pages[1:], resolution=72.0)


def make_pptx(path: Path, hyperlink=False):
    presentation = Presentation()
    presentation.slide_width = Inches(16)
    presentation.slide_height = Inches(9)
    for idx, color in enumerate(((226, 62, 45), (35, 155, 201), (41, 175, 100))):
        slide = presentation.slides.add_slide(presentation.slide_layouts[6])
        fill = slide.background.fill
        fill.solid()
        fill.fore_color.rgb = RGBColor(*color)
        box = slide.shapes.add_textbox(Inches(1), Inches(1), Inches(9), Inches(1))
        run = box.text_frame.paragraphs[0].add_run()
        run.text = f"Синтетический слайд {idx+1}"
        run.font.size = Pt(30)
        run.font.color.rgb = RGBColor(255, 255, 255)
        if hyperlink and idx == 0:
            run.hyperlink.address = "https://example.invalid/never-fetch"
    presentation.save(path)


class TestConversion(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="test-", dir=Path(__file__).parent)
        self.work = Path(self.temp.name)

    def tearDown(self):
        self.temp.cleanup()

    def convert(self, source, output=None, env=None, json_errors=False):
        output = output or self.work / "результат"
        command = [sys.executable, str(PROGRAM), "--input", str(source), "--output", str(output)]
        if json_errors:
            command.append("--json-errors")
        result = subprocess.run(
            command,
            text=True, encoding="utf-8", capture_output=True, timeout=160, env=env,
        )
        return result, output

    def assert_clean_error(self, result, folder):
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(len(result.stderr.strip().splitlines()), 1)
        self.assertEqual(result.stdout.strip(), "")
        if folder.is_dir():
            self.assertEqual(list(folder.iterdir()), [])

    def assert_images(self, folder, count):
        images = sorted(folder.glob("*.png"))
        self.assertEqual([p.name for p in images], [f"slide-{i:03}.png" for i in range(1, count+1)])
        for image in images:
            with Image.open(image) as im:
                self.assertEqual(im.size, (1920, 1080))
                self.assertEqual(im.mode, "RGB")
        return images

    def test_pdf_two_pages_preserve_order(self):
        source = self.work / "пример PDF.pdf"
        make_pdf(source)
        result, folder = self.convert(source)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, "")
        slides = self.assert_images(folder, 2)
        with Image.open(slides[0]) as first, Image.open(slides[1]) as second:
            r, g, b = first.getpixel((1200, 700))
            self.assertGreater(r, max(g, b) + 60)
            r, g, b = second.getpixel((1200, 700))
            self.assertGreater(b, r + 60)

    def test_pptx_three_pages(self):
        source = self.work / "Пример №1.pptx"
        make_pptx(source)
        result, folder = self.convert(source)
        self.assertEqual(result.returncode, 0, result.stderr)
        slides = self.assert_images(folder, 3)
        with Image.open(slides[0]) as first, Image.open(slides[1]) as second, Image.open(slides[2]) as third:
            self.assertGreater(first.getpixel((1200, 700))[0], 150)
            self.assertGreater(second.getpixel((1200, 700))[2], 150)
            self.assertGreater(third.getpixel((1200, 700))[1], 120)

    def test_external_relationship_is_refused(self):
        source = self.work / "external.pptx"
        make_pptx(source, hyperlink=True)
        result, folder = self.convert(source)
        self.assert_clean_error(result, folder)
        self.assertIn("внешняя ссылка", result.stderr)
        self.assertIn("PDF", result.stderr)

    def test_pptx_with_long_cyrillic_deck_path(self):
        source = self.work / "Урок №2 — Робот.pptx"
        make_pptx(source)
        folder = self.work / ("Презентации урока " * 4 + "2026") / "_converted"
        result, folder = self.convert(source, output=folder, json_errors=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((result.stdout, result.stderr), ("", ""))
        self.assert_images(folder, 3)

    def test_godot_error_is_ascii_and_decodes_to_russian(self):
        source = self.work / "Внешняя ссылка.pptx"
        make_pptx(source, hyperlink=True)
        result, folder = self.convert(source, json_errors=True)
        self.assert_clean_error(result, folder)
        self.assertTrue(result.stderr.isascii())
        self.assertIn("внешняя ссылка", json.loads(result.stderr))

    def test_embedded_active_object_is_refused(self):
        source = self.work / "embedded.pptx"
        make_pptx(source)
        with zipfile.ZipFile(source, "a") as archive:
            archive.writestr("ppt/embeddings/object.bin", b"synthetic object")
        result, folder = self.convert(source)
        self.assert_clean_error(result, folder)
        self.assertIn("встроенный объект", result.stderr)

    def test_unavailable_office_gives_pdf_fallback(self):
        source = self.work / "example.pptx"
        make_pptx(source)
        env = os.environ.copy()
        env["LEO_LIBREOFFICE"] = str(self.work / "no-such-soffice.exe")
        result, folder = self.convert(source, env=env)
        self.assert_clean_error(result, folder)
        self.assertIn("LibreOffice", result.stderr)
        self.assertIn("PDF", result.stderr)

    def test_bad_pdf_reports_one_error_without_partial_images(self):
        source = self.work / "bad.pdf"
        source.write_bytes(b"not-a-pdf")
        result, folder = self.convert(source)
        self.assert_clean_error(result, folder)

    def test_existing_directory_is_untouched(self):
        source = self.work / "one.pdf"
        make_pdf(source)
        folder = self.work / "already-used"
        folder.mkdir()
        sentinel = folder / "keep.txt"
        sentinel.write_text("unchanged", encoding="utf-8")
        result, _ = self.convert(source, folder)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(sentinel.read_text(encoding="utf-8"), "unchanged")
        self.assertEqual([p.name for p in folder.iterdir()], ["keep.txt"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
