from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
import xml.etree.ElementTree as ET


HERE = Path(__file__).resolve().parent
LOCAL_LIB = HERE / "python_lib"
sys.path.insert(0, str(LOCAL_LIB))

WIDTH, HEIGHT = 1920, 1080
XML_LIMIT = 32 * 1024 * 1024
UNPACKED_LIMIT = 1024 * 1024 * 1024


class PresentationError(Exception):
    pass


class Parser(argparse.ArgumentParser):
    def error(self, message):
        raise PresentationError("Укажи входной PDF или PPTX и отдельную пустую папку результата.")


PROFILE_CONFIG = '''<?xml version="1.0" encoding="UTF-8"?>
<oor:items xmlns:oor="http://openoffice.org/2001/registry">
  <item oor:path="/org.openoffice.Office.Common/Security/Scripting">
    <prop oor:name="DisableMacrosExecution" oor:op="fuse"><value>true</value></prop>
    <prop oor:name="DisableActiveContent" oor:op="fuse"><value>true</value></prop>
    <prop oor:name="DisablePythonRuntime" oor:op="fuse"><value>true</value></prop>
    <prop oor:name="DisableOLEAutomation" oor:op="fuse"><value>true</value></prop>
    <prop oor:name="BlockUntrustedRefererLinks" oor:op="fuse"><value>true</value></prop>
    <prop oor:name="MacroSecurityLevel" oor:op="fuse"><value>3</value></prop>
  </item>
  <item oor:path="/org.openoffice.Office.Update/Update">
    <prop oor:name="Enabled" oor:op="fuse"><value>false</value></prop>
  </item>
  <item oor:path="/org.openoffice.Office.Jobs/Jobs/org.openoffice.Office.Jobs:Job['UpdateCheck']/Arguments">
    <prop oor:name="AutoCheckEnabled" oor:op="fuse"><value>false</value></prop>
  </item>
</oor:items>
'''

# OOXML external relationships and XML-carried network/file URLs are refused;
# no linked asset has to be retrieved. Slides with such assets can be exported
# to PDF by the author beforehand.
EXTERNAL_REFERENCE = re.compile(
    r"(?i)(?:https?|ftps?|file|smb|gopher|data|javascript|vnd\.sun\.star\.script):|"
    r"\\\\|(?:^|[\s'\"(])[a-zA-Z]:[\\/]"
)
ACTIVE_PARTS = (
    "vbaproject", "vba/", "/activex/", "/embeddings/", "/externallinks/",
    "/customui/", "/attachedtemplate",
)


def _unsafe_presentation():
    raise PresentationError(
        "В PPTX есть внешняя ссылка, встроенный объект или активное содержимое. "
        "Сохрани презентацию как PDF и загрузи PDF."
    )


