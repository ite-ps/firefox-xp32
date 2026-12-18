# Сборка Firefox для Windows XP x86

Сборка выполняется **на Windows 10/11 x64** (кросс-компиляция из Linux в этом
репозитории не поддерживается: нужны MSVC-заголовки/библиотеки, Windows SDK и
Windows-версия eRust). Готовый бинарник затем запускается на Windows XP SP2/SP3 x86.

## 1. Требования к сборочной машине

* Windows 10/11 x64, 8+ ГБ ОЗУ, 25+ ГБ свободного места.
* **Visual Studio 2022 Build Tools** с workload «Desktop development with C++»
  (MSVC v143, Windows 11 SDK, желательно 10.0.26100).
* **Clang/LLD для Firefox** — ставится через `./mach bootstrap` (нужен clang-cl
  ≥ 19, см. `build/moz.configure/toolchain.configure`). При ручной установке
  убедитесь, что `clang-cl.exe` и `lld-link.exe` есть в `PATH`.
* **MozillaBuild** (или `./mach bootstrap`, который его поставит). Все команды
  `./mach ...` и `scripts/build-xp32.sh` запускаются из `start-shell.bat`
  (MSYS2 bash от MozillaBuild).
* **Python 3.10+** и **Git** (доступны из PowerShell; в MozillaBuild тоже есть).
* **7-Zip** или системный `tar.exe` (Windows 10+) — для распаковки eRust `.7z`.
* **rustup** (необязательно, но рекомендуется) — скрипт подготовки сам добавит
  eRust в PATH, даже если rustup не установлен.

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
4. Применяет локальные патчи из `patches/local/` (сейчас —
   `0001-fix-directwrite-wrapper-filename.patch`).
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

В PowerShell (можно без прав администратора, всё пишется в `C:\DEV` и
`C:\eRust-1.92.0`):

```powershell
powershell -ExecutionPolicy Bypass -File scripts\prepare_toolchain.ps1
```

Скрипт:

* скачивает **eRust 1.92.0** (Rust с патчами e3k для Vista/7 и target
  `i686-win7-windows-msvc`) в `C:\eRust-1.92.0`; если есть `rustup`, делает
  `rustup toolchain link eRust-1.92.0 C:\eRust-1.92.0`;
* ищет в установленной Visual Studio x86-версию `Microsoft.VC143.CRT` и копирует
  в `C:\DEV\W32Redist\x86`: `vcruntime140.dll`, `msvcp140.dll`,
  `msvcp140_atomic_wait.dll`, `concrt140.dll` (остальные CRT DLL при
  необходимости можно положить туда же вручную);
* ищет x86 `api-ms-win-*.dll` в Windows SDK (`Windows Kits\10\Redist\...\x86\...`)
  и копирует их в `C:\DEV\UCRTRedist\r86`;
* скачивает `dwrite_w2k.zip` (сборка mjd7989) и кладёт в `C:\DEV\UCRTRedist\r86`
  файлы `DWrite.dll`, `dwrwrp.dll` и XP-совместимый `ucrtbase.dll` (заменяя
  версию из SDK).

Итоговый ожидаемый состав каталогов:

```
C:\DEV\W32Redist\x86\
  concrt140.dll  msvcp140.dll  msvcp140_atomic_wait.dll  vcruntime140.dll
C:\DEV\UCRTRedist\r86\
  api-ms-win-crt-*.dll (и остальные api-ms-win-*.dll из x86 UCRT)
  DWrite.dll  dwrwrp.dll  ucrtbase.dll
C:\eRust-1.92.0\bin\rustc.exe, cargo.exe
```

