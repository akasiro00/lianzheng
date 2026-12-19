#!/usr/bin/env python3
"""
CI 构建期自动转换脚本：
将 main 分支（Flutter 3.50+ / Dart 3.14+）源码在临时构建容器内自动转换为
兼容银河麒麟 V10 (glibc 2.31 / Ubuntu 20.04 / Flutter 3.24.5 / Dart 3.5.4) 的形态。
"""

from __future__ import annotations

import re
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OVERRIDES = ROOT / ".github" / "kylin_overrides"


def replace_dropdown_initial_value(source: str) -> str:
    """仅将 DropdownButtonFormField(...) 顶层命名参数 initialValue: 替换为 value:，不误伤 TextFormField。"""
    pattern = re.compile(r"\bDropdownButtonFormField\s*(?:<[^>]*>)?\s*\(")
    out: list[str] = []
    pos = 0
    n = len(source)

    for match in pattern.finditer(source):
        start = match.start()
        if start < pos:
            continue
        out.append(source[pos:match.end()])
        # match.end() 位于 '(' 之后，深度从 1 开始扫描到配对的 ')'
        i = match.end()
        depth = 1
        seg_start = i
        in_str: str | None = None

        while i < n and depth > 0:
            ch = source[i]
            if in_str:
                if ch == "\\":
                    i += 2
                    continue
                if source.startswith(in_str, i):
                    i += len(in_str)
                    in_str = None
                    continue
                i += 1
                continue

            # 跳过注释
            if source.startswith("//", i):
                nl = source.find("\n", i)
                i = n if nl == -1 else nl + 1
                continue
            if source.startswith("/*", i):
                end_c = source.find("*/", i + 2)
                i = n if end_c == -1 else end_c + 2
                continue

            # 字符串字面量
            if source.startswith("'''", i) or source.startswith('"""', i):
                in_str = source[i : i + 3]
                i += 3
                continue
            if ch in ("'", '"'):
                in_str = ch
                i += 1
                continue

            if ch in "([{":
                if depth == 1:
                    chunk = source[seg_start:i]
                    chunk = re.sub(r"\binitialValue\s*:", "value:", chunk)
                    out.append(chunk)
                    seg_start = i
                depth += 1
            elif ch in ")]}":
                if depth == 1:
                    chunk = source[seg_start:i]
                    chunk = re.sub(r"\binitialValue\s*:", "value:", chunk)
                    out.append(chunk)
                    out.append(ch)
                    depth -= 1
                    i += 1
                    seg_start = i
                    break
                depth -= 1
            i += 1

        pos = i

    out.append(source[pos:])
    return "".join(out)


def adapt_pubspec() -> None:
    orig_pubspec = (ROOT / "pubspec.yaml").read_text(encoding="utf-8")
    ver_match = re.search(r"^version:\s*(.+)$", orig_pubspec, flags=re.MULTILINE)
    kylin_pubspec = (OVERRIDES / "pubspec.yaml").read_text(encoding="utf-8")
    if ver_match:
        kylin_pubspec = re.sub(
            r"^version:\s*.+$",
            f"version: {ver_match.group(1).strip()}",
            kylin_pubspec,
            count=1,
            flags=re.MULTILINE,
        )
    (ROOT / "pubspec.yaml").write_text(kylin_pubspec, encoding="utf-8")
    lock_file = ROOT / "pubspec.lock"
    if lock_file.exists():
        lock_file.unlink()


def apply_io_overrides() -> None:
    for rel in (
        "lib/data/local_file_io.dart",
        "lib/data/local_directory_io_native.dart",
        "lib/data/local_directory_io_web.dart",
    ):
        src = OVERRIDES / rel
        dst = ROOT / rel
        shutil.copyfile(src, dst)


def adapt_sqlite_repository() -> None:
    path = ROOT / "lib" / "data" / "sqlite_archive_repository.dart"
    text = path.read_text(encoding="utf-8")

    if "package:sqlite3/open.dart" not in text:
        text = text.replace(
            "import 'package:sqlite3/sqlite3.dart';",
            "import 'dart:ffi';\n"
            "import 'dart:io';\n\n"
            "import 'package:sqlite3/open.dart';\n"
            "import 'package:sqlite3/sqlite3.dart';",
            1,
        )

    loader_code = """  static bool _loaderConfigured = false;

  static void _ensureLinuxSqliteLoader() {
    if (_loaderConfigured) return;
    _loaderConfigured = true;
    if (!Platform.isLinux) return;
    open.overrideFor(OperatingSystem.linux, () {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      final candidates = <String>[
        '$exeDir/lib/libsqlite3.so.0',
        '$exeDir/lib/libsqlite3.so',
        'libsqlite3.so.0',
        '/usr/lib/aarch64-linux-gnu/libsqlite3.so.0',
        '/lib/aarch64-linux-gnu/libsqlite3.so.0',
        '/usr/lib/x86_64-linux-gnu/libsqlite3.so.0',
        'libsqlite3.so',
      ];
      for (final candidate in candidates) {
        try {
          return DynamicLibrary.open(candidate);
        } catch (_) {
          continue;
        }
      }
      return DynamicLibrary.open('libsqlite3.so.0');
    });
  }

  /// 打开本地磁盘数据库文件。"""

    if "_ensureLinuxSqliteLoader" not in text:
        text = text.replace("  /// 打开本地磁盘数据库文件。", loader_code, 1)
        text = text.replace(
            "final db = sqlite3.open(path);",
            "_ensureLinuxSqliteLoader();\n    final db = sqlite3.open(path);",
            1,
        )
        text = text.replace(
            "final db = sqlite3.openInMemory();",
            "_ensureLinuxSqliteLoader();\n    final db = sqlite3.openInMemory();",
            1,
        )

    # sqlite3 2.x 使用 .dispose() 关闭 Statement 与 Database
    text = re.sub(r"\.close\(\)", ".dispose()", text)
    path.write_text(text, encoding="utf-8")


def adapt_all_dart_sources() -> None:
    lib_dir = ROOT / "lib"
    for dart_file in sorted(lib_dir.rglob("*.dart")):
        orig = dart_file.read_text(encoding="utf-8")
        updated = orig

        # 1. Color.withValues(alpha: x) -> Color.withOpacity(x)
        updated = re.sub(r"\.withValues\(\s*alpha:\s*", ".withOpacity(", updated)

        # 2. Dart 3.7 多通配符参数 (_, _) -> (_, __)
        updated = re.sub(r"\(\s*_\s*,\s*_\s*,\s*_\s*\)", "(_, __, ___)", updated)
        updated = re.sub(r"\(\s*_\s*,\s*_\s*\)", "(_, __)", updated)

        # 3. Switch activeThumbColor -> activeColor
        updated = re.sub(r"\bactiveThumbColor\s*:", "activeColor:", updated)

        # 4. DropdownButtonFormField initialValue -> value
        if "DropdownButtonFormField" in updated and "initialValue" in updated:
            updated = replace_dropdown_initial_value(updated)

        if updated != orig:
            dart_file.write_text(updated, encoding="utf-8")


def main() -> None:
    adapt_pubspec()
    apply_io_overrides()
    adapt_sqlite_repository()
    adapt_all_dart_sources()
    print("[adapt_kylin_flutter324] Adaptation completed successfully.")


if __name__ == "__main__":
    main()
