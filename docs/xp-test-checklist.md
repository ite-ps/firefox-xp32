# Чек-лист проверки сборки на Windows XP (x86)

Проверять на чистой Windows XP SP3 (и, если возможно, XP SP2) без One Core API —
порт не должен от него зависеть.

## Перед запуском (статическая проверка)

- [ ] Распакованный пакет проходит `python scripts/check_pe.py <папка пакета>`
      с кодом 0 и без строк `ERROR:` (допустимы только предупреждения).
- [ ] В каталоге пакета нет `msvcp140_atomic_wait.dll`, `CoreMessagingXP.dll`,
      `marshal.dll`, `Microsoft.*.dll`, `desktop-launcher`, `wow_helper.exe`,
      `d3dcompiler_47.dll`.

## Запуск и базовые функции

- [ ] `firefox.exe --no-remote -profile C:\FirefoxXPProfile` запускается без
      ошибок «не найдена точка входа»/«не найден DLL».
- [ ] В каталоге установки присутствуют: `firefox.exe`, `xul.dll`,
      `gkcodecs.dll`, `DWrite.dll`, `dwrwrp.dll`, `ucrtbase.dll`,
      `api-ms-win-crt-*.dll`, `concrt140.dll`, `msvcp140.dll`,
      `vcruntime140.dll`.
- [ ] `about:support` открывается; в таблице версий виден target
      `i686`/Windows XP, не пустые поля.
- [ ] Страница `https://example.com` открывается, HTTPS/TLS работает.
- [ ] `about:config` открывается, prefs меняются и сохраняются после перезапуска.

## Шрифты и отрисовка

- [ ] Текст на страницах и в интерфейсе читаем, без «квадратиков» и пропусков
      глифов (проверить русский, английский, иероглифы при наличии шрифтов).
- [ ] Переменные шрифты (например, `https://fonts.google.com/specimen/Inter`)
      отображаются без падения (DWrite wrapper подключён).
- [ ] Меню, вкладки, контекстные меню рисуются корректно (при артефактах —
      `browser.display.windows.non_native_menus=1`).
- [ ] Открытие/закрытие/перетаскивание окна, изменение размера не приводят к
      чёрному экрану и зависанию.

## Медиа и WebGL

- [ ] `about:config`: `media.ffvpx.mp3.enabled=true`; локальный/сетевой MP3
      играет.
- [ ] WebGL: `webgl.force-enabled=true`, `webgl.force-swiftshader=true`,
      `webgl.allow-in-parent=true`; на `https://get.webgl.org/` рисуется
      вращающийся куб (программный рендер).
- [ ] YouTube (или аналог) не роняет браузер; воспроизведение хотя бы одного
      ролика (VP9/AV1/MP4 — что поддерживается на тестовой машине).
- [ ] PDF-просмотрщик открывает локальный PDF.

## Сеть, загрузки, расширения

- [ ] Загрузка файла сохраняется в выбранный каталог (на XP путь по умолчанию
      может отличаться — проверить `browser.download.dir`).
- [ ] Установка подписанного расширения с addons.mozilla.org (или
      `xpinstall.signatures.required=false` + временная загрузка через
      `about:debugging`).
- [ ] При отсутствии доступа к Remote Settings в консоли нет бесконечного цикла
      ошибок (`services.settings.server=http://127.0.0.1`,
      `messaging-system.cfr.enabled=false`).

## Стабильность

- [ ] Открыть 10–15 вкладок с тяжёлыми сайтами, подождать 5–10 минут — нет
      зависаний/утечки памяти до отказа.
- [ ] Закрытие браузера завершает процесс `firefox.exe` без зависших дочерних
      процессов.
- [ ] При падении зафиксировать текст ошибки/точку отказа; для диагностики
      импортов использовать `scripts/check_pe.py` на подозрительном DLL.
