# firefox-xp32 — современный Firefox для Windows XP (32-bit)

Порт современного Firefox (ESR 153.10, коммит `da5b9b83d135`) на **Windows XP SP2/SP3 x86**:
набор патчей, сборочный конфиг и скрипты, которые превращают upstream-исходники
Mozilla в сборку, запускаемую на 32-битной Windows XP.

Основу составляют патчи сообщества
[e3kskoy7wqk/Firefox-for-windows-7-REWORK](https://github.com/e3kskoy7wqk/Firefox-for-windows-7-REWORK)
(версия `153.10.0+2026-12-14+da5b9b83d135`), которые восстанавливают поддержку
XP/Vista/7 в актуальном Firefox, плюс локальные исправления и инфраструктура
сборки из этого репозитория.

## Статус

| Что | Состояние |
|---|---|
| Применение всех 262 патчей REWORK к исходникам `da5b9b83d135` | ✅ проверено (`git apply --check` по одному) |
| Исправление битого патча `5e4ff4aeae…` | ✅ `patches/overrides/` |
| Локальные исправления `patches/local/0001…0013` | ✅ применены и проверены на сборке |
| `mozconfig-xp32`, скрипты сборки и подготовки toolchain | ✅ добавлены |
| Сборка и упаковка в Windows 10 VM (MozillaBuild + FWDK-15 + rust9x) | ✅ `firefox-153.10.0.en-US.win32.zip` собран |
| Статическая проверка PE всех файлов пакета на XP-совместимость | ✅ `scripts/check_pe.py` — 0 ошибок |
| Публикация готового архива | ✅ [Release v153.10.0-xp32](https://github.com/ite-ps/firefox-xp32/releases/tag/v153.10.0-xp32) |
| Запуск на реальной Windows XP SP2/SP3 | ⚠️ первый запуск выявил отсутствие `inet_ntop` в `WS2_32.dll`; исправлено патчем `0013`, нужна повторная проверка |

**Готовый архив:** [`firefox-153.10.0.en-US.win32.zip`](https://github.com/ite-ps/firefox-xp32/releases/download/v153.10.0-xp32/firefox-153.10.0.en-US.win32.zip)
(111 831 096 байт, SHA-256 `2483f70f329596a86aa0375c296e0f34279fd82e829a3ba1c8a26a81abc021cd`).
В опубликованном архиве по сравнению с первым выпуском заменён только `xul.dll`
(сборка с патчем `0013`).

## Что именно адаптировано под XP x86

* **Базовый порт REWORK (262 патча)** — применяются в обратном порядке
  `commit_hashes.txt` (как в `apply_patches.bat`): новые коммиты Mozilla идут первыми,
  а старые XP-патчи восстанавливают совместимость поверх них. Внутри:
  * `build/win32/w2kcompat` (EnlyzeWinCompatLib, MIT) — статические шимы и
    forwarders для API, отсутствующих в XP (`InitOnce*`, `GetTickCount64`,
    функции kernel32 и т. п.);
  * откат удаления XP/Vista-кода в sandbox, launcher, widget, gfx, installer;
  * статическая привязка CRT, отключение несовместимых компонентов;
  * XP-совместимый оверлей `media/ffvpx` (ffmpeg/ffvpx);
  * упаковка `concrt140.dll`, `DWrite.dll`, `dwrwrp.dll`, `ucrtbase.dll`.
* **Локальные исправления:**
  * `patches/overrides/5e4ff4…diff` — в опубликованном патче 16 файловых
    diff-секций продублированы (из-за чего `git apply` падает); дубликаты удалены;
  * `patches/local/0001-fix-directwrite-wrapper-filename.patch` — REWORK
    ожидает `dwrwp.dll`, а XP-совместимый DirectWrite wrapper из
    `dwrite_w2k.zip` называется `dwrwrp.dll`; манифест и `build/win32/moz.build`
    исправлены на реальное имя;
  * `patches/local/0002-vs2019-16.7-cxx20-compat.patch` — совместимость кода
    Firefox/Chromium со STL VS2019 16.7 и Windows SDK 10.0.19041
    (`std::ranges::copy_backward`, `std::ranges::remove*`, `string_view` из
    span, `DWMWA_USE_IMMERSIVE_DARK_MODE`, `constexpr std::string`);
  * `0003`–`0005` — экспорт `WinDCompCompat.h`, DWM/ffvpx-фолбэки для SDK
    19041 (отключение AV1 D3D11VA) и устойчивое декодирование вывода
    инструментов в `mozprocess`;
  * `0006`–`0010` — TLS-guard шимы, `xp_kernel32` в `mozglue`, `firefox`,
    `mozinference` и `swiftshader`; форвардеры `__std_init_once_*`;
    `system_error`/`reverse`-хелперы STL; SRWLock/CondVar шимы и подсистема
    `5.01` для `pbproxy`, `pingsender`, `nmhproxy`;
  * `patches/local/0011-xp-package-cleanup-and-cargo-subsystem.patch` —
    удаление из пакета несовместимых с XP WinAppSDK/`desktop-launcher`/
    `wow_helper`/`msvcp140_atomic_wait`/`d3dcompiler_47`, а также передача
    `-SUBSYSTEM:CONSOLE,5.01` cargo-программам (`nmhproxy.exe`);
  * `patches/local/0012-avoid-pathcch-api-set-import.patch` — замена
    `PathCchCanonicalize` (импорт из отсутствующего на XP
    `api-ms-win-core-path-l1-1-0.dll`) на `PathCanonicalizeW` из `shlwapi.dll`;
  * `patches/local/0013-avoid-inet-ntop-import-on-xp.patch` — замена
    `inet_ntop()` (появился только в Windows Vista) в `NetAddr::ToStringBuffer`
    на `PR_NetAddrToString()` из NSPR, чтобы `xul.dll` не импортировал
    `inet_ntop` из `WS2_32.dll`.
* **Конфигурация сборки:** `configs/mozconfig-xp32` (target
  `i686-rust9x-windows-msvc`, отключены accessibility, backgroundtasks,
  crashreporter, updater и др.; включены jemalloc/ffvpx-пути, LTO — в полном
  режиме).
* **Toolchain:** `scripts/prepare_toolchain.ps1` — FWDK-15 (MSVC 14.16 —
  последние XP-совместимые runtime DLL и Windows SDK 10.0.19041), overlay
  C++20-заголовков STL VS2019 16.7 (последний XP-совместимый CRT) с
  compat-макросами для `vcruntime.h`, rust9x 1.100.1 (Rust с ported std для
  Windows 9x/2000/XP/Vista, target `i686-rust9x-windows-msvc`) и UCRT/DirectWrite
  с XP-совместимыми `ucrtbase.dll`, `DWrite.dll`, `dwrwrp.dll`.
* **Проверка:** `scripts/check_pe.py` проверяет PE32-бинарники (можно передать
  каталог пакета целиком) на машину i386, подсистему ≤ 5.01 для EXE, импорты
  API, отсутствующих в XP (включая `inet_ntop`/`inet_pton`/`WSAPoll` из
  `WS2_32.dll`), и наличие в пакете всех импортируемых API-set DLL
  (`api-ms-win-*`).

## Сборка через GitHub Actions

В репозитории есть workflow `.github/workflows/build-xp32.yml`
(`workflow_dispatch`). Он собирает браузер на `windows-latest`:

1. забирает исходники `mozilla-firefox/firefox` на коммите `da5b9b83d135`
   через `actions/checkout`;
2. применяет 262 патча REWORK и локальные исправления;
3. ставит MozillaBuild, FWDK-15, rust9x 1.100.1 и готовит DLL (через `prepare_toolchain.ps1`);
4. собирает `firefox.exe` (`XP32_FAST=1` по умолчанию — без LTO/WebRTC,
   чтобы уложиться в лимит job; для полной сборки запустить с `fast=false`);
5. выкладывает `dist/bin` и zip в артефакт `firefox-xp32-win32`.

Запуск из CLI:

```bash
gh workflow run build-xp32.yml -R <user>/firefox-xp32 -f fast=true
gh run watch -R <user>/firefox-xp32
gh run download -R <user>/firefox-xp32 -n firefox-xp32-win32
```

Готовый репозиторий: <https://github.com/ite-ps/firefox-xp32/actions>.
Ограничения: job limit GitHub — 6 часов, раннер 4 vCPU; полная сборка с LTO
может не уложиться, поэтому CI по умолчанию использует `XP32_FAST=1`.

## Быстрый старт (на Windows 10/11 x64)

Нужны: Visual Studio 2022 Build Tools (C++), Windows 11 SDK, Python 3.10+,
Git, [MozillaBuild](https://wiki.mozilla.org/MozillaBuild) (или `./mach bootstrap`).

```powershell
# 1. Загрузить исходники Firefox и применить патчи (Python 3, Git)
python scripts\prepare_source.py all

# 2. Скачать FWDK-15, rust9x и подготовить каталоги DLL (PowerShell 5.1+)
powershell -ExecutionPolicy Bypass -File scripts\prepare_toolchain.ps1
```

```bat
:: 3. В терминале MozillaBuild (start-shell.bat)
cd /c/path/to/firefox-xp32
bash scripts/build-xp32.sh
```

Подробная инструкция, включая PGO, установку зависимостей и разбор ошибок:
[`docs/build-windows.md`](docs/build-windows.md).

После сборки проверьте все PE-файлы упакованного дерева:

```powershell
python scripts\check_pe.py firefox-src\obj-i686-rust9x-windows-msvc\dist\firefox
```

## Структура репозитория

```
configs/
  mozconfig-xp32           # mozconfig для Firefox on Windows XP x86
  xp32-user.js             # рекомендованные prefs для профиля на XP
patches/
  overrides/               # исправленные версии битых патчей REWORK
  local/                   # локальные патчи поверх REWORK
scripts/
  prepare_source.py        # скачивание исходников + применение всех патчей
  prepare_toolchain.ps1    # FWDK-15 + rust9x + каталоги runtime/DirectWrite DLL
  build-xp32.sh            # сборка в MozillaBuild
  check_pe.py              # статическая проверка PE на XP-совместимость
third_party/
  rework-153.10.0/         # снимок патчей REWORK 153.10.0 (Feodor2 + ffvpx)
docs/
  build-windows.md         # подробная инструкция по сборке
  architecture.md          # что и как портировано, ограничения
  xp-test-checklist.md     # чек-лист проверки на реальной Windows XP
```

## Ограничения и важные оговорки

* **Сборка проверена статически; первый запуск на XP выявил `inet_ntop`.**
  Пакет `firefox-153.10.0.en-US.win32.zip` собран на Windows 10 VM и проходит
  `scripts/check_pe.py` без ошибок. При первом запуске на Windows XP загрузчик
  остановился на ошибке «Точка входа в процедуру `inet_ntop` не найдена в
  библиотеке DLL `WS2_32.dll`» (было в первом выпуске); патч `0013` убрал этот
  импорт, `xul.dll` пересобран в VM, а релизный архив пересобран в CI заменой
  этого `xul.dll` в первом архиве (остальные файлы без изменений) и прошёл
  `scripts/check_pe.py`. Повторный запуск на чистой Windows XP SP2/SP3 ещё
  требуется выполнить по чек-листу.
* **Нужны поставляемые DLL:** `DWrite.dll` + `dwrwrp.dll` (XP-обёртка
  DirectWrite от mjd7989), XP-совместимый `ucrtbase.dll`, `api-ms-win-*.dll`,
  `msvcp140.dll`, `vcruntime140.dll`, `concrt140.dll` (версии 14.16 из FWDK-15).
  Они не лежат в репозитории, а скачиваются/собираются скриптом
  (`prepare_toolchain.ps1` скачивает FWDK-15 ≈199 МБ и rust9x ≈152 МБ).
* **Ограничения движка на XP:** accessibility отключена на этапе компиляции;
  GDI/Cairo-рендеринг не поддерживается, используется WebRender + DirectWrite
  wrapper; GPU-процесс на XP не работает — WebGL нужно включать через
  `webgl.force-enabled` / `webgl.force-swiftshader` / `webgl.allow-in-parent`;
  EME отключён; background tasks, updater, crash reporter отключены.
  Подробнее — [`docs/architecture.md`](docs/architecture.md).
* **Это неофициальная сборка.** Брендинг Firefox/логотипы Mozilla не
  используются как официальные; `MOZILLA_OFFICIAL=1` в mozconfig нужен только
  для совместимости сборочной инфраструктуры REWORK.
* **Проверка импортов.** `scripts/check_pe.py` по каталогу пакета должен
  завершаться с кодом 0 и не выводить строк `ERROR:`. Предупреждения о DLL
  с версией подсистемы выше 5.01 допустимы: загрузчик XP проверяет подсистему
  только у EXE, но не у DLL. Если появились post-XP импорты (в том числе
  `inet_ntop`/`inet_pton`/`WSAPoll` из `WS2_32.dll`) — не используйте
  для сборки MSVC/STL новее FWDK-15 (14.16) и не подменяйте rust9x обычным
  rustup Rust.

## Источники и лицензии

* Исходники Firefox — MPL-2.0 (Mozilla Foundation).
* Патчи REWORK — из репозитория `e3kskoy7wqk/Firefox-for-windows-7-REWORK`
  (снимок `153.10.0+2026-12-14+da5b9b83d135`, см.
  `third_party/rework-153.10.0/README.upstream.md`); права принадлежат их авторам.
* `build/win32/w2kcompat` основан на EnlyzeWinCompatLib (MIT, Colin Finck).
* `dwrite_w2k.zip` — сборка сообщества (mjd7989), скачивается отдельно.
