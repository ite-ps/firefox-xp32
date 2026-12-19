# Источники и происхождение файлов

## Патчи REWORK

Каталог `third_party/rework-153.10.0/` — снимок каталога
`153.10.0+2026-12-14+da5b9b83d135` из репозитория
<https://github.com/e3kskoy7wqk/Firefox-for-windows-7-REWORK>
(ветка `main`, коммит `7fc26fd`, 2026-12-15).

* `Feodor2/` — 262 diff-файла и `commit_hashes.txt`; авторство патчей
  принадлежит Feodor2 (Mypal68) и e3kskoy7wqk.
* `ffvpx/` — оверлей `media/ffvpx`.
* `README.upstream.md` — README исходного репозитория.

Исходный код Firefox распространяется по MPL-2.0. Патчи предполагаются
производными от него и распространяются на тех же условиях; авторы патчей
указаны в сообщениях коммитов (`Feodor2/commit_message_*.txt`).

## w2kcompat

`build/win32/w2kcompat/` (добавляется патчем
`1ab565704a5acb2afd003c13d5c51577993a029e.diff`) основан на
EnlyzeWinCompatLib, Copyright (c) 2021 Colin Finck, ENLYZE GmbH, лицензия MIT.

## Внешние бинарные зависимости (не входят в репозиторий)

* **FWDK-15** (MSVC 14.16 + Windows SDK 10.0.19041) —
  <https://archive.org/details/funny-windows-development-kit> (сборка K4sum1).
* **rust9x 1.100.1** (`i686-rust9x-windows-msvc`) —
  <https://github.com/rust9x/rust/releases/tag/rust9x-1.100.1-v1>
  (форк Rust, MIT/Apache-2.0).
* **Microsoft STL vs-2019-16.7** (только заголовки STL, overlay на FWDK-15) —
  <https://github.com/microsoft/STL/releases/tag/vs-2019-16.7>
  (MIT with LLVM Exception).
* **dwrite_w2k.zip** (`DWrite.dll`, `dwrwrp.dll`, `ucrtbase.dll`) —
  <https://github.com/mjd7989/Chromium-for-windows-2000/releases/tag/150.0.7871.253>

## Локальные изменения

* `patches/overrides/5e4ff4aeaeda75735743446987ab2f637ec780f4.diff` — удалены
  продублированные файловые секции из одноимённого патча REWORK.
* `patches/local/0001-fix-directwrite-wrapper-filename.patch` — исправление
  `dwrwp.dll` → `dwrwrp.dll` в `browser/installer/package-manifest.in` и
  `build/win32/moz.build`.
* `patches/local/0002-vs2019-16.7-cxx20-compat.patch` — мелкие правки
  Chromium/sandbox и `PreXULSkeletonUI.cpp` под STL 16.7 / SDK 19041.
* `configs/`, `scripts/`, `docs/` — инфраструктура сборки и проверки.
