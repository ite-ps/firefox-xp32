# Сборка Firefox для Windows XP x86

Сборка выполняется **на Windows 10/11 x64** (кросс-компиляция из Linux в этом
репозитории не поддерживается: нужны MSVC-заголовки/библиотеки, Windows SDK и
Windows-версия rustc/cargo). Готовый бинарник затем запускается на Windows XP SP2/SP3 x86.

## 1. Требования к сборочной машине

* Windows 10/11 x64, 8+ ГБ ОЗУ, 35+ ГБ свободного места.
* **Visual Studio 2022 Build Tools** с workload «Desktop development with C++»
  (нужны в основном для clang-cl/ATL-заголовков и `mach bootstrap`). Собственно
  заголовки/библиотеки MSVC для сборки берутся из FWDK-15 (MSVC 14.16).
* **Clang/LLD для Firefox** — ставится через `./mach bootstrap` (нужен clang-cl
  ≥ 19, см. `build/moz.configure/toolchain.configure`). При ручной установке
  убедитесь, что `clang-cl.exe` и `lld-link.exe` есть в `PATH`.
* **MozillaBuild** (или `./mach bootstrap`, который его поставит). Все команды
  `./mach ...` и `scripts/build-xp32.sh` запускаются из `start-shell.bat`
  (MSYS2 bash от MozillaBuild).
* **Python 3.10+** и **Git** (доступны из PowerShell; в MozillaBuild тоже есть).
* **7-Zip** — для распаковки FWDK-15 и rust9x (`.7z`).
* Подписка/доступ к archive.org не нужен; FWDK-15 и rust9x скачиваются скриптом.

## 2. Подготовка исходников

В PowerShell из корня репозитория:

```powershell
python scripts\prepare_source.py all
```

Что делает скрипт:

1. Скачивает архив исходников Firefox ESR 153.10.0
   (`da5b9b83d135c4879b09f9e459ead7f6e8fc0e96`) в `.cache/` и распаковывает в
   `firefox-src/`.
2. Инициализирует там git-репозиторий и применяет **262 патча REWORK** из
   `third_party/rework-153.10.0/Feodor2` в порядке `reversed(commit_hashes.txt)`
   (как в оригинальном `apply_patches.bat`).
   Для патча `5e4ff4aeaeda75735743446987ab2f637ec780f4` берётся исправленная
   версия из `patches/overrides/` (в оригинале 16 файловых секций продублированы).
3. Полностью заменяет `media/ffvpx` оверлеем `third_party/rework-153.10.0/ffvpx`.
4. Применяет все локальные патчи из `patches/local/` (`0001…0013`) в порядке
   имён.
5. Создаёт маркер `firefox-src/.xp32-patches-applied`.

Полезные ключи:

```powershell
python scripts\prepare_source.py fetch --tarball D:\downloads\firefox-esr153.10.0-da5b9b83.tar.gz
python scripts\prepare_source.py apply
python scripts\prepare_source.py all --force   # пересоздать firefox-src с нуля
```

> Если загрузка с codeload.github.com медленная, скачайте архив
> `https://codeload.github.com/mozilla-firefox/firefox/tar.gz/da5b9b83d135c4879b09f9e459ead7f6e8fc0e96`
> любым менеджером загрузок и передайте его через `--tarball`.

## 3. Подготовка toolchain и DLL

В PowerShell (можно без прав администратора, всё пишется в `C:\DEV`,
`C:\FWDK-15` и `C:\rust9x`):

```powershell
powershell -ExecutionPolicy Bypass -File scripts\prepare_toolchain.ps1
```

Скрипт:

* скачивает **FWDK-15** (~199 МБ, `archive.org/details/funny-windows-development-kit`)
  и распаковывает в `C:\FWDK-15`:
  * `MSVC15\include`, `MSVC15\lib\x86` — MSVC 14.16 (VS2017) — последние
    заголовки/STL и библиотеки, совместимые с XP;
  * `MSVC15\redist\x86\Microsoft.VC141.CRT` — XP-совместимые
    `vcruntime140.dll`, `msvcp140.dll`, `concrt140.dll` версии 14.16;
  * `Windows Kits\10` — Windows SDK 10.0.19041 с UCRT;
* скачивает **rust9x 1.100.1** (~152 МБ,
  `github.com/rust9x/rust/releases/tag/rust9x-1.100.1-v1`) и распаковывает в
  `C:\rust9x`; это Rust с ported std для Windows 9x/2000/XP/Vista и target
  `i686-rust9x-windows-msvc`;
* копирует в `C:\DEV\W32Redist\x86` три XP-совместимые DLL 14.16 из FWDK
  (`vcruntime140.dll`, `msvcp140.dll`, `concrt140.dll`);
