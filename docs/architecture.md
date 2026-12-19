# Архитектура порта и ограничения

## База

* Исходники: `mozilla-firefox/firefox` (ветка `esr153`), коммит
  `da5b9b83d135c4879b09f9e459ead7f6e8fc0e96` (Firefox ESR 153.10.0).
* Набор патчей: `e3kskoy7wqk/Firefox-for-windows-7-REWORK`,
  каталог `153.10.0+2026-12-14+da5b9b83d135`:
  262 diff-файла (`Feodor2/`) + оверлей `media/ffvpx` (`ffvpx/`).
  Многие патчи — это реверты коммитов Mozilla, удаливших поддержку XP/Vista/7
  (вплоть до 2023–2026 годов), применённые поверх актуального кода.
* Целевая платформа: `i686-rust9x-windows-msvc` (32-битный PE32, подсистема
  `5.01`, Windows XP). Это target из rust9x — форка Rust с ported std для
  Windows 9x/2000/XP/Vista. C/C++-часть собирается clang-cl'ом из Mozilla
  toolchain, но с заголовками/библиотеками MSVC 14.16 и Windows SDK 10.0.19041
  из FWDK-15 (последний MSVC STL, совместимый с XP).

## Как достигается совместимость с XP

1. **Восстановление XP-кода и обходов.** Патчи Feodor2 возвращают в актуальные
   файлы версии кода, которые Mozilla удалила при отказе от XP/Vista/Win7:
   sandbox, launcher, widget, gfx, media, сеть, installer и т. д. Патчи
   применяются в обратном порядке `commit_hashes.txt` (новые коммиты — первыми,
   старые XP-восстанавливающие — последними), как это делает оригинальный
   `apply_patches.bat`.
2. **`build/win32/w2kcompat`.** Статическая библиотека `xp_kernel32` на основе
   EnlyzeWinCompatLib (MIT) добавляет в линкуемые модули (`xul`, `lgpllibs`,
   `libGLESv2`) реализации/форвардеры API, появившихся после XP:
   `InitOnceBeginInitialize`, `InitOnceComplete` (через
   `RtlRunOnce*`/keyed events из ntdll) и др. Ассемблерные форвардеры
   (`xp_forwarders_kernel32.asm`) для x86 обеспечивают stdcall-совместимые
   символы и `__imp_*`. `toolkit/library/moz.build` и другие добавляют
   `USE_LIBS += ["xp_kernel32"]`.
   Дополнительно патчи заменяют прямые импорты Vista+/Win7+ API на статические
   аналоги XP (`GetTickCount64` → `GetTickCount` с 64-битным расширением,
   `InitializeCriticalSectionEx` → `InitializeCriticalSection`, PSAPI-функции
   `K32*` → `psapi.dll` и т. п.).
3. **Целевая версия подсистемы.** В `build/moz.configure/windows.configure`
   возвращается `WIN32_GUI_EXE_LDFLAGS`/`WIN32_CONSOLE_EXE_LDFLAGS` с
   `-SUBSYSTEM:...,5.01`, чтобы загрузчик XP принял PE-файлы (upstream ставит
   6.01/10.0).
4. **DirectWrite на XP.** Современный Firefox рендерит текст через WebRender +
   DirectWrite (GDI/Cairo-путь удалён). Для XP используется сборка
   `dwrite_w2k.zip`: `DWrite.dll` (обёртка) + `dwrwrp.dll` + XP-совместимый
   `ucrtbase.dll`. Патч `37c3ca0f…` добавляет эти DLL в
   `package-manifest.in` и `build/win32/moz.build` и возвращает вариативные
   шрифты (`CheckVariationFontSupport() -> true`). В исходном патче имя
   обёртки указано с опечаткой (`dwrwp.dll`) — локальный патч
   `0001-fix-directwrite-wrapper-filename.patch` исправляет его на
   `dwrwrp.dll`.
5. **Runtime DLL.** Патч `37c3ca0f…` также упаковывает `concrt140.dll`
   (Concurrency Runtime, нужен `msvcp140`/STL на XP) и `api-ms-win-*.dll` +
   `ucrtbase.dll` из `WIN_UCRT_REDIST_DIR`. Патч `1ab56570…` включает
   `w2kcompat` в сборку, а также ослабляет проверку версии MSVC (поддержка
   VS 2019+ в коде конфигурации).
6. **ffvpx вместо системных медиа-кодеков.** Оверлей `media/ffvpx` содержит
   обновлённый ffmpeg-совместимый слой и XP-совместимые обходы (включая
   выключение части WMF/DXVA-путей, которые на XP недоступны).