def inspect_pptx(path: Path):
    try:
        with zipfile.ZipFile(path) as archive:
            entries = archive.infolist()
            names = [entry.filename.replace("\\", "/").lower() for entry in entries]
            if len(names) != len(set(names)):
                raise PresentationError("Не удалось прочитать PPTX. Сохрани его как PDF и загрузи PDF.")
            if "[content_types].xml" not in names or "ppt/presentation.xml" not in names:
                raise PresentationError("Не удалось прочитать PPTX. Сохрани его как PDF и загрузи PDF.")
            if sum(item.file_size for item in entries) > UNPACKED_LIMIT:
                raise PresentationError("Презентация слишком велика для обработки.")
            for entry, name in zip(entries, names):
                if entry.flag_bits & 1:
                    raise PresentationError("Защищённый паролем PPTX не поддерживается. Сохрани его как PDF.")
                if name.startswith("/") or ".." in name.split("/") or any(token in name for token in ACTIVE_PARTS):
                    _unsafe_presentation()
                if not name.endswith((".xml", ".rels", ".svg", ".vml")):
                    continue
                if entry.file_size > XML_LIMIT:
                    raise PresentationError("Презентация слишком велика для обработки.")
                data = archive.read(entry)
                compact = data.replace(b"\0", b"").lower()
                if b"<!doctype" in compact or b"<!entity" in compact:
                    _unsafe_presentation()
                root = ET.fromstring(data)
                for element in root.iter():
                    tag = element.tag.rsplit("}", 1)[-1].lower() if isinstance(element.tag, str) else ""
                    if tag in {"oleobj", "control", "externallink", "script"}:
                        _unsafe_presentation()
                    if tag == "style" and EXTERNAL_REFERENCE.search(element.text or ""):
                        _unsafe_presentation()
                    if any(str(key).lower().endswith("targetmode") and str(value).strip().lower() == "external"
                           for key, value in element.attrib.items()):
                        _unsafe_presentation()
                    for key, value in element.attrib.items():
                        if tag == "relationship" and key.rsplit("}", 1)[-1].lower() == "type":
                            continue  # Standard relationship-type URI, not a link target.
                        if EXTERNAL_REFERENCE.search(str(value)):
                            _unsafe_presentation()
                if name == "[content_types].xml" and any(
                    term in compact for term in (b"macroenabled", b"vbaproject", b"activex", b"oleobject")
                ):
                    _unsafe_presentation()
    except PresentationError:
        raise
    except (OSError, ValueError, ET.ParseError, zipfile.BadZipFile, RuntimeError):
        raise PresentationError("Не удалось прочитать PPTX. Сохрани его как PDF и загрузи PDF.") from None


def find_libreoffice():
    # Optional explicit path supports a portable installation as well as tests.
    override = os.environ.get("LEO_LIBREOFFICE")
    if override is not None:
        candidate = Path(override)
        return candidate.resolve() if candidate.is_file() else None
    candidates = []
    for env_name in ("PROGRAMFILES", "PROGRAMFILES(X86)"):
        root = os.environ.get(env_name)
        if root:
            candidates.extend((Path(root) / "LibreOffice" / "program" / name
                               for name in ("soffice.com", "soffice.exe")))
    for name in ("soffice.com", "soffice.exe", "soffice"):
        found = shutil.which(name)
        if found:
            candidates.append(Path(found))
    return next((path.resolve() for path in candidates if path.is_file()), None)


def convert_pptx(source: Path, temp: Path) -> Path:
    inspect_pptx(source)
    executable = find_libreoffice()
    if executable is None:
        raise PresentationError(
            "Для PPTX нужен установленный LibreOffice. Можно сохранить презентацию как PDF и загрузить PDF."
        )
    profile = temp / "profile"
    user_profile = profile / "user"
    user_profile.mkdir(parents=True)
    (user_profile / "registrymodifications.xcu").write_text(PROFILE_CONFIG, encoding="utf-8")
    isolated_input = temp / "source.pptx"
    shutil.copyfile(source, isolated_input)
    command = [
        str(executable), "-env:UserInstallation=" + profile.resolve().as_uri(),
        "--headless", "--invisible", "--nologo", "--nodefault", "--nofirststartwizard",
        "--norestore", "--convert-to", "pdf:impress_pdf_Export",
        "--outdir", str(temp), str(isolated_input),
    ]
    no_window = getattr(subprocess, "CREATE_NO_WINDOW", 0)
    process = subprocess.Popen(
        command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
        creationflags=no_window,
    )
    try:
        process.communicate(timeout=120)
    except subprocess.TimeoutExpired:
        # Only the process tree that this call started is stopped.
        if os.name == "nt" and process.poll() is None:
            subprocess.run(
                ["taskkill", "/PID", str(process.pid), "/T", "/F"],
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                creationflags=no_window, check=False,
            )
        elif process.poll() is None:
            process.kill()
        process.communicate()
        raise PresentationError("PPTX обрабатывается слишком долго. Сохрани его как PDF и загрузи PDF.") from None
    pdf = temp / "source.pdf"
    if process.returncode != 0 or not pdf.is_file() or pdf.stat().st_size == 0:
        raise PresentationError("Не удалось обработать PPTX. Сохрани его как PDF и загрузи PDF.")
    return pdf