* копирует x86 `api-ms-win-*.dll` из FWDK (`Windows Kits\10\Redist\ucrt\DLLs\r86`)
  в `C:\DEV\UCRTRedist\r86`;
* скачивает `dwrite_w2k.zip` (сборка mjd7989) и кладёт туда же `DWrite.dll`,
  `dwrwrp.dll` и XP-совместимый `ucrtbase.dll` (заменяя версию из SDK).

Итоговый ожидаемый состав каталогов:

```
C:\DEV\W32Redist\x86\
  concrt140.dll  msvcp140.dll  vcruntime140.dll   (все 14.16, из FWDK-15)
C:\DEV\UCRTRedist\r86\
  api-ms-win-*.dll (из FWDK Windows Kits\10\Redist\ucrt\DLLs\r86)
  DWrite.dll  dwrwrp.dll  ucrtbase.dll
C:\FWDK-15\MSVC15\...  C:\FWDK-15\Windows Kits\10\...
C:\rust9x\bin\rustc.exe, rust9x\bin\cargo.exe
```

Если авто-поиск не нашёл что-то, скрипт выведет предупреждение со списком
недостающих файлов.

Пути можно переопределить при сборке переменными окружения
`FWDK_DIR`, `RUST9X_DIR`, `WIN32_REDIST_DIR`, `WIN_UCRT_REDIST_DIR`
(см. `configs/mozconfig-xp32` и `scripts/build-xp32.sh`).

## 4. Сборка

Запустите `start-shell.bat` из MozillaBuild, затем:

```bash
cd /c/path/to/firefox-xp32
export FWDK_DIR=/c/FWDK-15     # если распаковали в другое место
export RUST9X_DIR=/c/rust9x    # если распаковали в другое место
bash scripts/build-xp32.sh
```

Скрипт:

* проверяет наличие `firefox-src/.xp32-patches-applied`, rust9x, FWDK-15 и каталогов DLL;
* выставляет `VC_PATH=C:/FWDK-15/VC/Tools/MSVC/14.50.35717` (junction на
  `MSVC15`, чтобы configure увидел версию 14.50 и выставил `MSVS_VERSION`),
  `WINDOWSSDKDIR=C:/FWDK-15/Windows Kits/10`,
  `RUSTC`/`CARGO` на rust9x и `MOZCONFIG=configs/mozconfig-xp32`;
* выполняет `./mach build` и `./mach package`.

Сборка installer (NSIS):

```bash
BUILD_INSTALLER=1 bash scripts/build-xp32.sh
```

Артефакты лежат в `firefox-src/obj-i686-rust9x-windows-msvc/dist/`:
`bin/firefox.exe`, `bin/xul.dll`, zip-архив и installer (если собирали).

> Первая сборка занимает десятки минут; LTO и jemalloc можно отключить в
> `configs/mozconfig-xp32`, если нужна более быстрая отладочная сборка
> (добавьте `ac_add_options --disable-lto` / `--disable-jemalloc`, а также
> `--enable-debug` при необходимости).

PGO в mozconfig поддержан по образцу r3dfox (`GEN_PGO=1` / `USE_PGO=1`), но в
рамках этого репозитория не проверялся; по умолчанию собирается обычный
оптимизированный бинарник.

Для быстрой сборки без LTO, WebRTC и `codegen-units=1` (используется в
GitHub Actions) задайте перед сборкой `export XP32_FAST=1`.

### Сборка в GitHub Actions

Workflow `.github/workflows/build-xp32.yml` запускается вручную
(`workflow_dispatch`) и делает всё автоматически на `windows-latest`:
`actions/checkout` исходников Mozilla, применение патчей, установка MozillaBuild,
FWDK-15, rust9x и DLL, сборка и загрузка артефакта `firefox-xp32-win32`. Для запуска из
CLI установите GitHub CLI и выполните:

```bash
gh workflow run build-xp32.yml -R <user>/firefox-xp32 -f fast=true
gh run watch -R <user>/firefox-xp32
gh run download -R <user>/firefox-xp32 -n firefox-xp32-win32
```

`fast=false` включает LTO и WebRTC (может превысить лимит job в 6 часов).

## 5. Проверка результата

```powershell
python scripts\check_pe.py `
  firefox-src\obj-i686-rust9x-windows-msvc\dist\firefox
