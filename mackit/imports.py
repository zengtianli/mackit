"""Inspect user-supplied settings or collect loose files without executing them."""
from __future__ import annotations

import ctypes
import hashlib
import json
import lzma
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
import unicodedata
import zipfile
import zlib

from . import cli

MAX_BYTES = 32 * 1024 * 1024
MAX_ENTRIES = 1024
# A member's own data is read later, by the caller: damaged data surfaces there, not while the directory is listed.
ZIP_ERRORS = (zipfile.BadZipFile, RuntimeError, NotImplementedError, zlib.error, lzma.LZMAError, EOFError)
METADATA = {".DS_Store", "__MACOSX", ".git"}


def safe_parts(name):
    parts = name.replace("\\", "/").removesuffix("/").split("/")
    if (any(part in {"", ".", ".."} or ":" in part or len(part.encode()) > 255
            or any(ord(c) < 32 for c in part) for part in parts)
            or len(parts) > 80):
        raise ValueError("Unsafe import path: " + repr(name))
    return parts


def archive_entries(path):
    """Stream only regular entries from the system libarchive (RAR and 7z)."""
    p = ctypes.c_void_p
    lib = ctypes.CDLL("/usr/lib/libarchive.2.dylib")
    for name, result, args in [
        ("archive_read_new", p, []), ("archive_read_support_format_rar", ctypes.c_int, [p]),
        ("archive_read_support_format_rar5", ctypes.c_int, [p]),
        ("archive_read_support_format_7zip", ctypes.c_int, [p]),
        ("archive_read_open_filename", ctypes.c_int, [p, ctypes.c_char_p, ctypes.c_size_t]),
        ("archive_read_next_header", ctypes.c_int, [p, ctypes.POINTER(p)]),
        ("archive_entry_pathname_utf8", ctypes.c_char_p, [p]),
        ("archive_entry_filetype", ctypes.c_uint, [p]), ("archive_entry_hardlink", p, [p]),
        ("archive_entry_size", ctypes.c_int64, [p]),
        ("archive_read_data", ctypes.c_ssize_t, [p, p, ctypes.c_size_t]),
        ("archive_error_string", ctypes.c_char_p, [p]), ("archive_read_free", ctypes.c_int, [p]),
    ]:
        fn = getattr(lib, name)
        fn.restype, fn.argtypes = result, args
    archive = lib.archive_read_new()
    if not archive:
        raise MemoryError("Archive reader unavailable")

    def checked(rc):
        if rc < 0:
            raise ValueError((lib.archive_error_string(archive) or b"Invalid archive").decode(errors="replace"))
        return rc

    try:
        if path.suffix.lower() == ".rar":
            checked(lib.archive_read_support_format_rar(archive))
            checked(lib.archive_read_support_format_rar5(archive))
        else:
            checked(lib.archive_read_support_format_7zip(archive))
        checked(lib.archive_read_open_filename(archive, os.fsencode(path), 65536))
        entry = p()
        while checked(lib.archive_read_next_header(archive, ctypes.byref(entry))) != 1:
            name = (lib.archive_entry_pathname_utf8(entry) or b"").decode()
            kind = lib.archive_entry_filetype(entry)
            def read(limit):
                output = bytearray()
                buf = ctypes.create_string_buffer(65536)
                while len(output) <= limit:
                    count = checked(lib.archive_read_data(archive, buf, min(len(buf), limit + 1 - len(output))))
                    if not count:
                        break
                    output.extend(buf.raw[:count])
                return bytes(output)
            regular = stat.S_ISREG(kind) and not lib.archive_entry_hardlink(entry)
            yield name, kind, lib.archive_entry_size(entry), read if regular else None
    finally:
        lib.archive_read_free(archive)


def zip_entries(path):
    try:
        with zipfile.ZipFile(path) as archive:
            for item in archive.infolist():
                name = item.orig_filename
                if not item.flag_bits & 0x800:
                    raw = name.encode("cp437")
                    for codec in ("utf-8", "gb18030"):
                        try:
                            name = raw.decode(codec)
                            break
                        except UnicodeDecodeError:
                            pass
                kind = stat.S_IFMT(item.external_attr >> 16) or stat.S_IFREG
                if item.is_dir():
                    kind = stat.S_IFDIR
                def read(limit):
                    try:
                        with archive.open(item) as file:
                            return file.read(limit + 1)
                    except ZIP_ERRORS as exc:
                        raise ValueError(f"Cannot read ZIP: {exc}") from exc
                yield name, kind, item.file_size, read if stat.S_ISREG(kind) else None
    except ZIP_ERRORS as exc:
        raise ValueError(f"Cannot read ZIP: {exc}") from exc


def disk_entries(source):
    def entry(path, name):
        info = path.lstat()
        def read(limit):
            fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
            with os.fdopen(fd, "rb") as file:
                if not stat.S_ISREG(os.fstat(fd).st_mode):
                    raise ValueError("File changed during import: " + name)
                return file.read(limit + 1)
        return name, info.st_mode, info.st_size, read if stat.S_ISREG(info.st_mode) else None
    if not source.is_dir():
        yield entry(source, source.name)
        return
    def raise_error(error):
        raise error
    for root, dirs, files in os.walk(source, onerror=raise_error):
        for child in sorted(dirs + files):
            path = Path(root, child)
            row = entry(path, path.relative_to(source).as_posix())
            if child in dirs and (child in METADATA or child.startswith("._") or not stat.S_ISDIR(row[1])):
                dirs.remove(child)
            yield row