def render_pdf(source: Path, destination: Path):
    try:
        import pypdfium2 as pdfium
        from PIL import Image
    except (ImportError, OSError):
        raise PresentationError(
            "Не найдены компоненты обработки PDF. Установи зависимости из tools/presentation-requirements.txt."
        ) from None

    try:
        document = pdfium.PdfDocument(str(source))
    except Exception:
        raise PresentationError("Не удалось открыть PDF: файл повреждён или защищён паролем.") from None
    try:
        count = len(document)
        if count == 0:
            raise PresentationError("В PDF нет страниц.")
        digits = max(3, len(str(count)))
        for index in range(count):
            page = document[index]
            bitmap = None
            try:
                width, height = page.get_size()
                if width <= 0 or height <= 0:
                    raise PresentationError("Не удалось прочитать размер страницы PDF.")
                factor = min(WIDTH / width, HEIGHT / height)
                bitmap = page.render(scale=factor, fill_color=(255, 255, 255, 255))
                content = bitmap.to_pil().convert("RGBA")
                if content.width > WIDTH or content.height > HEIGHT:
                    content.thumbnail((WIDTH, HEIGHT), Image.Resampling.LANCZOS)
                canvas = Image.new("RGB", (WIDTH, HEIGHT), "white")
                canvas.paste(content, ((WIDTH-content.width)//2, (HEIGHT-content.height)//2), content)
                canvas.save(destination / f"slide-{index+1:0{digits}d}.png", format="PNG")
            finally:
                if bitmap is not None:
                    bitmap.close()
                page.close()
    except PresentationError:
        raise
    except Exception:
        raise PresentationError("Не удалось преобразовать страницу PDF в картинку.") from None
    finally:
        document.close()


def run_conversion(source: Path, output: Path):
    source = source.expanduser().resolve()
    output = output.expanduser().resolve()
    if not source.is_file():
        raise PresentationError("Не удалось найти выбранный файл.")
    if source.suffix.lower() not in (".pdf", ".pptx"):
        raise PresentationError("Поддерживаются только файлы PDF и PPTX.")
    if output.exists() and (not output.is_dir() or any(output.iterdir())):
        raise PresentationError("Выбери отдельную пустую папку для результата.")
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".ta-", dir=output) as temp_name:
        temp = Path(temp_name)
        rendered = temp / "slides"
        rendered.mkdir()
        if source.suffix.lower() == ".pptx":
            # LibreOffice creates deeply nested files in its private profile.
            # Keep it out of the potentially long deck path on Windows, while
            # staging PNGs next to their destination for same-volume replace.
            with tempfile.TemporaryDirectory(prefix="ta-") as office_dir:
                render_pdf(convert_pptx(source, Path(office_dir)), rendered)
        else:
            render_pdf(source, rendered)
        moved = []
        try:
            for slide in sorted(rendered.glob("slide-*.png")):
                target = output / slide.name
                if target.exists():
                    raise PresentationError("Папка результата больше не пуста.")
                slide.replace(target)
                moved.append(target)
        except Exception:
            for target in moved:
                target.unlink(missing_ok=True)
            raise


def main():
    if hasattr(sys.stderr, "reconfigure"):
        sys.stderr.reconfigure(encoding="utf-8", errors="backslashreplace")
    json_errors = False
    try:
        parser = Parser(description="Преобразовать PDF или PPTX в картинки слайдов.")
        parser.add_argument("--input", required=True, help="Один PDF или PPTX")
        parser.add_argument("--output", required=True, help="Пустая папка для PNG")
        parser.add_argument("--json-errors", action="store_true", help=argparse.SUPPRESS)
        args = parser.parse_args()
        json_errors = args.json_errors
        run_conversion(Path(args.input), Path(args.output))
        return 0
    except PresentationError as error:
        message = " ".join(str(error).splitlines())
    except Exception:
        message = "Не удалось обработать презентацию. Попробуй сохранить её как PDF."
    # Godot's OS.execute may decode a Windows pipe using the system code page.
    print(json.dumps(message, ensure_ascii=True) if json_errors else message, file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