```

Можно передать и отдельные файлы, и каталог (он рекурсивно обходится в поисках
`.exe`/`.dll`). Скрипт должен завершиться с кодом 0 и не вывести ни одной
строки `ERROR:`. Все EXE (`firefox.exe`, `plugin-container.exe`,
`private_browsing.exe`, `pingsender.exe`, `nmhproxy.exe`) должны иметь
`machine=0x014c`, `subsystem=5.01`; статические импорты не должны ссылаться на
post-XP API, а все импортируемые `api-ms-win-*.dll` должны присутствовать в
каталоге пакета.

Предупреждения о версии подсистемы DLL (например, `DWrite.dll`, `ucrtbase.dll`,
`api-ms-win-*.dll`) — нормальны: загрузчик Windows XP проверяет версию
подсистемы только у EXE. Предупреждения о delay-load (`api-ms-win-core-winrt-*`,
`shlwapi.dll`, `shell32.dll` и т. п.) тоже допустимы: такие вызовы не
происходят при загрузке. `DWrite.dll` — это XP-обёртка, которая сама грузит
`DWriteCore`/`dwrwrp` и не импортирует post-XP API из своего кода.

## 6. Запуск на Windows XP

1. Распакуйте zip/installer в отдельный каталог, например
   `C:\Program Files\FirefoxXP`.
2. Убедитесь, что рядом с `firefox.exe` лежат `DWrite.dll`, `dwrwrp.dll`,
   `ucrtbase.dll`, `api-ms-win-*.dll`, `concrt140.dll`, `msvcp140.dll`,
   `vcruntime140.dll` (упаковка кладёт их в `dist/firefox`). В пакет
   намеренно не включаются несовместимые с XP WinAppSDK DLL,
   `msvcp140_atomic_wait.dll`, `desktop-launcher`, `wow_helper.exe` (x64) и
   `d3dcompiler_47.dll`.
3. Запускайте с отдельным профилем (рекомендация REWORK):

   ```bat
   "C:\Program Files\FirefoxXP\firefox.exe" --no-remote -profile "C:\FirefoxXPProfile"
   ```

4. При необходимости скопируйте `configs\xp32-user.js` в
   `C:\FirefoxXPProfile\user.js` (или объедините с существующим `user.js`).
   Там собраны рекомендованные для XP настройки:
   * `media.ffvpx.mp3.enabled` — MP3 через ffvpx;
   * `webgl.force-enabled`, `webgl.force-swiftshader`, `webgl.allow-in-parent` —
     программный WebGL (на XP нет GPU-процесса);
   * `browser.display.windows.non_native_menus` — неродные контекстные меню;
   * `services.settings.server` на localhost и отключение CFR — против
     фоновых циклов Remote Settings на старых сертификатах/времени.

## 7. Типичные ошибки

| Симптом | Причина и решение |
|---|---|
| `Patch does not apply` в `prepare_source.py` | Исходники не той ревизии/повреждены. Удалите `firefox-src` и повторите `python scripts\prepare_source.py all --force`. |
| `Only clang-cl 19.0 or newer is supported` / нет `clang-cl` | Установите VS 2022 Build Tools и выполните `./mach bootstrap` в MozillaBuild; проверьте `which clang-cl`. |
| `Cannot find rustc` / цель `i686-rust9x-windows-msvc` не найдена | Используется обычный rustc вместо rust9x. Проверьте `which rustc` в MozillaBuild — должен быть `/c/rust9x/bin/rustc.exe`, а `VC_PATH`/`WINDOWSSDKDIR` указывать на `/c/FWDK-15` (скрипт сборки делает это сам). |
| Ошибка `the listed checksum of ... has changed` (Cargo) | Не обновлены `.cargo-checksum.json` для пропатченных vendored-крейтов; пересоздайте исходники через `prepare_source.py all --force`. |
| Ошибка упаковки: нет `dwrwp.dll` | Не применён локальный патч `patches/local/0001-…`. Пересоздайте исходники через `prepare_source.py all --force` или примените патч вручную. |
| `check_pe.py`: static import from API-set DLL ... is not bundled | В пакете нет нужного `api-ms-win-*.dll`, либо код получил статический импорт из `api-ms-win-core-path-l1-1-0.dll` (`PathCchCanonicalize`); убедитесь, что применён локальный патч `0012`, а `WIN_UCRT_REDIST_DIR` содержит API-set DLL. |
| `check_pe.py`: post-XP imports from ws2_32.dll: `inet_ntop` (или `inet_pton`) | В коде используется `inet_ntop()`/`inet_pton()` из Vista+. Убедитесь, что применён локальный патч `0013` (в `netwerk/dns/DNS.cpp` используется `PR_NetAddrToString()` из NSPR). |
| `firefox.exe` не запускается на XP, «не найдена точка входа» / нет DLL | Проверьте `python scripts\check_pe.py <папка пакета>`; убедитесь, что все поставляемые DLL лежат рядом с `firefox.exe`, а версия подсистемы у EXE равна `5.01`. Если в сообщении упоминается `inet_ntop` из `WS2_32.dll` — используется архив до патча `0013` или патч не применён при сборке. |
| На XP нет звука MP3 / не работает WebGL | Примените `configs\xp32-user.js` или выставьте prefs из него в `about:config`. |