Если авто-поиск не нашёл DLL, скрипт выведет предупреждение со списком
недостающих файлов — скопируйте их вручную из:
* `...\VC\Redist\MSVC\<ver>\x86\Microsoft.VC143.CRT\` (MSVC runtime),
* `...\Windows Kits\10\Redist\<ver>\x86\ucrt\DLLs\x86\` или
  `...\VC\Redist\MSVC\<ver>\x86\Microsoft.VC143.CRT\` (api-ms-win-*),
* `dwrite_w2k.zip` (DWrite/dwrwrp/ucrtbase).

Пути можно переопределить при сборке переменными окружения
`WIN32_REDIST_DIR` и `WIN_UCRT_REDIST_DIR` (см. `configs/mozconfig-xp32`).

## 4. Сборка

Запустите `start-shell.bat` из MozillaBuild, затем:

```bash
cd /c/path/to/firefox-xp32
export ERUST_DIR=/c/eRust-1.92.0   # если распаковали в другое место
bash scripts/build-xp32.sh
```

Скрипт:

* проверяет наличие `firefox-src/.xp32-patches-applied`, eRust и каталогов DLL;
* добавляет `$ERUST_DIR/bin` в начало `PATH` (чтобы не использовался системный
  rustup-прокси);
* выставляет `MOZCONFIG=configs/mozconfig-xp32`;
* выполняет `./mach build` и `./mach package`.

Сборка installer (NSIS):

```bash
BUILD_INSTALLER=1 bash scripts/build-xp32.sh
```

Артефакты лежат в `firefox-src/obj-i686-win7-windows-msvc/dist/`:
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
eRust и DLL, сборка и загрузка артефакта `firefox-xp32-win32`. Для запуска из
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
  firefox-src\obj-i686-win7-windows-msvc\dist\bin\firefox.exe `
  firefox-src\obj-i686-win7-windows-msvc\dist\bin\xul.dll `
  firefox-src\obj-i686-win7-windows-msvc\dist\bin\gkcodecs.dll
```

Скрипт должен показать `machine=0x014c`, `subsystem=5.01` и не выдать ошибок
`post-XP imports`. Предупреждения о delay-load (`dwrite.dll`, `d3d11.dll`,
`dxgi.dll` и т. п.) — нормальны: на XP эти библиотеки либо поставляются рядом
(`DWrite.dll`), либо не используются.

Файлы `DWrite.dll`/`dwrwrp.dll` проверять строгим XP-фильтром не нужно:
`DWrite.dll` — это обёртка, которая сама грузит `DWriteCore`/`dwrwrp` и имеет
версию подсистемы 6.0.

## 6. Запуск на Windows XP

1. Распакуйте zip/installer в отдельный каталог, например
   `C:\Program Files\FirefoxXP`.
2. Убедитесь, что рядом с `firefox.exe` лежат `DWrite.dll`, `dwrwrp.dll`,
   `ucrtbase.dll`, `api-ms-win-*.dll`, `concrt140.dll`, `msvcp140*.dll`,
   `vcruntime140.dll` (упаковка REWORK кладёт их в `dist/bin`).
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
| `Cannot find rustc` / цель `i686-win7-windows-msvc` не найдена | Используется обычный rustc вместо eRust. Проверьте `which rustc` в MozillaBuild — должен быть `/c/eRust-1.92.0/bin/rustc.exe` (скрипт сборки добавляет его в PATH). |
| Ошибка упаковки: нет `dwrwp.dll` | Не применён локальный патч `patches/local/0001-…`. Пересоздайте исходники через `prepare_source.py all --force` или примените патч вручную. |
| Ошибка упаковки: нет `msvcp140_atomic_wait.dll` | В `WIN32_REDIST_DIR` не хватает DLL x86; скопируйте из `Microsoft.VC143.CRT` x86. |
| `firefox.exe` не запускается на XP, «не найдена точка входа» / нет DLL | Проверьте `check_pe.py` на `firefox.exe`, `xul.dll`, `gkcodecs.dll`; убедитесь, что все поставляемые DLL лежат рядом с `firefox.exe`. |
| На XP нет звука MP3 / не работает WebGL | Примените `configs\xp32-user.js` или выставьте prefs из него в `about:config`. |