def collect(paths):
    if not isinstance(paths, list) or not paths:
        raise ValueError("Choose at least one file or folder")
    files, skipped, kinds, seen = {}, [], [], {}
    total = count = 0
    for value in paths:
        source = Path(value).expanduser().absolute()
        if source.is_symlink():
            raise ValueError("Choose the original file or folder: " + str(source))
        fmt = source.suffix.lower()
        if source.is_file() and fmt in {".rar", ".7z", ".zip"}:
            if source.stat().st_size > MAX_BYTES * 2:
                raise ValueError("Archive exceeds 64 MiB")
            entries = zip_entries(source) if fmt == ".zip" else archive_entries(source)
            kind = fmt[1:]
        else:
            entries = disk_entries(source)
            kind = "folder" if source.is_dir() else "file"
        kinds.append(kind)
        for name, mode, size, reader in entries:
            count += 1
            if count > MAX_ENTRIES:
                raise ValueError("Import exceeds 1024 entries")
            parts = safe_parts(name)
            if len(paths) > 1 and kind != "file":
                parts = safe_parts(source.name) + parts
            name = "/".join(parts)
            if any(part in METADATA or part.startswith("._") for part in parts):
                skipped.append(name)
                continue
            if stat.S_ISDIR(mode):
                continue
            if reader is None:
                skipped.append(name)
                continue
            # APFS normally folds case and Unicode normalization. Reject aliases before writing.
            for i in range(1, len(parts) + 1):
                path = "/".join(parts[:i])
                key = unicodedata.normalize("NFC", path).casefold()
                if key in seen and (seen[key] != path or i == len(parts) or path in files):
                    raise ValueError("Conflicting import paths: " + path)
                seen[key] = path
            remaining = MAX_BYTES - total
            if size > remaining:
                raise ValueError("Import exceeds 32 MiB")
            content = reader(remaining)
            if len(content) != size or len(content) > remaining:
                raise ValueError("Changed file or invalid entry size: " + name)
            files[name] = content
            total += len(content)
    if not files:
        raise ValueError("No regular files to import")
    return files, sorted(skipped), kinds


def is_settings(name, data):
    if not name.lower().endswith(".json") or len(data) > 4 * 1024 * 1024:
        return False
    try:
        value = json.loads(data)
    except (UnicodeError, ValueError, RecursionError):
        return False
    return isinstance(value, dict) and value.get("product") == "cyou.tianli.mackit"


def import_files(home, paths, token=None, name=None):
    files, skipped, kinds = collect(paths)
    settings = [path for path, data in files.items() if is_settings(path, data)]
    if len(settings) > 1:
        raise ValueError("Multiple MacKit settings files; choose one")
    chosen = settings or sorted(files)
    if settings:
        skipped = sorted(skipped + [path for path in files if path not in settings])
    source = Path(paths[0])
    label = source.name if kinds[0] == "folder" else source.stem
    summary = {"kind": "settings" if settings else "materials", "formats": kinds,
               "files": chosen, "skipped": skipped,
               "name": (label.lstrip(".") or "Import") if len(paths) == 1 else "Import"}
    hashes = [hashlib.sha256(files[path]).hexdigest() for path in chosen]
    digest = hashlib.sha256(json.dumps([summary, hashes], sort_keys=True).encode()).hexdigest()
    if token is None:
        return dict(summary, token=digest)
    if token != digest:
        raise ValueError("Import changed; preview it again")
    if settings:
        binary = cli.lifecycle_binary()
        if not binary:
            raise ValueError("Import settings with the CLI in MacKit.app")
        state = cli.paths(home)[1]
        state.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=state) as stage:
            document = Path(stage, "settings.json")
            document.write_bytes(files[settings[0]])
            result = subprocess.run([str(binary), "--home", str(home), "config", "import", str(document),
                                     "--yes", "--json"], capture_output=True, text=True, timeout=cli.LIFECYCLE_SECONDS)
            if result.returncode:
                raise ValueError(result.stderr.strip() or result.stdout.strip())
        return dict(summary, imported=True)
    label = (name if name is not None else summary["name"]).strip()
    if len(safe_parts(label)) != 1 or label.startswith(".") or "/" in label or "\\" in label:
        raise ValueError("Use one folder name")
    state = cli.paths(home)[1]
    with cli.locked(state):
        inbox = state / "imports"
        if inbox.is_symlink():
            raise ValueError("Import inbox must be a local directory")
        inbox.mkdir(mode=0o700, exist_ok=True)
        dest = inbox / label
        if dest.is_symlink() or (dest.exists() and not dest.is_dir()):
            raise ValueError("Import destination must be a folder")
        backups = state / "import-backups"
        if backups.is_symlink():
            raise ValueError("Import backups must be a local directory")
        backups.mkdir(mode=0o700, exist_ok=True)
        backup = None
        stage = Path(tempfile.mkdtemp(dir=backups))
        try:
            for path in chosen:
                target = stage / path
                target.parent.mkdir(parents=True, exist_ok=True)
                with target.open("xb") as out:
                    out.write(files[path])
            if dest.exists():
                # Exchange atomically; the previous collection already lives under import-backups.
                swap = ctypes.CDLL(None, use_errno=True).renamex_np
                if swap(os.fsencode(stage), os.fsencode(dest), 2) != 0:
                    error = ctypes.get_errno()
                    raise OSError(error, os.strerror(error))
                backup = stage
            else:
                stage.rename(dest)
        except BaseException:
            if backup is None and stage.exists():
                shutil.rmtree(stage)
            raise
        return dict(summary, imported=True, destination=str(dest), backup=str(backup) if backup else None)
