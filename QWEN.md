# horde-td — игра (только код игры)

После разделения проекта 2026-12-03 здесь живёт ТОЛЬКО игра и её QA-инструменты.
Генерационные пайплайны вынесены в соседние папки-сессии:

- `C:\Users\Boot\Projects\3dModel` — генерация 3D-моделей (ComfyUI + Hunyuan3D).
- `C:\Users\Boot\Projects\CreateMap` — генерация карт (maps, terrain_sandbox, asset_downloads).
- `C:\Users\Boot\Projects\EditGame` — редактор баланса/уровней (бывш. tools/level_editor).
- `C:\Users\Boot\Projects\VoiceSongbird` — голос Сойки (бывш. tools/tts).

## Junction-указатели (не ломать!)
В `tools\` остались прозрачные указатели на новые папки — старые пути продолжают работать:
- `tools\comfyui` → 3dModel
- `tools\maps` → CreateMap\maps
- `tools\terrain_sandbox` → CreateMap\terrain_sandbox
- `tools\asset_downloads` → CreateMap\asset_downloads
- `tools\level_editor` → EditGame
- `tools\tts` — составной: подпапки → VoiceSongbird, `tools\tts\out` физически здесь
  (VoiceSongbird\out — указатель на него).
res:// пути Godot и скрипты пайплайнов ходят через эти указатели. Не удалять и не
заменять реальными папками. Скрипты пайплайнов править в их новых папках, не здесь.

## Что здесь
- Игра: `project.godot`, `scenes\`, `scripts\`, `data\`, `assets\`, `tests\`, `docs\`.
- QA игры: `tools\bot` (бот-автоплеер), `tools\report` (отчёты баланса),
  `tools\out` (логи/метрики/скриншоты, пишет load_monitor.gd), stress-скрипты в `tools\`.
- Запуск игры: `run.bat`; редактор: `run_editor.bat` (файлы редактора — в EditGame).
- Godot 4.7.2: `C:\Users\Boot\Tools\Godot\Godot_v4.7.2-stable_win64_console.exe`.

## Правила работы
- Ответы пользователю — строго по-русски; персона — Сойка.
- Здесь работать только с кодом игры и QA. Генерации (3D/карты/голос) — в соседних папках;
  тяжёлые GPU-прогоны координировать между сессиями (pagefile ~16.5 ГБ).
- Озвучка ответов: глобальный Stop-хук songbird-voice (C:\Users\Boot\.qwen\settings.json)
  ведёт в VoiceSongbird; отключать только по явной просьбе.
- Протокол сессий и планы: docs\SESSION_PROTOCOL.md, PLAN.md.