7. **Rust.** Используется prebuilt rust9x 1.100.1 для target
   `i686-rust9x-windows-msvc`: std не импортирует Vista+/Win7+ API
   (`AcquireSRWLockExclusive`, `SleepConditionVariableSRW`,
   `GetFileInformationByHandleEx`, `GetFinalPathNameByHandleW`,
   `CreateWaitableTimerExW` и т. п.), а использует динамические fallback'и/CRT.
   После применения REWORK-патчей `prepare_source.py` обновляет
   `.cargo-checksum.json` у 17 изменённых vendored-крейтов (`third_party/rust/*`),
   чтобы штатный Cargo не ругался на несовпадение контрольных сумм.
8. **C/C++ toolchain.** Используются FWDK-15 (MSVC 14.16-библиотеки,
   Windows SDK 10.0.19041) и clang-cl 21 из Mozilla toolchain; в mozconfig
   передаются `VC_PATH` (junction `FWDK-15\VC\Tools\MSVC\14.50.35717` →
   `MSVC15`, чтобы configure выставил `MSVS_VERSION`) и `WINDOWSSDKDIR`.
   Поверх заголовков MSVC 14.16 накладывается STL из **VS2019 16.7** — в нём
   уже есть нужные C++20-заголовки (`<bit>`, `<span>`, `<concepts>`,
   `<compare>`, `<ranges>`, `<version>`), но `std::mutex`/
   `std::condition_variable` всё ещё используют XP-совместимые экспорты
   `msvcp140.dll` (`_Mtx_*`/`_Cnd_*`), а не SRW-блокировки. Недостающие в
   `vcruntime.h` 14.16 макросы (`_HAS_CXX17/20`, `_NODISCARD`,
   `_CRT_SATELLITE_*`) добавляются скриптом. Runtime DLL `msvcp140.dll`,
   `vcruntime140.dll`, `concrt140.dll` — версии 14.16 (последние с поддержкой
   XP), `ucrtbase.dll` — XP-вариант из `dwrite_w2k.zip`. Это устраняет
   статические импорты SRW/condvar из современного STL и `msvcp140.dll`.
9. **Локальные исправления репозитория:**
   * `patches/overrides/5e4ff4aeae…diff` — удалены 16 дублирующихся файловых
     секций (оригинальный diff применялся дважды к одним и тем же файлам и
     гарантированно ломал `git apply`);
   * `patches/local/0001-…patch` — исправление имени `dwrwrp.dll`;
   * `patches/local/0002-vs2019-16.7-cxx20-compat.patch` — адаптация
     Chromium/sandbox и `PreXULSkeletonUI` к возможностям STL 16.7 и SDK
     19041 (`copy_backward`, `ranges::remove*`, `string_view`, `constexpr
     std::string`, `DWMWA_USE_IMMERSIVE_DARK_MODE`).

## Что отключено/упрощено и почему

| Компонент | Причина |
|---|---|
| Accessibility (a11y) | MSAA/UIA-код несовместим с XP; в mozconfig `--disable-accessibility` |
| GDI/Cairo-рендеринг | Удалён в актуальном Firefox; используется WebRender + DirectWrite wrapper |
| GPU-процесс | На XP не поддерживается; WebGL работает в родительском процессе/через SwiftShader при соответствующих prefs |
| EME / DRM | `--disable-eme` |
| Background tasks, updater, maintenance service, default browser agent, bits download | Нет соответствующей инфраструктуры/API в XP |
| Crash reporter | Отключён (`--disable-crashreporter`), на XP не собирается |
| ONNX runtime, wasm sandboxed libraries | Отключены для уменьшения размера и зависимостей |
| Necko Wi-Fi, notification server, parental controls | Несовместимы/не нужны |

Это не «полный» Firefox: часть функций недоступна, а стабильность на реальном
XP нужно проверять отдельно.

## Проверено / не проверено

**Проверено в этом репозитории:**

* все 262 патча REWORK по отдельности проходят `git apply --check
  --ignore-space-change` и применяются на дерево `da5b9b83d135`
  (с учётом override для `5e4ff4…`);
* локальный патч `0001-…` корректно ложится поверх результата;
* `configs/mozconfig-xp32` синтаксически соответствует рабочему конфигу r3dfox
  (убран только r3dfox-брендинг и добавлены XP-комментарии);
* `scripts/check_pe.py` протестирован на `dwrwrp.dll`, `DWrite.dll`,
  `ucrtbase.dll` из `dwrite_w2k.zip`.

**Не проверено:**

* компиляция и линковка на Windows (в Linux-окружении нет MSVC/SDK/Windows
  toolchain);
* запуск и стабильность на реальной Windows XP SP2/SP3;
* PGO-сборка.
